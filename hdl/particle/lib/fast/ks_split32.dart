// =============================================================================
// File: hdl/particle/lib/fast/ks_split32.dart
// Description: Balanced 2-stage 16+16 Kogge-Stone adder for ParticleFastCore
//              (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Each half is a 16-bit Kogge-Stone prefix tree (4 levels: ~5-6 standard
// cells on IHP SG13G2, well within the <= 1.0 ns / 700 MHz stage budget).
// Half2 also exposes sumHiN (~sumHi) using XNOR for free branch/compare logic.

import 'package:rohd/rohd.dart';

import '../ks_adder.dart';

/// Stage 1 of the balanced 2-stage 32-bit adder: low 16 bits + carry out.
class KsSplit32Half1 extends Module {
  Logic get sumLo => output('sumLo');
  Logic get carryLo => output('carryLo');

  KsSplit32Half1(Logic aLo, Logic bLo, Logic cin, {super.name = 'ks_split_h1'})
      : super(definitionName: 'ParticleKsSplit32Half1') {
    aLo = addInput('aLo', aLo, width: 16);
    bLo = addInput('bLo', bLo, width: 16);
    cin = addInput('cin', cin);

    final ks = KsAdder(aLo, bLo, cin);
    addOutput('sumLo', width: 16) <= ks.sum;
    addOutput('carryLo') <= ks.carry;
  }
}

/// Stage 2 of the balanced 2-stage 32-bit adder: high 16 bits + inverted sum.
class KsSplit32Half2 extends Module {
  Logic get sumHi => output('sumHi');
  Logic get sumHiN => output('sumHiN');
  Logic get carryHi => output('carryHi');

  KsSplit32Half2(Logic aHi, Logic bHi, Logic cin, {super.name = 'ks_split_h2'})
      : super(definitionName: 'ParticleKsSplit32Half2') {
    aHi = addInput('aHi', aHi, width: 16);
    bHi = addInput('bHi', bHi, width: 16);
    cin = addInput('cin', cin);

    final ks = KsAdder(aHi, bLoOrHi(bHi), cin);
    addOutput('sumHi', width: 16) <= ks.sum;
    addOutput('sumHiN', width: 16) <= ~ks.sum;
    addOutput('carryHi') <= ks.carry;
  }

  static Logic bLoOrHi(Logic x) => x;
}

/// Pipelined 2-stage 32-bit adder (pure-FF boundary between Half1 and Half2).
/// Zero/neg flags are derived from registered sums (never tacked onto KS).
class KsSplit32Pipe extends Module {
  Logic get sum => output('sum');
  Logic get carry => output('carry');
  Logic get zero => output('zero');
  Logic get neg => output('neg');

  KsSplit32Pipe({
    required Logic clk,
    required Logic reset,
    required Logic a,
    required Logic b,
    required Logic cin,
    super.name = 'ks_split32_pipe',
  }) : super(definitionName: 'ParticleKsSplit32Pipe') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    a = addInput('a', a, width: 32);
    b = addInput('b', b, width: 32);
    cin = addInput('cin', cin);

    final h1 = KsSplit32Half1(a.getRange(0, 16), b.getRange(0, 16), cin);

    final sumLoQ = Logic(name: 'sumLoQ', width: 16);
    final carryLoQ = Logic(name: 'carryLoQ');
    final aHiQ = Logic(name: 'aHiQ', width: 16);
    final bHiQ = Logic(name: 'bHiQ', width: 16);

    Sequential(clk, reset: reset, resetValues: {
      sumLoQ: Const(0, width: 16),
      carryLoQ: Const(0),
      aHiQ: Const(0, width: 16),
      bHiQ: Const(0, width: 16),
    }, [
      sumLoQ < h1.sumLo,
      carryLoQ < h1.carryLo,
      aHiQ < a.getRange(16, 32),
      bHiQ < b.getRange(16, 32),
    ]);

    final h2 = KsSplit32Half2(aHiQ, bHiQ, carryLoQ);

    final sumQ = Logic(name: 'sumQ', width: 32);
    final carryQ = Logic(name: 'carryQ');

    Sequential(clk, reset: reset, resetValues: {
      sumQ: Const(0, width: 32),
      carryQ: Const(0),
    }, [
      sumQ < [h2.sumHi, sumLoQ].concat(),
      carryQ < h2.carryHi,
    ]);

    addOutput('sum', width: 32) <= sumQ;
    addOutput('carry') <= carryQ;
    addOutput('zero') <= ~sumQ.or();
    addOutput('neg') <= sumQ[31];
  }
}
