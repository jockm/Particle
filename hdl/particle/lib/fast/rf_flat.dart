// =============================================================================
// File: hdl/particle/lib/fast/rf_flat.dart
// Description: Flat one-hot 16x32 register file (R0 = 0) for ParticleFastCore
//              (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Stage 0 decodes rsA/rsB into registered 16-bit one-hot masks (no binary
// decoder in the read mux path). Stage 1 reads via 4x4 banked mux trees into
// pure output FFs, keeping each stage well under <= 1.0 ns on IHP SG13G2.

import 'package:rohd/rohd.dart';

class RfFlat16 extends Module {
  Logic get rDataA => output('rDataA');
  Logic get rDataB => output('rDataB');

  RfFlat16({
    required Logic clk,
    required Logic reset,
    required Logic rsA,
    required Logic rsB,
    required Logic wrEn,
    required Logic wrAddr,
    required Logic wrData,
    Logic? xchgEn,
    Logic? xchgAllEn,
    Logic? xchgMostEn,
    Logic? xchgRegIdx,
    this.enableShadowBank = false,
    super.name = 'rf_flat16',
  }) : super(definitionName: 'ParticleRfFlat16') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    rsA = addInput('rsA', rsA, width: 4);
    rsB = addInput('rsB', rsB, width: 4);
    wrEn = addInput('wrEn', wrEn);
    wrAddr = addInput('wrAddr', wrAddr, width: 4);
    wrData = addInput('wrData', wrData, width: 32);
    final xEn = enableShadowBank ? addInput('xchgEn', xchgEn ?? Const(0)) : Const(0);
    final xAll = enableShadowBank ? addInput('xchgAllEn', xchgAllEn ?? Const(0)) : Const(0);
    final xMost = enableShadowBank ? addInput('xchgMostEn', xchgMostEn ?? Const(0)) : Const(0);
    final xIdx = enableShadowBank ? addInput('xchgRegIdx', xchgRegIdx ?? Const(0, width: 4), width: 4) : Const(0, width: 4);

    // 15 writable registers (R0 is always 0).
    final regs = [
      Const(0, width: 32),
      for (var i = 1; i < 16; i++) Logic(name: 'r$i', width: 32),
    ];
    final shadows = enableShadowBank
        ? [
            Const(0, width: 32),
            for (var i = 1; i < 16; i++) Logic(name: 's$i', width: 32),
          ]
        : const <Logic>[];

    Logic oneHot16(Logic idx) => [
          for (var i = 15; i >= 0; i--) idx.eq(Const(i, width: 4)),
        ].concat();

    // Stage 0: registered one-hot read masks.
    final ohAQ = Logic(name: 'ohAQ', width: 16);
    final ohBQ = Logic(name: 'ohBQ', width: 16);

    Logic readFlat(Logic oh) {
      // 4 groups of 4 OR-of-ANDs, then OR across the 4 groups (shallow tree).
      final groups = <Logic>[];
      for (var g = 0; g < 4; g++) {
        Logic acc = Const(0, width: 32);
        for (var k = 0; k < 4; k++) {
          final i = g * 4 + k;
          if (i == 0) continue;
          acc = acc | (regs[i] & oh[i].replicate(32));
        }
        groups.add(acc);
      }
      return (groups[0] | groups[1]) | (groups[2] | groups[3]);
    }

    final dataAQ = Logic(name: 'dataAQ', width: 32);
    final dataBQ = Logic(name: 'dataBQ', width: 32);

    final seq = <Conditional>[
      ohAQ < oneHot16(rsA),
      ohBQ < oneHot16(rsB),
      dataAQ < readFlat(ohAQ),
      dataBQ < readFlat(ohBQ),
    ];

    for (var i = 1; i < 16; i++) {
      if (enableShadowBank) {
        final doSwap = xAll |
            (i != 15 ? xMost : Const(0)) |
            (xEn & xIdx.eq(Const(i, width: 4)));
        seq.add(
          If(doSwap, then: [
            regs[i] < shadows[i],
            shadows[i] < regs[i],
          ], orElse: [
            If(wrEn & wrAddr.eq(Const(i, width: 4)), then: [
              regs[i] < wrData,
            ]),
          ]),
        );
      } else {
        seq.add(
          If(wrEn & wrAddr.eq(Const(i, width: 4)), then: [
            regs[i] < wrData,
          ]),
        );
      }
    }

    Sequential(clk, reset: reset, resetValues: {
      ohAQ: Const(0, width: 16),
      ohBQ: Const(0, width: 16),
      dataAQ: Const(0, width: 32),
      dataBQ: Const(0, width: 32),
      for (var i = 1; i < 16; i++) regs[i]: Const(0, width: 32),
      if (enableShadowBank)
        for (var i = 1; i < 16; i++) shadows[i]: Const(0, width: 32),
    }, seq);

    addOutput('rDataA', width: 32) <= dataAQ;
    addOutput('rDataB', width: 32) <= dataBQ;
  }

  final bool enableShadowBank;
}
