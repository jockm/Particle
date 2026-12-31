// =============================================================================
// File: hdl/particle/test/ghz_core_harness.dart
// Description: ParticleGhzCore with its two single-port memories (the
//              instruction memory, and a 64 KiB data memory, the program in
//              both) and the four-channel FIFO subsystem looped back to the
//              core, as CoreHarness does for ParticleCpuCore; on the I/O port
//              one register (any I/O address writes and reads it), and MBOX
//              strobes the test injects. Used by the GHz core's differential
//              ISA test and unit tests.
// =============================================================================

import 'dart:async';

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particle_rohd/ghz/multicycle_sram.dart';
import 'package:particle_rohd/ghz/particle_ghz_core.dart';
import 'package:particle_rohd/ghz/sram_1p.dart';
import 'package:rohd/rohd.dart';

import 'core_harness.dart' show CoreState;

/// The lean configuration of step B1 (Parcore core 1's options), with the
/// instruction memory the tests use.
CpuConfig ghzB1Config({
  bool pointerModes = true,
  bool subword = true,
  bool longBranches = true,
  bool immBextr = true,
  bool waitHalt = true,
  int imemBytes = 0x8000,
  int readCycles = 2,
  int btbEntries = 0,
  int sramCycles = 1,
  bool deep = false,
}) =>
    CpuConfig(
      memReadCycles: readCycles,
      btbEntries: btbEntries,
      sramCycles: sramCycles,
      deepCore: deep,
      enableMultiplier: false,
      enableDivider: false,
      enableShadowBank: false,
      enableMboxReceive: false,
      enablePointerModes: pointerModes,
      enableSubword: subword,
      enableLongBranches: longBranches,
      enableImmBextr: immBextr,
      enableWaitHalt: waitHalt,
      imemBytes: imemBytes,
    );

/// Every option (step B2): the multiplier, divider, shadow bank and MBOX
/// receive too.
CpuConfig ghzFullConfig({
  bool multiplier = true,
  bool divider = true,
  bool shadowBank = true,
  bool mboxReceive = true,
  bool pointerModes = true,
  bool subword = true,
  bool longBranches = true,
  bool immBextr = true,
  bool waitHalt = true,
  int imemBytes = 0x8000,
  int readCycles = 2,
  int btbEntries = 0,
  int sramCycles = 1,
  int sramDiv = 1,
  bool deep = false,
  bool ks = false,
}) =>
    CpuConfig(
      memReadCycles: readCycles,
      btbEntries: btbEntries,
      sramCycles: sramCycles,
      sramDiv: sramDiv,
      deepCore: deep,
      ksAdders: ks,
      enableMultiplier: multiplier,
      enableDivider: divider,
      enableShadowBank: shadowBank,
      enableMboxReceive: mboxReceive,
      enablePointerModes: pointerModes,
      enableSubword: subword,
      enableLongBranches: longBranches,
      enableImmBextr: immBextr,
      enableWaitHalt: waitHalt,
      imemBytes: imemBytes,
    );

class _GhzHarnessTop extends Module {
  late final ParticleGhzCore core;
  late final ParticleSram1p imem;
  late final ParticleSram1p dmem;
  late final ParticleFifoSubsystem fifos;
  late final Logic ioReg;

  _GhzHarnessTop(Logic clk, Logic reset, List<int> program, int base,
      CpuConfig config, Logic mboxStrobe, Logic mboxVector, Logic mboxData,
      Logic mboxSource)
      : super(name: 'ghz_core_harness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    mboxStrobe = addInput('mboxStrobe', mboxStrobe);
    mboxVector = addInput('mboxVector', mboxVector, width: 4);
    mboxData = addInput('mboxData', mboxData, width: 32);
    mboxSource = addInput('mboxSource', mboxSource, width: 8);

    // The program image, as words from address 0
    List<int> image(int bytes) {
      final words = List<int>.filled(bytes ~/ 4, 0);
      for (var i = 0; i < program.length; i++) {
        final a = base + i;
        if (a >= bytes) break;
        words[a >> 2] |= (program[i] & 0xFF) << ((a & 3) * 8);
      }
      return words;
    }

    final imemRData = Logic(name: 'imemRData', width: 32);
    final dmemRData = Logic(name: 'dmemRData', width: 32);
    final fifoPopData = Logic(name: 'fifoPopData', width: 32);
    final fifoStatus = Logic(name: 'fifoStatus', width: 32);
    final ioRData = Logic(name: 'ioRData', width: 32);
    final useSramDiv = config.sramDiv >= 2;
    final imemStall = useSramDiv ? Logic(name: 'imemStall') : null;
    final dmemStall = useSramDiv ? Logic(name: 'dmemStall') : null;
    core = ParticleGhzCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      dmemRData: dmemRData,
      ioRData: ioRData,
      mboxStrobeIn: mboxStrobe,
      mboxVectorIn: mboxVector,
      mboxDataIn: mboxData,
      mboxSourceIn: mboxSource,
      fifoPopData: fifoPopData,
      fifoStatus: fifoStatus,
      imemStall: imemStall,
      dmemStall: dmemStall,
      config: config,
    );
    if (useSramDiv) {
      final divClk = ParticleSramDivClock(
        clk: clk,
        reset: reset,
        div: config.sramDiv,
      );
      final imemMacroRd = Logic(name: 'imemMacroRd', width: 32);
      final dmemMacroRd = Logic(name: 'dmemMacroRd', width: 32);
      final imemMc = ParticleMulticycleSram(
        clk: clk,
        reset: reset,
        sramCapture: divClk.sramCapture,
        ce: core.imemCe,
        we: core.imemWe,
        addr: core.imemAddr,
        wData: core.imemWData,
        wMask: core.imemWMask,
        macroRData: imemMacroRd,
        addrBits: core.imemAddrBits,
        div: config.sramDiv,
        enableL0: true,
        l0Words: 16,
        name: 'imem_mc',
      );
      final dmemMc = ParticleMulticycleSram(
        clk: clk,
        reset: reset,
        sramCapture: divClk.sramCapture,
        ce: core.dmemCe,
        we: core.dmemWe,
        addr: core.dmemAddr,
        wData: core.dmemWData,
        wMask: core.dmemWMask,
        macroRData: dmemMacroRd,
        addrBits: core.dmemAddrBits,
        div: config.sramDiv,
        enableL0: false,
        name: 'dmem_mc',
      );
      imem = ParticleSram1p(
        clk: divClk.sramClk,
        ce: imemMc.sramCe,
        we: imemMc.sramWe,
        addr: imemMc.sramAddr,
        wData: imemMc.sramWData,
        wMask: imemMc.sramWMask,
        depthWords: config.imemBytes ~/ 4,
        banked: false,
        initialWords: image(config.imemBytes),
        name: 'imem',
      );
      dmem = ParticleSram1p(
        clk: divClk.sramClk,
        ce: dmemMc.sramCe,
        we: dmemMc.sramWe,
        addr: dmemMc.sramAddr,
        wData: dmemMc.sramWData,
        wMask: dmemMc.sramWMask,
        depthWords: config.tcmSizeBytes ~/ 4,
        banked: false,
        initialWords: image(config.tcmSizeBytes),
        name: 'dmem',
      );
      imemMacroRd <= imem.rdOut;
      dmemMacroRd <= dmem.rdOut;
      imemRData <= imemMc.rData;
      dmemRData <= dmemMc.rData;
      imemStall! <= imemMc.stall;
      dmemStall! <= dmemMc.stall;
    } else {
      imem = ParticleSram1p(
        clk: clk,
        ce: core.imemCe,
        we: core.imemWe,
        addr: core.imemAddr,
        wData: core.imemWData,
        wMask: core.imemWMask,
        depthWords: config.imemBytes ~/ 4,
        banked: config.sramCycles == 2,
        initialWords: image(config.imemBytes),
        name: 'imem',
      );
      dmem = ParticleSram1p(
        clk: clk,
        ce: core.dmemCe,
        we: core.dmemWe,
        addr: core.dmemAddr,
        wData: core.dmemWData,
        wMask: core.dmemWMask,
        depthWords: config.tcmSizeBytes ~/ 4,
        banked: config.sramCycles == 2,
        initialWords: image(config.tcmSizeBytes),
        name: 'dmem',
      );
      imemRData <= imem.rdOut;
      dmemRData <= dmem.rdOut;
    }
    fifos = ParticleFifoSubsystem(
      clk: clk,
      reset: reset,
      chanSelect: core.fifoChanSelect,
      pushData: core.fifoPushData,
      pushEn: core.fifoPushEn,
      popEn: core.fifoPopEn,
    );
    fifoPopData <= fifos.popData;
    fifoStatus <= fifos.statusWord;

    // The I/O register: written by a store's lanes, read the cycle after
    ioReg = Logic(name: 'ioReg', width: 32);
    Sequential(clk, reset: reset, resetValues: {ioReg: Const(0, width: 32)}, [
      If(core.ioWe, then: [
        ioReg < ((ioReg & ~core.ioWMask) | (core.ioWData & core.ioWMask)),
      ]),
      If(core.ioRe, then: [ioRData < ioReg]),
    ]);
  }
}

class GhzCoreHarness {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
  final Logic mboxStrobe = Logic(name: 'mboxStrobe');
  final Logic mboxVector = Logic(name: 'mboxVector', width: 4);
  final Logic mboxData = Logic(name: 'mboxData', width: 32);
  final Logic mboxSource = Logic(name: 'mboxSource', width: 8);
  late final _GhzHarnessTop _top;
  final CpuConfig config;
  ParticleGhzCore get core => _top.core;
  int cycles = 0;

  /// Instructions retired, and the PC of the last.
  int retired = 0;
  int lastPc = -1;

  static GhzCoreHarness? _active;

  /// Stops the running harness, if a failed test left one running.
  static Future<void> stopActive() async {
    await _active?.stop();
    await Simulator.reset();
  }

  GhzCoreHarness(List<int> program, {int base = 0x100, CpuConfig? config})
      : config = config ?? ghzB1Config() {
    _top = _GhzHarnessTop(clk, reset, program, base, this.config, mboxStrobe,
        mboxVector, mboxData, mboxSource);
  }

  Future<void> start() async {
    await _top.build();
    reset.inject(1);
    mboxStrobe.inject(0);
    mboxVector.inject(0);
    mboxData.inject(0);
    mboxSource.inject(0);
    Simulator.setMaxSimTime(1 << 40);
    _active = this;
    unawaited(Simulator.run());
    for (var i = 0; i < 3; i++) {
      await clk.nextPosedge;
    }
    reset.inject(0);
  }

  bool _is1(Logic l) => l.value.isValid && l.value.toInt() == 1;

  /// One clock; counts the instruction leaving EX (sampled before the edge).
  Future<void> step([int n = 1]) async {
    for (var i = 0; i < n; i++) {
      await clk.nextNegedge;
      final ret = _is1(core.retireValid);
      final pc = ret ? core.retirePc.value.toInt() : -1;
      await clk.nextPosedge;
      cycles++;
      if (ret) {
        retired++;
        if (trace != null) trace!.add((cycles, pc));
        _sameRun = pc == lastPc ? _sameRun + 1 : 0;
        lastPc = pc;
      }
    }
  }

  int _sameRun = 0;

  /// Sends an MBOX to the core (one cycle's strobe).
  Future<void> sendMbox(int vector, int data, int source) async {
    await clk.nextNegedge;
    mboxVector.inject(vector);
    mboxData.inject(data);
    mboxSource.inject(source);
    mboxStrobe.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    mboxStrobe.inject(0);
  }

  /// The I/O register's value.
  int get ioValue => _top.ioReg.value.toInt();

  /// When not null, every retirement as (cycle, PC).
  List<(int, int)>? trace;

  /// Runs until one PC has retired [stableCycles] times in a row (the
  /// program's final jump to itself), the core has halted, or [maxCycles].
  Future<void> runToHalt({int maxCycles = 20000, int stableCycles = 8}) async {
    var haltedFor = 0;
    while (cycles < maxCycles) {
      await step();
      if (_sameRun >= stableCycles) return;
      haltedFor = _is1(core.halted) ? haltedFor + 1 : 0;
      if (haltedFor >= stableCycles) return;
    }
  }

  /// Accesses to a memory bank in the cycle after one (two-cycle SRAM
  /// reads, 585): 0 from a correct core.
  int get bankConflicts => _top.imem.bankConflicts + _top.dmem.bankConflicts;

  /// The memory's byte at [a]: the instruction memory in the window, else
  /// the data memory.
  int peekByte(int a) =>
      a >= config.trapTableBase && a < config.imemBytes
          ? _top.imem.peekByte(a)
          : _top.dmem.peekByte(a);

  CoreState snapshot() => CoreState(
        lastPc,
        [
          for (var i = 0; i < 16; i++)
            core.regs[i].value.isValid ? core.regs[i].value.toInt() : -1,
        ],
        List<int>.filled(16, 0),
        cycles,
      );

  Future<void> stop() async {
    if (_active != this) return;
    _active = null;
    await Simulator.endSimulation();
    await Simulator.simulationEnded;
    await Simulator.reset();
  }
}
