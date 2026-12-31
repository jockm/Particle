// =============================================================================
// File: hdl/particle/lib/fast/shift_split.dart
// Description: Balanced 2-stage 32-bit barrel shifter/rotator for
//              ParticleFastCore (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Stage 0: shift/rotate by 1, 2, 4 (3 mux levels, pure FF output).
// Stage 1: shift/rotate by 8, 16 + mask/sign-fill (pure FF output).
// Each stage stays well within the <= 1.0 ns (700 MHz IHP SG13G2) budget.

import 'package:rohd/rohd.dart';

/// Op codes for [ShiftSplit32Pipe]:
///   0 = SHL, 1 = SHR (logical), 2 = SAR (arithmetic), 3 = ROR, 4 = ROL.
class ShiftSplit32Pipe extends Module {
  Logic get result => output('result');
  Logic get validOut => output('validOut');

  ShiftSplit32Pipe({
    required Logic clk,
    required Logic reset,
    required Logic validIn,
    required Logic data,
    required Logic shamt,
    required Logic op,
    super.name = 'shift_split32_pipe',
  }) : super(definitionName: 'ParticleShiftSplit32Pipe') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    validIn = addInput('validIn', validIn);
    data = addInput('data', data, width: 32);
    shamt = addInput('shamt', shamt, width: 5);
    op = addInput('op', op, width: 3);

    // Stage 0: bit-reverse for left operations so both stages only rotate right.
    final isLeft = (op.eq(Const(0, width: 3)) | op.eq(Const(4, width: 3)))
        .named('isLeft');
    final isRot = (op.eq(Const(3, width: 3)) | op.eq(Const(4, width: 3)))
        .named('isRot');
    final isArith = op.eq(Const(2, width: 3)).named('isArith');

    final revIn = [for (var i = 0; i < 32; i++) data[i]].concat();
    final x0 = mux<Logic>(isLeft, revIn, data);

    Logic rorConst(Logic x, int n) =>
        [x.getRange(0, n), x.getRange(n, 32)].concat();

    final s1 = mux<Logic>(shamt[0], rorConst(x0, 1), x0);
    final s2 = mux<Logic>(shamt[1], rorConst(s1, 2), s1);
    final s4 = mux<Logic>(shamt[2], rorConst(s2, 4), s2);

    // Stage 0 registers (pure FFs).
    final v0Q = Logic(name: 'v0Q');
    final s4Q = Logic(name: 's4Q', width: 32);
    final shHiQ = Logic(name: 'shHiQ', width: 2);
    final shLoQ = Logic(name: 'shLoQ', width: 3);
    final isLeftQ = Logic(name: 'isLeftQ');
    final isRotQ = Logic(name: 'isRotQ');
    final isArithQ = Logic(name: 'isArithQ');
    final signQ = Logic(name: 'signQ');

    // Stage 1: rotate by 8, 16, apply logical/arithmetic mask, un-reverse.
    final s8 = mux<Logic>(shHiQ[0], rorConst(s4Q, 8), s4Q);
    final s16 = mux<Logic>(shHiQ[1], rorConst(s8, 16), s8);

    final fullShamt = [shHiQ, shLoQ].concat();
    final fillBit = mux<Logic>(isArithQ, signQ, Const(0));
    final masked = [
      for (var i = 0; i < 32; i++)
        mux<Logic>(
          isRotQ | (Const(31 - i, width: 5).gte(fullShamt)),
          s16[i],
          fillBit,
        ),
    ].rconcat();

    final revOut = [for (var i = 0; i < 32; i++) masked[i]].concat();
    final outVal = mux<Logic>(isLeftQ, revOut, masked);

    final v1Q = Logic(name: 'v1Q');
    final resQ = Logic(name: 'resQ', width: 32);

    Sequential(clk, reset: reset, resetValues: {
      v0Q: Const(0),
      v1Q: Const(0),
      s4Q: Const(0, width: 32),
      shHiQ: Const(0, width: 2),
      shLoQ: Const(0, width: 3),
      isLeftQ: Const(0),
      isRotQ: Const(0),
      isArithQ: Const(0),
      signQ: Const(0),
      resQ: Const(0, width: 32),
    }, [
      v0Q < validIn,
      s4Q < s4,
      shHiQ < shamt.getRange(3, 5),
      shLoQ < shamt.getRange(0, 3),
      isLeftQ < isLeft,
      isRotQ < isRot,
      isArithQ < isArith,
      signQ < data[31],
      v1Q < v0Q,
      resQ < outVal,
    ]);

    addOutput('validOut') <= v1Q;
    addOutput('result', width: 32) <= resQ;
  }
}
