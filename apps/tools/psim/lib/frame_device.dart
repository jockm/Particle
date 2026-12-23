// =============================================================================
// File: apps/tools/psim/lib/frame_device.dart
// Project: Particle RISC Architecture
// Description: ParticleMan's Ethernet frame device (PM-700): on one channel of
//              a core (the I/O core), it speaks the frames of the board's MAC
//              (hdl/particleman/lib/particleman_mii_mac.dart) and plays the
//              network the board is on: one host, which answers ARP for every
//              address but the board's, answers ping, and carries UDP to and
//              from real sockets on 127.0.0.1. With "dhcp" it is a DHCP server
//              too (PM-734). So the I/O core's ARP, IP, UDP
//              and ICMP code runs in psim as on the board, against a real
//              thinsrv. Off unless a cluster file asks for it ("frame_device").
// =============================================================================
import "dart:collection";
import "dart:io";
import "dart:typed_data";

import "core.dart";

/// The MAC's frames: a header word, then the frame's bytes after two bytes of
/// padding, four to a word, the first in bits 31:24.
///
/// To the MAC: the header's bits 15:0 are the length; ceil((length + 2) / 4)
/// words follow. From the MAC: bits 15:0 the length without the FCS, bits
/// 31:16 the words that follow, ceil((length + 6) / 4), the FCS last.
class MacFrame {
  static List<int> words(Uint8List frame, {required bool withFcs}) {
    final bytes = <int>[0, 0, ...frame];
    if (withFcs) {
      final crc = crc32(frame);
      bytes.addAll([crc & 0xFF, (crc >> 8) & 0xFF, (crc >> 16) & 0xFF, (crc >> 24) & 0xFF]);
    }
    while (bytes.length % 4 != 0) {
      bytes.add(0);
    }
    return [
      for (var i = 0; i < bytes.length; i += 4)
        (bytes[i] << 24) | (bytes[i + 1] << 16) | (bytes[i + 2] << 8) | bytes[i + 3],
    ];
  }

  /// Ethernet's CRC-32, as the MAC computes it
  static int crc32(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c ^= b & 0xFF;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) == 1 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
      }
    }
    return c ^ 0xFFFFFFFF;
  }

  /// The ones' complement sum of IP and ICMP
  static int checksum(List<int> b, [int from = 0, int? to]) {
    final end = to ?? b.length;
    var s = 0;
    for (var i = from; i < end; i += 2) {
      s += (b[i] << 8) | (i + 1 < end ? b[i + 1] : 0);
    }
    while (s > 0xFFFF) {
      s = (s & 0xFFFF) + (s >> 16);
    }
    return ~s & 0xFFFF;
  }
}

/// A frame device on [channel] of [core]
class FrameDevice {
  final ParticleCore core;
  final int channel;
  final String label;
  final int requestedPort;
  final String? portFile;

  /// The host's addresses on the simulated network (network order, the first
  /// byte first)
  final List<int> hostMac;
  final List<int> hostIp;

  /// Pings to send the board once it has an address (a test of its ICMP)
  final int pings;

  /// DHCP: the addresses it gives the board, one after another (none: no
  /// server), and for how many seconds. Each is renewed once; asked for the
  /// second time, it is refused and the next one offered (the last is kept).
  final List<List<int>> dhcp;
  final int dhcpLease;

  /// Which of the board's DHCP messages get lost, counted from 1
  final List<int> dhcpLose;
  int _dhcpAt = 0, _dhcpRenewed = 0, _dhcpSeen = 0;

  RawDatagramSocket? _socket;
  final List<int> _out = [];
  final Queue<int> _inWords = Queue();
  final Queue<Uint8List> _toBoard = Queue();

  /// What the board has said of itself
  List<int>? _boardMac;
  List<int>? _boardIp;

  /// The board's UDP port, and the address it wrote to, per remote port it
  /// last wrote to (an answer comes from that address: 127.0.0.1 when the
  /// board wrote there, the host's when it wrote to the host or a broadcast)
  final Map<int, int> _boardPortFor = {};
  final Map<int, List<int>> _remoteIpFor = {};
  int _lastBoardPort = 0;

  int framesIn = 0, framesOut = 0, pingsSent = 0, pingReplies = 0;

  /// The PHY's registers, as the MDIO port reads and writes them (the
  /// board's MDIO port, particleman_mdio.dart): a PHY at [phyAddress] with a
  /// Marvell identifier and the link up
  static const phyAddress = 1;
  final Map<int, int> phyRegs = {
    0: 0x1140, // control: autonegotiation on, full duplex
    1: 0x796D, // status: link up, autonegotiation done
    2: 0x0141, // identifier (Marvell)
    3: 0x0CC2,
    9: 0x0300, // 1000BASE-T advertised, as a PHY starts
  };
  int _mdioData = 0;
  final List<int> phyWrites = [];

  /// A command word to the MDIO port: bits 31:30 the operation (01 write,
  /// 10 read), 29:25 the PHY, 24:20 the register, 15:0 the data. A PHY that
  /// isn't there reads 0xFFFF.
  void mdioCommand(int cmd) {
    final op = (cmd >> 30) & 3;
    final phy = (cmd >> 25) & 0x1F;
    final reg = (cmd >> 20) & 0x1F;
    if (op == 2) {
      _mdioData = phy == phyAddress ? (phyRegs[reg] ?? 0) : 0xFFFF;
    } else if (op == 1 && phy == phyAddress) {
      // A reset (bit 15 of register 0) clears itself
      phyRegs[reg] = reg == 0 ? (cmd & 0x7FFF) : (cmd & 0xFFFF);
      phyWrites.add((reg << 16) | (cmd & 0xFFFF));
      stdout.writeln("[SIM] $label: MDIO write: PHY $phy, register $reg = 0x"
          "${(cmd & 0xFFFF).toRadixString(16).padLeft(4, "0")}");
    }
  }

  /// The MDIO port's status word: never busy, the data last read
  int mdioStatus() => _mdioData;
  final Set<String> _warned = {};

  FrameDevice(this.core, this.channel,
      {required this.label,
      this.requestedPort = 0,
      this.portFile,
      this.hostMac = const [0x02, 0, 0, 0, 0, 0x02],
      this.hostIp = const [10, 0, 2, 2],
      this.pings = 0,
      this.dhcp = const [],
      this.dhcpLease = 86400,
      this.dhcpLose = const []});

  int get port => _socket?.port ?? 0;

  Future<void> open() async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, requestedPort);
    _socket = s;
    s.listen((event) {
      if (event != RawSocketEvent.read) return;
      for (var d = s.receive(); d != null; d = s.receive()) {
        _fromHost(d);
      }
    });
    stdout.writeln("[SIM] $label: frame device on channel $channel, the host ${hostIp.join(".")} "
        "(${_mac(hostMac)}), 127.0.0.1:${s.port}");
    final file = portFile;
    if (file != null) File(file).writeAsStringSync("${s.port}\n");
  }

  void close() {
    _socket?.close();
    _socket = null;
  }

  bool get hasPending => _toBoard.isNotEmpty || _inWords.isNotEmpty;

  /// A word the core wrote: when it completes a frame, the frame is handled
  void write(int word) {
    _out.add(word & 0xFFFFFFFF);
    final len = _out.first & 0xFFFF;
    if (_out.length < 1 + (len + 5) ~/ 4) return;
    final bytes = Uint8List(len);
    for (var i = 0; i < len; i++) {
      final j = i + 2;
      bytes[i] = (_out[1 + j ~/ 4] >> (24 - 8 * (j % 4))) & 0xFF;
    }
    _out.clear();
    if (len < 14 || len > 1514) {
      _warn("a frame of $len bytes from the board (14 to 1,514 are sent); it was dropped");
      return;
    }
    framesOut++;
    _fromBoard(bytes);
  }

  /// Puts the words of frames for the board into the channel's queue while
  /// it has room
  void deliver() {
    final q = core.fifos[channel];
    while (q.length < 256) {
      if (_inWords.isEmpty) {
        if (_toBoard.isEmpty) return;
        final f = _toBoard.removeFirst();
        final n = f.length < 60 ? 60 : f.length; // the sender pads to 60
        final padded = Uint8List(n)..setRange(0, f.length, f);
        final words = MacFrame.words(padded, withFcs: true);
        _inWords
          ..add(n | (words.length << 16))
          ..addAll(words);
        framesIn++;
        continue;
      }
      q.add(_inWords.removeFirst());
    }
  }

  // ---- What the board sends ----
  void _fromBoard(Uint8List f) {
    final src = f.sublist(6, 12);
    final type = (f[12] << 8) | f[13];
    if (type == 0x0806) {
      _arp(f, src);
    } else if (type == 0x0800 && f.length >= 34) {
      _ip(f, src);
    }
  }

  void _arp(Uint8List f, List<int> src) {
    if (f.length < 42) return;
    final op = (f[20] << 8) | f[21];
    final senderIp = f.sublist(28, 32);
    final targetIp = f.sublist(38, 42);
    _learn(src, senderIp);
    // Every address but the board's own is the host (the simulation's whole
    // network); a gratuitous ARP (for itself) gets no answer
    if (op != 1 || _same(targetIp, senderIp)) return;
    _send(_ether(src, 0x0806, [
      0, 1, 8, 0, 6, 4, 0, 2, //
      ...hostMac, ...targetIp, ...src, ...senderIp,
    ]));
  }

  void _ip(Uint8List f, List<int> src) {
    final ihl = (f[14] & 0xF) * 4;
    if ((f[14] >> 4) != 4 || ihl < 20 || f.length < 14 + ihl) return;
    if (MacFrame.checksum(f, 14, 14 + ihl) != 0) {
      _warn("an IP header with a bad checksum from the board; it was dropped");
      return;
    }
    final total = (f[16] << 8) | f[17];
    final proto = f[23];
    final srcIp = f.sublist(26, 30);
    final dstIp = f.sublist(30, 34);
    if (!_same(srcIp, [0, 0, 0, 0])) _learn(src, srcIp);
    final body = f.sublist(14 + ihl, (14 + total).clamp(14 + ihl, f.length));
    if (proto == 17 && body.length >= 8) {
      final sport = (body[0] << 8) | body[1];
      final dport = (body[2] << 8) | body[3];
      final ulen = (body[4] << 8) | body[5];
      final payload = Uint8List.fromList(body.sublist(8, ulen.clamp(8, body.length)));
      if (dport == 67) {
        if (dhcp.isNotEmpty) _dhcp(payload, src);
        return;
      }
      _boardPortFor[dport] = sport;
      _lastBoardPort = sport;
      // The host and broadcasts are 127.0.0.1; any other address is itself
      final toHost = _same(dstIp, hostIp) || dstIp[3] == 255;
      _remoteIpFor[dport] = toHost ? hostIp : List.of(dstIp);
      final to = toHost ? InternetAddress.loopbackIPv4 : InternetAddress.fromRawAddress(Uint8List.fromList(dstIp));
      _socket?.send(payload, to, dport);
    } else if (proto == 1 && body.length >= 8) {
      if (body[0] == 8 && _same(dstIp, hostIp)) {
        // An echo request to the host: the reply
        final reply = Uint8List.fromList(body)..[0] = 0;
        reply[2] = 0;
        reply[3] = 0;
        final c = MacFrame.checksum(reply);
        reply[2] = c >> 8;
        reply[3] = c & 0xFF;
        _send(_ether(src, 0x0800, _ipHeader(1, hostIp, srcIp, reply)));
      } else if (body[0] == 0) {
        pingReplies++;
        final seq = (body[6] << 8) | body[7];
        stdout.writeln("[SIM] $label: ping reply from ${srcIp.join(".")}, seq $seq");
        _ping();
      }
    }
  }

  // ---- DHCP: a DISCOVER or a REQUEST from the board ----
  void _dhcp(Uint8List m, List<int> src) {
    if (m.length < 241 || m[0] != 1) return;
    if (dhcpLose.contains(++_dhcpSeen)) {
      stdout.writeln("[SIM] $label: DHCP: message $_dhcpSeen lost");
      return;
    }
    final options = <int, List<int>>{};
    for (var i = 240; i < m.length && m[i] != 255;) {
      if (m[i] == 0) {
        i++;
        continue;
      }
      if (i + 1 >= m.length || i + 2 + m[i + 1] > m.length) break;
      options[m[i]] = m.sublist(i + 2, i + 2 + m[i + 1]);
      i += 2 + m[i + 1];
    }
    final kind = options[53]?.first;
    final ciaddr = m.sublist(12, 16);
    final renewal = !_same(ciaddr, [0, 0, 0, 0]);
    var address = dhcp[_dhcpAt];
    int answer;
    if (kind == 1) {
      answer = 2;
      stdout.writeln("[SIM] $label: DHCP: DISCOVER, ${address.join(".")} offered");
    } else if (kind == 3) {
      final wanted = renewal ? ciaddr : options[50] ?? const [];
      final last = _dhcpAt == dhcp.length - 1;
      if (!_same(wanted, address) || (renewal && _dhcpRenewed > 0 && !last)) {
        answer = 6;
        if (!last) _dhcpAt++;
        _dhcpRenewed = 0;
        address = const [0, 0, 0, 0];
        stdout.writeln("[SIM] $label: DHCP: REQUEST for ${wanted.join(".")} refused");
      } else {
        answer = 5;
        if (renewal) _dhcpRenewed++;
        stdout.writeln("[SIM] $label: DHCP: REQUEST, ${address.join(".")} "
            "${renewal ? "renewed" : "given"} for $dhcpLease s");
      }
    } else {
      return;
    }
    final o = [
      53, 1, answer, 54, 4, ...hostIp, //
      if (answer != 6) ...[
        51, 4, for (var k = 24; k >= 0; k -= 8) (dhcpLease >> k) & 0xFF, //
        1, 4, 255, 255, 255, 0, 3, 4, ...hostIp, 6, 8, ...hostIp, 8, 8, 8, 8,
      ],
      255,
    ];
    final r = Uint8List(240 + (o.length < 60 ? 60 : o.length))
      ..setRange(0, 4, const [2, 1, 6, 0])
      ..setRange(4, 8, m, 4)
      ..setRange(12, 16, answer == 5 ? ciaddr : const [0, 0, 0, 0])
      ..setRange(16, 20, address)
      ..setRange(20, 24, hostIp)
      ..setRange(28, 44, m, 28)
      ..setRange(236, 240, const [0x63, 0x82, 0x53, 0x63])
      ..setRange(240, 240 + o.length, o);
    final n = 8 + r.length;
    final udp = [0, 67, 0, 68, n >> 8, n & 0xFF, 0, 0, ...r];
    // A NAK is a broadcast; the rest go to the board's MAC, at its new address
    final nak = answer == 6;
    _send(_ether(nak ? const [255, 255, 255, 255, 255, 255] : src, 0x0800,
        _ipHeader(17, hostIp, nak ? const [255, 255, 255, 255] : address, udp)));
  }

  void _learn(List<int> mac, List<int> ip) {
    final first = _boardIp == null;
    // Which MAC address the board uses (its built-in one, the factory one
    // StubOS read, or `mac`): said when it first shows or changes
    if (_boardMac == null || !_same(_boardMac!, mac)) {
      stdout.writeln("[SIM] $label: the board's MAC address is ${_mac(mac)}");
    }
    _boardMac = List.of(mac);
    if (!_same(ip, [0, 0, 0, 0])) _boardIp = List.of(ip);
    if (first && _boardIp != null && pings > 0) _ping();
  }

  void _ping() {
    final ip = _boardIp, mac = _boardMac;
    if (ip == null || mac == null || pingsSent >= pings) return;
    pingsSent++;
    final icmp = Uint8List.fromList([8, 0, 0, 0, 0x50, 0x4D, pingsSent >> 8, pingsSent & 0xFF,
        for (var i = 0; i < 24; i++) 0x40 + i]);
    final c = MacFrame.checksum(icmp);
    icmp[2] = c >> 8;
    icmp[3] = c & 0xFF;
    _send(_ether(mac, 0x0800, _ipHeader(1, hostIp, ip, icmp)));
  }

  // ---- What the host sends: a datagram to the device's socket ----
  void _fromHost(Datagram d) {
    final mac = _boardMac ?? const [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF];
    final ip = _boardIp ?? const [255, 255, 255, 255];
    final sport = d.port;
    final dport = _boardPortFor[sport] ?? (_lastBoardPort != 0 ? _lastBoardPort : port);
    final n = d.data.length;
    if (n > 1472) {
      _warn("a datagram of $n bytes from 127.0.0.1:$sport is longer than a frame holds; it was dropped");
      return;
    }
    final udp = Uint8List(8 + n)
      ..[0] = sport >> 8
      ..[1] = sport & 0xFF
      ..[2] = dport >> 8
      ..[3] = dport & 0xFF
      ..[4] = (8 + n) >> 8
      ..[5] = (8 + n) & 0xFF
      ..setRange(8, 8 + n, d.data);
    _send(_ether(mac, 0x0800, _ipHeader(17, _remoteIpFor[sport] ?? hostIp, ip, udp)));
  }

  // ---- Frames ----
  List<int> _ipHeader(int proto, List<int> src, List<int> dst, List<int> body) {
    final total = 20 + body.length;
    final h = [0x45, 0, total >> 8, total & 0xFF, 0, 0, 0x40, 0, 64, proto, 0, 0, ...src, ...dst];
    final c = MacFrame.checksum(h);
    h[10] = c >> 8;
    h[11] = c & 0xFF;
    return [...h, ...body];
  }

  Uint8List _ether(List<int> dst, int type, List<int> body) =>
      Uint8List.fromList([...dst, ...hostMac, type >> 8, type & 0xFF, ...body]);

  void _send(Uint8List f) => _toBoard.add(f);

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String _mac(List<int> m) => m.map((b) => b.toRadixString(16).padLeft(2, "0")).join(":");

  void _warn(String what) {
    if (_warned.add(what)) stdout.writeln("\n[SIM] $label: $what");
  }

  /// Parses "10.0.2.2" or "02:00:00:00:00:02"
  static List<int> parseIp(String s) {
    final p = s.split(".").map(int.parse).toList();
    if (p.length != 4 || p.any((b) => b < 0 || b > 255)) throw FormatException("not an IPv4 address: $s");
    return p;
  }

  static List<int> parseMac(String s) {
    final p = s.split(":").map((x) => int.parse(x, radix: 16)).toList();
    if (p.length != 6 || p.any((b) => b < 0 || b > 255)) throw FormatException("not a MAC address: $s");
    return p;
  }
}
