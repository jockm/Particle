// =============================================================================
// File: hdl/particle/test/ghz_core_test.dart
// Description: ParticleGhzCore tests psim can't make: a fetch outside the
//              instruction window, and the pipeline's cycle counts (one
//              instruction a cycle in straight-line code, and the branch and
//              load-use penalties).
// =============================================================================

import 'dart:io';

import 'package:test/test.dart';

import 'ghz_core_harness.dart';
import 'isa_diff_test.dart' show assemble;

final _work = Directory.systemTemp.createTempSync('particle_ghz_core_');
var _n = 0;

/// Assembles [body], which starts at _start after the vector table (built
/// without the shadow bank: an unexpected trap records its PC and vector).
List<int> asm(String body) {
  final f = File('${_work.path}/t${_n++}.asm')
    ..writeAsStringSync('.define NO_SHADOW_BANK 1\n'
        '.include "lib/vectors.inc"\n'
        '    VECTOR_TABLE _start\n_start:\n$body\n_halt:\n    BBRA    _halt\n');
  return assemble(f, _work);
}

/// Runs [body] to the final jump to itself, recording every retirement.
Future<GhzCoreHarness> run(String body) async {
  final hw = GhzCoreHarness(asm(body))..trace = [];
  await hw.start();
  await hw.runToHalt(maxCycles: 5000);
  return hw;
}

/// The cycles from the first `LD R15, 1` retiring to the first `LD R15, 2`,
/// less one: the cost of what [body] puts between them.
Future<int> costOf(String body) async {
  final hw = await run('''
    LD      R15, 1
$body
    LD      R15, 2
''');
  final t = hw.trace!;
  // The marks are the first instruction after the reset jump and the last
  // before _halt
  final haltPc = hw.lastPc;
  final first = t.firstWhere((e) => e.$2 >= 0x200);
  final last = t.firstWhere((e) => e.$2 == haltPc - 2);
  await hw.stop();
  return last.$1 - first.$1 - 1;
}

int _word(GhzCoreHarness hw, int a) =>
    [for (var i = 0; i < 4; i++) hw.peekByte(a + i) << (8 * i)]
        .fold(0, (x, y) => x | y);

void main() {
  tearDown(() async {
    await GhzCoreHarness.stopActive();
  });

  test('a fetch outside the window takes vector 14, R14 = its PC', () async {
    final hw = await run('''
    LDI     R1, 0x8000      ; the end of the instruction window
    JMP     R1, R2
''');
    expect(_word(hw, 0xF4), 0x8000); // UNEXPECTED_TRAP_PC
    expect(_word(hw, 0xF8), 14); // UNEXPECTED_TRAP_VECTOR
    await hw.stop();
  });

  test('running off the end of the window takes vector 14', () async {
    // The last word of the window holds two instructions; both run, then
    // the fetch after them is outside
    final hw = await run('''
    LDI     R1, _last
    JMP     R1, R2
    ; (_halt follows, at 0x8000 - never reached)
.org 0x7FFC
_last:
    ADD     R3, 1
    ADD     R3, 1
''');
    expect(hw.snapshot().regs[3], 2);
    expect(_word(hw, 0xF4), 0x8000);
    expect(_word(hw, 0xF8), 14);
    await hw.stop();
  });

  test('a store into the window refetches the next instruction', () async {
    final hw = await run('''
    LDI     R10, _src
    LD16    R1, (R10)
    LDI     R10, _dst
    ST16    (R10), R1
_dst:
    LD      R9, 1           ; replaced by LD R9, 7
    FBRA    _halt
_src:
    LD      R9, 7
''');
    expect(hw.snapshot().regs[9], 7);
    await hw.stop();
  });

  test('straight-line code: one instruction a cycle', () async {
    final cost = await costOf([
      for (var i = 0; i < 12; i++) '    ADD     R${1 + i % 4}, R${2 + i % 4}',
    ].join('\n'));
    expect(cost, 12);
  });

  test('two-word instructions: one a cycle', () async {
    final cost = await costOf([
      for (var i = 0; i < 6; i++) '    LDI     R${1 + i}, 0x${i}234',
    ].join('\n'));
    expect(cost, 6);
  });

  test('load-use: two bubbles; one instruction between: one', () async {
    expect(await costOf('''
    LDI     R10, 0x8000
    LD32    R1, (R10)
    ADD     R1, R1
'''), 3 + 2);
    expect(await costOf('''
    LDI     R10, 0x8000
    LD32    R1, (R10)
    ADD     R2, R2
    ADD     R1, R1
'''), 4 + 1);
  });

  test('FBRA/BBRA imm8 (decided in ID): two bubbles', () async {
    expect(await costOf('''
    FBRA    _over
    LD      R15, 15
_over:
'''), 1 + 2);
  });

  test('a register-relative branch waits a cycle for the result just ahead',
      () async {
    // BRANCH R1 jumps R1 halfwords on: over the two LDs
    expect(await costOf('''
    LD      R1, 3
    BRANCH  R1
    LD      R15, 15
    LD      R15, 15
'''), 2 + 1 + 3);
    expect(await costOf('''
    LD      R1, 3
    ADD     R2, R2
    BRANCH  R1
    LD      R15, 15
    LD      R15, 15
'''), 3 + 3);
  });

  test('a taken branch decided in EX: three bubbles; not taken: none',
      () async {
    expect(await costOf('''
    LD      R1, 0
    FBRA.Z  R1, _over
    LD      R15, 15
_over:
'''), 2 + 3);
    expect(await costOf('''
    LD      R1, 1
    FBRA.Z  R1, _over
    LD      R15, 15
_over:
'''), 3);
  });
}
