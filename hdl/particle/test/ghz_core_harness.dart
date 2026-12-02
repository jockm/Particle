// =============================================================================
// File: hdl/particle/test/ghz_core_harness.dart
// Description: ParticleGhzCore with its two single-port memories (the
//              instruction memory, and a 64 KiB data memory, the program in
//              both) and the four-channel FIFO subsystem looped back to the
//              core, as CoreHarness does for ParticleCpuCore. Used by the
//              GHz core's differential ISA test and unit tests.
// =============================================================================

import 'dart:async';

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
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
}) =>
    CpuConfig(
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

class _GhzHarnessTop extends Module {
  late final ParticleGhzCore core;
  late final ParticleSram1p imem;
  late final ParticleSram1p dmem;
  late final ParticleFifoSubsystem fifos;

  _GhzHarnessTop(Logic clk, Logic reset, List<int> program, int base,
      CpuConfig config)
      : super(name: 'ghz_core_harness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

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
    core = ParticleGhzCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      dmemRData: dmemRData,
      fifoPopData: fifoPopData,
      fifoStatus: fifoStatus,
      config: config,
    );
    imem = ParticleSram1p(
      clk: clk,
      ce: core.imemCe,
      we: core.imemWe,
      addr: core.imemAddr,
      wData: core.imemWData,
      wMask: core.imemWMask,
      depthWords: config.imemBytes ~/ 4,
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
      initialWords: image(config.tcmSizeBytes),
      name: 'dmem',
    );
    imemRData <= imem.rdOut;
    dmemRData <= dmem.rdOut;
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
  }
}

class GhzCoreHarness {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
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
    _top = _GhzHarnessTop(clk, reset, program, base, this.config);
  }

  Future<void> start() async {
    await _top.build();
    reset.inject(1);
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
