// =============================================================================
// File: hdl/particle/test/core_harness.dart
// Description: A Particle core with 64 KiB of synchronous block RAM and a
//              four-channel FIFO subsystem whose channels loop back to the
//              core (as psim's channels do for a single core). Used by the
//              differential ISA test and the core unit tests.
// =============================================================================

import 'dart:async';

import 'package:particle_rohd/block_ram_tdp.dart';
import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:rohd/rohd.dart';

class CoreState {
  final int pc;
  final List<int> regs; // R0..R15
  final List<int> shadow; // S0..S15
  final int cycles;
  CoreState(this.pc, this.regs, this.shadow, this.cycles);

  /// Register Rn.
  int reg(int n) => regs[n];
}

class _HarnessTop extends Module {
  late final ParticleCpuCore core;
  late final ParticleBlockRamTdp ram;
  late final ParticleFifoSubsystem fifos;

  _HarnessTop(Logic clk, Logic reset, Logic mboxStrobe, Logic mboxVector,
      Logic mboxData, Logic mboxSource, List<int> program, int base,
      CpuConfig config, int memWaitSeed)
      : super(name: 'core_harness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    mboxStrobe = addInput('mboxStrobe', mboxStrobe);
    mboxVector = addInput('mboxVector', mboxVector, width: 4);
    mboxData = addInput('mboxData', mboxData, width: 32);
    mboxSource = addInput('mboxSource', mboxSource, width: 8);
    addOutput('pcOut', width: 32);

    final memARData = Logic(name: 'memARData', width: 16);
    final wide = config.enableWideFetch;
    final memARDataNext =
        wide ? Logic(name: 'memARDataNext', width: 16) : null;
    final memBRData = Logic(name: 'memBRData', width: 32);
    final fifoPopData = Logic(name: 'fifoPopData', width: 32);
    final fifoStatus = Logic(name: 'fifoStatus', width: 32);
    // memWaitSeed: a memory that makes the core wait at random (as a cache
    // missing would), 7 cycles in 16, from a 16-bit LFSR
    final waits = memWaitSeed != 0;
    final memWait = waits ? Logic(name: 'memWait') : null;
    if (waits) {
      final lfsr = Logic(name: 'waitLfsr', width: 16);
      Sequential(clk, reset: reset, resetValues: {
        lfsr: Const(memWaitSeed & 0xFFFF, width: 16)
      }, [
        lfsr < [lfsr.slice(14, 0), lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]].swizzle(),
      ]);
      memWait! <= lfsr.slice(1, 0).eq(0) | lfsr.slice(3, 2).eq(0);
    }
    core = ParticleCpuCore(
      clk: clk,
      reset: reset,
      memPortARData: memARData,
      memPortARDataNext: memARDataNext,
      memPortBRData: memBRData,
      mboxStrobeIn: mboxStrobe,
      mboxVectorIn: mboxVector,
      mboxDataIn: mboxData,
      mboxSourceIn: mboxSource,
      fifoPopData: fifoPopData,
      fifoStatus: fifoStatus,
      memWait: memWait,
      config: waits ? config.withMemWait() : config,
    );
    ram = ParticleBlockRamTdp(
      clk: clk,
      addrA: core.memPortAAddr.slice(15, 1),
      addrA0: wide ? core.memPortABank0Addr.slice(15, 2) : null,
      addrB: core.memPortBAddr.slice(15, 2),
      wDataB: core.memPortBWData,
      bEnB: core.memPortBBEn,
      wEnB: core.memPortBWEn,
      rEnB: core.memPortBREn,
      initialBytes: program,
      loadOffset: base,
      wideA: wide,
    );
    // While the core waits, the memory answers the access made at the last
    // clock edge where it didn't, as a cache would: the block RAM reads
    // every cycle (and may see a store made since), so its data is kept
    // from the first held clock edge until the core goes on
    final heldBefore = waits ? Logic(name: 'heldBefore') : null;
    if (waits) {
      Sequential(clk, reset: reset, resetValues: {heldBefore!: Const(0)},
          [heldBefore! < memWait!]);
    }
    Logic answer(Logic data, String name) {
      if (!waits) return data;
      final kept = Logic(name: name, width: data.width);
      Sequential(clk, reset: reset, resetValues: {kept: Const(0, width: data.width)},
          [If(~heldBefore!, then: [kept < data])]);
      return mux(heldBefore!, kept, data);
    }

    memARData <= answer(ram.rDataA, 'keptA');
    if (wide) memARDataNext! <= answer(ram.rDataANext, 'keptANext');
    memBRData <= answer(ram.rDataB, 'keptB');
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
    output('pcOut') <= core.memPortAAddr;
  }
}

class CoreHarness {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
  final Logic mboxStrobe = Logic(name: 'mboxStrobe');
  final Logic mboxVector = Logic(name: 'mboxVector', width: 4);
  final Logic mboxData = Logic(name: 'mboxData', width: 32);
  final Logic mboxSource = Logic(name: 'mboxSource', width: 8);
  late final _HarnessTop _top;
  ParticleCpuCore get core => _top.core;
  ParticleBlockRamTdp get ram => _top.ram;
  ParticleFifoSubsystem get fifos => _top.fifos;
  int cycles = 0;

  /// The harness whose simulation is running, if any.
  static CoreHarness? _active;

  /// Stops the running harness (if a failed test left one running) and resets
  /// the simulator. For tearDown.
  static Future<void> stopActive() async {
    await _active?.stop();
    await Simulator.reset();
  }

  /// [memWaitSeed], when not 0: the core has memWait, and the memory makes
  /// it wait at random cycles (the seed picks which).
  CoreHarness(List<int> program,
      {int base = 0x100, CpuConfig config = const CpuConfig(), int memWaitSeed = 0}) {
    _top = _HarnessTop(
        clk, reset, mboxStrobe, mboxVector, mboxData, mboxSource, program,
        base, config, memWaitSeed);
  }

  /// Whether the core is held by memWait this cycle.
  bool get _held {
    if (!core.config.enableMemWait) return false;
    final v = core.input('memWait').value;
    return v.isValid && v.toInt() == 1;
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
    // The register file clears its LUT RAM before the core starts; cycle
    // counts start after that
    final clearing = core.registerFile.clearing;
    while (clearing.value.isValid && clearing.value.toInt() == 1) {
      await clk.nextPosedge;
    }
  }

  Future<void> step([int n = 1]) async {
    for (var i = 0; i < n; i++) {
      await clk.nextPosedge;
      cycles++;
    }
  }

  int get pc => core.pcReg.value.toInt();

  /// True when the instruction at [pc] is in the execute stage this cycle.
  bool get inExec =>
      core.execValid.value.isValid && core.execValid.value.toInt() == 1;

  /// Runs until the execute stage has seen only the instruction at one PC
  /// [stableCycles] times in a row (the program's final jump-to-self), or
  /// [maxCycles]. Cycles with nothing in execute (pipeline bubbles) don't
  /// count either way. A divide holds its PC too, so it has to finish: the
  /// count only starts again when a new instruction enters execute.
  Future<void> runToHalt({int maxCycles = 20000, int stableCycles = 8}) async {
    var last = -1;
    var same = 0;
    var wasExec = false;
    while (cycles < maxCycles) {
      await step();
      // A held cycle (memWait) is neither a bubble nor a new entry
      if (_held) continue;
      if (!inExec) {
        wasExec = false;
        continue;
      }
      final v = core.pcReg.value;
      final now = v.isValid ? v.toInt() : -1;
      // Only a new entry into execute counts (a stall at one PC doesn't)
      final entered = !wasExec || _entered();
      wasExec = true;
      if (!entered) continue;
      same = (now == last) ? same + 1 : 0;
      last = now;
      if (same >= stableCycles) return;
    }
  }

  late final Logic _eDivStarted =
      core.internalSignals.firstWhere((s) => s.name == 'eDivStarted');
  // An instruction is new in execute unless a divide is under way there
  bool _entered() =>
      !(_eDivStarted.value.isValid && _eDivStarted.value.toInt() == 1);

  CoreState snapshot() {
    final rf = core.registerFile;
    return CoreState(
      pc,
      [for (var i = 0; i < 16; i++) rf.regValue(i)],
      [for (var i = 0; i < 16; i++) rf.shadowValue(i)],
      cycles,
    );
  }

  Future<void> stop() async {
    if (_active != this) return;
    _active = null;
    await Simulator.endSimulation();
    await Simulator.simulationEnded;
    await Simulator.reset();
  }
}
