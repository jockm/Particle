// =============================================================================
// File: hdl/particleman/test/caches_test.dart
// Description: A core behind ParticleManCaches (phase 10, step 3), with a
//              model of DRAM, runs hdl/particle's ISA test programs and
//              random ones; its registers and memory must be psim's.
// =============================================================================
//
// The core is a ParticleMan worker's (wide fetch) with memWait (PM-709); its
// FIFO channels loop back to it, as in hdl/particle's core harness. The
// caches are 4 KiB each, and the core's slice starts at 1 MB in the model's
// DRAM, so the slice's base is used. The DRAM model takes a command when it
// is ready (at random), answers a line after a random delay, with random gaps
// between its words, and makes writes at once.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particleman_rohd/particleman_caches.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

import '../../particle/test/isa_diff_test.dart' show assemble, runPsim, h;
import '../../particle/test/isa_random.dart' show randomProgram;

const sliceBase = 0x100000;
const sliceBytes = 0x10000; // psim's --mem-size: the core's memory
const imageBase = 0x100;

class _Top extends Module {
  late final ParticleCpuCore core;
  late final ParticleManCaches caches;

  _Top(Logic clk, Logic reset, Logic cmdReady, Logic rValid, Logic rData,
      CpuConfig config)
      : super(name: 'caches_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdReady = addInput('cmdReady', cmdReady);
    rValid = addInput('rValid', rValid);
    rData = addInput('rData', rData, width: 32);
    for (final (n, w) in [('cmdValid', 1), ('cmdWrite', 1), ('cmdAddr', 32), ('cmdData', 32), ('cmdMask', 4)]) {
      addOutput(n, width: w);
    }

    final aData = Logic(name: 'aData', width: 16);
    final aNext = Logic(name: 'aNext', width: 16);
    final bData = Logic(name: 'bData', width: 32);
    final memWait = Logic(name: 'memWait');
    final popData = Logic(name: 'popData', width: 32);
    final status = Logic(name: 'status', width: 32);
    core = ParticleCpuCore(
      clk: clk,
      reset: reset,
      memPortARData: aData,
      memPortARDataNext: aNext,
      memPortBRData: bData,
      mboxStrobeIn: Const(0),
      mboxVectorIn: Const(0, width: 4),
      fifoPopData: popData,
      fifoStatus: status,
      memWait: memWait,
      config: config,
    );
    caches = ParticleManCaches(
      clk: clk,
      reset: reset,
      aAddr: core.memPortAAddr,
      bAddr: core.memPortBAddr,
      bWData: core.memPortBWData,
      bBEn: core.memPortBBEn,
      bWEn: core.memPortBWEn,
      bREn: core.memPortBREn,
      memCmdReady: cmdReady,
      memRValid: rValid,
      memRData: rData,
      sliceBase: sliceBase,
      sliceBytes: sliceBytes,
    );
    aData <= caches.aData;
    aNext <= caches.aDataNext;
    bData <= caches.bData;
    memWait <= caches.memWait;
    final fifos = ParticleFifoSubsystem(
      clk: clk,
      reset: reset,
      chanSelect: core.fifoChanSelect,
      pushData: core.fifoPushData,
      pushEn: core.fifoPushEn,
      popEn: core.fifoPopEn,
    );
    popData <= fifos.popData;
    status <= fifos.statusWord;
    output('cmdValid') <= caches.memCmdValid;
    output('cmdWrite') <= caches.memCmdWrite;
    output('cmdAddr') <= caches.memCmdAddr;
    output('cmdData') <= caches.memCmdData;
    output('cmdMask') <= caches.memCmdMask;
  }
}

/// The DRAM model: bytes by address, its answers driven at the falling edge
/// for the next rising one.
class _Dram {
  final Map<int, int> bytes = {};
  final Random rng;
  final Logic cmdReady = Logic(name: 'cmdReady');
  final Logic rValid = Logic(name: 'rValid');
  final Logic rData = Logic(name: 'rData', width: 32);
  final List<int?> _beats = []; // the words to answer, null for a gap
  int lines = 0, writes = 0;
  /// Slow: it takes a command one clock in eight, and answers lines later
  /// (the store queue fills, so the caches wait without a miss too)
  final bool slow;
  _Dram(int seed, {this.slow = false}) : rng = Random(seed);

  int word(int a) => [for (var i = 0; i < 4; i++) (bytes[a + i] ?? 0) << (8 * i)].fold(0, (x, y) => x | y);

  void attach(Logic clk, _Top top) {
    cmdReady.inject(1);
    rValid.inject(0);
    rData.inject(0);
    clk.negedge.listen((_) {
      int v(String n) => top.output(n).value.toInt();
      // Whether a command is taken at the next rising edge: the ready the
      // caches see then, decided now
      final ready = slow ? rng.nextInt(8) == 0 : rng.nextInt(3) != 0;
      cmdReady.inject(ready ? 1 : 0);
      if (ready && v('cmdValid') == 1) {
        final a = v('cmdAddr');
        if (v('cmdWrite') == 1) {
          final d = v('cmdData'), m = v('cmdMask');
          for (var i = 0; i < 4; i++) {
            if ((m >> i) & 1 == 1) bytes[a + i] = (d >> (8 * i)) & 0xFF;
          }
          writes++;
        } else {
          lines++;
          for (var i = 0; i < (slow ? 12 + rng.nextInt(20) : 3 + rng.nextInt(10)); i++) {
            _beats.add(null);
          }
          for (var w = 0; w < 4; w++) {
            _beats.add(word(a + 4 * w));
            if (rng.nextInt(4) == 0) _beats.add(null);
          }
        }
      }
      // This cycle's answer word, and whether a command is taken next
      final b = _beats.isEmpty ? null : _beats.removeAt(0);
      rValid.inject(b == null ? 0 : 1);
      rData.inject(b ?? 0);
    });
  }
}

class _Run {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic(name: 'reset');
  late final _Top top;
  late final _Dram dram;
  int cycles = 0;

  _Run(List<int> program, CpuConfig config, int seed, {bool slow = false}) {
    dram = _Dram(seed, slow: slow);
    top = _Top(clk, reset, dram.cmdReady, dram.rValid, dram.rData, config);
    for (var i = 0; i < program.length; i++) {
      dram.bytes[sliceBase + imageBase + i] = program[i];
    }
  }

  ParticleCpuCore get core => top.core;
  bool _is1(Logic l) => l.value.isValid && l.value.toInt() == 1;

  Future<void> start() async {
    await top.build();
    reset.inject(1);
    dram.attach(clk, top);
    Simulator.setMaxSimTime(1 << 40);
    unawaited(Simulator.run());
    for (var i = 0; i < 3; i++) {
      await clk.nextPosedge;
    }
    reset.inject(0);
  }

  /// As hdl/particle's harness: until the execute stage has seen one PC
  /// [stable] times in a row, held cycles (memWait) not counting
  Future<void> runToHalt(int maxCycles, {int stable = 8}) async {
    final eDiv = core.internalSignals.firstWhere((s) => s.name == 'eDivStarted');
    var last = -1, same = 0;
    var wasExec = false;
    while (cycles < maxCycles) {
      await clk.nextPosedge;
      cycles++;
      if (_is1(top.caches.memWait)) continue;
      if (!_is1(core.execValid)) {
        wasExec = false;
        continue;
      }
      final now = core.pcReg.value.isValid ? core.pcReg.value.toInt() : -1;
      final entered = !wasExec || !_is1(eDiv);
      wasExec = true;
      if (!entered) continue;
      same = now == last ? same + 1 : 0;
      last = now;
      if (same >= stable) break;
    }
    // Let the store queue empty into DRAM
    for (var i = 0; i < 400; i++) {
      await clk.nextPosedge;
    }
  }

  Future<void> stop() async {
    await Simulator.endSimulation();
    await Simulator.simulationEnded;
    await Simulator.reset();
  }
}

Future<List<String>> compare(File source, Directory work, int seed, {bool slow = false}) async {
  final text = source.readAsStringSync();
  final areas = [
    for (final m in RegExp(r';\s*check-memory:\s*(0x[0-9A-Fa-f]+|\d+)\s+(\d+)').allMatches(text))
      (int.parse(m.group(1)!.replaceFirst('0x', ''), radix: m.group(1)!.startsWith('0x') ? 16 : 10),
          int.parse(m.group(2)!)),
  ];
  final maxM = RegExp(r';\s*max-cycles:\s*(\d+)').firstMatch(text);
  final maxCycles = maxM == null ? 20000 : int.parse(maxM.group(1)!);
  final configM = RegExp(r';\s*config:([^\n]*)').firstMatch(text);
  final leftOut = {if (configM != null) ...configM.group(1)!.trim().split(RegExp(r'\s+'))};
  final config = CpuConfig(
    enablePointerModes: !leftOut.contains('no-pointer-modes'),
    enableSubword: !leftOut.contains('no-subword'),
    enableShadowBank: !leftOut.contains('no-shadow-bank'),
    enableLongBranches: !leftOut.contains('no-long-branches'),
    enableImmBextr: !leftOut.contains('no-imm-bextr'),
    enableWaitHalt: !leftOut.contains('no-wait-halt'),
    enableWideFetch: true,
    enableMemWait: true,
    tcmSizeBytes: sliceBytes,
  );
  final binary = assemble(source, work, [if (leftOut.contains('no-long-branches')) '--no-long-branches']);
  final name = source.uri.pathSegments.last.replaceAll('.asm', '');
  final ref = runPsim('${work.path}/$name.bin', maxCycles, areas, [
    for (final o in leftOut) '--$o',
    '--mem-size', '$sliceBytes',
    '--clock-khz', '${config.systemClockHz ~/ 1000}',
    '--core-id', '${config.coreId}',
    '--wide-fetch',
  ]);

  final run = _Run(binary, config, seed, slow: slow);
  await run.start();
  await run.runToHalt(maxCycles * 20);
  final rf = run.core.registerFile;
  final diffs = <String>[];
  final pc = run.core.pcReg.value.toInt();
  if (pc != ref.pc) diffs.add('PC: hardware ${h(pc)}, psim ${h(ref.pc)}');
  for (var i = 1; i < 16; i++) {
    if (rf.regValue(i) != ref.regs[i]) diffs.add('R$i: hardware ${h(rf.regValue(i))}, psim ${h(ref.regs[i])}');
    if (rf.shadowValue(i) != ref.shadow[i]) {
      diffs.add('S$i: hardware ${h(rf.shadowValue(i))}, psim ${h(ref.shadow[i])}');
    }
  }
  for (final (addr, len) in areas) {
    for (var i = 0; i < len; i++) {
      final hw = run.dram.bytes[sliceBase + addr + i] ?? 0;
      final ps = ref.memory[addr]![i];
      if (hw != ps) diffs.add('mem[${h(addr + i)}]: hardware 0x${hw.toRadixString(16)}, psim 0x${ps.toRadixString(16)}');
    }
  }
  if (run.dram.lines == 0) diffs.add('no line was read from DRAM');
  await run.stop();
  return diffs;
}

void main() {
  final work = Directory.systemTemp.createTempSync('particleman_caches_');
  // hdl/particle's ISA programs, and this test's own (test/cache_programs:
  // conflicts, lines across, TAS on a line not there, code rewritten)
  List<File> asm(String dir) => Directory(dir)
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.asm') && !f.uri.pathSegments.last.startsWith('._'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final programs = [...asm('../particle/test/isa'), ...asm('test/cache_programs')];

  tearDown(() async {
    await Simulator.reset();
  });

  group('A core behind its caches, with DRAM (psim compared)', () {
    for (final p in programs) {
      test(p.uri.pathSegments.last, () async {
        final diffs = await compare(p, work, p.path.length);
        expect(diffs, isEmpty, reason: diffs.join('\n'));
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
    for (final seed in [1, 2, 3, 4]) {
      test('random program, seed $seed', () async {
        final src = File('${work.path}/random_$seed.asm')..writeAsStringSync(randomProgram(seed));
        final diffs = await compare(src, work, seed);
        expect(diffs, isEmpty, reason: diffs.join('\n'));
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  });

  // A slow DRAM: the store queue fills, so the caches wait for it, and a
  // miss can follow such a wait at once (the first DDR2 board runs)
  group('The same with a slow DRAM', () {
    for (final p in programs) {
      test(p.uri.pathSegments.last, () async {
        final diffs = await compare(p, work, p.path.length, slow: true);
        expect(diffs, isEmpty, reason: diffs.join('\n'));
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
    for (final seed in [1, 2, 3, 4]) {
      test('random program, seed $seed', () async {
        final src = File('${work.path}/random_slow_$seed.asm')..writeAsStringSync(randomProgram(seed));
        final diffs = await compare(src, work, seed, slow: true);
        expect(diffs, isEmpty, reason: diffs.join('\n'));
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  });
}

