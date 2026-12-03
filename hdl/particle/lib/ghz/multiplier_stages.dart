// =============================================================================
// File: hdl/particle/lib/ghz/multiplier_stages.dart
// Architecture: Particle 32-bit RISC
// Description: ParticleGhzCore's multiplier (561a), as two pieces of logic
//              the core puts in MEM1 and MEM2, with registers between:
//              radix-4 Booth partial products reduced by carry-save adders.
// =============================================================================
//
// The operands are 33-bit two's complement numbers: a 32-bit operand
// sign- or zero-extended, so one tree serves MULL, MULH (unsigned),
// SMULH (signed) and MULHSU (signed by unsigned). Their product's low 64
// bits are the result's (MULL the low 32, the others the high 32).
//
// MEM1 ([mulStage1]): B's 17 Booth digits (B taken to 34 bits) each pick
// 0, A, 2A, -A or -2A, as rows 66 bits wide shifted 2 bits a digit (a
// negative row is A or 2A inverted, its +1 in an 18th row); four levels of
// 3:2 carry-save adders take the 18 rows to 4, registered.
// MEM2 ([mulStage2]): two more levels take the 4 rows to 2, and one adder
// makes the low 64 bits of the product.

import 'package:rohd/rohd.dart';

const _w = 66;

/// One level of 3:2 carry-save adders: each three rows become two (their
/// bitwise sum, and their carries one bit up); a row left over passes.
List<Logic> _csaLevel(List<Logic> rows) {
  final out = <Logic>[];
  var i = 0;
  for (; i + 3 <= rows.length; i += 3) {
    final x = rows[i], y = rows[i + 1], z = rows[i + 2];
    out.add(x ^ y ^ z);
    final carry = (x & y) | (x & z) | (y & z);
    out.add([carry.getRange(0, _w - 1), Const(0)].concat());
  }
  out.addAll(rows.sublist(i));
  return out;
}

/// MEM1's part: the Booth rows of [a33] times [b33], reduced to four.
List<Logic> mulStage1(Logic a33, Logic b33) => mulReduce(mulBoothRows(a33, b33), 4);

/// [levels] levels of 3:2 carry-save adders on [rows] (the deep core runs
/// them over several cycles).
List<Logic> mulReduce(List<Logic> rows, int levels) {
  var r = rows;
  for (var level = 0; level < levels; level++) {
    r = _csaLevel(r);
  }
  return r;
}

/// The 18 Booth rows (17 digits and the +1s of the negative ones) of [a33]
/// times [b33], 66 bits wide.
List<Logic> mulBoothRows(Logic a33, Logic b33) {
  assert(a33.width == 33 && b33.width == 33);
  final a = a33.signExtend(_w);
  final a2 = [a.getRange(0, _w - 1), Const(0)].concat();
  final b = b33.signExtend(34);
  final rows = <Logic>[];
  final negBits = <Logic>[];
  for (var i = 0; i < 17; i++) {
    final hi = b[2 * i + 1];
    final mid = b[2 * i];
    final lo = i == 0 ? Const(0) : b[2 * i - 1];
    final one = mid ^ lo;
    final two = (hi & ~mid & ~lo) | (~hi & mid & lo);
    final mag = (a & one.replicate(_w)) | (a2 & two.replicate(_w));
    final row = mag ^ hi.replicate(_w);
    rows.add(i == 0
        ? row
        : [row.getRange(0, _w - 2 * i), Const(0, width: 2 * i)].concat());
    negBits.add(hi);
  }
  // The +1 of each negative row, at its digit's position
  rows.add([
    for (var k = _w - 1; k >= 0; k--)
      k.isEven && k ~/ 2 < 17 ? negBits[k ~/ 2] : Const(0),
  ].concat());
  return rows; // 18: four levels take them to 12, 8, 6, 4
}

/// MEM2's part: the low 64 bits of the product from MEM1's four rows.
Logic mulStage2(List<Logic> rows) {
  var r = rows;
  while (r.length > 2) {
    r = _csaLevel(r); // 3, 2
  }
  return (r[0].getRange(0, 64) + r[1].getRange(0, 64)).named('mulProduct');
}
