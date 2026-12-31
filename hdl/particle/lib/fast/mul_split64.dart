// =============================================================================
// File: hdl/particle/lib/fast/mul_split64.dart
// Description: Multi-stage 33x33->64 Booth multiplier with 4x16-bit split
//              final Kogge-Stone adder for ParticleFastCore
//              (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Replaces the single-cycle 64-bit mulSum adder (3.12 ns on IHP in
// ParticleDeepCore) with shallow <= 6-cell stages:
//   S0: capture operands a33, b33, high
//   S1: Booth partial products (18 rows) + 1 CSA level (18 -> 12 rows)
//   S2: 2 CSA levels (12 -> 8 -> 6 rows)
//   S3: 2 CSA levels (6 -> 4 -> 3 rows)
//   S4: 1 CSA level (3 -> 2 rows)
//   S5: final add slice [15:0] (16-bit KS)
//   S6: final add slice [31:16] (16-bit KS)
//   S7: final add slice [47:32] (16-bit KS)
//   S8: final add slice [63:48] (16-bit KS) -> done + product
//
// Zero timing impact on non-multiply instructions; every stage fits <= 1.0 ns.

import 'package:rohd/rohd.dart';

import '../ghz/multiplier_stages.dart';
import '../ks_adder.dart';

/// Pipelined 33x33->64 multiplier with pure-FF stage boundaries.
class MulSplit64 extends Module {
  Logic get done => output('done');
  Logic get product => output('product'); // 32-bit (low or high selected)
  Logic get product64 => output('product64'); // full 64-bit product

  MulSplit64({
    required Logic clk,
    required Logic reset,
    required Logic start,
    required Logic a33,
    required Logic b33,
    required Logic wantHigh,
    super.name = 'mul_split64',
  }) : super(definitionName: 'ParticleMulSplit64') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    start = addInput('start', start);
    a33 = addInput('a33', a33, width: 33);
    b33 = addInput('b33', b33, width: 33);
    wantHigh = addInput('wantHigh', wantHigh);

    // Valid & wantHigh shift pipeline (10 stages total from start).
    final v = [for (var i = 0; i < 10; i++) Logic(name: 'v$i')];
    final hi = [for (var i = 0; i < 10; i++) Logic(name: 'hi$i')];

    // S0: Booth partial products only (18 rows, registered before CSA #1).
    final booth = mulBoothRows(a33, b33);
    final boothQ = [for (var i = 0; i < 18; i++) Logic(name: 'boothQ$i', width: 66)];

    // S1: 1 CSA level -> 12 rows
    final r0 = mulReduce(boothQ, 1);
    final r0Q = [for (var i = 0; i < 12; i++) Logic(name: 'r0Q$i', width: 66)];

    // S2: 2 CSA levels -> 6 rows
    final r1 = mulReduce(r0Q, 2);
    final r1Q = [for (var i = 0; i < 6; i++) Logic(name: 'r1Q$i', width: 66)];

    // S3: 2 CSA levels -> 3 rows
    final r2 = mulReduce(r1Q, 2);
    final r2Q = [for (var i = 0; i < 3; i++) Logic(name: 'r2Q$i', width: 66)];

    // S4: 1 CSA level -> 2 rows (64-bit operands for final add)
    final r3 = mulReduce(r2Q, 1);
    final addAQ = Logic(name: 'addAQ', width: 64);
    final addBQ = Logic(name: 'addBQ', width: 64);

    // S5..S8: four 16-bit Kogge-Stone slices (ripple carry across FFs).
    final p0 = KsAdder(addAQ.getRange(0, 16), addBQ.getRange(0, 16), Const(0));
    final s0Q = Logic(name: 's0Q', width: 16);
    final c0Q = Logic(name: 'c0Q');
    final a1Q = Logic(name: 'a1Q', width: 48);
    final b1Q = Logic(name: 'b1Q', width: 48);

    final p1 = KsAdder(a1Q.getRange(0, 16), b1Q.getRange(0, 16), c0Q);
    final s1Q = Logic(name: 's1Q', width: 32);
    final c1Q = Logic(name: 'c1Q');
    final a2Q = Logic(name: 'a2Q', width: 32);
    final b2Q = Logic(name: 'b2Q', width: 32);

    final p2 = KsAdder(a2Q.getRange(0, 16), b2Q.getRange(0, 16), c1Q);
    final s2Q = Logic(name: 's2Q', width: 48);
    final c2Q = Logic(name: 'c2Q');
    final a3Q = Logic(name: 'a3Q', width: 16);
    final b3Q = Logic(name: 'b3Q', width: 16);

    final p3 = KsAdder(a3Q, b3Q, c2Q);
    final prod64Q = Logic(name: 'prod64Q', width: 64);

    final fullProd = [p3.sum, s2Q].concat();

    Sequential(clk, reset: reset, resetValues: {
      for (var i = 0; i < 10; i++) v[i]: Const(0),
      for (var i = 0; i < 10; i++) hi[i]: Const(0),
    }, [
      v[0] < start,
      hi[0] < wantHigh,
      for (var i = 1; i < 10; i++) ...[
        v[i] < v[i - 1],
        hi[i] < hi[i - 1],
      ],
      for (var i = 0; i < 18; i++) boothQ[i] < booth[i],
      for (var i = 0; i < 12; i++) r0Q[i] < r0[i],
      for (var i = 0; i < 6; i++) r1Q[i] < r1[i],
      for (var i = 0; i < 3; i++) r2Q[i] < r2[i],
      addAQ < r3[0].getRange(0, 64),
      addBQ < r3[1].getRange(0, 64),
      s0Q < p0.sum,
      c0Q < p0.carry,
      a1Q < addAQ.getRange(16, 64),
      b1Q < addBQ.getRange(16, 64),
      s1Q < [p1.sum, s0Q].concat(),
      c1Q < p1.carry,
      a2Q < a1Q.getRange(16, 48),
      b2Q < b1Q.getRange(16, 48),
      s2Q < [p2.sum, s1Q].concat(),
      c2Q < p2.carry,
      a3Q < a2Q.getRange(16, 32),
      b3Q < b2Q.getRange(16, 32),
      prod64Q < fullProd,
    ]);

    // Select low/high 32 bits from registered prod64Q (never tacked onto p3 KS).
    addOutput('done') <= v[9];
    addOutput('product', width: 32) <=
        mux<Logic>(hi[9], prod64Q.getRange(32, 64), prod64Q.getRange(0, 32));
    addOutput('product64', width: 64) <= prod64Q;
  }
}
