// =============================================================================
// File: hdl/particle/lib/fast/div_split32.dart
// Description: Clean-sheet 32-bit restoring divider using ONLY 16-bit
//              Kogge-Stone slices (<= 1.0 ns on IHP SG13G2) for
//              ParticleFastCore (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Replaces legacy ParticleDivider's single-cycle 33-bit subtract (1.530 ns).
// Every add/sub step is split into two cycles:
//   * SUB_LO: low 16 bits via KsAdder(16) -> registered diffLoQ, cLoQ
//   * SUB_HI: high 16 bits via KsAdder(16) -> update rem/quot
// Zero timing impact on non-divide instructions.

import 'package:rohd/rohd.dart';

import '../ks_adder.dart';

class DivSplit32 extends Module {
  Logic get quotient => output('quotient');
  Logic get remainder => output('remainder');
  Logic get done => output('done');

  DivSplit32({
    required Logic clk,
    required Logic reset,
    required Logic start,
    required Logic isSigned,
    required Logic dividend,
    required Logic divisor,
    super.name = 'div_split32',
  }) : super(definitionName: 'ParticleDivSplit32') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    start = addInput('start', start);
    isSigned = addInput('isSigned', isSigned);
    dividend = addInput('dividend', dividend, width: 32);
    divisor = addInput('divisor', divisor, width: 32);

    // States:
    //   0 = IDLE
    //   1 = ABS_A_LO, 2 = ABS_A_HI
    //   3 = ABS_B_LO, 4 = ABS_B_HI
    //   5 = STEP_LO,  6 = STEP_HI (32 iterations)
    //   7 = SIGN_Q_LO, 8 = SIGN_Q_HI
    //   9 = SIGN_R_LO, 10 = SIGN_R_HI
    //   11 = DONE
    final stQ = Logic(name: 'stQ', width: 4);
    final cntQ = Logic(name: 'cntQ', width: 6);
    final remQ = Logic(name: 'remQ', width: 32);
    final quotQ = Logic(name: 'quotQ', width: 32);
    final divQ = Logic(name: 'divQ', width: 32);
    final signQQ = Logic(name: 'signQQ');
    final signRQ = Logic(name: 'signRQ');
    final divZeroQ = Logic(name: 'divZeroQ');
    final negAQ = Logic(name: 'negAQ');
    final negBQ = Logic(name: 'negBQ');

    // Shared 16-bit Kogge-Stone adder (pure FF inputs!).
    final addAQ = Logic(name: 'addAQ', width: 16);
    final addBQ = Logic(name: 'addBQ', width: 16);
    final addCinQ = Logic(name: 'addCinQ');
    final ks16 = KsAdder(addAQ, addBQ, addCinQ);
    final diffLoQ = Logic(name: 'diffLoQ', width: 16);
    final diffHiQ = Logic(name: 'diffHiQ', width: 16);
    final cLoQ = Logic(name: 'cLoQ');
    final cHiQ = Logic(name: 'cHiQ');

    // Shifted remainder/quotient for current restoring step.
    final remShift = [remQ.getRange(0, 31), quotQ[31]].concat();
    final remHiBitQ = Logic(name: 'remHiBitQ');
    final remLoSavedQ = Logic(name: 'remLoSavedQ', width: 32);

    final quotOutQ = Logic(name: 'quotOutQ', width: 32);
    final remOutQ = Logic(name: 'remOutQ', width: 32);
    final doneQ = Logic(name: 'doneQ');

    final bZero = ~divisor.or();
    final aNeg = isSigned & dividend[31];
    final bNeg = isSigned & divisor[31];

    Sequential(clk, reset: reset, resetValues: {
      stQ: Const(0, width: 4),
      cntQ: Const(0, width: 6),
      remQ: Const(0, width: 32),
      quotQ: Const(0, width: 32),
      divQ: Const(0, width: 32),
      signQQ: Const(0),
      signRQ: Const(0),
      divZeroQ: Const(0),
      negAQ: Const(0),
      negBQ: Const(0),
      addAQ: Const(0, width: 16),
      addBQ: Const(0, width: 16),
      addCinQ: Const(0),
      diffLoQ: Const(0, width: 16),
      diffHiQ: Const(0, width: 16),
      cLoQ: Const(0),
      cHiQ: Const(0),
      remHiBitQ: Const(0),
      remLoSavedQ: Const(0, width: 32),
      quotOutQ: Const(0, width: 32),
      remOutQ: Const(0, width: 32),
      doneQ: Const(0),
    }, [
      doneQ < Const(0),
      Case(stQ, [
        CaseItem(Const(0, width: 4), [
          If(start, then: [
            quotQ < dividend,
            divQ < divisor,
            remQ < Const(0, width: 32),
            cntQ < Const(0, width: 6),
            signQQ < (aNeg ^ bNeg),
            signRQ < aNeg,
            negAQ < aNeg,
            negBQ < bNeg,
            divZeroQ < bZero,
            If(bZero, then: [
              quotOutQ < Const(0xFFFFFFFF, width: 32),
              remOutQ < dividend,
              doneQ < Const(1),
            ], orElse: [
              // Prepare ABS_A_LO: 0 + ~dividend[15:0] + 1
              addAQ < Const(0, width: 16),
              addBQ < ~dividend.getRange(0, 16),
              addCinQ < Const(1),
              stQ < Const(1, width: 4),
            ]),
          ]),
        ]),
        CaseItem(Const(1, width: 4), [
          // ABS_A_LO result ready in ks16.
          diffLoQ < ks16.sum,
          cLoQ < ks16.carry,
          addAQ < Const(0, width: 16),
          addBQ < ~quotQ.getRange(16, 32),
          addCinQ < ks16.carry,
          stQ < Const(2, width: 4),
        ]),
        CaseItem(Const(2, width: 4), [
          // ABS_A_HI result ready: register ks16.sum into diffHiQ first.
          diffHiQ < ks16.sum,
          stQ < Const(15, width: 4),
        ]),
        CaseItem(Const(15, width: 4), [
          If(negAQ, then: [
            quotQ < [diffHiQ, diffLoQ].concat(),
          ]),
          addAQ < Const(0, width: 16),
          addBQ < ~divQ.getRange(0, 16),
          addCinQ < Const(1),
          stQ < Const(3, width: 4),
        ]),
        CaseItem(Const(3, width: 4), [
          // ABS_B_LO result ready.
          diffLoQ < ks16.sum,
          cLoQ < ks16.carry,
          addAQ < Const(0, width: 16),
          addBQ < ~divQ.getRange(16, 32),
          addCinQ < ks16.carry,
          stQ < Const(4, width: 4),
        ]),
        CaseItem(Const(4, width: 4), [
          // ABS_B_HI result ready: register ks16.sum into diffHiQ first.
          diffHiQ < ks16.sum,
          stQ < Const(12, width: 4),
        ]),
        CaseItem(Const(5, width: 4), [
          // STEP_LO result ready; launch STEP_HI.
          diffLoQ < ks16.sum,
          cLoQ < ks16.carry,
          addAQ < remLoSavedQ.getRange(16, 32),
          addBQ < ~divQ.getRange(16, 32),
          addCinQ < ks16.carry,
          stQ < Const(6, width: 4),
        ]),
        CaseItem(Const(6, width: 4), [
          // STEP_HI: register ks16 high-half result (breaks carry->mux->remLoSavedQ!).
          diffHiQ < ks16.sum,
          cHiQ < ks16.carry,
          stQ < Const(11, width: 4),
        ]),
        CaseItem(Const(11, width: 4), [
          // STEP_COMMIT: commit rem/quot from pure FFs diffHiQ/cHiQ.
          If(remHiBitQ | cHiQ, then: [
            remQ < [diffHiQ, diffLoQ].concat(),
            quotQ < [quotQ.getRange(0, 31), Const(1)].concat(),
          ], orElse: [
            remQ < remLoSavedQ,
            quotQ < [quotQ.getRange(0, 31), Const(0)].concat(),
          ]),
          If(cntQ.eq(Const(31, width: 6)), then: [
            addAQ < Const(0, width: 16),
            addBQ < ~[quotQ.getRange(0, 31), (remHiBitQ | cHiQ)].concat().getRange(0, 16),
            addCinQ < Const(1),
            stQ < Const(7, width: 4),
          ], orElse: [
            cntQ < cntQ + Const(1, width: 6),
            stQ < Const(12, width: 4),
          ]),
        ]),
        CaseItem(Const(12, width: 4), [
          // Commit pending ABS_B if first iteration (cntQ == 0), then launch
          // STEP_LO from registered remQ/quotQ/divQ.
          If(negBQ & cntQ.eq(Const(0, width: 6)), then: [
            divQ < [diffHiQ, diffLoQ].concat(),
            negBQ < Const(0),
            stQ < Const(12, width: 4),
          ], orElse: [
            remLoSavedQ < remShift,
            remHiBitQ < remQ[31],
            addAQ < remShift.getRange(0, 16),
            addBQ < ~divQ.getRange(0, 16),
            addCinQ < Const(1),
            stQ < Const(5, width: 4),
          ]),
        ]),
        CaseItem(Const(7, width: 4), [
          diffLoQ < ks16.sum,
          cLoQ < ks16.carry,
          addAQ < Const(0, width: 16),
          addBQ < ~quotQ.getRange(16, 32),
          addCinQ < ks16.carry,
          stQ < Const(8, width: 4),
        ]),
        CaseItem(Const(8, width: 4), [
          // Register ks16.sum before signQQ mux!
          diffHiQ < ks16.sum,
          stQ < Const(13, width: 4),
        ]),
        CaseItem(Const(13, width: 4), [
          quotOutQ < mux<Logic>(signQQ, [diffHiQ, diffLoQ].concat(), quotQ),
          addAQ < Const(0, width: 16),
          addBQ < ~remQ.getRange(0, 16),
          addCinQ < Const(1),
          stQ < Const(9, width: 4),
        ]),
        CaseItem(Const(9, width: 4), [
          diffLoQ < ks16.sum,
          cLoQ < ks16.carry,
          addAQ < Const(0, width: 16),
          addBQ < ~remQ.getRange(16, 32),
          addCinQ < ks16.carry,
          stQ < Const(10, width: 4),
        ]),
        CaseItem(Const(10, width: 4), [
          // Register ks16.sum before signRQ mux!
          diffHiQ < ks16.sum,
          stQ < Const(14, width: 4),
        ]),
        CaseItem(Const(14, width: 4), [
          remOutQ < mux<Logic>(signRQ, [diffHiQ, diffLoQ].concat(), remQ),
          doneQ < Const(1),
          stQ < Const(0, width: 4),
        ]),
      ]),
    ]);

    addOutput('quotient', width: 32) <= quotOutQ;
    addOutput('remainder', width: 32) <= remOutQ;
    addOutput('done') <= doneQ;
  }
}
