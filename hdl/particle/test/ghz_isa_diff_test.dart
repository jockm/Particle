// =============================================================================
// File: hdl/particle/test/ghz_isa_diff_test.dart
// Description: The differential ISA test (isa_diff_test.dart) for
//              ParticleGhzCore: each program in test/isa/, and the seeded
//              random programs, run in psim and on the GHz core
//              (GhzCoreHarness), and must end with the same PC, registers and
//              checked memory.
//
// Each program runs four times: with step B1's lean options (no
// multiplier, divider, shadow bank or MBOX receive; psim runs without them
// too, so their instructions take vector 15 in both), with every option
// (step B2), with every option reading in three cycles (row 36), and with
// every option and branch prediction (582).
// =============================================================================

import 'dart:io';

import 'package:test/test.dart';

import 'ghz_core_harness.dart';
import 'isa_diff_test.dart' show assemble, runPsim, h;
import 'isa_random.dart';

const _b1LeftOut = [
  'no-multiplier', 'no-divider', 'no-shadow-bank', 'no-mbox-receive',
];

/// Runs one program both ways and returns the differences (empty: equal).
Future<List<String>> compareGhz(File source, Directory workDir,
    {bool full = false,
    int readCycles = 2,
    int btbEntries = 0,
    int sramCycles = 1,
    int sramDiv = 1,
    bool deep = false,
    bool ks = false}) async {
  final text = source.readAsStringSync();
  final areas = [
    for (final m in RegExp(r';\s*check-memory:\s*(0x[0-9A-Fa-f]+|\d+)\s+(\d+)')
        .allMatches(text))
      (int.parse(m.group(1)!.replaceFirst('0x', ''),
              radix: m.group(1)!.startsWith('0x') ? 16 : 10),
          int.parse(m.group(2)!)),
  ];
  final maxM = RegExp(r';\s*max-cycles:\s*(\d+)').firstMatch(text);
  final maxCycles = maxM == null ? 20000 : int.parse(maxM.group(1)!);
  final configM = RegExp(r';\s*config:([^\n]*)').firstMatch(text);
  final leftOut = {
    if (configM != null) ...configM.group(1)!.trim().split(RegExp(r'\s+')),
  };
  bool has(String option) => !leftOut.contains('no-$option');
  final config = full
      ? ghzFullConfig(
          multiplier: has('multiplier'),
          divider: has('divider'),
          shadowBank: has('shadow-bank'),
          mboxReceive: has('mbox-receive'),
          pointerModes: has('pointer-modes'),
          subword: has('subword'),
          longBranches: has('long-branches'),
          immBextr: has('imm-bextr'),
          waitHalt: has('wait-halt'),
          readCycles: readCycles,
          btbEntries: btbEntries,
          sramCycles: sramCycles,
          sramDiv: sramDiv,
          deep: deep,
          ks: ks,
        )
      : ghzB1Config(
          pointerModes: has('pointer-modes'),
          subword: has('subword'),
          longBranches: has('long-branches'),
          immBextr: has('imm-bextr'),
          waitHalt: has('wait-halt'),
          readCycles: readCycles,
        );
  final psimOptions = {...leftOut, if (!full) ..._b1LeftOut};

  final binary = assemble(source, workDir,
      [if (leftOut.contains('no-long-branches')) '--no-long-branches']);
  final name = source.uri.pathSegments.last.replaceAll('.asm', '');
  final ref = runPsim('${workDir.path}/$name.bin', maxCycles, areas, [
    for (final o in psimOptions) '--$o',
    '--mem-size', '${config.tcmSizeBytes}',
    '--clock-khz', '${config.systemClockHz ~/ 1000}',
    '--core-id', '${config.coreId}',
  ]);

  final hw = GhzCoreHarness(binary, config: config);
  await hw.start();
  await hw.runToHalt(maxCycles: maxCycles);
  final st = hw.snapshot();
  final diffs = <String>[];
  if (st.pc != ref.pc) diffs.add('PC: hardware ${h(st.pc)}, psim ${h(ref.pc)}');
  for (var i = 1; i < 16; i++) {
    if (st.regs[i] != ref.regs[i]) {
      diffs.add('R$i: hardware ${h(st.regs[i])}, psim ${h(ref.regs[i])}');
    }
  }
  if (hw.bankConflicts != 0) {
    diffs.add('${hw.bankConflicts} accesses to a bank in the cycle after one');
  }
  for (final (addr, len) in areas) {
    for (var i = 0; i < len; i++) {
      final hwb = hw.peekByte(addr + i);
      final pb = ref.memory[addr]![i];
      if (hwb != pb) {
        diffs.add('mem[${h(addr + i)}]: hardware 0x${hwb.toRadixString(16)}, '
            'psim 0x${pb.toRadixString(16)}');
      }
    }
  }
  if (Platform.environment['GHZ_VERBOSE'] != null) {
    stdout.writeln('$name: ${hw.retired} instructions in ${hw.cycles} cycles');
  }
  await hw.stop();
  return diffs;
}

void main() {
  final workDir = Directory.systemTemp.createTempSync('particle_ghz_isa_');
  final only = Platform.environment['GHZ_ONLY'];
  final programs = Directory('test/isa')
      .listSync()
      .whereType<File>()
      .where((f) =>
          f.path.endsWith('.asm') &&
          !f.uri.pathSegments.last.startsWith('._') &&
          (only == null || f.path.contains(only)))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  tearDown(() async {
    await GhzCoreHarness.stopActive();
  });

  final seeds = (Platform.environment['ISA_RANDOM_SEEDS'] ?? '1,2,3,4,5,6,7,8')
      .split(',')
      .where((s) => s.isNotEmpty && (only == null || only == 'random'))
      .map(int.parse)
      .toList();

  // Step B1's options, every option (B2), every option reading in three
  // cycles (row 36), every option with branch prediction (582), and
  // reading in three cycles with two-cycle SRAM reads, without and with
  // branch prediction (585)
  for (final (full, readCycles, btb, sram, deep, ks) in [
    (false, 2, 0, 1, false, false),
    (true, 2, 0, 1, false, false),
    (true, 3, 0, 1, false, false),
    (true, 2, 16, 1, false, false),
    (true, 3, 0, 2, false, false),
    (true, 3, 16, 2, false, false),
    // The GHz core's adders as Kogge-Stone modules (592c)
    (true, 3, 16, 2, false, true),
    // The deep core (step D, 587c-589): its own options as they come
    (true, 3, 0, 2, true, false),
    // (596a) with branch prediction
    (true, 3, 16, 2, true, false),
  ]) {
    final which = deep
        ? 'the deep core${btb > 0 ? ', branch prediction' : ''}'
        : full
        ? 'every option (B2)${readCycles == 3 ? ', reads in three cycles' : ''}'
            '${sram == 2 ? ', two-cycle SRAM' : ''}'
            '${btb > 0 ? ', branch prediction' : ''}'
            '${ks ? ', Kogge-Stone adders' : ''}'
        : 'step B1\'s options';
    // GHZ_DIFF_ONLY=deep (say) runs only the variants whose name has it
    final only = Platform.environment['GHZ_DIFF_ONLY'];
    if (only != null && !which.contains(only)) continue;
    group('Differential ISA test (psim vs ParticleGhzCore, $which)', () {
      for (final program in programs) {
        test(program.uri.pathSegments.last, () async {
          final diffs = await compareGhz(program, workDir, full: full, readCycles: readCycles, btbEntries: btb, sramCycles: sram, deep: deep, ks: ks);
          expect(diffs, isEmpty, reason: diffs.join('\n'));
        }, timeout: const Timeout(Duration(minutes: 5)));
      }
      for (final seed in seeds) {
        test('random program, seed $seed', () async {
          final source = File('${workDir.path}/random_$seed.asm')
            ..writeAsStringSync(randomProgram(seed));
          final diffs = await compareGhz(source, workDir, full: full, readCycles: readCycles, btbEntries: btb, sramCycles: sram, deep: deep, ks: ks);
          expect(diffs, isEmpty, reason: '${source.path}\n${diffs.join('\n')}');
        }, timeout: const Timeout(Duration(minutes: 5)));
      }
    });
  }
}
