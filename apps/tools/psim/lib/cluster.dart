// =============================================================================
// File: apps/tools/psim/lib/cluster.dart
// Project: Particle RISC Architecture
// Description: Multi-core cluster: several cores run in lock step, with FIFO
//              channels routed between them, a shared memory window, and
//              MBOX traps from one core to another. Configured by a JSON file
//              (psim -C <file.json>).
// =============================================================================
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "console_input.dart";
import "core.dart";
import "ring.dart";
import "frame_device.dart";
import "spi_flash_device.dart";
import "udp_device.dart";

/// A cluster configuration that cannot be used.
class ClusterConfigError implements Exception {
  final String message;
  ClusterConfigError(this.message);
  @override
  String toString() => message;
}

/// Exit code: every running core is waiting on an empty FIFO, so none can
/// make progress.
const int exitDeadlock = 19;

/// Several cores running in lock step: each cycle, every running core
/// executes one instruction, in id order.
class Cluster {
  final List<ParticleCore> cores;
  final List<int> ids;
  final List<String> names;

  /// The ring the cores' channels go through ("topology": "ring"), or null
  /// when each channel writes straight into another core's FIFO.
  final RingNetwork? ring;

  /// ParticleMan's UDP devices ("udp_device"), at most one a core.
  final List<UdpDevice> devices;

  /// ParticleMan's Ethernet frame devices ("frame_device", PM-700), at most
  /// one a core.
  final List<FrameDevice> frameDevices;

  /// The host's input into one core's channel 0 ("console_input"), or null.
  final ConsoleInput? console;

  /// Each core's boot image (its binary and where it goes) and starting
  /// registers, which a reset ([resetCore]) puts back.
  final List<(List<int>, int, Map<int, int>)> _boots;

  /// Cores reset through NI_RESET.
  int resets = 0;

  /// Lock-step cycles run.
  int cycles = 0;

  Cluster._(this.cores, this.ids, this.names, this.ring, this.devices, this.frameDevices, this.console, this._boots);

  /// Reads the cluster described by the JSON file at [path]. Binary paths
  /// are relative to the file's folder. [exitOnReset] is psim's
  /// `--no-exit-on-reset`, inverted.
  factory Cluster.fromFile(String path, {bool exitOnReset = true}) {
    final file = File(path);
    if (!file.existsSync()) throw ClusterConfigError("Cluster file not found: $path");
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FormatException catch (e) {
      throw ClusterConfigError("$path is not valid JSON: ${e.message}");
    }
    if (json is! Map<String, dynamic>) throw ClusterConfigError("$path: expected a JSON object");
    return Cluster.fromJson(json, baseDir: file.parent.path, exitOnReset: exitOnReset);
  }

  /// The cluster described by [json] (see the simulator documentation).
  factory Cluster.fromJson(Map<String, dynamic> json, {String baseDir = ".", bool exitOnReset = true}) {
    final topology = json["topology"] ?? "point_to_point_fifo";
    if (topology != "point_to_point_fifo" && topology != "ring") {
      throw ClusterConfigError("topology must be 'point_to_point_fifo' or 'ring', not '$topology'");
    }
    final coreList = json["cores"];
    if (coreList is! List || coreList.isEmpty) {
      throw ClusterConfigError("'cores' must be a non-empty list");
    }

    // Shared memory window
    final sharedSize = _int(json["shared_memory_size"] ?? 0, "shared_memory_size");
    final sharedBase = _int(json["shared_memory_base"] ?? 0x80000000, "shared_memory_base");
    final shared = sharedSize > 0 ? Uint8List(sharedSize) : null;

    final cores = <ParticleCore>[];
    final boots = <(List<int>, int, Map<int, int>)>[];
    final ids = <int>[];
    final names = <String>[];
    final byId = <int, int>{};
    for (final entry in coreList) {
      if (entry is! Map<String, dynamic>) throw ClusterConfigError("each core must be a JSON object");
      final id = _int(entry["id"] ?? cores.length, "id");
      if (byId.containsKey(id)) throw ClusterConfigError("core id $id is used twice");
      final memSize = _int(entry["mem_size"] ?? 0x20000, "mem_size of core $id");
      if (memSize <= 0 || (memSize & (memSize - 1)) != 0) {
        throw ClusterConfigError("mem_size of core $id must be a power of two");
      }
      final core = ParticleCore(memSize: memSize);
      core.exitOnReset = exitOnReset;
      // Optional features, as the hardware's CpuConfig (all on by default)
      bool feature(String key) {
        final v = entry[key] ?? true;
        if (v is! bool) throw ClusterConfigError("$key of core $id must be true or false");
        return v;
      }
      core.multiplier = feature("multiplier");
      core.divider = feature("divider");
      core.pointerModes = feature("pointer_modes");
      core.subword = feature("subword");
      core.shadowBank = feature("shadow_bank");
      core.mboxReceive = feature("mbox_receive");
      core.longBranches = feature("long_branches");
      core.immBextr = feature("imm_bextr");
      core.waitHalt = feature("wait_halt");
      // Reported by CPUINFO only: psim doesn't model load overlap's or wide
      // fetch's timing
      final overlap = entry["load_overlap"] ?? false;
      if (overlap is! bool) throw ClusterConfigError("load_overlap of core $id must be true or false");
      core.loadOverlap = overlap;
      final wide = entry["wide_fetch"] ?? false;
      if (wide is! bool) throw ClusterConfigError("wide_fetch of core $id must be true or false");
      core.wideFetch = wide;
      final fpu32 = entry["fpu32"] ?? false;
      if (fpu32 is! bool) throw ClusterConfigError("fpu32 of core $id must be true or false");
      final fpu32Fma = entry["fpu32_fma"] ?? false;
      if (fpu32Fma is! bool) throw ClusterConfigError("fpu32_fma of core $id must be true or false");
      core.fpu32 = fpu32 || fpu32Fma;
      core.xtra = core.fpu32;
      core.fpu32Fma = fpu32Fma;
      final trap15 = entry["trap_15_to_vector"] ?? false;
      if (trap15 is! bool) throw ClusterConfigError("trap_15_to_vector of core $id must be true or false");
      core.trap15ToVector = trap15;
      core.clockKhz = _int(entry["clock_khz"] ?? 25000, "clock_khz of core $id");
      final name = (entry["name"] as String?) ?? "core$id";
      core.label = name;
      if (shared != null) {
        core.shared = shared;
        core.sharedBase = sharedBase;
      }
      final binary = entry["binary"] as String?;
      var bootBytes = const <int>[];
      var bootBase = 0x100;
      final bootRegs = <int, int>{};
      if (binary != null) {
        final path = File(binary).isAbsolute ? binary : "$baseDir/$binary";
        final f = File(path);
        if (!f.existsSync()) throw ClusterConfigError("binary of core $id not found: $binary");
        final base = _int(entry["base_addr"] ?? 0x100, "base_addr of core $id");
        final bytes = f.readAsBytesSync();
        for (var i = 0; i < bytes.length; i++) {
          core.write8(base + i, bytes[i]);
        }
        core.loadedFrom = (path, base);
        bootBytes = bytes;
        bootBase = base;
      }
      final regs = entry["initial_registers"];
      if (regs is Map) {
        regs.forEach((k, v) {
          final r = _register(k as String);
          if (r == null) throw ClusterConfigError("core $id: unknown register '$k'");
          core.r[r] = _int(v, "register $k of core $id");
          bootRegs[r] = core.r[r];
        });
      }
      boots.add((bootBytes, bootBase, bootRegs));
      byId[id] = cores.length;
      cores.add(core);
      ids.add(id);
      names.add(name);
    }

    // With "report_cores", every core reports how many there are, as the
    // hardware's CpuConfig.systemCores (CPUINFO COUNTS)
    final report = json["report_cores"] ?? false;
    if (report is! bool) throw ClusterConfigError("report_cores must be true or false");
    if (report) {
      var highest = 0;
      for (final id in ids) {
        if (id > highest) highest = id;
      }
      for (final core in cores) {
        core.systemCores = highest + 1;
      }
    }

    // FIFO routes and MBOX targets need every core. On a ring the cores are
    // in the order listed.
    final twoWay = json["two_way_channels"] ?? false;
    if (twoWay is! bool) throw ClusterConfigError("two_way_channels must be true or false");
    if (twoWay && topology != "ring") throw ClusterConfigError("two_way_channels is for the ring topology");
    final ring = topology == "ring" ? RingNetwork(cores, twoWay: twoWay) : null;

    // ParticleMan's UDP device on a channel of a core (network.md, 11.2)
    final devices = <UdpDevice>[];
    for (var i = 0; i < cores.length; i++) {
      final spec = (coreList[i] as Map<String, dynamic>)["udp_device"];
      if (spec == null) continue;
      if (spec is! Map<String, dynamic>) throw ClusterConfigError("udp_device of core ${ids[i]} must be a JSON object");
      final ch = _int(spec["channel"], "udp_device channel of core ${ids[i]}");
      if (ch < 0 || ch >= cores[i].fifos.length) {
        throw ClusterConfigError("core ${ids[i]}: udp_device channel $ch is out of range (0..${cores[i].fifos.length - 1})");
      }
      // Channel 0 is the console unless the device takes it (the I/O core's
      // MAC, boot_and_memory.md 5.3): then it takes no console input
      if (ch == 0 && (coreList[i] as Map<String, dynamic>)["console_input"] == true) {
        throw ClusterConfigError("core ${ids[i]}: udp_device on channel 0 and console_input can't be on the same core");
      }
      final portFile = spec["port_file"] as String?;
      final device = UdpDevice(cores[i], ch,
          label: names[i],
          requestedPort: _int(spec["port"] ?? 0, "udp_device port of core ${ids[i]}"),
          portFile: portFile == null || File(portFile).isAbsolute ? portFile : "$baseDir/$portFile",
          destCore: _int(spec["dest_core"] ?? 0, "udp_device dest_core of core ${ids[i]}"),
          destChannel: _int(spec["dest_channel"] ?? 1, "udp_device dest_channel of core ${ids[i]}"));
      cores[i].txDevices[ch] = device.write;
      devices.add(device);
    }

    // ParticleMan's frame device on a channel of a core (PM-700)
    final frameDevices = <FrameDevice>[];
    for (var i = 0; i < cores.length; i++) {
      final spec = (coreList[i] as Map<String, dynamic>)["frame_device"];
      if (spec == null) continue;
      if (spec is! Map<String, dynamic>) throw ClusterConfigError("frame_device of core ${ids[i]} must be a JSON object");
      final ch = _int(spec["channel"], "frame_device channel of core ${ids[i]}");
      if (ch < 0 || ch >= cores[i].fifos.length) {
        throw ClusterConfigError("core ${ids[i]}: frame_device channel $ch is out of range (0..${cores[i].fifos.length - 1})");
      }
      if (cores[i].txDevices[ch] != null) {
        throw ClusterConfigError("core ${ids[i]}: channel $ch already has a device");
      }
      if (ch == 0 && (coreList[i] as Map<String, dynamic>)["console_input"] == true) {
        throw ClusterConfigError("core ${ids[i]}: frame_device on channel 0 and console_input can't be on the same core");
      }
      final portFile = spec["port_file"] as String?;
      final FrameDevice device;
      try {
        device = FrameDevice(cores[i], ch,
            label: names[i],
            requestedPort: _int(spec["port"] ?? 0, "frame_device port of core ${ids[i]}"),
            portFile: portFile == null || File(portFile).isAbsolute ? portFile : "$baseDir/$portFile",
            hostIp: FrameDevice.parseIp((spec["host_ip"] ?? "10.0.2.2") as String),
            hostMac: FrameDevice.parseMac((spec["host_mac"] ?? "02:00:00:00:00:02") as String),
            pings: _int(spec["pings"] ?? 0, "frame_device pings of core ${ids[i]}"),
            dhcp: [for (final a in (spec["dhcp"] ?? const []) as List) FrameDevice.parseIp(a as String)],
            dhcpLease: _int(spec["dhcp_lease"] ?? 86400, "frame_device dhcp_lease of core ${ids[i]}"),
            dhcpLose: [for (final n in (spec["dhcp_lose"] ?? const []) as List) _int(n, "frame_device dhcp_lose of core ${ids[i]}")]);
      } on FormatException catch (e) {
        throw ClusterConfigError("frame_device of core ${ids[i]}: ${e.message}");
      }
      cores[i].txDevices[ch] = device.write;
      // The PHY's MDIO port on another channel of the core, if asked for
      final mdio = spec["mdio_channel"];
      if (mdio != null) {
        final m = _int(mdio, "frame_device mdio_channel of core ${ids[i]}");
        if (m < 0 || m >= cores[i].fifos.length || m == ch || cores[i].txDevices[m] != null) {
          throw ClusterConfigError("core ${ids[i]}: frame_device mdio_channel $m is out of range or taken");
        }
        cores[i].txDevices[m] = device.mdioCommand;
        cores[i].statusDevices[m] = device.mdioStatus;
      }
      frameDevices.add(device);
    }

    // ParticleMan's SPI flash port on a channel of a core (PM-698)
    for (var i = 0; i < cores.length; i++) {
      final entry = coreList[i] as Map<String, dynamic>;
      final spec = entry["spi_flash"];
      if (spec == null) continue;
      if (spec is! Map<String, dynamic>) throw ClusterConfigError("spi_flash of core ${ids[i]} must be a JSON object");
      final ch = _int(spec["channel"], "spi_flash channel of core ${ids[i]}");
      final routes = (entry["fifo_connections"] as Map?)?["tx"];
      final routed = routes is List && routes.any((r) => r is Map && "${r["channel"]}" == "$ch");
      if (ch < 1 || ch >= cores[i].fifos.length || cores[i].txDevices[ch] != null || routed) {
        throw ClusterConfigError("core ${ids[i]}: spi_flash channel $ch is out of range or taken");
      }
      final flash = SpiFlashDevice(bytes: _int(spec["bytes"] ?? 8 * 1024 * 1024, "spi_flash bytes of core ${ids[i]}"));
      final image = spec["image"];
      if (image != null) {
        if (image is! String) throw ClusterConfigError("spi_flash image of core ${ids[i]} must be a path");
        final path = File(image).isAbsolute ? image : "$baseDir/$image";
        if (!File(path).existsSync()) throw ClusterConfigError("core ${ids[i]}: spi_flash image $path not found");
        try {
          flash.placeFile(path, _int(spec["at"] ?? 0, "spi_flash at of core ${ids[i]}"));
        } on RangeError catch (e) {
          throw ClusterConfigError("core ${ids[i]}: spi_flash image $image: ${e.message}");
        }
      }
      cores[i].txDevices[ch] = flash.command;
      cores[i].statusDevices[ch] = flash.status;
    }

    // The host's input into channel 0 of one core
    ConsoleInput? console;
    for (var i = 0; i < cores.length; i++) {
      final on = (coreList[i] as Map<String, dynamic>)["console_input"];
      if (on == null || on == false) continue;
      if (on != true) throw ClusterConfigError("console_input of core ${ids[i]} must be true or false");
      if (console != null) throw ClusterConfigError("console_input is on for more than one core");
      if (cores[i].txRoutes[0] != null) throw ClusterConfigError("core ${ids[i]}: console_input needs channel 0 not routed");
      console = ConsoleInput(cores[i]);
    }
    for (var i = 0; i < cores.length; i++) {
      final entry = coreList[i] as Map<String, dynamic>;
      final routes = (entry["fifo_connections"] as Map?)?["tx"];
      if (routes is List) {
        for (final route in routes) {
          final ch = _int(route["channel"], "channel of core ${ids[i]}");
          final target = _int(route["target_core"], "target_core of core ${ids[i]}");
          final tch = _int(route["target_channel"] ?? ch, "target_channel of core ${ids[i]}");
          final t = byId[target];
          if (t == null) throw ClusterConfigError("core ${ids[i]}: target_core $target does not exist");
          if (ch < 0 || ch >= cores[i].txRoutes.length) {
            throw ClusterConfigError("core ${ids[i]}: channel $ch is out of range (0..${cores[i].txRoutes.length - 1})");
          }
          if (tch < 0 || tch >= cores[t].fifos.length) {
            throw ClusterConfigError("core ${ids[i]}: target_channel $tch is out of range (0..${cores[t].fifos.length - 1})");
          }
          if (ring != null) {
            try {
              ring.route(i, ch, t, tch);
            } on StateError catch (e) {
              throw ClusterConfigError("core ${ids[i]}: ${e.message}");
            }
          } else {
            cores[i].txRoutes[ch] = (cores[t], tch);
          }
        }
      }
      // On a ring with two-way channels, who sends to a channel at the start,
      // when that core isn't routed to it yet: the ones a CONFIG gives in turn
      final senders = (entry["fifo_connections"] as Map?)?["rx"];
      if (twoWay && ring != null && senders is List) {
        for (final sender in senders) {
          final ch = _int(sender["channel"], "rx channel of core ${ids[i]}");
          final source = _int(sender["source_core"], "source_core of core ${ids[i]}");
          final sch = _int(sender["source_channel"] ?? ch, "source_channel of core ${ids[i]}");
          final f = byId[source];
          if (f == null) throw ClusterConfigError("core ${ids[i]}: source_core $source does not exist");
          if (ch < 0 || ch >= cores[i].fifos.length || sch < 0 || sch >= cores[f].txRoutes.length) {
            throw ClusterConfigError("core ${ids[i]}: rx channel $ch from channel $sch is out of range (0..${cores[i].fifos.length - 1})");
          }
          ring.sender(i, ch, f, sch);
        }
      }
      // MBOX target: named, or the other core of a pair
      final named = entry["mbox_target"];
      int? target;
      if (named != null) {
        target = byId[_int(named, "mbox_target of core ${ids[i]}")];
        if (target == null) throw ClusterConfigError("core ${ids[i]}: mbox_target $named does not exist");
      } else if (cores.length == 2) {
        target = 1 - i;
      }
      cores[i].id = ids[i];
      cores[i].mboxTarget = target == null ? null : ids[target];
    }
    // MBOX: over the ring, or straight into the target's queue (waiting
    // while it is full)
    for (var i = 0; i < cores.length; i++) {
      final source = i;
      var warned = false;
      void warn(String what) {
        if (!warned) {
          stdout.writeln("\n[SIM] ${names[source]}: $what");
          warned = true;
        }
      }
      if (ring != null) {
        ring.connectMbox(i, byId, warn);
        continue;
      }
      cores[i].onMbox = (target, vector, value) {
        final tid = target ?? cores[source].mboxTarget;
        if (tid == null) {
          warn("MBOX with no target (set 'mbox_target' for clusters of more than two cores)");
          return true;
        }
        if (tid == mboxBroadcast) {
          for (var j = 0; j < cores.length; j++) {
            if (j != source && !cores[j].halted) {
              cores[j].acceptMbox(vector, value, ids[source], broadcast: true);
            }
          }
          return true;
        }
        final t = byId[tid];
        if (t == null) {
          warn("MBOX to core $tid, which does not exist");
          return true;
        }
        if (cores[t].halted) return true;
        return cores[t].acceptMbox(vector, value, ids[source]);
      };
    }
    // NI_CONFIG on the point_to_point_fifo topology (PM-631): the ring's
    // entries, applied at once. 0 sets a channel's route; 1 (the sender of a
    // channel's input, where the ring returns credits) changes nothing, as
    // there are no credits; 2 sets the default MBOX target.
    if (ring == null) {
      for (var i = 0; i < cores.length; i++) {
        cores[i].onConfig = (word) {
          final dest = (word >> 24) & 0xFF;
          final kind = (word >> 20) & 0x0F;
          final ch = (word >> 16) & 0x03;
          final coreNum = (word >> 8) & 0xFF;
          final valueCh = word & 0x03;
          final targets = dest == mboxBroadcast
              ? List.generate(cores.length, (j) => j)
              : [if (byId[dest] != null) byId[dest]!];
          final value = byId[coreNum];
          for (final t in targets) {
            switch (kind) {
              case 0:
                if (value != null) cores[t].txRoutes[ch] = (cores[value], valueCh);
              case 2:
                if (value != null) cores[t].mboxTarget = coreNum;
            }
          }
        };
      }
    }
    final cluster = Cluster._(cores, ids, names, ring, devices, frameDevices, console, boots);

    // NI_RESET (PM-624): core 0 resets the cores whose bits it stores
    final niReset = json["ni_reset"] ?? false;
    if (niReset is! bool) throw ClusterConfigError("ni_reset must be true or false");
    if (niReset) {
      if (!byId.containsKey(0)) throw ClusterConfigError("ni_reset needs a core 0, which resets the others");
      for (var i = 0; i < cores.length; i++) {
        cores[i].onReset = ids[i] == 0
            ? (mask) {
                for (var n = 1; n < 32; n++) {
                  final at = byId[n];
                  if ((mask >> n) & 1 == 1 && at != null) cluster.resetCore(at);
                }
              }
            : (_) {};
      }
    }
    return cluster;
  }

  /// Resets core [index] (NI_RESET): its memory cleared and its boot image
  /// loaded again, its registers, channels and MBOX state cleared, and it
  /// starts at the reset vector. What was on its way to it is lost.
  void resetCore(int index) {
    final core = cores[index];
    final (bytes, base, regs) = _boots[index];
    core.mem.fillRange(0, core.mem.length, 0);
    for (var i = 0; i < bytes.length; i++) {
      core.write8(base + i, bytes[i]);
    }
    core.reset();
    ring?.resetCore(index);
    core.inWait = false;
    regs.forEach((r, v) => core.r[r] = v);
    resets++;
  }

  /// Whether something on the host feeds the cluster: a UDP device, or
  /// console input. Then psim runs it with Dart's event loop.
  bool get hasHostInput => devices.isNotEmpty || frameDevices.isNotEmpty || console != null;

  /// Opens the UDP devices' sockets and the console input.
  Future<void> openDevices() async {
    for (final d in devices) {
      await d.open();
    }
    for (final d in frameDevices) {
      await d.open();
    }
    console?.open();
  }

  void closeDevices() {
    for (final d in devices) {
      d.close();
    }
    for (final d in frameDevices) {
      d.close();
    }
    console?.close();
  }

  /// Runs one lock-step cycle.
  void step() {
    for (final d in devices) {
      d.deliver();
    }
    for (final d in frameDevices) {
      d.deliver();
    }
    console?.deliver();
    for (final c in cores) {
      if (!c.halted) c.step();
    }
    // The routers keep running when their cores have stopped
    ring?.step();
    cycles++;
  }

  bool get allHalted {
    for (final c in cores) {
      if (!c.halted) return false;
    }
    return true;
  }

  /// Whether every running core is waiting on an empty FIFO, and no MBOX
  /// trap is pending. Asked every cycle, so it allocates nothing and stops
  /// at the first core that runs.
  bool get _allWaiting {
    var anyRunning = false;
    for (final c in cores) {
      if (c.halted) continue;
      if (!c.stalled || c.mboxReady) return false;
      anyRunning = true;
    }
    return anyRunning && (ring == null || ring!.idle);
  }

  /// Whether the host may still give the cluster something: a UDP device
  /// (a datagram can always come), or console input not ended.
  bool get _hostLive => devices.isNotEmpty || frameDevices.isNotEmpty || (console?.live ?? false);

  /// Whether no core can make progress. While the host may still give it
  /// something, that is [waitingOnHost] instead.
  bool get deadlocked => !_hostLive && _allWaiting;

  /// Whether every core waits, and only the host can wake one: psim waits
  /// for a datagram or a key.
  bool get waitingOnHost =>
      _hostLive &&
      _allWaiting &&
      !devices.any((d) => d.hasPending) &&
      !frameDevices.any((d) => d.hasPending) &&
      !(console?.hasPending ?? false);

  /// One line per waiting core, for the deadlock message.
  List<String> get waiting => [
        for (var i = 0; i < cores.length; i++)
          if (!cores[i].halted && cores[i].stalled)
            "${names[i]} (core ${ids[i]}) ${cores[i].inWait ? "waits for an MBOX (WAIT)" : "waits on channel ${cores[i].waitingChannel}"} at PC 0x${cores[i].pc.toRadixString(16).toUpperCase().padLeft(8, '0')}"
      ];

  /// The exit code once every core has stopped: 0 when all ended with
  /// TRAP 0, otherwise the code of the lowest-numbered core that ended
  /// another way.
  int get exitCode {
    final order = List.generate(cores.length, (i) => i)..sort((a, b) => ids[a].compareTo(ids[b]));
    for (final i in order) {
      final code = cores[i].haltCode ?? 0;
      if (code != 0) return code;
    }
    return 0;
  }

  static int _int(Object? v, String what) {
    if (v is int) return v;
    if (v is String) {
      final s = v.trim().toLowerCase();
      final n = s.startsWith("0x") ? int.tryParse(s.substring(2), radix: 16) : int.tryParse(s);
      if (n != null) return n;
    }
    throw ClusterConfigError("$what must be a number, not '$v'");
  }

  static int? _register(String name) {
    final n = name.trim().toUpperCase();
    if (n == "SP") return 15;
    if (!n.startsWith("R")) return null;
    final i = int.tryParse(n.substring(1));
    return (i != null && i >= 0 && i <= 15) ? i : null;
  }
}
