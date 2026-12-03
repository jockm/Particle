// =============================================================================
// File: hdl/particle/test/ghz_core_test.dart
// Description: ParticleGhzCore tests psim can't make: a fetch outside the
//              instruction window, the pipeline's cycle counts (one
//              instruction a cycle in straight-line code, and the branch,
//              load-use and multiply penalties, and with reads in three
//              cycles), MBOX traps (taken in ID,
//              abandoning a stalled FIFO.R, ending a WAIT), the MBOX
//              registers and the I/O port.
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

/// Runs [body] to the final jump to itself, recording every retirement
/// ([full]: every option, step B2; [readCycles]: 3 for reads in three
/// cycles, row 36; [btbEntries]: branch prediction, 582).
Future<GhzCoreHarness> run(String body,
    {bool full = false,
    int readCycles = 2,
    int btbEntries = 0,
    int sramCycles = 1}) async {
  final hw = GhzCoreHarness(asm(body),
      config: full
          ? ghzFullConfig(
              readCycles: readCycles, btbEntries: btbEntries, sramCycles: sramCycles)
          : ghzB1Config(
              readCycles: readCycles, btbEntries: btbEntries, sramCycles: sramCycles))
    ..trace = [];
  await hw.start();
  await hw.runToHalt(maxCycles: 5000);
  return hw;
}

/// The cycles from the first `LD R15, 1` retiring to the first `LD R15, 2`,
/// less one: the cost of what [body] puts between them.
Future<int> costOf(String body,
    {bool full = false,
    int readCycles = 2,
    int btbEntries = 0,
    int sramCycles = 1}) async {
  final hw = await run('''
    LD      R15, 1
$body
    LD      R15, 2
''', full: full, readCycles: readCycles, btbEntries: btbEntries, sramCycles: sramCycles);
  expect(hw.bankConflicts, 0, reason: 'a bank accessed in the cycle after one');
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

  test('a multiply used at once: three bubbles', () async {
    expect(await costOf('''
    LD      R1, 3
    MULL    R1, R1
    ADD     R1, R1
''', full: true), 3 + 3);
  });

  test('a store into the window away from the code: no refetch', () async {
    expect(await costOf('''
    LDI     R10, 0x7000
    ST32    (R10), R0
    ADD     R2, R2
    ADD     R3, R3
'''), 4);
  });

  group('reads in three cycles (row 36)', () {
    Future<int> cost(String body, {bool full = false}) =>
        costOf(body, full: full, readCycles: 3);

    test('straight-line code: one instruction a cycle', () async {
      expect(await cost([
        for (var i = 0; i < 12; i++) '    ADD     R${1 + i % 4}, R${2 + i % 4}',
      ].join('\n')), 12);
    });

    test('two-word instructions: one a cycle', () async {
      expect(await cost([
        for (var i = 0; i < 6; i++) '    LDI     R${1 + i}, 0x${i}234',
      ].join('\n')), 6);
    });

    test('load-use: three bubbles; one instruction between: two', () async {
      expect(await cost('''
    LDI     R10, 0x8000
    LD32    R1, (R10)
    ADD     R1, R1
'''), 3 + 3);
      expect(await cost('''
    LDI     R10, 0x8000
    LD32    R1, (R10)
    ADD     R2, R2
    ADD     R1, R1
'''), 4 + 2);
    });

    test('a byte load, aligned in WB', () async {
      final hw = await run('''
    LDI     R10, 0x8000
    LDI     R1, 0x4433
    LDI     R2, 0x2211
    ST16    (R10), R1
    ADD     R10, 2
    ST16    (R10), R2
    SUB     R10, 2
    LD8     R3, (R10)
    ADD     R10, 3
    LD8     R4, (R10)
    SUB     R10, 1
    LD16    R5, (R10)
    SUB     R10, 2
    LD32    R6, (R10)
''', readCycles: 3);
      final r = hw.snapshot().regs;
      expect([r[3], r[4], r[5], r[6]], [0x33, 0x22, 0x2211, 0x22114433]);
      await hw.stop();
    });

    test('FBRA/BBRA imm8 (decided in ID): three bubbles', () async {
      expect(await cost('''
    FBRA    _over
    LD      R15, 15
_over:
'''), 1 + 3);
    });

    test('a taken branch decided in EX: four bubbles; not taken: none',
        () async {
      expect(await cost('''
    LD      R1, 0
    FBRA.Z  R1, _over
    LD      R15, 15
_over:
'''), 2 + 4);
      expect(await cost('''
    LD      R1, 1
    FBRA.Z  R1, _over
    LD      R15, 15
_over:
'''), 3);
    });

    test('a multiply used at once: three bubbles, as before', () async {
      expect(await cost('''
    LD      R1, 3
    MULL    R1, R1
    ADD     R1, R1
''', full: true), 3 + 3);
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
''', readCycles: 3);
      expect(hw.snapshot().regs[9], 7);
      await hw.stop();
    });
  });

  group('branch prediction (582)', () {
    Future<int> cost(String body, {bool full = false}) =>
        costOf(body, full: full, btbEntries: 16);

    test('a loop: only the first trip and the exit cost (3 each)', () async {
      const loop = '''
    LD      R5, 10
    LD      R1, 0
_l:
    ADD     R1, R5
    SUB     R5, 1
    BBRA.NZ R5, _l
''';
      // 32 instructions; without prediction 9 taken branches at 3 each
      expect(await costOf(loop), 32 + 27);
      expect(await cost(loop), 32 + 3 + 3);
    });

    test('calls and returns: predicted after the first', () async {
      const calls = '''
    LD      R5, 6
_c:
    RCALL   _f
    SUB     R5, 1
    BBRA.NZ R5, _c
    FBRA    _done
_f:
    ADD     R1, R1
    RRET
_done:
''';
      // 32 instructions; the first trip's call, return and branch (3 each),
      // the exit (3) and the FBRA (2)
      expect(await cost(calls, full: true), 32 + 9 + 3 + 2);
    });

    test('a jump whose target changes: MEM1 corrects it', () async {
      final hw = await run('''
    LD      R5, 6
    LD      R1, 0
    LDI     R3, _a
    LDI     R4, _b
_top:
    JMP     R3, R0
_a:
    ADD     R1, 1
    FBRA    _next
_b:
    ADD     R1, 8
_next:
    ; swap the targets: the jump goes to _a, _b, _a, ...
    LD      R6, R3
    LD      R3, R4
    LD      R4, R6
    SUB     R5, 1
    BBRA.NZ R5, _top
''', btbEntries: 16);
      expect(hw.snapshot().regs[1], 3 * 1 + 3 * 8);
      await hw.stop();
    });

    test('a store into the code: the changed branch is not predicted', () async {
      // The first trip takes the BBRA.NZ; the second replaces it with
      // LD R9, 7 just before reaching it, so the loop falls through
      final hw = await run('''
    LD      R5, 3
    LD      R1, 0
    LDI     R10, _src
    LD16    R2, (R10)
    LDI     R10, _br
_l:
    ADD     R1, 1
    SUB     R5, 1
    LD      R6, 1
    SUB     R6, R5          ; zero when R5 is 1
    FBRA.NZ R6, _br
    ST16    (R10), R2       ; replace the branch below
_br:
    BBRA.NZ R5, _l
    FBRA    _halt
_src:
    LD      R9, 7
''', btbEntries: 16);
      final r = hw.snapshot().regs;
      expect([r[1], r[9]], [2, 7]);
      await hw.stop();
    });
  });

  group('two-cycle SRAM reads (585)', () {
    Future<int> cost(String body, {int btbEntries = 0}) => costOf(body,
        full: true, readCycles: 3, btbEntries: btbEntries, sramCycles: 2);
    Future<GhzCoreHarness> run2(String body, {int btbEntries = 0}) async {
      final hw = await run(body,
          full: true, readCycles: 3, btbEntries: btbEntries, sramCycles: 2);
      expect(hw.bankConflicts, 0, reason: 'a bank accessed in the cycle after one');
      return hw;
    }

    test('straight-line code: as reading in three cycles (fetch alternates banks)',
        () async {
      const body = '''
    ADD     R1, R1
    ADD     R2, R2
    ADD     R3, R3
    ADD     R4, R4
    ADD     R5, R5
    ADD     R6, R6
''';
      expect(await cost(body), await costOf(body, full: true, readCycles: 3));
    });

    test('two loads in a row: a cycle more when they share a bank', () async {
      String loads(int second) => '''
    LDI     R10, 0x8000
    LDI     R11, $second
    LD32    R1, (R10)
    LD32    R2, (R11)
    ADD     R3, R3
    ADD     R4, R4
    ADD     R5, R5
''';
      final other = await cost(loads(0x8004));
      final same = await cost(loads(0x8008));
      expect(same, other + 1);
    });

    test('stores, loads and TAS give the values reading in three cycles does',
        () async {
      const body = '''
    LDI     R10, 0x8000
    LDI     R1, 0x3344
    LD      R2, 5
    ST32    (R10), R1
    LD32    R3, (R10)
    ADD     R10, 4
    ST32    (R10), R2
    ST32    (R10), R1
    LD32    R4, (R10)
    LD8     R5, (R10)
    LD      R7, 9
    TAS     (R10), R7
    LD32    R8, (R10)
    LDI     R12, _w
    LD32    R9, (R12)
    TAS     (R12), R9
    LD32    R11, (R12)
    FBRA    _halt
_w:
    LD      R6, 1
    LD      R6, 2
''';
      final hw = await run2(body);
      final ref = await run(body, full: true, readCycles: 3);
      expect(hw.snapshot().regs, ref.snapshot().regs);
      expect(_word(hw, 0x8004), _word(ref, 0x8004));
      await hw.stop();
      await ref.stop();
    });

    test('branch prediction: a loop and calls cost as reading in three cycles',
        () async {
      const body = '''
    LD      R5, 6
_c:
    RCALL   _f
    SUB     R5, 1
    BBRA.NZ R5, _c
    FBRA    _done
_f:
    ADD     R1, R1
    RRET
_done:
''';
      final two = await cost(body, btbEntries: 16);
      final three = await costOf(body, full: true, readCycles: 3, btbEntries: 16);
      // A predicted target in the bank fetch just read waits a cycle
      expect(two >= three && two <= three + 12, isTrue,
          reason: 'two-cycle SRAM $two cycles, three-cycle reads $three');
    });
  });

  group('MBOX traps', () {
    /// The vectors (vector 1 to _mbox) and [body] from _main, built with
    /// every option.
    GhzCoreHarness harness(String body) {
      final f = File('${_work.path}/t${_n++}.asm')
        ..writeAsStringSync('''
.define NO_SHADOW_BANK 1
.include "lib/vectors.inc"
    RESET_SLOT _main
    TRAP_SLOT_BRANCH 1, _mbox
${[for (var v = 2; v < 16; v++) '    TRAP_SLOT_UNEXPECTED $v'].join('\n')}
    UNEXPECTED_TRAP_ROUTINE
$body
''');
      return GhzCoreHarness(assemble(f, _work), config: ghzFullConfig());
    }

    test('taken in a loop; the handler reads the value and the sender',
        () async {
      final hw = harness('''
_main:
    LD      R1, 0
_loop:
    ADD     R1, 1
    BBRA    _loop
_mbox:
    LDIS    R3, 0xFF04
    LD32    R2, (R3)
    LDIS    R3, 0xFF08
    LD32    R4, (R3)
_halt:
    BBRA    _halt
''');
      await hw.start();
      await hw.step(40);
      await hw.sendMbox(1, 0xCAFE, 7);
      await hw.runToHalt(maxCycles: 2000);
      final r = hw.snapshot().regs;
      expect(r[2], 0xCAFE);
      expect(r[4], 7);
      expect(r[1], greaterThan(0));
      await hw.stop();
    });

    test('abandons a FIFO.R on an empty channel; RETI runs it again',
        () async {
      final hw = harness('''
_main:
    LD      R7, 5
    FIFO.R  R4, R0
    LD      R9, 1
_halt:
    BBRA    _halt
_mbox:
    FIFO.W  R7, R0
    RETI
''');
      await hw.start();
      await hw.step(40);
      await hw.sendMbox(1, 0, 0);
      await hw.runToHalt(maxCycles: 2000);
      final r = hw.snapshot().regs;
      expect(r[4], 5);
      expect(r[9], 1);
      await hw.stop();
    });

    test('ends a WAIT: unmasked, the handler runs and returns past it; '
        'masked, the WAIT ends and the trap waits for EI', () async {
      final hw = harness('''
_main:
    WAIT
    LD      R9, 7
    DI
    WAIT
    LD      R10, 8
    EI
    LD      R11, 9
_halt:
    BBRA    _halt
_mbox:
    ADD     R8, 1
    RETI
''');
      await hw.start();
      await hw.step(40);
      await hw.sendMbox(1, 0, 0);
      await hw.step(40);
      expect(hw.snapshot().regs[8], 1);
      expect(hw.snapshot().regs[9], 7);
      expect(hw.snapshot().regs[10], 0); // in the second WAIT
      await hw.sendMbox(1, 0, 0);
      await hw.runToHalt(maxCycles: 2000);
      final r = hw.snapshot().regs;
      expect(r[10], 8);
      expect(r[11], 9);
      expect(r[8], 2); // taken after EI
      await hw.stop();
    });
  });

  test('the I/O port: a store and a load at 0xF000_0000', () async {
    final hw = await run('''
    LDI     R1, 0x1234
    LDI     R2, 0xF000
    SHIFTL  R2, 8
    SHIFTL  R2, 8
    ST32    (R2), R1
    LD32    R3, (R2)
''', full: true);
    expect(hw.snapshot().regs[3], 0x1234);
    expect(hw.ioValue, 0x1234);
    await hw.stop();
  });
}
