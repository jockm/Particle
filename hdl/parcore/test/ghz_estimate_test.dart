// =============================================================================
// File: hdl/parcore/test/ghz_estimate_test.dart
// Description: lib/ghz_estimate.dart: the GHz core's bubbles counted from an
//              instruction's counts and the code (profile_parcore.dart --ghz).
// =============================================================================

import 'package:parcore_rohd/ghz_estimate.dart';
import 'package:particle_rohd/constants.dart';
import 'package:test/test.dart';

/// One instruction: opcode, Rr, Rl.
int ins(int op, int rr, int rl) => (op << 8) | (rr << 4) | rl;

/// Estimates a straight run of [code] (one-word instructions from 0x200),
/// each run [n] times, the [taken] ones taken every time.
GhzCoreEstimate run(List<int> code, {int n = 10, Set<int> taken = const {}}) {
  final mem = {for (var i = 0; i < code.length; i++) 0x200 + 2 * i: code[i]};
  return estimateGhzCore(
    halfword: (a) => mem[a] ?? 0,
    counts: {
      for (var i = 0; i < code.length; i++)
        0x200 + 2 * i: (n, taken.contains(i) ? n : 0),
    },
    starts: mem.keys.toList(),
  );
}

void main() {
  test('a load used at once: 2 bubbles; one instruction between: 1', () {
    final a =
        run([ins(ParticleOpcodes.ld32, 1, 10), ins(ParticleOpcodes.add, 1, 1)]);
    expect(a.lateBubbles, 20);
    final b = run([
      ins(ParticleOpcodes.ld32, 1, 10),
      ins(ParticleOpcodes.add, 2, 2),
      ins(ParticleOpcodes.add, 1, 1)
    ]);
    expect(b.lateBubbles, 10);
    final c = run([
      ins(ParticleOpcodes.ld32, 1, 10),
      ins(ParticleOpcodes.add, 2, 2),
      ins(ParticleOpcodes.add, 3, 3)
    ]);
    expect(c.lateBubbles, 0);
  });

  test('a FIFO.R result and FIFO.TRYR status used at once', () {
    expect(
        run([ins(ParticleOpcodes.fifoR, 4, 0), ins(ParticleOpcodes.add, 4, 4)])
            .lateBubbles,
        20);
    expect(
        run([
          ins(ParticleOpcodes.fifoTryR, 4, 0),
          ins(ParticleOpcodes.fbraZImm8, 0, 4)
        ]).lateBubbles,
        20); // FBRA.Z R14 reads TRYR's status
  });

  test('taken branches: 3 bubbles from EX, 2 for FBRA/BBRA imm8', () {
    expect(run([ins(ParticleOpcodes.fbraZImm4, 1, 2)], taken: {0}).takenBubbles,
        30);
    expect(run([ins(ParticleOpcodes.fbraImm8, 0, 4)], taken: {0}).takenBubbles,
        20);
    expect(run([ins(ParticleOpcodes.fbraZImm4, 1, 2)]).takenBubbles, 0);
  });

  test('a register branch right after its offset is written: 1 bubble', () {
    final a = run(
        [ins(ParticleOpcodes.andImm4, 9, 7), ins(ParticleOpcodes.jtbl, 9, 3)],
        taken: {1});
    expect(a.regBranchBubbles, 10);
    expect(a.takenBubbles, 30);
    final b = run([
      ins(ParticleOpcodes.andImm4, 9, 7),
      ins(ParticleOpcodes.add, 2, 2),
      ins(ParticleOpcodes.jtbl, 9, 3)
    ], taken: {
      2
    });
    expect(b.regBranchBubbles, 0);
  });

  test('cycles: instructions plus bubbles', () {
    final a = run([
      ins(ParticleOpcodes.ld32, 1, 10),
      ins(ParticleOpcodes.add, 1, 1),
      ins(ParticleOpcodes.fbraImm8, 0, 4)
    ], taken: {
      2
    });
    expect(a.instructions, 30);
    expect(a.cycles, 30 + 20 + 20);
  });
}
