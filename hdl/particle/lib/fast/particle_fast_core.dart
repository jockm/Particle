// =============================================================================
// File: hdl/particle/lib/fast/particle_fast_core.dart
// Description: Clean-sheet, modular, stage-budgeted ParticleFastCore vertical
//              slice (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Assembles the verified <= 1.0 ns building blocks into a clean pipeline:
//   * D1Decode       (0.700 ns) - registered nibble decode
//   * RfFlat16       (0.271 ns) - 2-stage flat one-hot 16x32 RF (R0=0)
//   * KsSplit32Pipe  (1.008 ns) - balanced 2-stage 16+16 KS adder
//   * ShiftSplit32Pipe (0.733 ns) - balanced 2-stage barrel shift/rotate
//
// Every stage boundary is a pure flip-flop; redirects are registered; no
// giant all-to-all forwarding tree. This vertical slice executes immediates,
// add/sub/logic/shift/rotate, FBRA/BBRA, and HALT. Remaining opcodes (mem,
// mul/div, bit, cmp, FIFO/MBOX, traps) plug into the exact same stage frame.

import 'package:rohd/rohd.dart';

import '../constants.dart';
import 'd1_decode.dart';
import 'div_split32.dart';
import 'ks_split32.dart';
import 'mul_split64.dart';
import 'rf_flat.dart';
import 'shift_split.dart';

class ParticleFastCore extends Module {
  Logic get pc => output('pc');
  Logic get halted => output('halted');
  Logic get imemAddr => output('imemAddr');
  Logic get imemRe => output('imemRe');
  Logic get dmemAddr => output('dmemAddr');
  Logic get dmemRe => output('dmemRe');
  Logic get dmemWe => output('dmemWe');
  Logic get dmemWData => output('dmemWData');
  Logic get dmemWMask => output('dmemWMask');
  Logic get retireValid => output('retireValid');
  Logic get dbgWbEn => output('dbgWbEn');
  Logic get dbgWbAddr => output('dbgWbAddr');
  Logic get dbgWbData => output('dbgWbData');
  // Pure-FF FIFO / MBOX / NoC bridge ports.
  Logic get fifoWrEn => output('fifoWrEn');
  Logic get fifoWrChan => output('fifoWrChan');
  Logic get fifoWrData => output('fifoWrData');
  Logic get fifoRdEn => output('fifoRdEn');
  Logic get fifoRdChan => output('fifoRdChan');
  Logic get mboxStrobeOut => output('mboxStrobeOut');
  Logic get mboxTargetOut => output('mboxTargetOut');
  Logic get mboxVecOut => output('mboxVecOut');

  ParticleFastCore({
    required Logic clk,
    required Logic reset,
    required Logic imemRData, // 16-bit halfword fetch return (1-cycle latency)
    required Logic imemValid,
    Logic? dmemRData, // 32-bit word data return (optional for fetch-only tests)
    Logic? dmemValid,
    Logic? fifoRdData,
    Logic? fifoEmpty,
    Logic? fifoFull,
    Logic? fifoStatus,
    Logic? mboxInValid,
    Logic? mboxInVec,
    this.pcWidth = 32,
    this.imemAddrWidth = 10,
    this.dmemAddrWidth = 10,
    this.coreId = 0,
    this.tcmBytes = 4096,
    this.trapBase = 0,
    this.trapStrideBytes = 4,
    this.enableShadowBank = true,
    super.name = 'particle_fast_core',
  }) : super(definitionName: 'ParticleFastCore') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    imemRData = addInput('imemRData', imemRData, width: 16);
    imemValid = addInput('imemValid', imemValid);
    final dRData = addInput('dmemRData', dmemRData ?? Const(0, width: 32), width: 32);
    final dValid = addInput('dmemValid', dmemValid ?? Const(1));
    final fRdData = addInput('fifoRdData', fifoRdData ?? Const(0, width: 32), width: 32);
    final fEmpty = addInput('fifoEmpty', fifoEmpty ?? Const(0));
    final fFull = addInput('fifoFull', fifoFull ?? Const(0));
    final fStatus = addInput('fifoStatus', fifoStatus ?? Const(0, width: 32), width: 32);
    final mInValid = addInput('mboxInValid', mboxInValid ?? Const(0));
    final mInVec = addInput('mboxInVec', mboxInVec ?? Const(0, width: 4), width: 4);

    // Architectural & pipeline state (simple deterministic FSM-pipelined
    // issue for the vertical slice: one instruction in flight per issue,
    // zero forwarding mux trees!).
    //   0 = FETCH (issue fetch of pcQ)
    //   1 = WAIT_IF (capture hw0)
    //   2 = DECODE (D1Decode -> registered op; fetch hw1 if 2-word)
    //   3 = RF_A (latch RF one-hot masks; capture hw1 if 2-word)
    //   4 = RF_B (capture RF read data + pre-register stage controls)
    //   5 = EXEC (launch KS / Shift / Mul / simpleRes)
    //   6 = WAIT_EX (wait for 2-stage KS / Shift / Mul)
    //   7 = WB (writeback result, advance pcQ, halt check)
    final stateQ = Logic(name: 'stateQ', width: 3);
    final pcQ = Logic(name: 'pcQ', width: pcWidth);
    final haltedQ = Logic(name: 'haltedQ');
    final hw0Q = Logic(name: 'hw0Q', width: 16);
    final hw1Q = Logic(name: 'hw1Q', width: 16);
    final waitHw1Q = Logic(name: 'waitHw1Q');
    final opQ = Logic(name: 'opQ', width: 8);
    final rlQ = Logic(name: 'rlQ', width: 4);
    final rrQ = Logic(name: 'rrQ', width: 4);
    final imm8Q = Logic(name: 'imm8Q', width: 8);
    final regAQ = Logic(name: 'regAQ', width: 32);
    final regBQ = Logic(name: 'regBQ', width: 32);
    final resQ = Logic(name: 'resQ', width: 32);
    final wbEnQ = Logic(name: 'wbEnQ');
    final wbAddrQ = Logic(name: 'wbAddrQ', width: 4);
    final wbDataQ = Logic(name: 'wbDataQ', width: 32);
    final nextPcQ = Logic(name: 'nextPcQ', width: pcWidth);
    final waitExQ = Logic(name: 'waitExQ');
    final retireQ = Logic(name: 'retireQ');

    // Registered D1 decode stage.
    final d1ValidIn = stateQ.eq(Const(2, width: 3));
    final d1 = D1Decode(
      clk: clk,
      reset: reset,
      validIn: d1ValidIn,
      hw0: hw0Q,
    );

    // Tiny R14 selector for R14-implicit instructions (push8, sltR14*, fbra*Imm8, bbra*Imm8).
    final isPush8Pre = opQ.eq(Const(ParticleOpcodes.push8, width: 8));
    final isSltR14Pre = opQ.eq(Const(ParticleOpcodes.sltR14Imm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.sltR14NegImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.ssltR14Imm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.ssltR14NegImm8, width: 8));
    final isBrImm8CondPre = opQ.eq(Const(ParticleOpcodes.fbraZImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.fbraNImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.fbraPImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.fbraNZImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.bbraZImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.bbraNImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.bbraPImm8, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.bbraNZImm8, width: 8));
    final useR14RsA = isPush8Pre | isSltR14Pre | isBrImm8CondPre;
    final rfRsA = mux<Logic>(useR14RsA, Const(14, width: 4), rlQ);

    // System, trap, FIFO/MBOX, and shadow-bank state (pure FFs).
    final ieQ = Logic(name: 'ieQ');
    final epcQ = Logic(name: 'epcQ', width: pcWidth);
    final waitingQ = Logic(name: 'waitingQ');
    final xchgEnQ = Logic(name: 'xchgEnQ');
    final xchgAllQ = Logic(name: 'xchgAllQ');
    final xchgMostQ = Logic(name: 'xchgMostQ');
    final xchgIdxQ = Logic(name: 'xchgIdxQ', width: 4);
    final fifoWrEnQ = Logic(name: 'fifoWrEnQ');
    final fifoWrChanQ = Logic(name: 'fifoWrChanQ', width: 2);
    final fifoWrDataQ = Logic(name: 'fifoWrDataQ', width: 32);
    final fifoRdEnQ = Logic(name: 'fifoRdEnQ');
    final fifoRdChanQ = Logic(name: 'fifoRdChanQ', width: 2);
    final mboxStrobeQ = Logic(name: 'mboxStrobeQ');
    final mboxTargetQ = Logic(name: 'mboxTargetQ', width: 8);
    final mboxVecQ = Logic(name: 'mboxVecQ', width: 4);
    final mboxPendQ = Logic(name: 'mboxPendQ');
    final mboxPendVecQ = Logic(name: 'mboxPendVecQ', width: 4);
    final tryrWb2Q = Logic(name: 'tryrWb2Q');
    final tryrHitQ = Logic(name: 'tryrHitQ');
    final sysWaitQ = Logic(name: 'sysWaitQ');

    // Flat one-hot 16x32 RF (R0 hardwired to 0, optional shadow bank).
    final rf = RfFlat16(
      clk: clk,
      reset: reset,
      rsA: rfRsA,
      rsB: rrQ,
      wrEn: wbEnQ,
      wrAddr: wbAddrQ,
      wrData: wbDataQ,
      enableShadowBank: enableShadowBank,
      xchgEn: xchgEnQ,
      xchgAllEn: xchgAllQ,
      xchgMostEn: xchgMostQ,
      xchgRegIdx: xchgIdxQ,
    );

    // Operation decode (tiny registered checks on opQ).
    final isImm4 = opQ.eq(Const(ParticleOpcodes.ldImm4, width: 8));
    final isImm8 = opQ.eq(Const(ParticleOpcodes.ldImm8, width: 8));
    final isNegImm4 = opQ.eq(Const(ParticleOpcodes.ldNegImm4, width: 8));
    final isNegImm8 = opQ.eq(Const(ParticleOpcodes.ldNegImm8, width: 8));
    final isPush4 = opQ.eq(Const(ParticleOpcodes.push4, width: 8));
    final isPush8 = isPush8Pre;
    final isLea = opQ.eq(Const(ParticleOpcodes.lea, width: 8));
    final isLdReg = opQ.eq(Const(ParticleOpcodes.ld, width: 8));
    final isSub = opQ.eq(Const(ParticleOpcodes.sub, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.ssub, width: 8));
    final isSubI4 = opQ.eq(Const(ParticleOpcodes.subImm4, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.ssubImm4, width: 8));
    final isAdd = opQ.eq(Const(ParticleOpcodes.add, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.sadd, width: 8));
    final isAddI4 = opQ.eq(Const(ParticleOpcodes.addImm4, width: 8)) |
        opQ.eq(Const(ParticleOpcodes.saddImm4, width: 8));
    final isNeg = opQ.eq(Const(ParticleOpcodes.neg, width: 8));
    final isAnd = opQ.eq(Const(ParticleOpcodes.andOp, width: 8));
    final isOr = opQ.eq(Const(ParticleOpcodes.orOp, width: 8));
    final isXor = opQ.eq(Const(ParticleOpcodes.xorOp, width: 8));
    final isAndI4 = opQ.eq(Const(ParticleOpcodes.andImm4, width: 8));
    final isOrI4 = opQ.eq(Const(ParticleOpcodes.orImm4, width: 8));
    final isXorI4 = opQ.eq(Const(ParticleOpcodes.xorImm4, width: 8));
    final isNot = opQ.eq(Const(ParticleOpcodes.notOp, width: 8));
    final isNez = opQ.eq(Const(ParticleOpcodes.nezOp, width: 8));
    final isShl = opQ.eq(Const(ParticleOpcodes.shiftL, width: 8));
    final isShr = opQ.eq(Const(ParticleOpcodes.shiftR, width: 8));
    final isSar = opQ.eq(Const(ParticleOpcodes.ashiftR, width: 8));
    final isRol = opQ.eq(Const(ParticleOpcodes.rotL, width: 8));
    final isRor = opQ.eq(Const(ParticleOpcodes.rotR, width: 8));
    final isShlI4 = opQ.eq(Const(ParticleOpcodes.shiftLImm4, width: 8));
    final isShrI4 = opQ.eq(Const(ParticleOpcodes.shiftRImm4, width: 8));
    final isSarI4 = opQ.eq(Const(ParticleOpcodes.ashiftRImm4, width: 8));
    final isRolI4 = opQ.eq(Const(ParticleOpcodes.rotLImm4, width: 8));
    final isRorI4 = opQ.eq(Const(ParticleOpcodes.rotRImm4, width: 8));
    final isMull = opQ.eq(Const(ParticleOpcodes.mull, width: 8));
    final isMulh = opQ.eq(Const(ParticleOpcodes.mulh, width: 8));
    final isSmulh = opQ.eq(Const(ParticleOpcodes.smulh, width: 8));
    final isMulhsu = opQ.eq(Const(ParticleOpcodes.mulhsu, width: 8));
    final isMullI4 = opQ.eq(Const(ParticleOpcodes.mullImm4, width: 8));
    final isMulhI4 = opQ.eq(Const(ParticleOpcodes.mulhImm4, width: 8));
    final isSmulhI4 = opQ.eq(Const(ParticleOpcodes.smulhImm4, width: 8));
    final isMulhsuI4 = opQ.eq(Const(ParticleOpcodes.mulhsuImm4, width: 8));
    final isMulAny = isMull | isMulh | isSmulh | isMulhsu |
        isMullI4 | isMulhI4 | isSmulhI4 | isMulhsuI4;
    final isMulImm4 = isMullI4 | isMulhI4 | isSmulhI4 | isMulhsuI4;
    final isMulHigh = isMulh | isSmulh | isMulhsu | isMulhI4 | isSmulhI4 | isMulhsuI4;
    final isMulASigned = isSmulh | isMulhsu | isSmulhI4 | isMulhsuI4;
    final isMulBSigned = isSmulh | isSmulhI4;
    final isDiv = opQ.eq(Const(ParticleOpcodes.div, width: 8));
    final isMod = opQ.eq(Const(ParticleOpcodes.mod, width: 8));
    final isSdiv = opQ.eq(Const(ParticleOpcodes.sdiv, width: 8));
    final isSmod = opQ.eq(Const(ParticleOpcodes.smod, width: 8));
    final isDivI4 = opQ.eq(Const(ParticleOpcodes.divImm4, width: 8));
    final isModI4 = opQ.eq(Const(ParticleOpcodes.modImm4, width: 8));
    final isSdivI4 = opQ.eq(Const(ParticleOpcodes.sdivImm4, width: 8));
    final isSmodI4 = opQ.eq(Const(ParticleOpcodes.smodImm4, width: 8));
    final isDivAny = isDiv | isMod | isSdiv | isSmod | isDivI4 | isModI4 | isSdivI4 | isSmodI4;
    final isDivImm4 = isDivI4 | isModI4 | isSdivI4 | isSmodI4;
    final isDivSigned = isSdiv | isSmod | isSdivI4 | isSmodI4;
    final isDivRem = isMod | isSmod | isModI4 | isSmodI4;
    final isFbra = opQ.eq(Const(ParticleOpcodes.fbraImm8, width: 8));
    final isBbra = opQ.eq(Const(ParticleOpcodes.bbraImm8, width: 8));
    final isFbraZR = opQ.eq(Const(ParticleOpcodes.fbraZR, width: 8));
    final isFbraNR = opQ.eq(Const(ParticleOpcodes.fbraNR, width: 8));
    final isFbraPR = opQ.eq(Const(ParticleOpcodes.fbraPR, width: 8));
    final isBbraZR = opQ.eq(Const(ParticleOpcodes.bbraZR, width: 8));
    final isBbraNR = opQ.eq(Const(ParticleOpcodes.bbraNR, width: 8));
    final isBbraPR = opQ.eq(Const(ParticleOpcodes.bbraPR, width: 8));
    final isFbraZI4 = opQ.eq(Const(ParticleOpcodes.fbraZImm4, width: 8));
    final isFbraNI4 = opQ.eq(Const(ParticleOpcodes.fbraNImm4, width: 8));
    final isFbraPI4 = opQ.eq(Const(ParticleOpcodes.fbraPImm4, width: 8));
    final isFbraNZI4 = opQ.eq(Const(ParticleOpcodes.fbraNZImm4, width: 8));
    final isFbraZI8 = opQ.eq(Const(ParticleOpcodes.fbraZImm8, width: 8));
    final isFbraNI8 = opQ.eq(Const(ParticleOpcodes.fbraNImm8, width: 8));
    final isFbraPI8 = opQ.eq(Const(ParticleOpcodes.fbraPImm8, width: 8));
    final isFbraNZI8 = opQ.eq(Const(ParticleOpcodes.fbraNZImm8, width: 8));
    final isBbraZI4 = opQ.eq(Const(ParticleOpcodes.bbraZImm4, width: 8));
    final isBbraNI4 = opQ.eq(Const(ParticleOpcodes.bbraNImm4, width: 8));
    final isBbraPI4 = opQ.eq(Const(ParticleOpcodes.bbraPImm4, width: 8));
    final isBbraNZI4 = opQ.eq(Const(ParticleOpcodes.bbraNZImm4, width: 8));
    final isBbraZI8 = opQ.eq(Const(ParticleOpcodes.bbraZImm8, width: 8));
    final isBbraNI8 = opQ.eq(Const(ParticleOpcodes.bbraNImm8, width: 8));
    final isBbraPI8 = opQ.eq(Const(ParticleOpcodes.bbraPImm8, width: 8));
    final isBbraNZI8 = opQ.eq(Const(ParticleOpcodes.bbraNZImm8, width: 8));
    final isBraZDisp16 = opQ.eq(Const(ParticleOpcodes.braZDisp16, width: 8));
    final isBraNZDisp16 = opQ.eq(Const(ParticleOpcodes.braNZDisp16, width: 8));
    final isBraNDisp16 = opQ.eq(Const(ParticleOpcodes.braNDisp16, width: 8));
    final isBraPDisp16 = opQ.eq(Const(ParticleOpcodes.braPDisp16, width: 8));
    final isBraDisp16 = opQ.eq(Const(ParticleOpcodes.braDisp16, width: 8));
    final isRjumpDisp16 = opQ.eq(Const(ParticleOpcodes.rjumpDisp16, width: 8));
    final isBeqDisp16 = opQ.eq(Const(ParticleOpcodes.beqDisp16, width: 8));
    final isBneDisp16 = opQ.eq(Const(ParticleOpcodes.bneDisp16, width: 8));
    final isBranchReg = opQ.eq(Const(ParticleOpcodes.branch, width: 8));
    final isJtbl = opQ.eq(Const(ParticleOpcodes.jtbl, width: 8));
    final isCondBrR = isFbraZR | isFbraNR | isFbraPR | isBbraZR | isBbraNR | isBbraPR;
    final isCondBrI4 = isFbraZI4 | isFbraNI4 | isFbraPI4 | isFbraNZI4 |
        isBbraZI4 | isBbraNI4 | isBbraPI4 | isBbraNZI4;
    final isCondBrI8 = isFbraZI8 | isFbraNI8 | isFbraPI8 | isFbraNZI8 |
        isBbraZI8 | isBbraNI8 | isBbraPI8 | isBbraNZI8;
    final isDisp16Br = isBraDisp16 | isRjumpDisp16 | isBraZDisp16 | isBraNZDisp16 |
        isBraNDisp16 | isBraPDisp16 | isBeqDisp16 | isBneDisp16;
    final isBrBack = isBbra | isBbraZR | isBbraNR | isBbraPR |
        isBbraZI4 | isBbraNI4 | isBbraPI4 | isBbraNZI4 |
        isBbraZI8 | isBbraNI8 | isBbraPI8 | isBbraNZI8;
    final isLdi = opQ.eq(Const(ParticleOpcodes.ldi, width: 8));
    final isLdis = opQ.eq(Const(ParticleOpcodes.ldis, width: 8));
    final isBextrImm = opQ.eq(Const(ParticleOpcodes.bextrImm, width: 8));
    final isTwoWordOp = isLdi | isLdis | isLea | isBextrImm | isDisp16Br;
    final isSlt = opQ.eq(Const(ParticleOpcodes.slt, width: 8));
    final isSslt = opQ.eq(Const(ParticleOpcodes.sslt, width: 8));
    final isSeq = opQ.eq(Const(ParticleOpcodes.seq, width: 8));
    final isSne = opQ.eq(Const(ParticleOpcodes.sne, width: 8));
    final isSle = opQ.eq(Const(ParticleOpcodes.sle, width: 8));
    final isSsle = opQ.eq(Const(ParticleOpcodes.ssle, width: 8));
    final isSltI4 = opQ.eq(Const(ParticleOpcodes.sltImm4, width: 8));
    final isSsltI4 = opQ.eq(Const(ParticleOpcodes.ssltImm4, width: 8));
    final isSltNegI4 = opQ.eq(Const(ParticleOpcodes.sltNegImm4, width: 8));
    final isSsltNegI4 = opQ.eq(Const(ParticleOpcodes.ssltNegImm4, width: 8));
    final isSltR14I8 = opQ.eq(Const(ParticleOpcodes.sltR14Imm8, width: 8));
    final isSsltR14I8 = opQ.eq(Const(ParticleOpcodes.ssltR14Imm8, width: 8));
    final isSltR14NegI8 = opQ.eq(Const(ParticleOpcodes.sltR14NegImm8, width: 8));
    final isSsltR14NegI8 = opQ.eq(Const(ParticleOpcodes.ssltR14NegImm8, width: 8));
    final isCmpR14 = isSltR14I8 | isSsltR14I8 | isSltR14NegI8 | isSsltR14NegI8;
    final isCmpNegImm = isSltNegI4 | isSsltNegI4 | isSltR14NegI8 | isSsltR14NegI8;
    final isCmpAny = isSlt | isSslt | isSeq | isSne | isSle | isSsle |
        isSltI4 | isSsltI4 | isSltNegI4 | isSsltNegI4 | isCmpR14;
    // Memory opcodes: base + pre/post inc/dec for 8/16/32-bit loads & stores.
    final opHi = opQ.getRange(4, 8);
    final opLo = opQ.getRange(0, 4);
    final isMem8 = opHi.eq(Const(0x1, width: 4));
    final isMem16 = opHi.eq(Const(0x2, width: 4));
    final isMem32 = opHi.eq(Const(0x3, width: 4));
    final isMemRange = isMem8 | isMem16 | isMem32;
    final isMemLd = isMemRange & opLo.lt(Const(5, width: 4));
    final isMemSt = isMemRange & opLo.gte(Const(5, width: 4)) & opLo.lte(Const(9, width: 4));
    final isMemAny = isMemLd | isMemSt;
    final isMemPreInc = isMemRange & (opLo.eq(Const(1, width: 4)) | opLo.eq(Const(6, width: 4)));
    final isMemPostInc = isMemRange & (opLo.eq(Const(2, width: 4)) | opLo.eq(Const(7, width: 4)));
    final isMemPreDec = isMemRange & (opLo.eq(Const(3, width: 4)) | opLo.eq(Const(8, width: 4)));
    final isMemPostDec = isMemRange & (opLo.eq(Const(4, width: 4)) | opLo.eq(Const(9, width: 4)));
    final isMemPre = isMemPreInc | isMemPreDec;
    final isMemDec = isMemPreDec | isMemPostDec;
    final isMemModPtr = isMemPreInc | isMemPostInc | isMemPreDec | isMemPostDec;
    final memSize = mux<Logic>(
      isMem32,
      Const(2, width: 2),
      mux<Logic>(isMem16, Const(1, width: 2), Const(0, width: 2)),
    );
    final isJmp = opQ.eq(Const(ParticleOpcodes.jmp, width: 8));
    final isRjump = opQ.eq(Const(ParticleOpcodes.rjump, width: 8));
    final isJmpAny = isJmp | isRjump | isRjumpDisp16 | isBranchReg | isJtbl;
    final isSext8 = opQ.eq(Const(ParticleOpcodes.sext8, width: 8));
    final isSext16 = opQ.eq(Const(ParticleOpcodes.sext16, width: 8));
    final isRev32 = opQ.eq(Const(ParticleOpcodes.rev32, width: 8));
    final isBextr = opQ.eq(Const(ParticleOpcodes.bextr, width: 8));
    final isClz = opQ.eq(Const(ParticleOpcodes.clz, width: 8));
    final isBset = opQ.eq(Const(ParticleOpcodes.bset, width: 8));
    final isBclr = opQ.eq(Const(ParticleOpcodes.bclr, width: 8));
    final isBinv = opQ.eq(Const(ParticleOpcodes.binv, width: 8));
    final isBget = opQ.eq(Const(ParticleOpcodes.bget, width: 8));
    final isBsetI4 = opQ.eq(Const(ParticleOpcodes.bsetImm4, width: 8));
    final isBclrI4 = opQ.eq(Const(ParticleOpcodes.bclrImm4, width: 8));
    final isBinvI4 = opQ.eq(Const(ParticleOpcodes.binvImm4, width: 8));
    final isBgetI4 = opQ.eq(Const(ParticleOpcodes.bgetImm4, width: 8));
    final isBitImm4 = isBsetI4 | isBclrI4 | isBinvI4 | isBgetI4;
    final isBitAny = isBset | isBclr | isBinv | isBget | isBitImm4;
    final isLinkOp = isJmp | isRjump | isRjumpDisp16;
    final isMiscUnary = isSext8 | isSext16 | isRev32 | isBitAny | isLinkOp |
        isPush4 | isPush8 | isLea | isBextr | isBextrImm | isClz;
    final isHalt = opQ.eq(Const(ParticleOpcodes.haltOp, width: 8));
    final isEi = opQ.eq(Const(ParticleOpcodes.ei, width: 8));
    final isDi = opQ.eq(Const(ParticleOpcodes.di, width: 8));
    final isWait = opQ.eq(Const(ParticleOpcodes.waitOp, width: 8));
    final isReti = opQ.eq(Const(ParticleOpcodes.reti, width: 8));
    final isTrapR = opQ.eq(Const(ParticleOpcodes.trapR, width: 8));
    final isTrapI4 = opQ.eq(Const(ParticleOpcodes.trapImm4, width: 8));
    final isTrapAny = isTrapR | isTrapI4;
    final isCpuinfo = opQ.eq(Const(ParticleOpcodes.cpuinfo, width: 8));
    final isTas = opQ.eq(Const(ParticleOpcodes.tas, width: 8));
    final isXchg = opQ.eq(Const(ParticleOpcodes.xchg, width: 8));
    final isXchgAll = opQ.eq(Const(ParticleOpcodes.xchgAll, width: 8));
    final isXchgMost = opQ.eq(Const(ParticleOpcodes.xchgMost, width: 8));
    final isFifoR = opQ.eq(Const(ParticleOpcodes.fifoR, width: 8));
    final isFifoW = opQ.eq(Const(ParticleOpcodes.fifoW, width: 8));
    final isFifoStat = opQ.eq(Const(ParticleOpcodes.fifoStat, width: 8));
    final isFifoTryR = opQ.eq(Const(ParticleOpcodes.fifoTryR, width: 8));
    final isFifoTryW = opQ.eq(Const(ParticleOpcodes.fifoTryW, width: 8));
    final isMbox = opQ.eq(Const(ParticleOpcodes.mbox, width: 8));
    final isMboxR = opQ.eq(Const(ParticleOpcodes.mboxR, width: 8));
    final isMboxAny = isMbox | isMboxR;

    final imm4Z = rlQ.zeroExtend(32);
    final imm8Z = imm8Q.zeroExtend(32);
    final imm4Neg = Const(0, width: 32) - imm4Z;
    final imm8Neg = Const(0, width: 32) - imm8Z;

    final useSub = isSub | isSubI4 | isNeg | isCmpAny;
    final useImm4B = isAddI4 | isSubI4 | isAndI4 | isOrI4 | isXorI4 | isSltI4 | isSsltI4;
    // For *.I4 instructions, rl is the 4-bit immediate and rr is both the
    // source register and the destination register. For SUB and comparisons,
    // Particle computes Rr - Rl (so opA = rr, opB = rl).
    // For sltNegImm4/ssltNegImm4/sltR14*/ssltR14*, operand B is the imm4/imm8
    // (or negative imm) and operand A is rr (or R14 for R14 forms).
    final swapForSub = useImm4B | isSltNegI4 | isSsltNegI4 | isSub | (isCmpAny & ~isCmpR14);
    final opA = mux<Logic>(isNeg, Const(0, width: 32), mux<Logic>(swapForSub, regBQ, regAQ));
    final cmpImmVal = mux<Logic>(
      isCmpR14,
      mux<Logic>(isCmpNegImm, imm8Neg, imm8Z),
      mux<Logic>(isCmpNegImm, imm4Neg, imm4Z),
    );
    final rawB = mux<Logic>(
      useImm4B | isSltNegI4 | isSsltNegI4 | isCmpR14,
      cmpImmVal,
      mux<Logic>(isSub | isCmpAny, regAQ, regBQ),
    );
    final opB = mux<Logic>(useSub, ~rawB, rawB);
    final cin = useSub;

    // Pre-registered operand/control FFs (captured during DECODE/RF_B so ZERO
    // opcode decode sits in front of rawBQ, opAQ/opBQ, KsSplit32Pipe, or nextPcQ!).
    final decUseImm4BQ = Logic(name: 'decUseImm4BQ');
    final useSubQ = Logic(name: 'useSubQ');
    final useImm4BQ = Logic(name: 'useImm4BQ');
    final swapForSubQ = Logic(name: 'swapForSubQ');
    final isSubCmpQ = Logic(name: 'isSubCmpQ');
    final isNegQ = Logic(name: 'isNegQ');
    final opAQ = Logic(name: 'opAQ', width: 32);
    final opBQ = Logic(name: 'opBQ', width: 32);
    final cinQ = Logic(name: 'cinQ');
    final brBQ = Logic(name: 'brBQ', width: pcWidth);
    final brTakenQ = Logic(name: 'brTakenQ');
    final isBbraQ = Logic(name: 'isBbraQ');
    final cmpOpQ = Logic(name: 'cmpOpQ', width: 3); // 0=LTU,1=LTS,2=EQ,3=NE,4=LEU,5=LES
    final isCmpQ = Logic(name: 'isCmpQ');
    final isTwoWordQ = Logic(name: 'isTwoWordQ');
    final isJmpAbsQ = Logic(name: 'isJmpAbsQ');
    final isMiscQ = Logic(name: 'isMiscQ');
    final miscResQ = Logic(name: 'miscResQ', width: 32);
    final miscValQ = Logic(name: 'miscValQ', width: 32);
    final miscAuxQ = Logic(name: 'miscAuxQ', width: 32);
    final miscSelQ = Logic(name: 'miscSelQ', width: 4); // 0=SEXT8,1=SEXT16,2=REV32,3=BIT,4=LINK2,5=LINK4,6=PUSH4,7=PUSH8,8=LEA,9=BEXTR,10=CLZ
    final bitIdxQ = Logic(name: 'bitIdxQ', width: 5);
    final bitOpQ = Logic(name: 'bitOpQ', width: 2); // 0=SET,1=CLR,2=INV,3=GET
    final cmpSignedDiffQ = Logic(name: 'cmpSignedDiffQ');
    final cmpASignQ = Logic(name: 'cmpASignQ');
    final cmpImmKindQ = Logic(name: 'cmpImmKindQ', width: 2); // 0=reg,1=imm4Neg,2=imm8Z,3=imm8Neg
    // Pure-FF data memory request state.
    final isMemQ = Logic(name: 'isMemQ');
    final isMemLdQ = Logic(name: 'isMemLdQ');
    final isMemStQ = Logic(name: 'isMemStQ');
    final isTasQ = Logic(name: 'isTasQ');
    final isEiQ = Logic(name: 'isEiQ');
    final isDiQ = Logic(name: 'isDiQ');
    final isWaitQ = Logic(name: 'isWaitQ');
    final isRetiQ = Logic(name: 'isRetiQ');
    final isTrapQ = Logic(name: 'isTrapQ');
    final trapVecQ = Logic(name: 'trapVecQ', width: 4);
    final isFifoRQ = Logic(name: 'isFifoRQ');
    final isFifoWQ = Logic(name: 'isFifoWQ');
    final isFifoTryRQ = Logic(name: 'isFifoTryRQ');
    final isFifoTryWQ = Logic(name: 'isFifoTryWQ');
    final isFifoStatQ = Logic(name: 'isFifoStatQ');
    final isMboxQ = Logic(name: 'isMboxQ');
    final isCpuinfoQ = Logic(name: 'isCpuinfoQ');
    final cpuinfoResQ = Logic(name: 'cpuinfoResQ', width: 32);
    final isXchgOpQ = Logic(name: 'isXchgOpQ');
    final isXchgAllOpQ = Logic(name: 'isXchgAllOpQ');
    final isXchgMostOpQ = Logic(name: 'isXchgMostOpQ');
    final isMemPreQ = Logic(name: 'isMemPreQ');
    final isMemDecQ = Logic(name: 'isMemDecQ');
    final isMemModPtrQ = Logic(name: 'isMemModPtrQ');
    final memPtrNextQ = Logic(name: 'memPtrNextQ', width: 32);
    final memPtrWbQ = Logic(name: 'memPtrWbQ');
    final memSizeQ = Logic(name: 'memSizeQ', width: 2);
    final memWaitQ = Logic(name: 'memWaitQ');
    final memIssuedQ = Logic(name: 'memIssuedQ');
    final memDataQ = Logic(name: 'memDataQ', width: 32);
    final dmemReQ = Logic(name: 'dmemReQ');
    final dmemWeQ = Logic(name: 'dmemWeQ');
    final dmemAddrQ = Logic(name: 'dmemAddrQ', width: dmemAddrWidth);
    final dmemWDataQ = Logic(name: 'dmemWDataQ', width: 32);
    final dmemWMaskQ = Logic(name: 'dmemWMaskQ', width: 32);
    final memByteOffQ = Logic(name: 'memByteOffQ', width: 2);

    final imm4ZQ = Logic(name: 'imm4ZQ', width: 32);
    final imm8ZQ = Logic(name: 'imm8ZQ', width: 32);
    final imm4NegQ = Logic(name: 'imm4NegQ', width: 32);
    final imm8NegQ = Logic(name: 'imm8NegQ', width: 32);
    // Pure-FF ALU operand muxes (zero opQ decode!).
    final execOpA = mux<Logic>(isNegQ, Const(0, width: 32), mux<Logic>(swapForSubQ, regBQ, regAQ));
    final execCmpImm = mux<Logic>(
      cmpImmKindQ[1],
      mux<Logic>(cmpImmKindQ[0], imm8NegQ, imm8ZQ),
      mux<Logic>(cmpImmKindQ[0], imm4NegQ, imm4ZQ),
    );
    final execRawB = mux<Logic>(
      useImm4BQ | cmpImmKindQ.or(),
      execCmpImm,
      mux<Logic>(isSubCmpQ, regAQ, regBQ),
    );
    final execOpB = mux<Logic>(useSubQ, ~execRawB, execRawB);
    final execCin = useSubQ;

    // Balanced 2-stage 16+16 Kogge-Stone adder (pure FF inputs opAQ/opBQ/cinQ).
    final ks = KsSplit32Pipe(
      clk: clk,
      reset: reset,
      a: opAQ,
      b: opBQ,
      cin: cinQ,
    );

    // Balanced 2-stage barrel shifter/rotator.
    final isShiftAny = isShl | isShr | isSar | isRol | isRor |
        isShlI4 | isShrI4 | isSarI4 | isRolI4 | isRorI4;
    final shImm = isShlI4 | isShrI4 | isSarI4 | isRolI4 | isRorI4;
    final shamt = mux<Logic>(
      shImm,
      [Const(0), rlQ].concat(),
      regBQ.getRange(0, 5),
    );
    Logic shOp = Const(0, width: 3);
    shOp = mux<Logic>(isShr | isShrI4, Const(1, width: 3), shOp);
    shOp = mux<Logic>(isSar | isSarI4, Const(2, width: 3), shOp);
    shOp = mux<Logic>(isRor | isRorI4, Const(3, width: 3), shOp);
    shOp = mux<Logic>(isRol | isRolI4, Const(4, width: 3), shOp);
    // Pre-registered shift controls (captured during RF_B so ZERO opcode
    // decode sits in front of ShiftSplit32Pipe!).
    final shOpQ = Logic(name: 'shOpQ', width: 3);
    final shamtQ = Logic(name: 'shamtQ', width: 5);
    final shDataQ = Logic(name: 'shDataQ', width: 32);
    final sh = ShiftSplit32Pipe(
      clk: clk,
      reset: reset,
      validIn: stateQ.eq(Const(5, width: 3)) & isShiftAny,
      data: shDataQ,
      shamt: shamtQ,
      op: shOpQ,
    );

    // Pre-registered simpleRes selects & mul operands (captured in RF_B so
    // ZERO opcode decode sits in front of resQ or MulSplit64!).
    // simpleSelQ: 0=regA, 1=imm4Z, 2=imm8Z, 3=imm4Neg, 4=imm8Neg,
    //             5=AND, 6=OR, 7=XOR, 8=NOT, 9=NEZ, 10=LDI/LDIS.
    final simpleSelQ = Logic(name: 'simpleSelQ', width: 4);
    final rawBQ = Logic(name: 'rawBQ', width: 32);
    final ldiValQ = Logic(name: 'ldiValQ', width: 32);
    final mulAQ = Logic(name: 'mulAQ', width: 33);
    final mulBQ = Logic(name: 'mulBQ', width: 33);
    final mulHighQ = Logic(name: 'mulHighQ');
    final isMulQ = Logic(name: 'isMulQ');
    final mulWaitQ = Logic(name: 'mulWaitQ');
    final divAQ = Logic(name: 'divAQ', width: 32);
    final divBQ = Logic(name: 'divBQ', width: 32);
    final divSignedQ = Logic(name: 'divSignedQ');
    final divRemQ = Logic(name: 'divRemQ');
    final isDivQ = Logic(name: 'isDivQ');
    final divWaitQ = Logic(name: 'divWaitQ');
    final useKsQ = Logic(name: 'useKsQ');
    final isShiftQ = Logic(name: 'isShiftQ');
    final writesAnyQ = Logic(name: 'writesAnyQ');
    final dstRegQ = Logic(name: 'dstRegQ', width: 4);
    final isHaltQ = Logic(name: 'isHaltQ');

    Logic simpleSel = Const(0, width: 4);
    simpleSel = mux<Logic>(isImm4, Const(1, width: 4), simpleSel);
    simpleSel = mux<Logic>(isImm8, Const(2, width: 4), simpleSel);
    simpleSel = mux<Logic>(isNegImm4, Const(3, width: 4), simpleSel);
    simpleSel = mux<Logic>(isNegImm8, Const(4, width: 4), simpleSel);
    simpleSel = mux<Logic>(isAnd | isAndI4, Const(5, width: 4), simpleSel);
    simpleSel = mux<Logic>(isOr | isOrI4, Const(6, width: 4), simpleSel);
    simpleSel = mux<Logic>(isXor | isXorI4, Const(7, width: 4), simpleSel);
    simpleSel = mux<Logic>(isNot, Const(8, width: 4), simpleSel);
    simpleSel = mux<Logic>(isNez, Const(9, width: 4), simpleSel);
    simpleSel = mux<Logic>(isLdi | isLdis, Const(10, width: 4), simpleSel);

    // Flat 2-level select from registered simpleSelQ (zero opQ decode!).
    final simpleRes = mux<Logic>(
      simpleSelQ[3],
      mux<Logic>(
        simpleSelQ[1],
        ldiValQ,
        mux<Logic>(simpleSelQ[0], regAQ.or().zeroExtend(32), ~regAQ),
      ),
      mux<Logic>(
        simpleSelQ[2],
        mux<Logic>(
          simpleSelQ[1],
          mux<Logic>(simpleSelQ[0], regAQ ^ rawBQ, regAQ | rawBQ),
          mux<Logic>(simpleSelQ[0], regAQ & rawBQ, imm8NegQ),
        ),
        mux<Logic>(
          simpleSelQ[1],
          mux<Logic>(simpleSelQ[0], imm4NegQ, imm8ZQ),
          mux<Logic>(simpleSelQ[0], imm4ZQ, regAQ),
        ),
      ),
    );

    final mulAVal = mux<Logic>(isMulImm4, rf.rDataB, rf.rDataA);
    final mulBVal = mux<Logic>(isMulImm4, imm4Z, rf.rDataB);
    final mulA33 = [mux<Logic>(isMulASigned, mulAVal[31], Const(0)), mulAVal].concat();
    final mulB33 = [mux<Logic>(isMulBSigned, mulBVal[31], Const(0)), mulBVal].concat();
    final mul = MulSplit64(
      clk: clk,
      reset: reset,
      start: stateQ.eq(Const(5, width: 3)) & isMulQ,
      a33: mulAQ,
      b33: mulBQ,
      wantHigh: mulHighQ,
    );

    // Clean-sheet 16+16 split Kogge-Stone divider (<= 1.0 ns, zero impact
    // on non-divide paths).
    final divider = DivSplit32(
      clk: clk,
      reset: reset,
      start: stateQ.eq(Const(5, width: 3)) & isDivQ,
      isSigned: divSignedQ,
      dividend: divAQ,
      divisor: divBQ,
    );

    final useKs = isAdd | isAddI4 | isSub | isSubI4 | isNeg;
    final simpleWrites = isLdReg | isImm4 | isImm8 | isNegImm4 | isNegImm8 |
        isLdi | isLdis |
        isAnd | isAndI4 | isOr | isOrI4 | isXor | isXorI4 | isNot | isNez;

    // Registered branch target: pure FF brBQ (no xor2, opQ, or adder in front!).
    // JTBL shifts only by 0, 1, 2, or 3 (a tiny 4:1 mux; +2 is handled on brAdd.a!).
    // In Particle ISA, JTBL Rr, stride: Rr = rf.rDataB, stride = rlQ[1:0].
    final jtblShift = mux<Logic>(
      rlQ[1],
      mux<Logic>(
        rlQ[0],
        [rf.rDataB.getRange(0, pcWidth - 4), Const(0, width: 4)].concat(),
        [rf.rDataB.getRange(0, pcWidth - 3), Const(0, width: 3)].concat(),
      ),
      mux<Logic>(
        rlQ[0],
        [rf.rDataB.getRange(0, pcWidth - 2), Const(0, width: 2)].concat(),
        [rf.rDataB.getRange(0, pcWidth - 1), Const(0)].concat(),
      ),
    );
    final disp16Hw = hw1Q.signExtend(pcWidth);
    final disp16Bytes = [disp16Hw.getRange(0, pcWidth - 1), Const(0)].concat();
    // Pre-registered branch-offset selector (captured in DECODE to cut opQ off brBQ!).
    final brOffSelQ = Logic(name: 'brOffSelQ', width: 3); // 0=imm8,1=rl4,2=disp16,3=rB<<1,4=lea,5=jtbl,6=rA<<1
    final brBackDecQ = Logic(name: 'brBackDecQ');
    Logic brOffSelNext = Const(0, width: 3);
    brOffSelNext = mux<Logic>(isCondBrI4, Const(1, width: 3), brOffSelNext);
    brOffSelNext = mux<Logic>(isDisp16Br, Const(2, width: 3), brOffSelNext);
    brOffSelNext = mux<Logic>(isRjump | isBranchReg, Const(3, width: 3), brOffSelNext);
    brOffSelNext = mux<Logic>(isLea, Const(4, width: 3), brOffSelNext);
    brOffSelNext = mux<Logic>(isJtbl, Const(5, width: 3), brOffSelNext);
    brOffSelNext = mux<Logic>(isCondBrR, Const(6, width: 3), brOffSelNext);

    final brOff = mux<Logic>(
      brOffSelQ[2],
      mux<Logic>(
        brOffSelQ[1],
        [rf.rDataA.getRange(0, pcWidth - 1), Const(0)].concat(),
        mux<Logic>(brOffSelQ[0], jtblShift, hw1Q.signExtend(pcWidth)),
      ),
      mux<Logic>(
        brOffSelQ[1],
        mux<Logic>(brOffSelQ[0], [rf.rDataB.getRange(0, pcWidth - 1), Const(0)].concat(), disp16Bytes),
        mux<Logic>(brOffSelQ[0], [rlQ, Const(0)].concat().zeroExtend(pcWidth), [imm8Q, Const(0)].concat().zeroExtend(pcWidth)),
      ),
    );
    final brBNext = mux<Logic>(brBackDecQ, ~brOff, brOff);
    final pcPlus2Pre = pcQ + Const(2, width: pcWidth);
    final pcPlus4 = pcQ + Const(4, width: pcWidth);
    final isJtblQ = Logic(name: 'isJtblQ');
    final isLeaQ = Logic(name: 'isLeaQ');
    // Match pasm/psim:
    //   FBRA/BBRA/RJUMP/disp16/LEA: PC +/- offset
    //   JTBL: PC + 2 + offset
    // Pre-registered in RF_B (brBaseAQ) so br_ks_pipe sees a pure FF input!
    final brBaseAQ = Logic(name: 'brBaseAQ', width: pcWidth);
    final brAdd = KsSplit32Pipe(
      clk: clk,
      reset: reset,
      a: brBaseAQ,
      b: brBQ,
      cin: isBbraQ,
      name: 'br_ks_pipe',
    );
    // Condition evaluated cleanly off RF read data in RF_B:
    //   reg-cond/imm4/disp16 cond branches test rf.rDataB (rr)
    //   imm8 cond branches test rf.rDataA (R14)
    final condVal = mux<Logic>(isCondBrI8, rf.rDataA, rf.rDataB);
    final cvZero = ~condVal.or();
    final cvNeg = condVal[31];
    final cvPos = ~cvZero & ~cvNeg;
    final cvEq = rf.rDataA.eq(rf.rDataB);
    final brCondHit = (isFbraZR | isBbraZR | isFbraZI4 | isBbraZI4 | isFbraZI8 | isBbraZI8 | isBraZDisp16) & cvZero |
        (isFbraNR | isBbraNR | isFbraNI4 | isBbraNI4 | isFbraNI8 | isBbraNI8 | isBraNDisp16) & cvNeg |
        (isFbraPR | isBbraPR | isFbraPI4 | isBbraPI4 | isFbraPI8 | isBbraPI8 | isBraPDisp16) & cvPos |
        (isFbraNZI4 | isBbraNZI4 | isFbraNZI8 | isBbraNZI8 | isBraNZDisp16) & ~cvZero |
        isBeqDisp16 & cvEq |
        isBneDisp16 & ~cvEq;
    final brTakenNext = isFbra | isBbra | isBraDisp16 | isRjump | isRjumpDisp16 | isBranchReg | isJtbl | brCondHit;

    // Comparison result derived cleanly from registered KS outputs (pure FFs!).
    final cmpLtu = ~ks.carry;
    final cmpLts = mux<Logic>(cmpSignedDiffQ, cmpASignQ, cmpLtu);
    final cmpEq = ks.zero;
    final cmpNe = ~ks.zero;
    final cmpLeu = cmpLtu | cmpEq;
    final cmpLes = cmpLts | cmpEq;
    Logic cmpBit = cmpLtu;
    cmpBit = mux<Logic>(cmpOpQ.eq(Const(1, width: 3)), cmpLts, cmpBit);
    cmpBit = mux<Logic>(cmpOpQ.eq(Const(2, width: 3)), cmpEq, cmpBit);
    cmpBit = mux<Logic>(cmpOpQ.eq(Const(3, width: 3)), cmpNe, cmpBit);
    cmpBit = mux<Logic>(cmpOpQ.eq(Const(4, width: 3)), cmpLeu, cmpBit);
    cmpBit = mux<Logic>(cmpOpQ.eq(Const(5, width: 3)), cmpLes, cmpBit);
    Logic cmpOpNext = Const(0, width: 3);
    cmpOpNext = mux<Logic>(isSslt | isSsltI4, Const(1, width: 3), cmpOpNext);
    cmpOpNext = mux<Logic>(isSeq, Const(2, width: 3), cmpOpNext);
    cmpOpNext = mux<Logic>(isSne, Const(3, width: 3), cmpOpNext);
    cmpOpNext = mux<Logic>(isSle, Const(4, width: 3), cmpOpNext);
    cmpOpNext = mux<Logic>(isSsle, Const(5, width: 3), cmpOpNext);

    // Byte-reverse, bit ops, PUSH4/8, LEA, BEXTR/BEXTR.I, and CLZ.
    final rev32Val = [
      miscValQ.getRange(0, 8),
      miscValQ.getRange(8, 16),
      miscValQ.getRange(16, 24),
      miscValQ.getRange(24, 32),
    ].concat();
    final bitMask = [
      for (var i = 31; i >= 0; i--) bitIdxQ.eq(Const(i, width: 5)),
    ].concat();
    final bitGot = (miscValQ & bitMask).or().zeroExtend(32);
    final bitOut = mux<Logic>(
      bitOpQ[1],
      mux<Logic>(bitOpQ[0], bitGot, miscValQ ^ bitMask),
      mux<Logic>(bitOpQ[0], miscValQ & ~bitMask, miscValQ | bitMask),
    );
    final sext8Val = miscValQ.getRange(0, 8).signExtend(32);
    final sext16Val = miscValQ.getRange(0, 16).signExtend(32);
    final pcPlus2 = pcQ + Const(2, width: pcWidth);
    final push4Val = [miscValQ.getRange(0, 28), imm4ZQ.getRange(0, 4)].concat();
    final push8Val = [miscValQ.getRange(0, 24), imm8ZQ.getRange(0, 8)].concat();
    // BEXTR / BEXTR.I split across EXEC -> WAIT_EX (zero extra cycles!):
    //   Stage 1 (EXEC): shift right by pos, compute len mask & top-bit index.
    //   Stage 2 (WAIT_EX): apply mask & optional sign-extend into miscResQ.
    final bxShiftedQ = Logic(name: 'bxShiftedQ', width: 32);
    final bxMaskQ = Logic(name: 'bxMaskQ', width: 32);
    final bxFullQ = Logic(name: 'bxFullQ');
    final bxSgnQ = Logic(name: 'bxSgnQ');
    final bxTopIdxQ = Logic(name: 'bxTopIdxQ', width: 5);
    final isBextrQ = Logic(name: 'isBextrQ');

    final bxPos = miscAuxQ.getRange(0, 5);
    final bxLen = miscAuxQ.getRange(5, 10);
    final bxSgn = miscAuxQ[15];
    final bxShifted = miscValQ >>> bxPos;
    final bxMask = (Const(1, width: 32) << bxLen) - Const(1, width: 32);
    final bxFull = bxLen.eq(Const(0, width: 5));
    final bxTopIdx = mux<Logic>(bxFull, Const(31, width: 5), bxLen - Const(1, width: 5));
    // Stage 2 (runs in WAIT_EX on pure FFs!). Len == 0 gives 0 per Particle ISA.
    final bxMasked = mux<Logic>(bxFullQ, Const(0, width: 32), bxShiftedQ & bxMaskQ);
    final bxSignBit = (bxShiftedQ >> bxTopIdxQ)[0];
    final bxNegFill = mux<Logic>(bxFullQ, Const(0, width: 32), ~bxMaskQ);
    final bextrStage2 = mux<Logic>(bxSgnQ & bxSignBit & ~bxFullQ, bxMasked | bxNegFill, bxMasked);
    // CLZ (32-bit leading zero count).
    Logic clzVal = Const(32, width: 32);
    for (var i = 0; i < 32; i++) {
      clzVal = mux<Logic>(miscValQ[i], Const(31 - i, width: 32), clzVal);
    }
    Logic miscOut = sext8Val;
    miscOut = mux<Logic>(miscSelQ.eq(Const(1, width: 4)), sext16Val, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(2, width: 4)), rev32Val, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(3, width: 4)), bitOut, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(4, width: 4)), pcPlus2, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(5, width: 4)), pcPlus4, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(6, width: 4)), push4Val, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(7, width: 4)), push8Val, miscOut);
    miscOut = mux<Logic>(miscSelQ.eq(Const(10, width: 4)), clzVal, miscOut);
    Logic miscSelNext = Const(0, width: 4);
    miscSelNext = mux<Logic>(isSext16, Const(1, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isRev32, Const(2, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isBitAny, Const(3, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isJmp | isRjump, Const(4, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isRjumpDisp16, Const(5, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isPush4, Const(6, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isPush8, Const(7, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isLea, Const(8, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isBextr | isBextrImm, Const(9, width: 4), miscSelNext);
    miscSelNext = mux<Logic>(isClz, Const(10, width: 4), miscSelNext);
    Logic bitOpNext = Const(0, width: 2);
    bitOpNext = mux<Logic>(isBclr | isBclrI4, Const(1, width: 2), bitOpNext);
    bitOpNext = mux<Logic>(isBinv | isBinvI4, Const(2, width: 2), bitOpNext);
    bitOpNext = mux<Logic>(isBget | isBgetI4, Const(3, width: 2), bitOpNext);

    // Writeback for TAS goes to rlQ (the data register in TAS (Rr), Rl).
    // CPUINFO Rr, Imm4 constant lookup.
    final cpuinfoVal = mux<Logic>(
      rlQ.eq(Const(ParticleCpuInfo.id, width: 4)),
      Const(ParticleCpuInfo.idValue, width: 32),
      mux<Logic>(
        rlQ.eq(Const(ParticleCpuInfo.version, width: 4)),
        Const(ParticleCpuInfo.versionValue, width: 32),
        mux<Logic>(
          rlQ.eq(Const(ParticleCpuInfo.coreId, width: 4)),
          Const(coreId, width: 32),
          mux<Logic>(
            rlQ.eq(Const(ParticleCpuInfo.tcmBytes, width: 4)),
            Const(tcmBytes, width: 32),
            mux<Logic>(
              rlQ.eq(Const(ParticleCpuInfo.clockKhz, width: 4)),
              Const(50000, width: 32),
              mux<Logic>(
                rlQ.eq(Const(ParticleCpuInfo.counts, width: 4)),
                Const(0x0804, width: 32),
                mux<Logic>(
                  rlQ.eq(Const(ParticleCpuInfo.caps0, width: 4)),
                  Const(0x01FF, width: 32),
                  Const(0, width: 32),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final trapTarget = Const(trapBase, width: pcWidth) +
        (trapVecQ.zeroExtend(pcWidth) * Const(trapStrideBytes, width: pcWidth));

    // Write destination register: R14 for imm8/negImm8/push8/sltR14*/fifoTryW,
    // rlQ for link/LEA/LDI/LDIS/TAS, else rrQ.
    final dstReg = mux<Logic>(
      isLinkOp | isLea | isLdi | isLdis | isTas,
      rlQ,
      mux<Logic>(
        isImm8 | isNegImm8 | isPush8 | isCmpR14 | isFifoTryW,
        Const(14, width: 4),
        rrQ,
      ),
    );

    // Memory step pre-computation (fed straight into idle KsSplit32Pipe for
    // pre/post inc/dec — ZERO ripple-carry adder in ParticleFastCore!).
    final memStepRf = mux<Logic>(
      memSize.eq(Const(2, width: 2)),
      Const(4, width: 32),
      mux<Logic>(memSize.eq(Const(1, width: 2)), Const(2, width: 32), Const(1, width: 32)),
    );
    final memStepBRf = mux<Logic>(isMemDec, ~memStepRf, memStepRf);
    final memKsCntQ = Logic(name: 'memKsCntQ', width: 2);
    // TAS is atomic swap: ptr = rr (regBQ), new data = rl (regAQ).
    final memBaseRf = mux<Logic>(isMemSt | isTas, rf.rDataB, rf.rDataA);
    final memBaseQ = mux<Logic>(isMemStQ | isTasQ, regBQ, regAQ);
    final memStSrcQ = mux<Logic>(isMemModPtrQ & rlQ.eq(rrQ), memPtrNextQ, regAQ);
    final byteLane = mux<Logic>(isMemPreQ, memPtrNextQ, memBaseQ).getRange(0, 2);
    final stDataByte = memStSrcQ.getRange(0, 8).replicate(4);
    final stDataHalf = memStSrcQ.getRange(0, 16).replicate(2);
    final stDataAligned = mux<Logic>(
      memSizeQ.eq(Const(2, width: 2)),
      memStSrcQ,
      mux<Logic>(memSizeQ.eq(Const(1, width: 2)), stDataHalf, stDataByte),
    );
    final stMaskByte = [
      mux<Logic>(byteLane.eq(Const(3, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
      mux<Logic>(byteLane.eq(Const(2, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
      mux<Logic>(byteLane.eq(Const(1, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
      mux<Logic>(byteLane.eq(Const(0, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
    ].concat();
    final stMaskHalf = mux<Logic>(
      byteLane[1],
      Const(0xFFFF0000, width: 32),
      Const(0x0000FFFF, width: 32),
    );
    final stMaskAligned = mux<Logic>(
      memSizeQ.eq(Const(2, width: 2)),
      Const(0xFFFFFFFF, width: 32),
      mux<Logic>(memSizeQ.eq(Const(1, width: 2)), stMaskHalf, stMaskByte),
    );
    // Subword load extract (computed cleanly on registered dRData).
    final ldByte = mux<Logic>(
      memByteOffQ[1],
      mux<Logic>(memByteOffQ[0], dRData.getRange(24, 32), dRData.getRange(16, 24)),
      mux<Logic>(memByteOffQ[0], dRData.getRange(8, 16), dRData.getRange(0, 8)),
    ).zeroExtend(32);
    final ldHalf = mux<Logic>(
      memByteOffQ[1],
      dRData.getRange(16, 32),
      dRData.getRange(0, 16),
    ).zeroExtend(32);
    final ldExtracted = mux<Logic>(
      memSizeQ.eq(Const(2, width: 2)),
      dRData,
      mux<Logic>(memSizeQ.eq(Const(1, width: 2)), ldHalf, ldByte),
    );

    // Clean FSM control.
    Sequential(clk, reset: reset, resetValues: {
      stateQ: Const(0, width: 3),
      pcQ: Const(0x100, width: pcWidth),
      haltedQ: Const(0),
      hw0Q: Const(0, width: 16),
      hw1Q: Const(0, width: 16),
      waitHw1Q: Const(0),
      opQ: Const(0, width: 8),
      rlQ: Const(0, width: 4),
      rrQ: Const(0, width: 4),
      imm8Q: Const(0, width: 8),
      regAQ: Const(0, width: 32),
      regBQ: Const(0, width: 32),
      opAQ: Const(0, width: 32),
      opBQ: Const(0, width: 32),
      cinQ: Const(0),
      decUseImm4BQ: Const(0),
      brOffSelQ: Const(0, width: 3),
      brBackDecQ: Const(0),
      useSubQ: Const(0),
      useImm4BQ: Const(0),
      swapForSubQ: Const(0),
      isSubCmpQ: Const(0),
      isNegQ: Const(0),
      isMemQ: Const(0),
      isMemLdQ: Const(0),
      isMemStQ: Const(0),
      isTasQ: Const(0),
      isEiQ: Const(0),
      isDiQ: Const(0),
      isWaitQ: Const(0),
      isRetiQ: Const(0),
      isTrapQ: Const(0),
      trapVecQ: Const(0, width: 4),
      isFifoRQ: Const(0),
      isFifoWQ: Const(0),
      isFifoTryRQ: Const(0),
      isFifoTryWQ: Const(0),
      isFifoStatQ: Const(0),
      isMboxQ: Const(0),
      isCpuinfoQ: Const(0),
      cpuinfoResQ: Const(0, width: 32),
      isXchgOpQ: Const(0),
      isXchgAllOpQ: Const(0),
      isXchgMostOpQ: Const(0),
      ieQ: Const(0),
      epcQ: Const(0, width: pcWidth),
      waitingQ: Const(0),
      xchgEnQ: Const(0),
      xchgAllQ: Const(0),
      xchgMostQ: Const(0),
      xchgIdxQ: Const(0, width: 4),
      fifoWrEnQ: Const(0),
      fifoWrChanQ: Const(0, width: 2),
      fifoWrDataQ: Const(0, width: 32),
      fifoRdEnQ: Const(0),
      fifoRdChanQ: Const(0, width: 2),
      mboxStrobeQ: Const(0),
      mboxTargetQ: Const(0, width: 8),
      mboxVecQ: Const(0, width: 4),
      mboxPendQ: Const(0),
      mboxPendVecQ: Const(0, width: 4),
      tryrWb2Q: Const(0),
      tryrHitQ: Const(0),
      sysWaitQ: Const(0),
      isMemPreQ: Const(0),
      isMemDecQ: Const(0),
      isMemModPtrQ: Const(0),
      memPtrNextQ: Const(0, width: 32),
      memPtrWbQ: Const(0),
      memSizeQ: Const(0, width: 2),
      memWaitQ: Const(0),
      memIssuedQ: Const(0),
      memKsCntQ: Const(0, width: 2),
      memDataQ: Const(0, width: 32),
      dmemReQ: Const(0),
      dmemWeQ: Const(0),
      dmemAddrQ: Const(0, width: dmemAddrWidth),
      dmemWDataQ: Const(0, width: 32),
      dmemWMaskQ: Const(0, width: 32),
      memByteOffQ: Const(0, width: 2),
      brBQ: Const(0, width: pcWidth),
      brBaseAQ: Const(0, width: pcWidth),
      brTakenQ: Const(0),
      isBbraQ: Const(0),
      cmpOpQ: Const(0, width: 3),
      isCmpQ: Const(0),
      isTwoWordQ: Const(0),
      isJmpAbsQ: Const(0),
      isMiscQ: Const(0),
      miscResQ: Const(0, width: 32),
      miscValQ: Const(0, width: 32),
      miscAuxQ: Const(0, width: 32),
      miscSelQ: Const(0, width: 4),
      bxShiftedQ: Const(0, width: 32),
      bxMaskQ: Const(0, width: 32),
      bxFullQ: Const(0),
      bxSgnQ: Const(0),
      bxTopIdxQ: Const(0, width: 5),
      isBextrQ: Const(0),
      isJtblQ: Const(0),
      isLeaQ: Const(0),
      bitIdxQ: Const(0, width: 5),
      bitOpQ: Const(0, width: 2),
      cmpSignedDiffQ: Const(0),
      cmpASignQ: Const(0),
      cmpImmKindQ: Const(0, width: 2),
      shOpQ: Const(0, width: 3),
      shamtQ: Const(0, width: 5),
      shDataQ: Const(0, width: 32),
      simpleSelQ: Const(0, width: 4),
      rawBQ: Const(0, width: 32),
      imm4ZQ: Const(0, width: 32),
      imm8ZQ: Const(0, width: 32),
      imm4NegQ: Const(0, width: 32),
      imm8NegQ: Const(0, width: 32),
      ldiValQ: Const(0, width: 32),
      mulAQ: Const(0, width: 33),
      mulBQ: Const(0, width: 33),
      mulHighQ: Const(0),
      isMulQ: Const(0),
      mulWaitQ: Const(0),
      divAQ: Const(0, width: 32),
      divBQ: Const(0, width: 32),
      divSignedQ: Const(0),
      divRemQ: Const(0),
      isDivQ: Const(0),
      divWaitQ: Const(0),
      useKsQ: Const(0),
      isShiftQ: Const(0),
      writesAnyQ: Const(0),
      dstRegQ: Const(0, width: 4),
      isHaltQ: Const(0),
      resQ: Const(0, width: 32),
      wbEnQ: Const(0),
      wbAddrQ: Const(0, width: 4),
      wbDataQ: Const(0, width: 32),
      nextPcQ: Const(0x100, width: pcWidth),
      waitExQ: Const(0),
      retireQ: Const(0),
    }, [
      wbEnQ < Const(0),
      retireQ < Const(0),
      dmemReQ < Const(0),
      dmemWeQ < Const(0),
      xchgEnQ < Const(0),
      xchgAllQ < Const(0),
      xchgMostQ < Const(0),
      fifoWrEnQ < Const(0),
      fifoRdEnQ < Const(0),
      mboxStrobeQ < Const(0),
      // Latch incoming MBOX strobe until accepted by FETCH/WAIT.
      If(mInValid, then: [
        mboxPendQ < Const(1),
        mboxPendVecQ < mInVec,
      ]),
      If(~haltedQ, then: [
        Case(stateQ, [
          CaseItem(Const(0, width: 3), [
            // FETCH: honor WAIT sleep or take pending enabled MBOX trap.
            If(waitingQ, then: [
              If(mboxPendQ, then: [
                waitingQ < Const(0),
                If(ieQ, then: [
                  epcQ < pcQ,
                  ieQ < Const(0),
                  mboxPendQ < Const(0),
                  pcQ < Const(trapBase, width: pcWidth) +
                      (mboxPendVecQ.zeroExtend(pcWidth) * Const(trapStrideBytes, width: pcWidth)),
                ]),
              ]),
            ], orElse: [
              If(ieQ & mboxPendQ, then: [
                epcQ < pcQ,
                ieQ < Const(0),
                mboxPendQ < Const(0),
                pcQ < Const(trapBase, width: pcWidth) +
                    (mboxPendVecQ.zeroExtend(pcWidth) * Const(trapStrideBytes, width: pcWidth)),
              ], orElse: [
                stateQ < Const(1, width: 3),
              ]),
            ]),
          ]),
          CaseItem(Const(1, width: 3), [
            // WAIT_IF: capture returned 16-bit halfword (hw0, or hw1 for 2-word).
            If(imemValid, then: [
              If(waitHw1Q, then: [
                hw1Q < imemRData,
                waitHw1Q < Const(0),
                stateQ < Const(3, width: 3),
              ], orElse: [
                hw0Q < imemRData,
                opQ < imemRData.getRange(8, 16),
                // Particle ISA encoding (cpu_core.dart): [7:4] = Rr (dst/target),
                // [3:0] = Rl (src/ptr/link/imm4).
                rrQ < imemRData.getRange(4, 8),
                rlQ < imemRData.getRange(0, 4),
                imm8Q < imemRData.getRange(0, 8),
                stateQ < Const(2, width: 3),
              ]),
            ]),
          ]),
          CaseItem(Const(2, width: 3), [
            // DECODE: D1Decode captures hw0Q; pre-register decUseImm4BQ to cut
            // opQ off rawBQ; if 2-word, fetch hw1 first.
            decUseImm4BQ < useImm4B,
            brOffSelQ < brOffSelNext,
            brBackDecQ < isBrBack,
            If(isTwoWordOp, then: [
              waitHw1Q < Const(1),
              stateQ < Const(0, width: 3),
            ], orElse: [
              stateQ < Const(3, width: 3),
            ]),
          ]),
          CaseItem(Const(3, width: 3), [
            // RF_A: RF reads via flat one-hot mux.
            stateQ < Const(4, width: 3),
          ]),
          CaseItem(Const(4, width: 3), [
            // RF_B: capture operands from pure RF output FFs + pre-register
            // branch offset/flags.
            regAQ < rf.rDataA,
            regBQ < rf.rDataB,
            brBQ < brBNext,
            brBaseAQ < mux<Logic>(isJtbl, pcPlus2Pre, pcQ),
            brTakenQ < brTakenNext,
            isBbraQ < isBrBack,
            cmpOpQ < cmpOpNext,
            isCmpQ < isCmpAny,
            isTwoWordQ < isTwoWordOp,
            isJmpAbsQ < isJmp,
            isMiscQ < isMiscUnary,
            miscValQ < mux<Logic>(
              isPush8 | isBextrImm | isClz,
              rf.rDataA,
              rf.rDataB,
            ),
            miscAuxQ < mux<Logic>(isBextrImm, hw1Q.zeroExtend(32), rf.rDataA),
            miscSelQ < miscSelNext,
            isBextrQ < (isBextr | isBextrImm),
            isJtblQ < isJtbl,
            isLeaQ < isLea,
            bitIdxQ < mux<Logic>(isBitImm4, [Const(0), rlQ].concat(), rf.rDataA.getRange(0, 5)),
            bitOpQ < bitOpNext,
            cmpSignedDiffQ < (
              mux<Logic>(isCmpR14, rf.rDataA[31], rf.rDataB[31]) ^
              mux<Logic>(
                isCmpNegImm,
                Const(1),
                mux<Logic>(useImm4B | isCmpR14, Const(0), rf.rDataA[31]),
              )
            ),
            cmpASignQ < mux<Logic>(isCmpR14, rf.rDataA[31], rf.rDataB[31]),
            cmpImmKindQ < mux<Logic>(
              isCmpR14,
              mux<Logic>(isCmpNegImm, Const(3, width: 2), Const(2, width: 2)),
              mux<Logic>(isCmpNegImm, Const(1, width: 2), Const(0, width: 2)),
            ),
            shOpQ < shOp,
            shamtQ < mux<Logic>(
              shImm,
              [Const(0), rlQ].concat(),
              rf.rDataB.getRange(0, 5),
            ),
            shDataQ < mux<Logic>(shImm, rf.rDataB, rf.rDataA),
            simpleSelQ < simpleSel,
            rawBQ < mux<Logic>(decUseImm4BQ, imm4Z, rf.rDataB),
            imm4ZQ < imm4Z,
            imm8ZQ < imm8Z,
            imm4NegQ < imm4Neg,
            imm8NegQ < imm8Neg,
            ldiValQ < mux<Logic>(isLdis, hw1Q.signExtend(32), hw1Q.zeroExtend(32)),
            mulAQ < mulA33,
            mulBQ < mulB33,
            mulHighQ < isMulHigh,
            isMulQ < isMulAny,
            // Particle divider: Rr / Rl (or Rr / imm4 for *.I4; sign-extend for signed *.I4).
            divAQ < rf.rDataB,
            divBQ < mux<Logic>(isDivImm4, mux<Logic>(isDivSigned, rlQ.signExtend(32), imm4Z), rf.rDataA),
            divSignedQ < isDivSigned,
            divRemQ < isDivRem,
            isDivQ < isDivAny,
            useKsQ < useKs,
            isShiftQ < isShiftAny,
            useSubQ < useSub,
            useImm4BQ < useImm4B,
            swapForSubQ < swapForSub,
            isSubCmpQ < (isSub | isCmpAny),
            isNegQ < isNeg,
            isMemQ < (isMemAny | isTas),
            isMemLdQ < (isMemLd | isTas),
            isMemStQ < isMemSt,
            isTasQ < isTas,
            isEiQ < isEi,
            isDiQ < isDi,
            isWaitQ < isWait,
            isRetiQ < isReti,
            isTrapQ < isTrapAny,
            trapVecQ < mux<Logic>(isTrapR, rf.rDataA.getRange(0, 4), rlQ),
            isFifoRQ < isFifoR,
            isFifoWQ < isFifoW,
            isFifoTryRQ < isFifoTryR,
            isFifoTryWQ < isFifoTryW,
            isFifoStatQ < isFifoStat,
            isMboxQ < isMboxAny,
            isCpuinfoQ < isCpuinfo,
            cpuinfoResQ < cpuinfoVal,
            isXchgOpQ < isXchg,
            isXchgAllOpQ < isXchgAll,
            isXchgMostOpQ < isXchgMost,
            isMemPreQ < isMemPre,
            isMemDecQ < isMemDec,
            isMemModPtrQ < isMemModPtr,
            memSizeQ < mux<Logic>(isTas, Const(2, width: 2), memSize),
            // Preload KsSplit32Pipe operands for pre/post inc/dec pointer math.
            If(isMemModPtr, then: [
              opAQ < memBaseRf,
              opBQ < memStepBRf,
              cinQ < isMemDec,
            ]),
            writesAnyQ < (useKs | isShiftAny | isMulAny | isDivAny | isCmpAny | isMemLd | isTas |
                isMiscUnary | simpleWrites | isCpuinfo | isFifoStat | isFifoTryW),
            dstRegQ < dstReg,
            isHaltQ < isHalt,
            stateQ < Const(5, width: 3),
          ]),
          CaseItem(Const(5, width: 3), [
            // EXEC: compute simple result and register KS / dmem operands
            // (all pure-FF boundaries!). For pre/post inc/dec memory ops,
            // KsSplit32Pipe is already running on opAQ/opBQ/cinQ from RF_B.
            If(~isMemModPtrQ, then: [
              opAQ < execOpA,
              opBQ < execOpB,
              cinQ < execCin,
            ]),
            resQ < simpleRes,
            miscResQ < miscOut,
            bxShiftedQ < bxShifted,
            bxMaskQ < bxMask,
            bxFullQ < bxFull,
            bxSgnQ < bxSgn,
            bxTopIdxQ < bxTopIdx,
            nextPcQ < mux<Logic>(isJmpAbsQ, regBQ, mux<Logic>(isTwoWordQ, pcPlus4, pcPlus2)),
            mulWaitQ < isMulQ,
            divWaitQ < isDivQ,
            memWaitQ < isMemQ,
            memKsCntQ < Const(0, width: 2),
            memIssuedQ < (isMemQ & ~isMemModPtrQ),
            If(isMemQ & ~isMemModPtrQ, then: [
              dmemAddrQ < memBaseQ.getRange(2, 2 + dmemAddrWidth),
              memByteOffQ < memBaseQ.getRange(0, 2),
              dmemReQ < isMemLdQ,
              dmemWeQ < isMemStQ,
              dmemWDataQ < stDataAligned,
              dmemWMaskQ < stMaskAligned,
            ]),
            sysWaitQ < (isFifoRQ | isFifoWQ | isFifoTryRQ | isMboxQ),
            stateQ < Const(6, width: 3),
          ]),
          CaseItem(Const(6, width: 3), [
            // WAIT_EX: wait for MulSplit64, ParticleDivider, dmem, or 2-cycle KS/Shift.
            If(mulWaitQ, then: [
              If(mul.done, then: [
                mulWaitQ < Const(0),
                resQ < mul.product,
                stateQ < Const(7, width: 3),
              ]),
            ], orElse: [
              If(divWaitQ, then: [
                If(divider.done, then: [
                  divWaitQ < Const(0),
                  resQ < mux<Logic>(divRemQ, divider.remainder, divider.quotient),
                  stateQ < Const(7, width: 3),
                ]),
              ], orElse: [
                If(memWaitQ, then: [
                  If(isMemModPtrQ & memKsCntQ.eq(Const(0, width: 2)), then: [
                    // Cycle 0 of WAIT_EX: KsSplit32Pipe finishes sumLoQ -> sum.
                    memKsCntQ < Const(1, width: 2),
                  ], orElse: [
                    If(isMemModPtrQ & memKsCntQ.eq(Const(1, width: 2)), then: [
                      // Cycle 1: capture ks.sum into memPtrNextQ and issue dmem (pre uses ks.sum, post uses regAQ).
                      // For ST (ptr++), ptr: use fresh ks.sum as store data & byte-lane mask (not stale memPtrNextQ!).
                      memPtrNextQ < ks.sum,
                      memKsCntQ < Const(2, width: 2),
                      dmemAddrQ < mux<Logic>(isMemPreQ, ks.sum, memBaseQ).getRange(2, 2 + dmemAddrWidth),
                      memByteOffQ < mux<Logic>(isMemPreQ, ks.sum, memBaseQ).getRange(0, 2),
                      dmemReQ < isMemLdQ,
                      dmemWeQ < isMemStQ,
                      dmemWDataQ < mux<Logic>(
                        memSizeQ.eq(Const(2, width: 2)),
                        mux<Logic>(rlQ.eq(rrQ), ks.sum, regAQ),
                        mux<Logic>(
                          memSizeQ.eq(Const(1, width: 2)),
                          mux<Logic>(rlQ.eq(rrQ), ks.sum, regAQ).getRange(0, 16).replicate(2),
                          mux<Logic>(rlQ.eq(rrQ), ks.sum, regAQ).getRange(0, 8).replicate(4),
                        ),
                      ),
                      dmemWMaskQ < mux<Logic>(
                        memSizeQ.eq(Const(2, width: 2)),
                        Const(0xFFFFFFFF, width: 32),
                        mux<Logic>(
                          memSizeQ.eq(Const(1, width: 2)),
                          mux<Logic>(
                            mux<Logic>(isMemPreQ, ks.sum, memBaseQ)[1],
                            Const(0xFFFF0000, width: 32),
                            Const(0x0000FFFF, width: 32),
                          ),
                          [
                            mux<Logic>(mux<Logic>(isMemPreQ, ks.sum, memBaseQ).getRange(0, 2).eq(Const(3, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                            mux<Logic>(mux<Logic>(isMemPreQ, ks.sum, memBaseQ).getRange(0, 2).eq(Const(2, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                            mux<Logic>(mux<Logic>(isMemPreQ, ks.sum, memBaseQ).getRange(0, 2).eq(Const(1, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                            mux<Logic>(mux<Logic>(isMemPreQ, ks.sum, memBaseQ).getRange(0, 2).eq(Const(0, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                          ].concat(),
                        ),
                      ),
                      memIssuedQ < Const(1),
                    ], orElse: [
                      If(memIssuedQ & (isMemStQ | dValid), then: [
                        memWaitQ < Const(0),
                        memIssuedQ < Const(0),
                        memKsCntQ < Const(0, width: 2),
                        If(isMemLdQ, then: [
                          memDataQ < ldExtracted,
                        ]),
                        If(isTasQ, then: [
                          // Atomic TAS: swap Rl (regAQ) into memory after reading old value.
                          dmemWeQ < Const(1),
                          dmemWDataQ < regAQ,
                          dmemWMaskQ < Const(0xFFFFFFFF, width: 32),
                        ]),
                        stateQ < Const(7, width: 3),
                      ]),
                    ]),
                  ]),
                ], orElse: [
                  If(sysWaitQ, then: [
                    If(isFifoRQ, then: [
                      If(~fEmpty, then: [
                        fifoRdEnQ < Const(1),
                        fifoRdChanQ < rlQ.getRange(0, 2),
                        resQ < fRdData,
                        sysWaitQ < Const(0),
                        stateQ < Const(7, width: 3),
                      ]),
                    ], orElse: [
                      If(isFifoWQ, then: [
                        If(~fFull, then: [
                          fifoWrEnQ < Const(1),
                          fifoWrChanQ < rlQ.getRange(0, 2),
                          fifoWrDataQ < regBQ,
                          sysWaitQ < Const(0),
                          stateQ < Const(7, width: 3),
                        ]),
                      ], orElse: [
                        If(isFifoTryRQ, then: [
                          tryrHitQ < ~fEmpty,
                          If(~fEmpty, then: [
                            fifoRdEnQ < Const(1),
                            fifoRdChanQ < rlQ.getRange(0, 2),
                            resQ < fRdData,
                          ]),
                          sysWaitQ < Const(0),
                          stateQ < Const(7, width: 3),
                        ], orElse: [
                          // MBOX / MBOX.R
                          mboxStrobeQ < Const(1),
                          mboxTargetQ < regAQ.getRange(0, 8),
                          mboxVecQ < regAQ.getRange(8, 12),
                          sysWaitQ < Const(0),
                          stateQ < Const(7, width: 3),
                        ]),
                      ]),
                    ]),
                  ], orElse: [
                    If(waitExQ, then: [
                      waitExQ < Const(0),
                      stateQ < Const(7, width: 3),
                    ], orElse: [
                      If(isBextrQ, then: [
                        miscResQ < bextrStage2,
                      ]),
                      waitExQ < Const(1),
                    ]),
                  ]),
                ]),
              ]),
            ]),
          ]),
          CaseItem(Const(7, width: 3), [
            // WB: commit result, advance PC, signal retire or halt (all selects
            // pure FFs!). For pre/post inc/dec memory ops, commit the updated
            // pointer on a second WB cycle (zero extra RF write ports!).
            If(isHaltQ, then: [
              haltedQ < Const(1),
              retireQ < Const(1),
            ], orElse: [
              If(tryrWb2Q, then: [
                wbEnQ < Const(1),
                wbAddrQ < Const(14, width: 4),
                wbDataQ < tryrHitQ.zeroExtend(32),
                tryrWb2Q < Const(0),
                pcQ < nextPcQ,
                retireQ < Const(1),
                stateQ < Const(0, width: 3),
              ], orElse: [
              If(memPtrWbQ, then: [
                wbEnQ < Const(1),
                wbAddrQ < mux<Logic>(isMemStQ, rrQ, rlQ),
                wbDataQ < memPtrNextQ,
                memPtrWbQ < Const(0),
                pcQ < nextPcQ,
                retireQ < Const(1),
                stateQ < Const(0, width: 3),
              ], orElse: [
                If(isXchgOpQ | isXchgAllOpQ | isXchgMostOpQ, then: [
                  xchgEnQ < isXchgOpQ,
                  xchgAllQ < isXchgAllOpQ,
                  xchgMostQ < isXchgMostOpQ,
                  xchgIdxQ < rrQ,
                ]),
                If(isEiQ, then: [ieQ < Const(1)]),
                If(isDiQ, then: [ieQ < Const(0)]),
                If(isWaitQ, then: [waitingQ < Const(1)]),
                If(isFifoRQ | (isFifoTryRQ & tryrHitQ), then: [
                  wbEnQ < Const(1),
                  wbAddrQ < rrQ,
                  wbDataQ < resQ,
                ], orElse: [
                  If(writesAnyQ, then: [
                    wbEnQ < Const(1),
                    wbAddrQ < dstRegQ,
                    wbDataQ < mux<Logic>(
                      isCpuinfoQ,
                      cpuinfoResQ,
                      mux<Logic>(
                        isFifoStatQ,
                        fStatus,
                        mux<Logic>(
                          isFifoTryWQ,
                          (~fFull).zeroExtend(32),
                          mux<Logic>(
                            isLeaQ,
                            brAdd.sum,
                            mux<Logic>(
                              isMiscQ,
                              miscResQ,
                            mux<Logic>(
                              isMemLdQ,
                              memDataQ,
                              mux<Logic>(
                                isCmpQ,
                                cmpBit.zeroExtend(32),
                                mux<Logic>(
                                  useKsQ,
                                  ks.sum,
                                  mux<Logic>(isShiftQ, sh.result, resQ),
                                ),
                              ),
                            ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ]),
                If(isFifoTryRQ, then: [
                  tryrWb2Q < Const(1),
                ], orElse: [
                  // For LD (ptr++), dst == ptr means the loaded value wins (skip ptr WB).
                  If(isMemModPtrQ & ~(isMemLdQ & dstRegQ.eq(rlQ)), then: [
                    memPtrWbQ < Const(1),
                  ], orElse: [
                    If(isTrapQ, then: [
                      epcQ < nextPcQ,
                      ieQ < Const(0),
                      pcQ < trapTarget,
                    ], orElse: [
                      If(isRetiQ, then: [
                        ieQ < Const(1),
                        pcQ < epcQ,
                      ], orElse: [
                        pcQ < mux<Logic>(brTakenQ, brAdd.sum, nextPcQ),
                      ]),
                    ]),
                    retireQ < Const(1),
                    stateQ < Const(0, width: 3),
                  ]),
                ]),
              ]),
              ]),
            ]),
          ]),
        ]),
      ]),
    ]);

    // Tie unused d1 output to keep synthesis clean (used as ISA expands).
    addOutput('pc', width: pcWidth) <= pcQ;
    addOutput('halted') <= haltedQ;
    addOutput('imemAddr', width: imemAddrWidth) <=
        mux<Logic>(waitHw1Q, pcPlus2, pcQ).getRange(1, 1 + imemAddrWidth);
    addOutput('imemRe') <= stateQ.eq(Const(0, width: 3)) & ~haltedQ & ~waitingQ;
    addOutput('dmemAddr', width: dmemAddrWidth) <= dmemAddrQ;
    addOutput('dmemRe') <= dmemReQ;
    addOutput('dmemWe') <= dmemWeQ;
    addOutput('dmemWData', width: 32) <= dmemWDataQ;
    addOutput('dmemWMask', width: 32) <= dmemWMaskQ;
    addOutput('retireValid') <= retireQ;
    addOutput('dbgWbEn') <= wbEnQ & d1.validOut.or() | wbEnQ;
    addOutput('dbgWbAddr', width: 4) <= wbAddrQ;
    addOutput('dbgWbData', width: 32) <= wbDataQ;
    addOutput('fifoWrEn') <= fifoWrEnQ;
    addOutput('fifoWrChan', width: 2) <= fifoWrChanQ;
    addOutput('fifoWrData', width: 32) <= fifoWrDataQ;
    addOutput('fifoRdEn') <= fifoRdEnQ;
    addOutput('fifoRdChan', width: 2) <= fifoRdChanQ;
    addOutput('mboxStrobeOut') <= mboxStrobeQ;
    addOutput('mboxTargetOut', width: 8) <= mboxTargetQ;
    addOutput('mboxVecOut', width: 4) <= mboxVecQ;
  }

  final int pcWidth;
  final int imemAddrWidth;
  final int dmemAddrWidth;
  final int coreId;
  final int tcmBytes;
  final int trapBase;
  final int trapStrideBytes;
  final bool enableShadowBank;
}
