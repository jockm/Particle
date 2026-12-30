// =============================================================================
// File: hdl/particle/lib/fpu32.dart
// Architecture: Particle 32-bit RISC
// Description: Optional full IEEE 754 binary32 FPU (XTRA fam=000, F0-F15,
//              FPCSR). Supports subnormals, all 5 rounding modes (RNE, RTZ,
//              RDN, RUP, RMM), after-rounding tininess for UF, all 5 sticky
//              exception flags (NX, UF, OF, DZ, NV), and canonical qNaN
//              0x7FC00000. Hardware FMA is deferred (FPU-4).
// =============================================================================

import 'package:rohd/rohd.dart';
import 'constants.dart';

const int _qNaN = 0x7FC00000;
const int _posInf = 0x7F800000;
const int _maxFin = 0x7F7FFFFF;
const int _flagNX = 0x08;
const int _flagUF = 0x10;
const int _flagOF = 0x20;
const int _flagDZ = 0x40;
const int _flagNV = 0x80;

/// Combinational leading zero count for a 32-bit vector (returns 0..32 in 6 bits).
Logic _clz32(Logic x) {
  Logic res = Const(32, width: 6);
  for (var i = 0; i < 32; i++) {
    res = mux(x[i], Const(31 - i, width: 6), res);
  }
  return res;
}

/// Combinational sticky right shift of a 32-bit value by an unsigned amount
/// `sh` (clamped at >= 32 -> returns 0 with sticky = (x != 0)).
(Logic, Logic) _rshiftSticky32(Logic x, Logic sh) {
  final huge = sh >= Const(32, width: sh.width);
  final s5 = sh.slice(4, 0);
  final shifted = x >> s5;
  final mask = (Const(1, width: 32) << s5) - Const(1, width: 32);
  final lost = (x & mask).neq(Const(0, width: 32));
  return (
    mux(huge, Const(0, width: 32), shifted),
    mux(huge, x.neq(Const(0, width: 32)), lost),
  );
}

/// Returns whether a rounding increment (+1 ulp) applies for the given sign,
/// LSB, half (guard), sticky, and 3-bit rounding mode.
Logic _shouldRoundUp(Logic sign, Logic lsb, Logic half, Logic sticky, Logic rm) {
  final inexact = half | sticky;
  final rne = half & (sticky | lsb);
  final rdn = sign;
  final rup = ~sign;
  final rmm = half;
  return inexact &
      mux(
        rm.eq(Const(0, width: 3)),
        rne,
        mux(
          rm.eq(Const(1, width: 3)),
          Const(0),
          mux(
            rm.eq(Const(2, width: 3)),
            rdn,
            mux(
              rm.eq(Const(3, width: 3)),
              rup,
              rmm,
            ),
          ),
        ),
      );
}

/// Single shared IEEE 754 binary32 rounder/packer.
/// Inputs:
///   - `sign`: 1-bit sign
///   - `expUnb`: 10-bit signed unbiased exponent of bit 26 (the implicit 1
///     of `sig27`; for subnormal inputs where bit 26 is 0, `expUnb` is -126).
///   - `sig27`: 27-bit significand (`[26:3]` = 24-bit sig, `[2]` = G, `[1]` = R, `[0]` = S)
///   - `rm`: 3-bit rounding mode (0..4)
/// Returns `(packed32, flags8)`.
(Logic, Logic) _roundAndPack(Logic sign, Logic expUnb, Logic sig27, Logic rm) {
  final isZero = sig27.eq(Const(0, width: 27));

  // Normalize sig27 if expUnb is normal-range (> -126) or shift right if < -126.
  final minSubExp = Const((-126) & 0x3FF, width: 10);
  // Signed compare: expUnb < -126
  final expS = expUnb;
  final diffPos = minSubExp - expS; // 10-bit positive shift amount when expS < -126
  final isSubPath = (expS + Const(126, width: 10))[9]; // negative when expS < -126

  // Subnormal alignment shift (with sticky into bit 0)
  final (subSh, subLost) = _rshiftSticky32(sig27.zeroExtend(32), diffPos);
  final sigAligned = mux(
    isSubPath,
    [subSh.slice(26, 1), subSh[0] | subLost].concat(),
    sig27,
  );
  final expBase = mux(isSubPath, minSubExp, expS);

  // Extract 24-bit significand, G, R, S
  final sig24 = sigAligned.slice(26, 3);
  final guard = sigAligned[2];
  final sticky = sigAligned[1] | sigAligned[0];
  final inexact = guard | sticky;
  final inc = _shouldRoundUp(sign, sig24[0], guard, sticky, rm);
  final rounded25 = sig24.zeroExtend(25) + inc.zeroExtend(25);

  // Detect tininess after rounding:
  // If expS == -127, only non-tiny if rounding of 24-bit norm carries to 2^-126.
  final expIsM127 = expS.eq(Const((-127) & 0x3FF, width: 10));
  final normHalf = sig27[1];
  final normSticky = sig27[0];
  final normInc = _shouldRoundUp(sign, sig27[2], normHalf, normSticky, rm);
  final normCarries = sig27.slice(26, 2).eq(Const(0x1FFFFFF, width: 25)) & normInc;
  final tinyAfter = isSubPath & ~(expIsM127 & normCarries);

  // Check if result is still subnormal or carried into normal
  final subToNorm = isSubPath & rounded25[23];
  final normCarry = ~isSubPath & rounded25[24];
  final finalExpUnb = mux(normCarry, expBase + Const(1, width: 10), expBase);

  // Signed overflow check: finalExpUnb > 127 (i.e. finalExpUnb - 128 is non-negative)
  final expOff = finalExpUnb + Const(127, width: 10); // biased: 0..254 normal
  final isOv = ~expOff[9] & (expOff >= Const(255, width: 10));

  final roundToInf = mux<Logic>(
    rm.eq(Const(0, width: 3)) | rm.eq(Const(4, width: 3)),
    Const(1),
    mux<Logic>(
      rm.eq(Const(1, width: 3)),
      Const(0),
      mux<Logic>(rm.eq(Const(2, width: 3)), sign, ~sign),
    ),
  );

  final ovBits = [sign, mux<Logic>(roundToInf, Const(_posInf, width: 31), Const(_maxFin, width: 31))].concat();
  final subBits = [sign, Const(0, width: 8), rounded25.slice(22, 0)].concat();
  final minNormBits = [sign, Const(1, width: 8), Const(0, width: 23)].concat();
  final normFrac = mux(normCarry, rounded25.slice(23, 1), rounded25.slice(22, 0));
  final normBits = [sign, expOff.slice(7, 0), normFrac].concat();

  final finiteBits = mux(
    isSubPath,
    mux(subToNorm, minNormBits, subBits),
    normBits,
  );
  final outBits = mux(
    isZero,
    [sign, Const(0, width: 31)].concat(),
    mux(isOv, ovBits, finiteBits),
  );

  final flagNX = mux<Logic>(isOv | inexact, Const(_flagNX, width: 8), Const(0, width: 8));
  final flagUF = mux<Logic>(inexact & tinyAfter, Const(_flagUF, width: 8), Const(0, width: 8));
  final flagOF = mux<Logic>(isOv, Const(_flagOF, width: 8), Const(0, width: 8));
  final outFlags = mux(isZero, Const(0, width: 8), flagNX | flagUF | flagOF);

  return (outBits, outFlags);
}

class ParticleFpu32 extends Module {
  Logic get clk => input('clk');
  Logic get reset => input('reset');
  Logic get start => input('start');
  Logic get abort => input('abort');
  Logic get sub => input('sub');
  Logic get rd => input('rd');
  Logic get rs1 => input('rs1');
  Logic get rs2 => input('rs2');
  Logic get rmField => input('rmField');
  Logic get gprRs1 => input('gprRs1');
  Logic get immWriteEn => input('immWriteEn');
  Logic get fpWEn => input('fpWEn');
  Logic get fpWAddr => input('fpWAddr');
  Logic get fpWData => input('fpWData');

  Logic get done => output('done');
  Logic get result => output('result');
  Logic get resultToGpr => output('resultToGpr');
  Logic get fStoreData => output('fStoreData');
  Logic get fastGprResult => output('fastGprResult');
  Logic get illegalRm => output('illegalRm');
  Logic get fpcsrOut => output('fpcsrOut');

  late final List<Logic> fpRegs;
  late final Logic fpcsr;

  ParticleFpu32({
    required Logic clk,
    required Logic reset,
    required Logic start,
    required Logic abort,
    required Logic sub,
    required Logic rd,
    required Logic rs1,
    required Logic rs2,
    required Logic rmField,
    required Logic gprRs1,
    required Logic immWriteEn,
    required Logic fpWEn,
    required Logic fpWAddr,
    required Logic fpWData,
    Logic? hold,
    super.name = 'particle_fpu32',
  }) {
    addInput('clk', clk);
    addInput('reset', reset);
    if (hold != null) addInput('hold', hold);
    addInput('start', start);
    addInput('abort', abort);
    addInput('sub', sub, width: 5);
    addInput('rd', rd, width: 4);
    addInput('rs1', rs1, width: 4);
    addInput('rs2', rs2, width: 4);
    addInput('rmField', rmField, width: 4);
    addInput('gprRs1', gprRs1, width: 32);
    addInput('immWriteEn', immWriteEn);
    addInput('fpWEn', fpWEn);
    addInput('fpWAddr', fpWAddr, width: 4);
    addInput('fpWData', fpWData, width: 32);

    addOutput('done');
    addOutput('result', width: 32);
    addOutput('resultToGpr');
    addOutput('fStoreData', width: 32);
    addOutput('fastGprResult', width: 32);
    addOutput('illegalRm');
    addOutput('fpcsrOut', width: 32);

    _build(hold);
  }

  Logic _readFp(Logic idx) {
    Logic out = fpRegs[0];
    for (var i = 1; i < 16; i++) {
      out = mux(idx.eq(Const(i, width: 4)), fpRegs[i], out);
    }
    return out;
  }

  void _build(Logic? hold) {
    List<Conditional> held(List<Conditional> body) =>
        hold == null ? body : [If(~hold, then: body)];

    fpRegs = List.generate(16, (i) => Logic(name: 'fReg$i', width: 32));
    fpcsr = Logic(name: 'fpcsr', width: 8);
    fpcsrOut <= fpcsr.zeroExtend(32);

    final fA = _readFp(rs1);
    final fB = _readFp(rs2);
    final fD = _readFp(rd);
    fStoreData <= fD;

    // Effective rounding mode
    final dynRm = fpcsr.slice(2, 0);
    final isRmDyn = rmField.eq(Const(0, width: 4));
    final isRmStaticOk =
        rmField.gte(Const(1, width: 4)) & rmField.lte(Const(5, width: 4));
    final effRm = mux(isRmDyn, dynRm, (rmField - Const(1, width: 4)).slice(2, 0));
    final rmBad = (isRmDyn & (dynRm > Const(4, width: 3))) |
        (~isRmDyn & ~isRmStaticOk);
    illegalRm <= rmBad;

    // Classify fA and fB
    final sA = fA[31];
    final sB = fB[31];
    final eA = fA.slice(30, 23);
    final eB = fB.slice(30, 23);
    final frA = fA.slice(22, 0);
    final frB = fB.slice(22, 0);
    final expMaxA = eA.eq(Const(0xFF, width: 8));
    final expMaxB = eB.eq(Const(0xFF, width: 8));
    final isZeroA = eA.eq(Const(0, width: 8)) & frA.eq(Const(0, width: 23));
    final isZeroB = eB.eq(Const(0, width: 8)) & frB.eq(Const(0, width: 23));
    final isSubA = eA.eq(Const(0, width: 8)) & frA.neq(Const(0, width: 23));
    final isSubB = eB.eq(Const(0, width: 8)) & frB.neq(Const(0, width: 23));
    final isInfA = expMaxA & frA.eq(Const(0, width: 23));
    final isInfB = expMaxB & frB.eq(Const(0, width: 23));
    final isNanA = expMaxA & frA.neq(Const(0, width: 23));
    final isNanB = expMaxB & frB.neq(Const(0, width: 23));
    final isSNanA = isNanA & ~frA[22];
    final isSNanB = isNanB & ~frB[22];
    final anySNan = isSNanA | isSNanB;
    final anyNan = isNanA | isNanB;

    // Ordered magnitude comparison (valid for finite/Inf, non-NaN)
    final magA = fA.slice(30, 0);
    final magB = fB.slice(30, 0);
    final bothZero = isZeroA & isZeroB;
    final aEqB = ~anyNan & (bothZero | fA.eq(fB));
    final magLt = magA.lt(magB);
    final magGt = magA.gt(magB);
    final aLtB = ~anyNan &
        ~bothZero &
        mux(
          sA.neq(sB),
          sA,
          mux(sA, magGt, magLt),
        );
    final aLeB = ~anyNan & (aEqB | aLtB);

    // FCLASS.S 10-bit mask
    final fclassVal = [
      Const(0, width: 22),
      isNanA & frA[22], // bit 9: qNaN
      isSNanA, // bit 8: sNaN
      isInfA & ~sA, // bit 7: +Inf
      ~expMaxA & eA.neq(Const(0, width: 8)) & ~sA, // bit 6: +normal
      isSubA & ~sA, // bit 5: +subnormal
      isZeroA & ~sA, // bit 4: +0
      isZeroA & sA, // bit 3: -0
      isSubA & sA, // bit 2: -subnormal
      ~expMaxA & eA.neq(Const(0, width: 8)) & sA, // bit 1: -normal
      isInfA & sA, // bit 0: -Inf
    ].concat();

    // FMIN.S / FMAX.S (IEEE 754-2008 minNum / maxNum)
    final fminRes = mux(
      isNanA & isNanB,
      Const(_qNaN, width: 32),
      mux(
        isNanA,
        fB,
        mux(
          isNanB,
          fA,
          mux(
            bothZero,
            [sA | sB, Const(0, width: 31)].concat(),
            mux(aLtB, fA, fB),
          ),
        ),
      ),
    );
    final fmaxRes = mux(
      isNanA & isNanB,
      Const(_qNaN, width: 32),
      mux(
        isNanA,
        fB,
        mux(
          isNanB,
          fA,
          mux(
            bothZero,
            [sA & sB, Const(0, width: 31)].concat(),
            mux(aLtB, fB, fA),
          ),
        ),
      ),
    );

    // Single-cycle results
    final isFadd = sub.eq(Const(Fpu32SubOps.fadd, width: 5));
    final isFsub = sub.eq(Const(Fpu32SubOps.fsub, width: 5));
    final isFmul = sub.eq(Const(Fpu32SubOps.fmul, width: 5));
    final isFdiv = sub.eq(Const(Fpu32SubOps.fdiv, width: 5));
    final isFsqrt = sub.eq(Const(Fpu32SubOps.fsqrt, width: 5));
    final isFmin = sub.eq(Const(Fpu32SubOps.fmin, width: 5));
    final isFmax = sub.eq(Const(Fpu32SubOps.fmax, width: 5));
    final isFneg = sub.eq(Const(Fpu32SubOps.fneg, width: 5));
    final isFabs = sub.eq(Const(Fpu32SubOps.fabs, width: 5));
    final isFsgnj = sub.eq(Const(Fpu32SubOps.fsgnj, width: 5));
    final isFeq = sub.eq(Const(Fpu32SubOps.feq, width: 5));
    final isFlt = sub.eq(Const(Fpu32SubOps.flt, width: 5));
    final isFle = sub.eq(Const(Fpu32SubOps.fle, width: 5));
    final isFclass = sub.eq(Const(Fpu32SubOps.fclass, width: 5));
    final isFcvtSW = sub.eq(Const(Fpu32SubOps.fcvtSW, width: 5));
    final isFcvtSWu = sub.eq(Const(Fpu32SubOps.fcvtSWu, width: 5));
    final isFcvtWS = sub.eq(Const(Fpu32SubOps.fcvtWS, width: 5));
    final isFcvtWuS = sub.eq(Const(Fpu32SubOps.fcvtWuS, width: 5));
    final isFrdcsr = sub.eq(Const(Fpu32SubOps.frdcsr, width: 5));
    final isFwrcsr = sub.eq(Const(Fpu32SubOps.fwrcsr, width: 5));
    final isFmvWX = sub.eq(Const(Fpu32SubOps.fmvWX, width: 5));

    final immFpVal = mux(
      isFneg,
      [~sA, fA.slice(30, 0)].concat(),
      mux(
        isFabs,
        [Const(0), fA.slice(30, 0)].concat(),
        mux(
          isFsgnj,
          [sB, fA.slice(30, 0)].concat(),
          mux(
            isFmin,
            fminRes,
            mux(isFmax, fmaxRes, gprRs1),
          ),
        ),
      ),
    );
    final immFpFlags = mux<Logic>(
      (isFmin | isFmax) & anySNan,
      Const(_flagNV, width: 8),
      Const(0, width: 8),
    );

    final fastGprVal = mux(
      isFeq,
      aEqB.zeroExtend(32),
      mux(
        isFlt,
        aLtB.zeroExtend(32),
        mux(
          isFle,
          aLeB.zeroExtend(32),
          mux(
            isFclass,
            fclassVal,
            mux(isFrdcsr | isFwrcsr, fpcsr.zeroExtend(32), fA),
          ),
        ),
      ),
    );
    fastGprResult <= fastGprVal;

    final fastGprFlags = mux<Logic>(
      isFeq & anySNan,
      Const(_flagNV, width: 8),
      mux<Logic>((isFlt | isFle) & anyNan, Const(_flagNV, width: 8), Const(0, width: 8)),
    );

    // -------------------------------------------------------------------------
    // Combinational FADD / FSUB (registered on start -> done next cycle)
    // -------------------------------------------------------------------------
    final sBAdd = mux(isFsub, ~sB, sB);
    final swapAB = magA.lt(magB);
    final bigS = mux(swapAB, sBAdd, sA);
    final bigE = mux(swapAB, eB, eA);
    final bigF = mux(swapAB, frB, frA);
    final smlS = mux(swapAB, sA, sBAdd);
    final smlE = mux(swapAB, eA, eB);
    final smlF = mux(swapAB, frA, frB);

    final bigSub = bigE.eq(Const(0, width: 8));
    final smlSub = smlE.eq(Const(0, width: 8));
    final bigEffE = mux(bigSub, Const(1, width: 8), bigE);
    final smlEffE = mux(smlSub, Const(1, width: 8), smlE);
    final bigSig27 = [~bigSub, bigF, Const(0, width: 3)].concat();
    final smlSig27 = [~smlSub, smlF, Const(0, width: 3)].concat();
    final expDiff = (bigEffE - smlEffE).zeroExtend(10);
    final (smlSh, smlLost) = _rshiftSticky32(smlSig27.zeroExtend(32), expDiff);
    final smlAln27 = [smlSh.slice(26, 1), smlSh[0] | smlLost].concat();

    final sameSign = bigS.eq(smlS);
    final addSum28 = mux(
      sameSign,
      bigSig27.zeroExtend(28) + smlAln27.zeroExtend(28),
      bigSig27.zeroExtend(28) - smlAln27.zeroExtend(28),
    );
    final addCarry = addSum28[27];
    final addAfterCarry27 = mux(
      addCarry,
      [addSum28.slice(27, 2), addSum28[1] | addSum28[0]].concat(),
      addSum28.slice(26, 0),
    );
    final addExpCarry = bigEffE.zeroExtend(10) - Const(127, width: 10) + addCarry.zeroExtend(10);

    // Left-normalize on cancellation
    final cancelClz = _clz32([Const(0, width: 5), addAfterCarry27].concat());
    // Target is bit 26 (clz == 5). Need shift = clz - 5 when clz > 5.
    final needLShift = (cancelClz > Const(5, width: 6)) & ~addCarry;
    final rawLShift = cancelClz - Const(5, width: 6);
    final maxLShift = (bigEffE - Const(1, width: 8)).slice(5, 0);
    final lShift = mux(rawLShift > maxLShift, maxLShift, rawLShift);
    final normSig27 = mux(needLShift, addAfterCarry27 << lShift, addAfterCarry27);
    final normExpUnb = mux(needLShift, addExpCarry - lShift.zeroExtend(10), addExpCarry);

    final addSubZero = addSum28.eq(Const(0, width: 28));
    final addIsSubNorm = ~normSig27[26] & normExpUnb.eq(Const((-126) & 0x3FF, width: 10));
    final addRoundExp = mux(addIsSubNorm, Const((-127) & 0x3FF, width: 10), normExpUnb);
    final (addRndBits, addRndFlags) = _roundAndPack(bigS, addRoundExp, normSig27, effRm);

    final addZeroSign = mux(
      isZeroA & isZeroB,
      mux(sA.eq(sBAdd), sA, effRm.eq(Const(2, width: 3))),
      effRm.eq(Const(2, width: 3)),
    );
    final addResBits = mux(
      anyNan,
      Const(_qNaN, width: 32),
      mux(
        isInfA & isInfB,
        mux(sA.neq(sBAdd), Const(_qNaN, width: 32), fA),
        mux(
          isInfA,
          fA,
          mux(
            isInfB,
            [sBAdd, fB.slice(30, 0)].concat(),
            mux(
              isZeroA & isZeroB,
              [addZeroSign, Const(0, width: 31)].concat(),
              mux(
                isZeroA,
                [sBAdd, fB.slice(30, 0)].concat(),
                mux(
                  isZeroB,
                  fA,
                  mux(addSubZero, [addZeroSign, Const(0, width: 31)].concat(), addRndBits),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final addResFlags = mux<Logic>(
      anyNan,
      mux<Logic>(anySNan, Const(_flagNV, width: 8), Const(0, width: 8)),
      mux<Logic>(
        isInfA & isInfB & sA.neq(sBAdd),
        Const(_flagNV, width: 8),
        mux<Logic>(isInfA | isInfB | isZeroA | isZeroB | addSubZero, Const(0, width: 8), addRndFlags),
      ),
    );

    // -------------------------------------------------------------------------
    // Combinational operand normalization (shared by FMUL, FDIV, FSQRT)
    // -------------------------------------------------------------------------
    final clzA = _clz32([Const(0, width: 8), ~isSubA, frA].concat());
    final shA = (clzA - Const(8, width: 6)).slice(4, 0);
    final normSigA24 = mux(isSubA, ([Const(0), frA].concat() << shA), [Const(1), frA].concat());
    final normExpAUnb = mux(
      isSubA,
      Const((-126) & 0x3FF, width: 10) - shA.zeroExtend(10),
      eA.zeroExtend(10) - Const(127, width: 10),
    );
    final clzB = _clz32([Const(0, width: 8), ~isSubB, frB].concat());
    final shB = (clzB - Const(8, width: 6)).slice(4, 0);
    final normSigB24 = mux(isSubB, ([Const(0), frB].concat() << shB), [Const(1), frB].concat());
    final normExpBUnb = mux(
      isSubB,
      Const((-126) & 0x3FF, width: 10) - shB.zeroExtend(10),
      eB.zeroExtend(10) - Const(127, width: 10),
    );

    // -------------------------------------------------------------------------
    // Combinational FMUL (registered on start -> done next cycle)
    // -------------------------------------------------------------------------
    final mulSign = sA ^ sB;
    final prod48 = normSigA24.zeroExtend(48) * normSigB24.zeroExtend(48);
    final mulCarry = prod48[47];
    final mulSig27 = mux(
      mulCarry,
      [prod48.slice(47, 22), prod48.slice(21, 0).neq(Const(0, width: 22))].concat(),
      [prod48.slice(46, 21), prod48.slice(20, 0).neq(Const(0, width: 21))].concat(),
    );
    final mulExpUnb = normExpAUnb + normExpBUnb + mulCarry.zeroExtend(10);
    final (mulRndBits, mulRndFlags) = _roundAndPack(mulSign, mulExpUnb, mulSig27, effRm);
    final mulInvalid = (isInfA & isZeroB) | (isZeroA & isInfB);
    final mulResBits = mux(
      anyNan | mulInvalid,
      Const(_qNaN, width: 32),
      mux(
        isInfA | isInfB,
        [mulSign, Const(_posInf, width: 31)].concat(),
        mux(isZeroA | isZeroB, [mulSign, Const(0, width: 31)].concat(), mulRndBits),
      ),
    );
    final mulResFlags = mux<Logic>(
      anySNan | mulInvalid,
      Const(_flagNV, width: 8),
      mux<Logic>(anyNan | isInfA | isInfB | isZeroA | isZeroB, Const(0, width: 8), mulRndFlags),
    );

    // -------------------------------------------------------------------------
    // Combinational FCVT.S.W / FCVT.S.WU
    // -------------------------------------------------------------------------
    final cvtNeg = isFcvtSW & gprRs1[31];
    final cvtMag = mux(cvtNeg, Const(0, width: 32) - gprRs1, gprRs1);
    final cvtZero = cvtMag.eq(Const(0, width: 32));
    final cvtClz = _clz32(cvtMag);
    final cvtExpUnb = Const(31, width: 10) - cvtClz.zeroExtend(10);
    final cvtNeedL = cvtClz >= Const(5, width: 6);
    final cvtLSh = (cvtClz - Const(5, width: 6)).slice(4, 0);
    final cvtRSh = (Const(5, width: 6) - cvtClz).zeroExtend(10);
    final (cvtRVal, cvtRLost) = _rshiftSticky32(cvtMag, cvtRSh);
    final cvtSig27 = mux(
      cvtNeedL,
      (cvtMag << cvtLSh).slice(26, 0),
      [cvtRVal.slice(26, 1), cvtRVal[0] | cvtRLost].concat(),
    );
    final (cvtSRndBits, cvtSRndFlags) = _roundAndPack(cvtNeg, cvtExpUnb, cvtSig27, effRm);
    final cvtSResBits = mux(cvtZero, Const(0, width: 32), cvtSRndBits);
    final cvtSResFlags = mux(cvtZero, Const(0, width: 8), cvtSRndFlags);

    // -------------------------------------------------------------------------
    // Combinational FCVT.W.S / FCVT.WU.S (saturating on overflow / NaN)
    // -------------------------------------------------------------------------
    final cvtIExpUnb = eA.zeroExtend(10) - Const(127, width: 10);
    final cvtIMagFull = [Const(1), frA, Const(0, width: 8)].concat(); // 32-bit, bit 31 = 1
    // Shift amount right from bit 31 to bit 0: 31 - expUnb
    final cvtIRShAmt = Const(31, width: 10) - cvtIExpUnb;
    final cvtIRShPos = ~cvtIRShAmt[9];
    final (cvtIInt, cvtILost) = _rshiftSticky32(cvtIMagFull, cvtIRShAmt);
    // Guard bit is bit (cvtIRShAmt - 1) of cvtIMagFull; compute via shift right by (cvtIRShAmt - 1)
    final (cvtIG, cvtIGLost) = _rshiftSticky32(cvtIMagFull, cvtIRShAmt - Const(1, width: 10));
    final cvtIGuard = mux(cvtIExpUnb.eq(Const((-1) & 0x3FF, width: 10)), Const(1),
        mux(cvtIRShAmt.eq(Const(0, width: 10)), Const(0), cvtIG[0]));
    final cvtISticky = mux(cvtIRShAmt > Const(1, width: 10), cvtIGLost, Const(0));
    final cvtIInc = _shouldRoundUp(sA, cvtIInt[0], cvtIGuard, cvtISticky, effRm);
    final cvtIMag33 = cvtIInt.zeroExtend(33) + cvtIInc.zeroExtend(33);
    final cvtITiny = cvtIExpUnb[9]; // exp < 0 (|x| < 1.0)
    final cvtITinyInc = cvtITiny & _shouldRoundUp(sA, Const(0),
        cvtIExpUnb.eq(Const((-1) & 0x3FF, width: 10)) & frA.neq(Const(0, width: 23)),
        Const(1), effRm);
    final cvtIRndMag = mux(cvtITiny, cvtITinyInc.zeroExtend(33), cvtIMag33);
    final cvtIInexact = ~isZeroA & (cvtITiny | cvtILost | cvtIGuard | cvtISticky);

    final cvtIMax = mux<Logic>(isFcvtWuS, Const(0xFFFFFFFF, width: 32), Const(0x7FFFFFFF, width: 32));
    final cvtIMin = mux<Logic>(isFcvtWuS, Const(0, width: 32), Const(0x80000000, width: 32));
    final cvtIHuge = ~cvtIRShPos | (cvtIExpUnb >= Const(32, width: 10));
    final cvtISignedPosOv = ~isFcvtWuS & ~sA & (cvtIRndMag > Const(0x7FFFFFFF, width: 33));
    final cvtISignedNegOv = ~isFcvtWuS & sA & (cvtIRndMag > Const(0x80000000, width: 33));
    final cvtIUnsigPosOv = isFcvtWuS & ~sA & (cvtIRndMag > Const(0xFFFFFFFF, width: 33));
    final cvtIUnsigNegOv = isFcvtWuS & sA & cvtIRndMag.neq(Const(0, width: 33));
    final cvtISat = isNanA | isInfA | cvtIHuge | cvtISignedPosOv | cvtISignedNegOv | cvtIUnsigPosOv | cvtIUnsigNegOv;
    final cvtISatVal = mux(isNanA, cvtIMax, mux(sA, cvtIMin, cvtIMax));
    final cvtIFinVal = mux(sA, Const(0, width: 32) - cvtIRndMag.slice(31, 0), cvtIRndMag.slice(31, 0));
    final cvtIResBits = mux(isZeroA, Const(0, width: 32), mux(cvtISat, cvtISatVal, cvtIFinVal));
    final cvtIResFlags = mux<Logic>(
      isZeroA,
      Const(0, width: 8),
      mux<Logic>(cvtISat, Const(_flagNV, width: 8), mux<Logic>(cvtIInexact, Const(_flagNX, width: 8), Const(0, width: 8))),
    );

    // -------------------------------------------------------------------------
    // Multi-cycle state machine (1 cycle for ADD/SUB/MUL/CVT, 26 for DIV/SQRT)
    // -------------------------------------------------------------------------
    final busy = Logic(name: 'fpuBusy');
    final mode = Logic(name: 'fpuMode', width: 2); // 0: 1-cyc ready, 1: div, 2: sqrt
    final count = Logic(name: 'fpuCount', width: 5);
    final resReg = Logic(name: 'fpuResReg', width: 32);
    final flagsReg = Logic(name: 'fpuFlagsReg', width: 8);
    final toGprReg = Logic(name: 'fpuToGprReg');
    final opSign = Logic(name: 'fpuOpSign');
    final opExp = Logic(name: 'fpuOpExp', width: 10);
    final opRm = Logic(name: 'fpuOpRm', width: 3);
    // Iterative div / sqrt working registers
    final divRem = Logic(name: 'fpuDivRem', width: 26);
    final divDen = Logic(name: 'fpuDivDen', width: 24);
    final divQuot = Logic(name: 'fpuDivQuot', width: 26);
    final sqrtRad = Logic(name: 'fpuSqrtRad', width: 32);
    final sqrtRem = Logic(name: 'fpuSqrtRem', width: 28);
    final sqrtRoot = Logic(name: 'fpuSqrtRoot', width: 26);

    // Iterative FDIV step
    final divGe = divRem >= divDen.zeroExtend(26);
    final divSub = mux(divGe, divRem - divDen.zeroExtend(26), divRem);
    final divNextQuot = [divQuot.slice(24, 0), divGe].concat();
    final divNextRem = [divSub.slice(24, 0), Const(0)].concat();
    final divFinalSticky = divSub.neq(Const(0, width: 26));
    final (divRndBits, divRndFlags) = _roundAndPack(
      opSign, opExp, [divNextQuot, divFinalSticky].concat(), opRm,
    );

    // Iterative FSQRT step
    final sqTop2 = sqrtRad.slice(31, 30);
    final sqRemIn = [sqrtRem.slice(25, 0), sqTop2].concat();
    final sqTrial = [sqrtRoot.slice(25, 0), Const(1, width: 2)].concat();
    final sqGe = sqRemIn >= sqTrial;
    final sqNextRem = mux(sqGe, sqRemIn - sqTrial, sqRemIn);
    final sqNextRoot = [sqrtRoot.slice(24, 0), sqGe].concat();
    final sqNextRad = [sqrtRad.slice(29, 0), Const(0, width: 2)].concat();
    final sqFinalSticky = sqNextRem.neq(Const(0, width: 28)) | sqNextRad.neq(Const(0, width: 32));
    final (sqRndBits, sqRndFlags) = _roundAndPack(
      Const(0), opExp, [sqNextRoot, sqFinalSticky].concat(), opRm,
    );

    // Special cases for FDIV / FSQRT detected at start
    final divSign = sA ^ sB;
    final divSpecial = anyNan | isInfA | isInfB | isZeroA | isZeroB;
    final divSpecInvalid = (isInfA & isInfB) | (isZeroA & isZeroB);
    final divSpecBits = mux(
      anyNan | divSpecInvalid,
      Const(_qNaN, width: 32),
      mux(isZeroB | isInfA, [divSign, Const(_posInf, width: 31)].concat(), [divSign, Const(0, width: 31)].concat()),
    );
    final divSpecFlags = mux<Logic>(
      anySNan | divSpecInvalid,
      Const(_flagNV, width: 8),
      mux<Logic>(isZeroB & ~anyNan & ~isInfA, Const(_flagDZ, width: 8), Const(0, width: 8)),
    );

    final sqSpecial = isNanA | isZeroA | sA | isInfA;
    final sqSpecBits = mux(
      isNanA | (sA & ~isZeroA),
      Const(_qNaN, width: 32),
      mux(isZeroA, fA, Const(_posInf, width: 32)),
    );
    final sqSpecFlags = mux<Logic>(
      isSNanA | (sA & ~isZeroA & ~isNanA),
      Const(_flagNV, width: 8),
      Const(0, width: 8),
    );

    // Odd-exponent adjust for FSQRT
    final sqOdd = normExpAUnb[0];
    final sqAdjSig = mux(sqOdd, [normSigA24, Const(0)].concat(), [Const(0), normSigA24].concat());
    final sqAdjExp = mux(sqOdd, normExpAUnb - Const(1, width: 10), normExpAUnb);
    final sqResExp = [sqAdjExp[9], sqAdjExp.slice(9, 1)].concat(); // arithmetic >> 1

    // FDIV pre-normalization (ensure num >= den)
    final divLt = normSigA24.lt(normSigB24);
    final divInitRem = mux(divLt, [Const(0), normSigA24, Const(0)].concat(), [Const(0, width: 2), normSigA24].concat());
    final divInitExp = (normExpAUnb - normExpBUnb) - divLt.zeroExtend(10);

    final iterLast = count.eq(Const(25, width: 5));
    final doneNow = busy & ~abort & (mode.eq(Const(0, width: 2)) | iterLast);
    final outRes = mux(
      mode.eq(Const(1, width: 2)),
      divRndBits,
      mux(mode.eq(Const(2, width: 2)), sqRndBits, resReg),
    );
    final outFlags = mux(
      mode.eq(Const(1, width: 2)),
      divRndFlags,
      mux(mode.eq(Const(2, width: 2)), sqRndFlags, flagsReg),
    );

    done <= doneNow;
    result <= outRes;
    resultToGpr <= toGprReg;

    // Sequential update for registers, FPCSR, and FSM
    final writeFpImm = immWriteEn & (isFmin | isFmax | isFneg | isFabs | isFsgnj | isFmvWX);
    final writeFpDone = doneNow & ~toGprReg;
    final csrNextFlags = fpcsr.slice(7, 3) |
        mux(doneNow, outFlags.slice(7, 3), Const(0, width: 5)) |
        mux(immWriteEn & (isFmin | isFmax), immFpFlags.slice(7, 3), Const(0, width: 5)) |
        mux(immWriteEn & (isFeq | isFlt | isFle), fastGprFlags.slice(7, 3), Const(0, width: 5));

    Sequential(clk, reset: reset, resetValues: {
      for (var i = 0; i < 16; i++) fpRegs[i]: Const(0, width: 32),
      fpcsr: Const(0, width: 8),
      busy: Const(0),
      mode: Const(0, width: 2),
      count: Const(0, width: 5),
      resReg: Const(0, width: 32),
      flagsReg: Const(0, width: 8),
      toGprReg: Const(0),
      opSign: Const(0),
      opExp: Const(0, width: 10),
      opRm: Const(0, width: 3),
      divRem: Const(0, width: 26),
      divDen: Const(0, width: 24),
      divQuot: Const(0, width: 26),
      sqrtRad: Const(0, width: 32),
      sqrtRem: Const(0, width: 28),
      sqrtRoot: Const(0, width: 26),
    }, held([
      // FPCSR update (FWRCSR overwrites rm + flags; otherwise sticky OR)
      If(immWriteEn & isFwrcsr, then: [
        fpcsr < gprRs1.slice(7, 0),
      ], orElse: [
        fpcsr < [csrNextFlags, fpcsr.slice(2, 0)].concat(),
      ]),

      // FP register writes (FLW, single-cycle FP op, or multi-cycle done)
      for (var i = 0; i < 16; i++) ...[
        If(fpWEn & fpWAddr.eq(Const(i, width: 4)), then: [
          fpRegs[i] < fpWData,
        ], orElse: [
          If(writeFpDone & rd.eq(Const(i, width: 4)), then: [
            fpRegs[i] < outRes,
          ], orElse: [
            If(writeFpImm & rd.eq(Const(i, width: 4)), then: [
              fpRegs[i] < immFpVal,
            ]),
          ]),
        ]),
      ],

      // FSM
      If(abort, then: [
        busy < Const(0),
      ], orElse: [
        If(busy, then: [
          If(mode.eq(Const(0, width: 2)), then: [
            busy < Const(0),
          ], orElse: [
            If(iterLast, then: [
              busy < Const(0),
            ], orElse: [
              count < count + Const(1, width: 5),
              If(mode.eq(Const(1, width: 2)), then: [
                divRem < divNextRem,
                divQuot < divNextQuot,
              ], orElse: [
                sqrtRad < sqNextRad,
                sqrtRem < sqNextRem,
                sqrtRoot < sqNextRoot,
              ]),
            ]),
          ]),
        ], orElse: [
          If(start, then: [
            busy < Const(1),
            count < Const(0, width: 5),
            opRm < effRm,
            toGprReg < (isFcvtWS | isFcvtWuS),
            If(isFadd | isFsub, then: [
              mode < Const(0, width: 2),
              resReg < addResBits,
              flagsReg < addResFlags,
            ], orElse: [
              If(isFmul, then: [
                mode < Const(0, width: 2),
                resReg < mulResBits,
                flagsReg < mulResFlags,
              ], orElse: [
                If(isFcvtSW | isFcvtSWu, then: [
                  mode < Const(0, width: 2),
                  resReg < cvtSResBits,
                  flagsReg < cvtSResFlags,
                ], orElse: [
                  If(isFcvtWS | isFcvtWuS, then: [
                    mode < Const(0, width: 2),
                    resReg < cvtIResBits,
                    flagsReg < cvtIResFlags,
                  ], orElse: [
                    If(isFdiv, then: [
                      If(divSpecial, then: [
                        mode < Const(0, width: 2),
                        resReg < divSpecBits,
                        flagsReg < divSpecFlags,
                      ], orElse: [
                        mode < Const(1, width: 2),
                        opSign < divSign,
                        opExp < divInitExp,
                        divRem < divInitRem,
                        divDen < normSigB24,
                        divQuot < Const(0, width: 26),
                      ]),
                    ], orElse: [
                      // FSQRT.S
                      If(sqSpecial, then: [
                        mode < Const(0, width: 2),
                        resReg < sqSpecBits,
                        flagsReg < sqSpecFlags,
                      ], orElse: [
                        mode < Const(2, width: 2),
                        opSign < Const(0),
                        opExp < sqResExp,
                        sqrtRad < [sqAdjSig, Const(0, width: 7)].concat(),
                        sqrtRem < Const(0, width: 28),
                        sqrtRoot < Const(0, width: 26),
                      ]),
                    ]),
                  ]),
                ]),
              ]),
            ]),
          ]),
        ]),
      ]),
    ]));
  }
}
