// =============================================================================
// File: hdl/particle/test/ghz_multiplier_test.dart
// Description: lib/ghz/multiplier_stages.dart: the Booth rows and carry-save
//              reduction give the low 64 bits of A x B, signed and unsigned.
// =============================================================================

import 'dart:math';

import 'package:particle_rohd/ghz/multiplier_stages.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

void main() {
  final a = Logic(name: 'a', width: 33);
  final b = Logic(name: 'b', width: 33);
  final rows = mulStage1(a, b);
  final product = mulStage2(rows);

  BigInt from33(int v) {
    final x = BigInt.from(v & 0x1FFFFFFFF);
    return x >= (BigInt.one << 32) ? x - (BigInt.one << 33) : x;
  }

  final mask64 = (BigInt.one << 64) - BigInt.one;
  void check(int av, int bv) {
    a.put(av & 0x1FFFFFFFF);
    b.put(bv & 0x1FFFFFFFF);
    final want = (from33(av) * from33(bv)) & mask64;
    expect(product.value.toBigInt(), want,
        reason: 'a 0x${av.toRadixString(16)} b 0x${bv.toRadixString(16)}');
  }

  int signed(int v) => v & 0x80000000 != 0 ? v | ~0xFFFFFFFF : v;

  test('corners', () {
    const vals = [0, 1, 2, 3, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, 0x12345678];
    for (final x in vals) {
      for (final y in vals) {
        check(x, y); // unsigned by unsigned
        check(signed(x), signed(y)); // signed by signed
        check(signed(x), y); // signed by unsigned
      }
    }
  });

  test('random', () {
    final rnd = Random(561);
    for (var i = 0; i < 2000; i++) {
      final x = rnd.nextInt(1 << 32), y = rnd.nextInt(1 << 32);
      check(x, y);
      check(signed(x), signed(y));
      check(signed(x), y);
    }
  });
}
