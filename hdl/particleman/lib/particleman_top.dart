// =============================================================================
// File: hdl/particleman/lib/particleman_top.dart
// Architecture: ParticleMan on Particle cores
// Description: A ParticleMan system: core 0 and the workers on the one-way
//              ring, each with its block RAM, and the console.
// =============================================================================
//
// Phase 10, step 1 (PM-690) of Documentation/Archived/road_to_particleman.md: what
// psim's kernel test runs (apps/particleman/kernel/kernel.json), in
// hardware. Built from hdl/particle's parts, which it doesn't change
// (working rules, rule 6): ParticleCpuCore, ParticleBlockRamTdp, and the
// ring of noc_design.md (ParticleRingRouter, ParticleRingInterface) with
// MBOX and CONFIG as mbox_design.md has them.
//
// Each core's memory is loaded with its image at 0x100 (the vector table):
// core 0's with StubOS, booting the kernel from memory (bootdev=mem; the
// kernel at PmBootPoint), a worker's with the worker stub. A store to
// 0xFxxx_xxxx doesn't write memory: 0xFFFF_FF00 is the network interface's
// FLUSH register and 0xFFFF_FF0C core 0's CONFIG register.
//
// The ring's channels, as psim's cluster:
//
//   core 0   channel 0: the console (ParticleManConsole, beside the network)
//            channel 2: the workers (PmChanCore0Workers), routed by the
//                       kernel's CONFIGs to the worker it grants
//            channel 3: with flashMiso, the SPI flash port
//                       (ParticleManSpiFlash, PmChanCore0Flash: PM-698)
//   worker   channel 1: core 0 (PmChanWorkerOs)
//            channels 2, 3: spawn's ends (PM-682), routed by the kernel
//
// A channel that goes nowhere reports empty in FIFO.STAT, as psim's
// unconnected channels do. Each two-way channel's FIFO.STAT is NiStatus.both (PM-692): its receive
// buffer's empty bit and count, so FIFO.R waits for a word, and full when
// its output has no credits, so the worker stub's and the kernel's
// FIFO.TRYW wait instead of dropping words. Workers' MBOX Rr, Imm4 goes to core 0; core 0 sends
// to any core with MBOX Rr, Rl, and sends CONFIG (configSender).
//
// With config.dram (phase 10, step 3; PM-617, PM-618) each worker's memory
// is its DDR2 slice, behind its caches (ParticleManCaches), its core with
// memWait (PM-709). A controller's workers share its port 0
// (ParticleManMcbArbiter), with that port's boot copy (ParticleManBootCopy),
// which writes the worker image into each of their slices at reset and holds
// them in reset until it has. A register stage (ParticleManMcbStage) stands
// between each arbiter and its port, so the caches and arbiter needn't be
// placed by the controller. The ports are the design's: c<N>_p0_<signal>,
// MIG's names (the board's top level wires them to MIG's controllers); with
// mcbModel, for Verilator, a model of each port is inside instead
// (ParticleManMcbModel).
//
// Not yet (each a request for the speed line when the work needs it): the
// worker reset NI_RESET (624), so `kill --force` can't reset a worker here;
// the per-core timer (410).
//
// The ports are panog2_board's (hdl/particle/lib/panog2_board.dart): clk,
// reset_n, the console's pins as ftdi_*, the second UART's as gpio_* (idle),
// and leds.

import 'package:particle_rohd/block_ram_tdp.dart';
import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/network_interface.dart';
import 'package:particle_rohd/ring_interface.dart';
import 'package:particle_rohd/ring_router.dart';
import 'package:rohd/rohd.dart';

import 'particleman_boot_copy.dart';
import 'particleman_caches.dart';
import 'particleman_config.dart';
import 'particleman_mcb_arbiter.dart';
import 'particleman_mcb_model.dart';
import 'particleman_mcb_stage.dart';
import 'particleman_console.dart';
import 'particleman_mdio.dart';
import 'particleman_spi_flash.dart';
import 'particleman_mii_mac.dart';

class ParticleManTop extends Module {
  final ParticleManConfig config;

  /// The cores, by core id
  final Map<int, ParticleCpuCore> cores = {};

  /// Their memories, by core id (with config.dram, core 0's and the I/O
  /// core's)
  final Map<int, ParticleBlockRamTdp> memories = {};

  /// With config.dram: each worker's caches, by core id, and each
  /// controller's boot copy and arbiter, by controller
  final Map<int, ParticleManCaches> caches = {};
  final Map<int, List<ParticleManBootCopy>> bootCopies = {};
  final Map<int, ParticleManMcbArbiter> arbiters = {};
  final Map<int, ParticleManMcbStage> stages = {};

  /// The port signals an arbiter drives, and those it reads, with their
  /// widths (MIG's names without the cN_pM_ prefix)
  static const mcbOutputs = [
    ('cmd_en', 1), ('cmd_instr', 3), ('cmd_bl', 6), ('cmd_byte_addr', 30),
    ('wr_en', 1), ('wr_mask', 8), ('wr_data', 64), ('rd_en', 1),
  ];
  static const mcbInputs = [('cmd_full', 1), ('wr_full', 1), ('rd_empty', 1), ('rd_data', 64)];

  /// A port signal's name in the design: controller [c]'s port 0
  static String mcbPort(int c, String signal) => 'c${c}_p0_$signal';

  late final ParticleManConsole console;

  /// Bring-up counters (boards.md 3.1): packets counted where they join and
  /// leave the ring, which core 0 reads as its unused channel 3's FIFO.STAT
  /// after storing the counter's number to [debugSelectRegister]. Off, the
  /// design is as without them.
  final bool debugCounters;

  /// The store that chooses the counter channel 3's FIFO.STAT gives
  static const debugSelectRegister = 0xFFFFFF20;

  /// The counters, by number: what each counts (16 bits, wrapping)
  static const debugCounterNames = [
    'CREDIT packets arriving at core 0',
    'credits they carry',
    'CREDIT packets core 2 sends', 'CREDIT packets core 3 sends', 'CREDIT packets core 4 sends',
    'CREDIT packets arriving at core 2', 'CREDIT packets arriving at core 3', 'CREDIT packets arriving at core 4',
    'DATA packets core 0 sends',
    'DATA packets arriving at core 2', 'DATA packets arriving at core 3', 'DATA packets arriving at core 4',
    'CONFIG packets arriving at core 0',
    'packets core 2 sends', 'packets core 3 sends', 'packets core 4 sends',
    'words core 2 pops', 'words core 3 pops', 'words core 4 pops',
    'core 2 has a packet to send now (0 or 1)', 'core 3 has a packet to send now (0 or 1)',
    'core 4 has a packet to send now (0 or 1)',
    'MBOX packets arriving at core 0', 'ACK packets arriving at core 0',
    'MBOX packets arriving at core 2', 'MBOX packets arriving at core 3',
    'MBOX packets arriving at core 4',
    // With DDR2 (else 0)
    'commands DDR2 controller 1 takes', 'words controller 1 reads out',
    'commands DDR2 controller 3 takes', 'words controller 3 reads out',
    'flags: bit 0 controller 1\'s boot copy done, bit 1 controller 3\'s, bits 2-4 cores 2-4 waiting for their caches (memWait)',
    'core 2\'s PC (its low 16 bits)', 'core 3\'s PC (its low 16 bits)', 'core 4\'s PC (its low 16 bits)',
  ];

  Logic get ftdiTxPin => output('ftdi_tx_pin');
  Logic get gpioTxPin => output('gpio_tx_pin');
  Logic get leds => output('leds');

  /// With the I/O core: the PHY's MII and MDIO lines
  Logic get miiTxEn => output('mii_tx_en');
  Logic get miiTxd => output('mii_txd');
  Logic get mdc => output('mdc');
  Logic get mdioOut => output('mdio_out');
  Logic get mdioOe => output('mdio_oe');

  /// The I/O core's MAC and MDIO port (null without the I/O core)
  ParticleManMiiMac? mac;
  ParticleManMdio? mdio;

  /// With the SPI flash port: its lines
  Logic get flashCsN => output('flash_cs_n');
  Logic get flashSck => output('flash_sck');
  Logic get flashMosi => output('flash_mosi');

  /// Core 0's SPI flash port (null without one)
  ParticleManSpiFlash? flash;

  /// [core0Image] and [workerImage]: the bytes each memory holds from 0x100.
  /// With [memInitDir] the generated SystemVerilog loads them from bank
  /// files there instead (memoryBankFiles writes them), so the images can
  /// change without the design being generated again.
  ParticleManTop({
    required Logic clk,
    required Logic resetN,
    required Logic ftdiRxPin,
    required Logic gpioRxPin,
    required this.config,
    required List<int> core0Image,
    required List<int> workerImage,
    List<int> ioImage = const [],
    Logic? miiTxClk,
    Logic? miiRxClk,
    Logic? miiRxDv,
    Logic? miiRxEr,
    Logic? miiRxd,
    Logic? mdioIn,
    Logic? flashMiso,
    String? memInitDir,
    this.debugCounters = false,
    bool mcbModel = false,
    super.name = 'particleman_top',
  }) : super(definitionName: 'particleman_top') {
    config.validate();
    clk = addInput('clk', clk);
    resetN = addInput('reset_n', resetN);
    ftdiRxPin = addInput('ftdi_rx_pin', ftdiRxPin);
    addInput('gpio_rx_pin', gpioRxPin);
    addOutput('ftdi_tx_pin');
    addOutput('gpio_tx_pin');
    addOutput('leds', width: 8);
    if (config.ioCore) {
      if (miiTxClk == null || miiRxClk == null || miiRxDv == null || miiRxEr == null || miiRxd == null || mdioIn == null) {
        throw ArgumentError('the I/O core needs the PHY\'s MII and MDIO lines');
      }
      miiTxClk = addInput('mii_tx_clk', miiTxClk);
      miiRxClk = addInput('mii_rx_clk', miiRxClk);
      miiRxDv = addInput('mii_rx_dv', miiRxDv);
      miiRxEr = addInput('mii_rx_er', miiRxEr);
      miiRxd = addInput('mii_rxd', miiRxd, width: 4);
      mdioIn = addInput('mdio_in', mdioIn);
      addOutput('mii_tx_en');
      addOutput('mii_txd', width: 4);
      addOutput('mdc');
      addOutput('mdio_out');
      addOutput('mdio_oe');
    }

    // The SPI flash port is core 0's channel 3, which the bring-up counters
    // also take: one or the other
    if (flashMiso != null) {
      if (debugCounters) throw ArgumentError('the SPI flash port and the bring-up counters both take core 0\'s channel 3');
      flashMiso = addInput('flash_miso', flashMiso);
      addOutput('flash_cs_n');
      addOutput('flash_sck');
      addOutput('flash_mosi');
    }

    final reset = (~resetN).named('reset');
    gpioTxPin <= Const(1);

    // -------------------------------------------------------------------------
    // With DDR2: each controller's port (the design's ports, or a model), its
    // boot copy, and its clients' answers (driven by its arbiter, below)
    // -------------------------------------------------------------------------
    final byController = config.dram ? config.dramCoresByController : <int, List<int>>{};
    final portIn = <int, Map<String, Logic>>{};
    final copyReady = <int, List<Logic>>{};
    final workerReset = <int, Logic>{};
    final memReady = <int, Logic>{};
    final memRValid = <int, Logic>{};
    final memRData = <int, Logic>{};
    for (final e in byController.entries) {
      final c = e.key;
      portIn[c] = {
        for (final (n, wd) in mcbInputs)
          n: mcbModel ? Logic(name: mcbPort(c, n), width: wd) : addInput(mcbPort(c, n), Logic(width: wd), width: wd),
      };
      // A copy for each image: core 0's (its ROM a block RAM, loaded from
      // its bank files), the workers'
      copyReady[c] = [];
      bootCopies[c] = [];
      for (final (tag, cores, image, stem) in [
        ('core0', [for (final o in e.value) if (o == 0) o], core0Image, memInitDir == null ? null : '$memInitDir/${memoryFileStem(0)}'),
        ('workers', [for (final o in e.value) if (o != 0) o], workerImage, null),
      ]) {
        if (cores.isEmpty) continue;
        final ready = Logic(name: 'c${c}_${tag}_copy_ready');
        final copy = ParticleManBootCopy(
          clk: clk,
          reset: reset,
          cmdReady: ready,
          image: image,
          sliceBases: [for (final o in cores) config.dramSliceBase(o)],
          imageBase: imageBase,
          romFileStem: stem,
          name: 'c${c}_${tag}_boot_copy',
        );
        copyReady[c]!.add(ready);
        bootCopies[c]!.add(copy);
        for (final o in cores) {
          workerReset[o] = (reset | ~copy.done).named('core${o}_reset');
        }
      }
      memRData[c] = Logic(name: 'c${c}_mem_rdata', width: 32);
      for (final o in e.value) {
        memReady[o] = Logic(name: 'core${o}_mem_ready');
        memRValid[o] = Logic(name: 'core${o}_mem_rvalid');
      }
    }

    // The console's receive pin, synchronized
    final rxS1 = Logic(name: 'rx_s1');
    final rxS2 = Logic(name: 'rx_s2');
    Sequential(clk, reset: reset, resetValues: {rxS1: Const(1), rxS2: Const(1)}, [
      rxS1 < ftdiRxPin,
      rxS2 < rxS1,
    ]);

    // -------------------------------------------------------------------------
    // The ring (noc_design.md, step 2): core 0 -> worker 2 -> ... -> core 0
    // -------------------------------------------------------------------------
    final ringOrder = config.ringOrder;
    final n = ringOrder.length;
    const pw = NocPacket.width;
    final ringOut = [for (final id in ringOrder) Logic(name: 'ring_out_$id', width: pw)];
    final ringOutValid = [for (final id in ringOrder) Logic(name: 'ring_out_valid_$id')];
    final ringInject = [for (final id in ringOrder) Logic(name: 'ring_inject_$id', width: pw)];
    final ringInjectValid = [for (final id in ringOrder) Logic(name: 'ring_inject_valid_$id')];
    final routers = [
      for (var r = 0; r < n; r++)
        ParticleRingRouter(
          clk: clk,
          reset: reset,
          ringIn: ringOut[(r + n - 1) % n],
          ringInValid: ringOutValid[(r + n - 1) % n],
          inject: ringInject[r],
          injectValid: ringInjectValid[r],
          coreId: ringOrder[r],
          name: 'ring_router_${ringOrder[r]}',
        ),
    ];
    for (var r = 0; r < n; r++) {
      ringOut[r] <= routers[r].ringOut;
      ringOutValid[r] <= routers[r].ringOutValid;
    }

    // The bring-up counters (debugCounters): what each router's core sends
    // (taken onto the ring) and gets (ejected), by type
    Logic? debugWord;
    final debugSelect = Logic(name: 'debug_select', width: 6);
    // With DDR2, what the counters see of it (driven below)
    final ddrTap = {
      for (final n in ['c1_cmd', 'c1_rd', 'c3_cmd', 'c3_rd', 'flags']) n: Logic(name: 'debug_ddr_$n', width: n == 'flags' ? 5 : 1)
    };
    final pcTap = {for (final id in [2, 3, 4]) id: Logic(name: 'debug_pc_$id', width: 16)};
    // Each core's pops from its network channels (driven below)
    final popTap = {for (final id in ringOrder) id: Logic(name: 'debug_pop_$id')};
    if (debugCounters) {
      Logic isType(Logic p, int t) => NocPacket.type(p).eq(Const(t, width: 3));
      Logic sent(int id, int t) {
        final r = ringOrder.indexOf(id);
        return r < 0 ? Const(0) : routers[r].injectTaken & ringInjectValid[r] & isType(ringInject[r], t);
      }
      Logic got(int id, int t) {
        final r = ringOrder.indexOf(id);
        return r < 0 ? Const(0) : routers[r].ejectValid & isType(routers[r].eject, t);
      }
      final r0 = ringOrder.indexOf(0);
      final events = <Logic>[
        got(0, NocPacket.credit),
        got(0, NocPacket.credit), // counts the credits (below)
        sent(2, NocPacket.credit), sent(3, NocPacket.credit), sent(4, NocPacket.credit),
        got(2, NocPacket.credit), got(3, NocPacket.credit), got(4, NocPacket.credit),
        sent(0, NocPacket.data),
        got(2, NocPacket.data), got(3, NocPacket.data), got(4, NocPacket.data),
        got(0, NocPacket.config),
        for (final id in [2, 3, 4])
          ringOrder.contains(id)
              ? routers[ringOrder.indexOf(id)].injectTaken & ringInjectValid[ringOrder.indexOf(id)]
              : Const(0),
        for (final id in [2, 3, 4]) popTap[id] ?? Const(0),
      ];
      // Not counted: what each worker's interface wants to send now
      final now = [
        for (final id in [2, 3, 4])
          ringOrder.contains(id) ? ringInjectValid[ringOrder.indexOf(id)] : Const(0),
      ];
      final more = <Logic>[
        got(0, NocPacket.mbox), got(0, NocPacket.ack),
        got(2, NocPacket.mbox), got(3, NocPacket.mbox), got(4, NocPacket.mbox),
        ddrTap['c1_cmd']!, ddrTap['c1_rd']!, ddrTap['c3_cmd']!, ddrTap['c3_rd']!,
      ];
      final counts = [
        for (var k = 0; k < events.length; k++) Logic(name: 'debug_count_$k', width: 16),
      ];
      final moreCounts = [
        for (var k = 0; k < more.length; k++) Logic(name: 'debug_more_$k', width: 16),
      ];
      Sequential(clk, reset: reset, [
        for (var k = 0; k < events.length; k++)
          If(events[k], then: [
            counts[k] <
                counts[k] +
                    (k == 1
                        ? NocPacket.payload(routers[r0].eject).getRange(0, 16)
                        : Const(1, width: 16)),
          ]),
        for (var k = 0; k < more.length; k++)
          If(more[k], then: [moreCounts[k] < moreCounts[k] + Const(1, width: 16)]),
      ]);
      final all = [
        ...counts,
        for (final v in now) v.zeroExtend(16),
        ...moreCounts,
        ddrTap['flags']!.zeroExtend(16),
        for (final id in [2, 3, 4]) pcTap[id]!,
      ];
      debugWord = Logic(name: 'debug_word', width: 32);
      Logic word = Const(0, width: 16);
      for (var k = all.length - 1; k >= 0; k--) {
        word = mux(debugSelect.eq(Const(k, width: 6)), all[k], word);
      }
      debugWord <= word.zeroExtend(32);
    }

    // -------------------------------------------------------------------------
    // Each core: its FIFO port and MBOX lines (driven once it exists), its
    // network interface, the core, its memory
    // -------------------------------------------------------------------------
    for (final id in ringOrder) {
      final r = ringOrder.indexOf(id);
      final cfg = config.cpu(id);
      final isCore0 = id == 0;
      final isIo = config.ioCore && id == ParticleManConfig.ioCoreId;
      final w = (String s) => 'c${id}_$s';

      final chan = Logic(name: w('fifo_chan'), width: 2);
      final pushData = Logic(name: w('fifo_push_data'), width: 32);
      final pushEn = Logic(name: w('fifo_push_en'));
      final popEn = Logic(name: w('fifo_pop_en'));
      final stWe = Logic(name: w('st_we'));
      final stAddr = Logic(name: w('st_addr'), width: 32);
      final stWData = Logic(name: w('st_wdata'), width: 32);
      final mSend = Logic(name: w('mbox_send'));
      final mVector = Logic(name: w('mbox_send_vector'), width: 4);
      final mData = Logic(name: w('mbox_send_data'), width: 32);
      final mTarget = Logic(name: w('mbox_send_target'), width: 8);
      final mTargetValid = Logic(name: w('mbox_send_target_valid'));
      final mReady = Logic(name: w('mbox_ready'));

      // Core 0's channel 0 is the console, beside the network; the I/O
      // core's channel 0 the MAC, its channel 2 the MDIO port
      final toConsole = isCore0 ? chan.eq(Const(0, width: 2)) : Const(0);
      final toFlash = isCore0 && flashMiso != null ? chan.eq(Const(3, width: 2)) : Const(0);
      final toMac = isIo ? chan.eq(Const(0, width: 2)) : Const(0);
      final toMdio = isIo ? chan.eq(Const(2, width: 2)) : Const(0);
      final local = toConsole | toFlash | toMac | toMdio;
      final netPushEn = pushEn & ~local;
      final netPopEn = popEn & ~local;
      if (debugCounters) popTap[id]! <= netPopEn;

      // The channel table and its routes (see the top of the file)
      final List<NiChannel> channels;
      final List<NocAddress> txRoutes;
      final List<NocAddress> rxSenders;
      if (isCore0) {
        final first = ParticleManConfig.firstWorker;
        if (config.ioCore) {
          channels = const [
            NiChannel.unused, // the console
            NiChannel(rx: 1, tx: 1, status: NiStatus.both(1, 1)), // the I/O core
            NiChannel(rx: 0, tx: 0, status: NiStatus.both(0, 0)),
            NiChannel.unused,
          ];
          txRoutes = [(core: first, channel: 1), (core: ParticleManConfig.ioCoreId, channel: 1)];
          rxSenders = [(core: first, channel: 1), (core: ParticleManConfig.ioCoreId, channel: 1)];
        } else {
          channels = const [
            NiChannel.unused, // the console
            NiChannel.unused, // the I/O core: none
            NiChannel(rx: 0, tx: 0, status: NiStatus.both(0, 0)),
            NiChannel.unused,
          ];
          txRoutes = [(core: first, channel: 1)];
          rxSenders = [(core: first, channel: 1)];
        }
      } else if (isIo) {
        channels = const [
          NiChannel.unused, // the MAC
          NiChannel(rx: 0, tx: 0, status: NiStatus.both(0, 0)), // core 0
          NiChannel.unused, // the MDIO port
          NiChannel.unused,
        ];
        txRoutes = [(core: 0, channel: 1)];
        rxSenders = [(core: 0, channel: 1)];
      } else {
        channels = const [
          NiChannel.unused,
          NiChannel(rx: 0, tx: 0, status: NiStatus.both(0, 0)),
          NiChannel(rx: 1, tx: 1, status: NiStatus.both(1, 1)),
          NiChannel(rx: 2, tx: 2, status: NiStatus.both(2, 2)),
        ];
        // Channels 2 and 3 go nowhere until spawn routes them: to themselves
        txRoutes = [(core: 0, channel: 2), (core: id, channel: 2), (core: id, channel: 3)];
        rxSenders = [(core: 0, channel: 2), (core: id, channel: 2), (core: id, channel: 3)];
      }

      final ni = ParticleRingInterface(
        clk: clk,
        reset: reset,
        chanSelect: chan,
        pushData: pushData,
        pushEn: netPushEn,
        popEn: netPopEn,
        channels: channels,
        coreId: id,
        txRoutes: txRoutes,
        rxSenders: rxSenders,
        eject: routers[r].eject,
        ejectValid: routers[r].ejectValid,
        injectTaken: routers[r].injectTaken,
        flushStrobe: stWe & stAddr.eq(Const(niFlushRegister, width: 32)),
        flushChannel: stWData.slice(1, 0),
        mboxSendStrobe: mSend,
        mboxSendVector: mVector,
        mboxSendData: mData,
        mboxSendTarget: mTarget,
        mboxSendTargetValid: mTargetValid,
        mboxCoreReady: mReady,
        mboxDefaultTarget: isCore0 ? null : 0,
        ringCores: ringOrder,
        configSender: isCore0,
        configStrobe: isCore0 ? stWe & stAddr.eq(Const(niConfigRegister, width: 32)) : null,
        configWord: isCore0 ? stWData : null,
        name: 'core${id}_ni',
      );
      ringInject[r] <= ni.inject;
      ringInjectValid[r] <= ni.injectValid;

      // A channel the core doesn't use reports empty, as an unconnected
      // channel does in psim: the kernel polls core 0's channel 1 (the I/O
      // core) whether or not there is one, and a 0 would read as a word
      final unused = [
        for (var c = 0; c < 4; c++)
          if (channels[c].rx == null &&
              channels[c].tx == null &&
              !(isCore0 && (c == 0 || (c == 3 && flashMiso != null))) &&
              !(isIo && (c == 0 || c == 2)))
            c
      ];
      final isUnused = unused.isEmpty
          ? Const(0)
          : unused.map((c) => chan.eq(Const(c, width: 2))).reduce((a, b) => a | b);
      Logic netStatus = mux(isUnused, Const(1, width: 32), ni.statusWord);
      if (isCore0 && debugWord != null) {
        Sequential(clk, reset: reset, [
          If(stWe & stAddr.eq(Const(debugSelectRegister, width: 32)), then: [
            debugSelect < stWData.slice(5, 0),
          ]),
        ]);
        netStatus = mux(chan.eq(Const(3, width: 2)), debugWord, netStatus);
      }

      // The FIFO port's answers: the console's on core 0's channel 0
      final popData = Logic(name: w('fifo_pop_data'), width: 32);
      final status = Logic(name: w('fifo_status'), width: 32);
      final pushWait = Logic(name: w('fifo_push_wait'));
      if (isCore0) {
        console = ParticleManConsole(
          clk: clk,
          reset: reset,
          rxPin: rxS2,
          pushEn: pushEn & toConsole,
          pushData: pushData,
          popEn: popEn & toConsole,
          baudDivisor: config.consoleBaudDivisor,
        );
        popData <= mux(toConsole, console.popData, ni.popData);
        if (flashMiso != null) {
          final f = ParticleManSpiFlash(
            clk: clk,
            reset: reset,
            cmdEn: pushEn & toFlash,
            cmd: pushData,
            miso: flashMiso,
            name: 'core0_flash',
          );
          flash = f;
          status <= mux(toConsole, console.statusWord, mux(toFlash, f.statusWord, netStatus));
          flashCsN <= f.csN;
          flashSck <= f.sck;
          flashMosi <= f.mosi;
        } else {
          status <= mux(toConsole, console.statusWord, netStatus);
        }
        pushWait <= mux(toConsole, console.pushWait, ni.pushWait);
        ftdiTxPin <= console.txPin;
      } else if (isIo) {
        final m = ParticleManMiiMac(
          clk: clk,
          reset: reset,
          pushEn: pushEn & toMac,
          pushData: pushData,
          popEn: popEn & toMac,
          txClk: miiTxClk!,
          rxClk: miiRxClk!,
          rxDv: miiRxDv!,
          rxEr: miiRxEr!,
          rxd: miiRxd!,
          name: 'io_mac',
        );
        final d = ParticleManMdio(
          clk: clk,
          reset: reset,
          cmdEn: pushEn & toMdio,
          cmd: pushData,
          mdioIn: mdioIn!,
          name: 'io_mdio',
        );
        mac = m;
        mdio = d;
        popData <= mux(toMac, m.popData, ni.popData);
        status <= mux(toMac, m.statusWord, mux(toMdio, d.statusWord, netStatus));
        pushWait <= mux(toMac, m.pushWait, ni.pushWait);
        miiTxEn <= m.txEn;
        miiTxd <= m.txd;
        mdc <= d.mdc;
        mdioOut <= d.mdioOut;
        mdioOe <= d.mdioOe;
      } else {
        popData <= ni.popData;
        status <= netStatus;
        pushWait <= ni.pushWait;
      }

      final aRData = Logic(name: w('mem_a_rdata'), width: ParticleWidths.halfWord);
      final aNext = Logic(name: w('mem_a_rdata_next'), width: ParticleWidths.halfWord);
      final bRData = Logic(name: w('mem_b_rdata'), width: ParticleWidths.word);
      final onDram = workerReset.containsKey(id);
      final memWait = onDram ? Logic(name: w('mem_wait')) : null;
      final core = ParticleCpuCore(
        clk: clk,
        reset: onDram ? workerReset[id]! : reset,
        memWait: memWait,
        memPortARData: aRData,
        memPortARDataNext: aNext,
        memPortBRData: bRData,
        mboxStrobeIn: ni.mboxStrobe,
        mboxVectorIn: ni.mboxVector,
        mboxDataIn: ni.mboxData,
        mboxSourceIn: ni.mboxSource,
        mboxSendWait: ni.mboxSendWait,
        fifoPopData: popData,
        fifoStatus: status,
        fifoPushWait: pushWait,
        config: cfg,
        name: 'core$id',
      );
      cores[id] = core;
      chan <= core.output('fifoChanSelect');
      pushData <= core.output('fifoPushData');
      pushEn <= core.output('fifoPushEn');
      popEn <= core.output('fifoPopEn');
      stWe <= core.memPortBWEn;
      stAddr <= core.memPortBAddr;
      stWData <= core.memPortBWData;
      mSend <= core.output('mboxStrobeOut');
      mVector <= core.output('mboxVectorOut');
      mData <= core.output('mboxDataOut');
      mTarget <= core.output('mboxTargetOut');
      mTargetValid <= core.output('mboxTargetValid');
      mReady <= core.output('mboxReady');

      if (debugCounters && pcTap.containsKey(id)) pcTap[id]! <= core.pcOut.getRange(0, 16);

      // With DDR2, a worker's memory is its slice, behind its caches (the
      // boot copy puts its image there)
      if (onDram) {
        final cc = ParticleManCaches(
          clk: clk,
          reset: workerReset[id]!,
          aAddr: core.memPortAAddr,
          bAddr: core.memPortBAddr,
          bWData: core.memPortBWData,
          bBEn: core.memPortBBEn,
          bWEn: core.memPortBWEn,
          bREn: core.memPortBREn,
          memCmdReady: memReady[id]!,
          memRValid: memRValid[id]!,
          memRData: memRData[config.dramController(id)]!,
          sliceBase: config.dramSliceBase(id),
          sliceBytes: cfg.tcmSizeBytes,
          name: 'core${id}_caches',
        );
        caches[id] = cc;
        aRData <= cc.aData;
        aNext <= cc.aDataNext;
        bRData <= cc.bData;
        memWait! <= cc.memWait;
        continue;
      }

      // Its memory: the image at 0x100; stores to 0xFxxx_xxxx aren't memory
      final bytes = cfg.tcmSizeBytes;
      final addrBits = (bytes - 1).bitLength;
      final image = isCore0 ? core0Image : (isIo ? ioImage : workerImage);
      final mem = ParticleBlockRamTdp(
        clk: clk,
        addrA: core.memPortAAddr.slice(addrBits - 1, 1),
        addrA0: core.memPortABank0Addr.slice(addrBits - 1, 2),
        addrB: core.memPortBAddr.slice(addrBits - 1, 2),
        wDataB: core.memPortBWData,
        bEnB: core.memPortBBEn,
        wEnB: core.memPortBWEn & core.memPortBAddr.slice(31, 28).neq(Const(0xF, width: 4)),
        rEnB: core.memPortBREn,
        depthWords: bytes ~/ 4,
        initialBytes: image,
        loadOffset: imageBase,
        initFileBank0: memInitDir == null ? null : '$memInitDir/${memoryFileStem(id)}_bank0.hex',
        initFileBank1: memInitDir == null ? null : '$memInitDir/${memoryFileStem(id)}_bank1.hex',
        wideA: true,
        name: 'core${id}_mem',
      );
      memories[id] = mem;
      aRData <= mem.rDataA;
      aNext <= mem.rDataANext;
      bRData <= mem.rDataB;
    }

    // Each controller's arbiter: its workers' caches, then its boot copy
    for (final e in byController.entries) {
      final c = e.key;
      final ws = e.value;
      final copies = bootCopies[c]!;
      // The arbiter's side of the stage (driven by it, below)
      final aCmdFull = Logic(name: 'c${c}_a_cmd_full');
      final aWrFull = Logic(name: 'c${c}_a_wr_full');
      final aRdEmpty = Logic(name: 'c${c}_a_rd_empty');
      final aRdData = Logic(name: 'c${c}_a_rd_data', width: 64);
      final arb = ParticleManMcbArbiter(
        clk: clk,
        reset: reset,
        from: [
          for (final w in ws)
            McbClient(caches[w]!.memCmdValid, caches[w]!.memCmdWrite, caches[w]!.memCmdAddr,
                caches[w]!.memCmdData, caches[w]!.memCmdMask),
          for (final copy in copies) McbClient(copy.cmdValid, copy.cmdWrite, copy.cmdAddr, copy.cmdData, copy.cmdMask),
        ],
        cmdFull: aCmdFull,
        wrFull: aWrFull,
        rdEmpty: aRdEmpty,
        rdData: aRdData,
        name: 'c${c}_arbiter',
      );
      arbiters[c] = arb;
      final st = ParticleManMcbStage(
        clk: clk,
        reset: reset,
        aCmdEn: arb.cmdEn,
        aCmdInstr: arb.cmdInstr,
        aCmdBl: arb.cmdBl,
        aCmdByteAddr: arb.cmdByteAddr,
        aWrEn: arb.wrEn,
        aWrMask: arb.wrMask,
        aWrData: arb.wrData,
        aRdEn: arb.rdEn,
        cmdFull: portIn[c]!['cmd_full']!,
        wrFull: portIn[c]!['wr_full']!,
        rdEmpty: portIn[c]!['rd_empty']!,
        rdData: portIn[c]!['rd_data']!,
        name: 'c${c}_stage',
      );
      stages[c] = st;
      aCmdFull <= st.aCmdFull;
      aWrFull <= st.aWrFull;
      aRdEmpty <= st.aRdEmpty;
      aRdData <= st.aRdData;
      for (var k = 0; k < ws.length; k++) {
        memReady[ws[k]]! <= arb.cmdReady(k);
        memRValid[ws[k]]! <= arb.rValid(k);
      }
      for (var k = 0; k < copies.length; k++) {
        copyReady[c]![k] <= arb.cmdReady(ws.length + k);
      }
      memRData[c]! <= arb.rData;
      if (mcbModel) {
        final m = ParticleManMcbModel(
          clk: clk,
          reset: reset,
          cmdEn: st.cmdEn,
          cmdInstr: st.cmdInstr,
          cmdBl: st.cmdBl,
          cmdByteAddr: st.cmdByteAddr,
          wrEn: st.wrEn,
          wrMask: st.wrMask,
          wrData: st.wrData,
          rdEn: st.rdEn,
          bytes: _pow2AtLeast(ws.fold(0, (n, o) => n + config.cpu(o).tcmSizeBytes)),
          name: 'c${c}_mcb_model',
        );
        portIn[c]!['cmd_full']! <= m.cmdFull;
        portIn[c]!['wr_full']! <= m.wrFull;
        portIn[c]!['rd_empty']! <= m.rdEmpty;
        portIn[c]!['rd_data']! <= m.rdData;
      } else {
        for (final (n, wd) in mcbOutputs) {
          addOutput(mcbPort(c, n), width: wd) <= st.output(n);
        }
      }
    }

    // The bring-up counters' view of DDR2 (0 without it), and the PCs of the
    // workers there aren't
    if (debugCounters) {
      Logic tap(int c, Logic Function(ParticleManMcbArbiter) f) => arbiters.containsKey(c) ? f(arbiters[c]!) : Const(0);
      ddrTap['c1_cmd']! <= tap(1, (a) => a.cmdEn);
      ddrTap['c1_rd']! <= tap(1, (a) => a.rdEn);
      ddrTap['c3_cmd']! <= tap(3, (a) => a.cmdEn);
      ddrTap['c3_rd']! <= tap(3, (a) => a.rdEn);
      ddrTap['flags']! <= [
        for (final id in [4, 3, 2]) caches.containsKey(id) ? caches[id]!.memWait : Const(0),
        for (final c in [3, 1])
          bootCopies.containsKey(c) ? bootCopies[c]!.map((x) => x.done).reduce((a, b) => a & b) : Const(0),
      ].swizzle();
      for (final id in [2, 3, 4]) {
        if (!ringOrder.contains(id)) pcTap[id]! <= Const(0, width: 16);
      }
    }

    // The LEDs: core 0 running (not halted), each worker running, the console
    // sending
    final running = [for (final id in ringOrder) ~cores[id]!.output('halted')];
    leds <= [
      Const(0, width: 8 - (running.length > 7 ? 7 : running.length) - 1),
      console.sentValid,
      ...running.take(7).toList().reversed,
    ].concat();
  }

  /// Where each image is loaded: the vector table
  static const imageBase = 0x100;

  static int _pow2AtLeast(int n) {
    var p = 8;
    while (p < n) {
      p <<= 1;
    }
    return p;
  }

  /// The stem of core [id]'s memory bank files
  static String memoryFileStem(int id) => 'core${id}_mem';

  /// The bank files of every memory, by file name: what [memInitDir] holds
  static Map<String, String> memoryBankFiles(
      ParticleManConfig config, List<int> core0Image, List<int> workerImage,
      [List<int> ioImage = const []]) {
    final files = <String, String>{};
    for (final id in config.ringOrder) {
      final isIo = config.ioCore && id == ParticleManConfig.ioCoreId;
      // With DDR2 a worker has no block RAM: the boot copy has its image
      if (config.dram && id != 0 && !isIo) continue;
      final bytes = id == 0 ? config.core0Bytes : (isIo ? ParticleManConfig.ioBytes : config.workerBytes);
      final image = id == 0 ? core0Image : (isIo ? ioImage : workerImage);
      final (b0, b1) = ParticleBlockRamTdp.bankFiles(image,
          loadOffset: imageBase, depthWords: bytes ~/ 4);
      files['${memoryFileStem(id)}_bank0.hex'] = b0;
      files['${memoryFileStem(id)}_bank1.hex'] = b1;
    }
    return files;
  }
}
