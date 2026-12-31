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

  ParticleFastCore({
    required Logic clk,
    required Logic reset,
    required Logic imemRData, // 16-bit halfword fetch return (1-cycle latency)
    required Logic imemValid,
    Logic? dmemRData, // 32-bit word data return (optional for fetch-only tests)
    Logic? dmemValid,
    this.pcWidth = 32,
    this.imemAddrWidth = 10,
    this.dmemAddrWidth = 10,
    super.name = 'particle_fast_core',
  }) : super(definitionName: 'ParticleFastCore') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    imemRData = addInput('imemRData', imemRData, width: 16);
    imemValid = addInput('imemValid', imemValid);
    final dRData = addInput('dmemRData', dmemRData ?? Const(0, width: 32), width: 32);
    final dValid = addInput('dmemValid', dmemValid ?? Const(1));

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

    // Flat one-hot 16x32 RF (R0 hardwired to 0).
    final rf = RfFlat16(
      clk: clk,
      reset: reset,
      rsA: rlQ,
      rsB: rrQ,
      wrEn: wbEnQ,
      wrAddr: wbAddrQ,
      wrData: wbDataQ,
    );

    // Operation decode (tiny registered checks on opQ).
    final isImm4 = opQ.eq(Const(ParticleOpcodes.ldImm4, width: 8));
    final isImm8 = opQ.eq(Const(ParticleOpcodes.ldImm8, width: 8));
    final isNegImm4 = opQ.eq(Const(ParticleOpcodes.ldNegImm4, width: 8));
    final isNegImm8 = opQ.eq(Const(ParticleOpcodes.ldNegImm8, width: 8));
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
    final isCondBr = isFbraZR | isFbraNR | isFbraPR | isBbraZR | isBbraNR | isBbraPR;
    final isBrBack = isBbra | isBbraZR | isBbraNR | isBbraPR;
    final isBrAny = isFbra | isBbra | isCondBr;
    final isLdi = opQ.eq(Const(ParticleOpcodes.ldi, width: 8));
    final isLdis = opQ.eq(Const(ParticleOpcodes.ldis, width: 8));
    final isTwoWordOp = isLdi | isLdis;
    final isSlt = opQ.eq(Const(ParticleOpcodes.slt, width: 8));
    final isSslt = opQ.eq(Const(ParticleOpcodes.sslt, width: 8));
    final isSeq = opQ.eq(Const(ParticleOpcodes.seq, width: 8));
    final isSne = opQ.eq(Const(ParticleOpcodes.sne, width: 8));
    final isSle = opQ.eq(Const(ParticleOpcodes.sle, width: 8));
    final isSsle = opQ.eq(Const(ParticleOpcodes.ssle, width: 8));
    final isSltI4 = opQ.eq(Const(ParticleOpcodes.sltImm4, width: 8));
    final isSsltI4 = opQ.eq(Const(ParticleOpcodes.ssltImm4, width: 8));
    final isCmpAny = isSlt | isSslt | isSeq | isSne | isSle | isSsle | isSltI4 | isSsltI4;
    final isLd8 = opQ.eq(Const(ParticleOpcodes.ld8, width: 8));
    final isSt8 = opQ.eq(Const(ParticleOpcodes.st8, width: 8));
    final isLd16 = opQ.eq(Const(ParticleOpcodes.ld16, width: 8));
    final isSt16 = opQ.eq(Const(ParticleOpcodes.st16, width: 8));
    final isLd32 = opQ.eq(Const(ParticleOpcodes.ld32, width: 8));
    final isSt32 = opQ.eq(Const(ParticleOpcodes.st32, width: 8));
    final isMemLd = isLd8 | isLd16 | isLd32;
    final isMemSt = isSt8 | isSt16 | isSt32;
    final isMemAny = isMemLd | isMemSt;
    final memSize = mux<Logic>(
      isLd32 | isSt32,
      Const(2, width: 2),
      mux<Logic>(isLd16 | isSt16, Const(1, width: 2), Const(0, width: 2)),
    );
    final isJmp = opQ.eq(Const(ParticleOpcodes.jmp, width: 8));
    final isRjump = opQ.eq(Const(ParticleOpcodes.rjump, width: 8));
    final isJmpAny = isJmp | isRjump;
    final isSext8 = opQ.eq(Const(ParticleOpcodes.sext8, width: 8));
    final isSext16 = opQ.eq(Const(ParticleOpcodes.sext16, width: 8));
    final isRev32 = opQ.eq(Const(ParticleOpcodes.rev32, width: 8));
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
    final isMiscUnary = isSext8 | isSext16 | isRev32 | isBitAny | isRjump;
    final isHalt = opQ.eq(Const(ParticleOpcodes.haltOp, width: 8));

    final imm4Z = rlQ.zeroExtend(32);
    final imm8Z = imm8Q.zeroExtend(32);
    final imm4Neg = ([Const(0xFFFFFFF, width: 28), ~rlQ].concat());
    final imm8Neg = ([Const(0xFFFFFF, width: 24), ~imm8Q].concat());

    final useSub = isSub | isSubI4 | isNeg | isCmpAny;
    final useImm4B = isAddI4 | isSubI4 | isAndI4 | isOrI4 | isXorI4 | isSltI4 | isSsltI4;
    // For *.I4 instructions, rl is the 4-bit immediate and rr is both the
    // source register and the destination register. For SUB and comparisons,
    // Particle computes Rr - Rl (so opA = rr, opB = rl).
    final swapForSub = useImm4B | isSub | isCmpAny;
    final opA = mux<Logic>(isNeg, Const(0, width: 32), mux<Logic>(swapForSub, regBQ, regAQ));
    final rawB = mux<Logic>(useImm4B, imm4Z, mux<Logic>(isSub | isCmpAny, regAQ, regBQ));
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
    final isJmpQ = Logic(name: 'isJmpQ');
    final isMiscQ = Logic(name: 'isMiscQ');
    final miscResQ = Logic(name: 'miscResQ', width: 32);
    final miscValQ = Logic(name: 'miscValQ', width: 32);
    final miscSelQ = Logic(name: 'miscSelQ', width: 3); // 0=SEXT8,1=SEXT16,2=REV32,3=BIT,4=LINK
    final bitIdxQ = Logic(name: 'bitIdxQ', width: 5);
    final bitOpQ = Logic(name: 'bitOpQ', width: 2); // 0=SET,1=CLR,2=INV,3=GET
    final cmpSignedDiffQ = Logic(name: 'cmpSignedDiffQ');
    final cmpASignQ = Logic(name: 'cmpASignQ');
    // Pure-FF data memory request state.
    final isMemQ = Logic(name: 'isMemQ');
    final isMemLdQ = Logic(name: 'isMemLdQ');
    final isMemStQ = Logic(name: 'isMemStQ');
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
    // Pure-FF ALU operand muxes (zero opQ decode!).
    final execOpA = mux<Logic>(isNegQ, Const(0, width: 32), mux<Logic>(swapForSubQ, regBQ, regAQ));
    final execRawB = mux<Logic>(useImm4BQ, imm4ZQ, mux<Logic>(isSubCmpQ, regAQ, regBQ));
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
    final imm8ZQ = Logic(name: 'imm8ZQ', width: 32);
    final imm4NegQ = Logic(name: 'imm4NegQ', width: 32);
    final imm8NegQ = Logic(name: 'imm8NegQ', width: 32);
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

    // Registered branch target: pure FF brBQ (no xor2 in front of KS Half1!).
    // For register-cond branches, rlQ holds the nibble offset (<< 1), rrQ the
    // tested register; for unconditional FBRA/BBRA, imm8Q holds offset (<< 1).
    final brOff = mux<Logic>(
      isCondBr,
      [rlQ, Const(0)].concat().zeroExtend(pcWidth),
      [imm8Q, Const(0)].concat().zeroExtend(pcWidth),
    );
    final brBNext = mux<Logic>(isBrBack, ~brOff, brOff);
    final pcPlus4 = pcQ + Const(4, width: pcWidth);
    final brAdd = KsSplit32Pipe(
      clk: clk,
      reset: reset,
      a: pcQ,
      b: brBQ,
      cin: isBbraQ,
      name: 'br_ks_pipe',
    );
    // Condition evaluated cleanly off RF read data (rf.rDataB) in RF_B.
    final rbZero = ~rf.rDataB.or();
    final rbNeg = rf.rDataB[31];
    final rbPos = ~rbZero & ~rbNeg;
    final brCondHit = (isFbraZR | isBbraZR) & rbZero |
        (isFbraNR | isBbraNR) & rbNeg |
        (isFbraPR | isBbraPR) & rbPos;
    final brTakenNext = isFbra | isBbra | brCondHit;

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

    // Byte-reverse helper for REV32.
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
    final miscOut = mux<Logic>(
      miscSelQ[2],
      pcPlus2,
      mux<Logic>(
        miscSelQ[1],
        mux<Logic>(miscSelQ[0], bitOut, rev32Val),
        mux<Logic>(miscSelQ[0], sext16Val, sext8Val),
      ),
    );
    Logic miscSelNext = Const(0, width: 3);
    miscSelNext = mux<Logic>(isSext16, Const(1, width: 3), miscSelNext);
    miscSelNext = mux<Logic>(isRev32, Const(2, width: 3), miscSelNext);
    miscSelNext = mux<Logic>(isBitAny, Const(3, width: 3), miscSelNext);
    miscSelNext = mux<Logic>(isRjump, Const(4, width: 3), miscSelNext);
    Logic bitOpNext = Const(0, width: 2);
    bitOpNext = mux<Logic>(isBclr | isBclrI4, Const(1, width: 2), bitOpNext);
    bitOpNext = mux<Logic>(isBinv | isBinvI4, Const(2, width: 2), bitOpNext);
    bitOpNext = mux<Logic>(isBget | isBgetI4, Const(3, width: 2), bitOpNext);

    // Write destination register: R14 for imm8/negImm8, rlQ for RJUMP link, else rrQ.
    final dstReg = mux<Logic>(
      isRjump,
      rlQ,
      mux<Logic>(
        isImm8 | isNegImm8,
        Const(14, width: 4),
        rrQ,
      ),
    );

    // Subword store align + mask (computed in EXEC from registered regBQ/memSizeQ).
    final byteLane = regAQ.getRange(0, 2);
    final stDataByte = regBQ.getRange(0, 8).replicate(4);
    final stDataHalf = regBQ.getRange(0, 16).replicate(2);
    final stDataAligned = mux<Logic>(
      memSizeQ.eq(Const(2, width: 2)),
      regBQ,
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
      useSubQ: Const(0),
      useImm4BQ: Const(0),
      swapForSubQ: Const(0),
      isSubCmpQ: Const(0),
      isNegQ: Const(0),
      isMemQ: Const(0),
      isMemLdQ: Const(0),
      isMemStQ: Const(0),
      memSizeQ: Const(0, width: 2),
      memWaitQ: Const(0),
      memIssuedQ: Const(0),
      memDataQ: Const(0, width: 32),
      dmemReQ: Const(0),
      dmemWeQ: Const(0),
      dmemAddrQ: Const(0, width: dmemAddrWidth),
      dmemWDataQ: Const(0, width: 32),
      dmemWMaskQ: Const(0, width: 32),
      memByteOffQ: Const(0, width: 2),
      brBQ: Const(0, width: pcWidth),
      brTakenQ: Const(0),
      isBbraQ: Const(0),
      cmpOpQ: Const(0, width: 3),
      isCmpQ: Const(0),
      isTwoWordQ: Const(0),
      isJmpQ: Const(0),
      isMiscQ: Const(0),
      miscResQ: Const(0, width: 32),
      miscValQ: Const(0, width: 32),
      miscSelQ: Const(0, width: 3),
      bitIdxQ: Const(0, width: 5),
      bitOpQ: Const(0, width: 2),
      cmpSignedDiffQ: Const(0),
      cmpASignQ: Const(0),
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
      If(~haltedQ, then: [
        Case(stateQ, [
          CaseItem(Const(0, width: 3), [
            // FETCH: request halfword at pcQ.
            stateQ < Const(1, width: 3),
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
                rlQ < imemRData.getRange(4, 8),
                rrQ < imemRData.getRange(0, 4),
                imm8Q < imemRData.getRange(0, 8),
                stateQ < Const(2, width: 3),
              ]),
            ]),
          ]),
          CaseItem(Const(2, width: 3), [
            // DECODE: D1Decode captures hw0Q; pre-register decUseImm4BQ to cut
            // opQ off rawBQ; if 2-word, fetch hw1 first.
            decUseImm4BQ < useImm4B,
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
            brTakenQ < brTakenNext,
            isBbraQ < isBrBack,
            cmpOpQ < cmpOpNext,
            isCmpQ < isCmpAny,
            isTwoWordQ < isTwoWordOp,
            isJmpQ < isJmpAny,
            isMiscQ < isMiscUnary,
            miscValQ < mux<Logic>(isBitAny & ~isBitImm4, rf.rDataA, rf.rDataB),
            miscSelQ < miscSelNext,
            bitIdxQ < mux<Logic>(isBitImm4, [Const(0), rlQ].concat(), rf.rDataB.getRange(0, 5)),
            bitOpQ < bitOpNext,
            cmpSignedDiffQ < (rf.rDataB[31] ^ mux<Logic>(useImm4B, Const(0), rf.rDataA[31])),
            cmpASignQ < rf.rDataB[31],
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
            // Particle divider: Rr / Rl (or Rr / imm4 for *.I4).
            divAQ < rf.rDataB,
            divBQ < mux<Logic>(isDivImm4, imm4Z, rf.rDataA),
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
            isMemQ < isMemAny,
            isMemLdQ < isMemLd,
            isMemStQ < isMemSt,
            memSizeQ < memSize,
            writesAnyQ < (useKs | isShiftAny | isMulAny | isDivAny | isCmpAny | isMemLd | isMiscUnary | simpleWrites),
            dstRegQ < dstReg,
            isHaltQ < isHalt,
            stateQ < Const(5, width: 3),
          ]),
          CaseItem(Const(5, width: 3), [
            // EXEC: compute simple result and register KS / dmem operands
            // (all pure-FF boundaries!).
            opAQ < execOpA,
            opBQ < execOpB,
            cinQ < execCin,
            resQ < simpleRes,
            miscResQ < miscOut,
            nextPcQ < mux<Logic>(isJmpQ, regBQ, mux<Logic>(isTwoWordQ, pcPlus4, pcPlus2)),
            mulWaitQ < isMulQ,
            divWaitQ < isDivQ,
            memWaitQ < isMemQ,
            memIssuedQ < isMemQ,
            If(isMemQ, then: [
              dmemAddrQ < regAQ.getRange(2, 2 + dmemAddrWidth),
              memByteOffQ < byteLane,
              dmemReQ < isMemLdQ,
              dmemWeQ < isMemStQ,
              dmemWDataQ < stDataAligned,
              dmemWMaskQ < stMaskAligned,
            ]),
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
                  If(isMemStQ | dValid, then: [
                    memWaitQ < Const(0),
                    memIssuedQ < Const(0),
                    If(isMemLdQ, then: [
                      memDataQ < ldExtracted,
                    ]),
                    stateQ < Const(7, width: 3),
                  ]),
                ], orElse: [
                  If(waitExQ, then: [
                    waitExQ < Const(0),
                    stateQ < Const(7, width: 3),
                  ], orElse: [
                    waitExQ < Const(1),
                  ]),
                ]),
              ]),
            ]),
          ]),
          CaseItem(Const(7, width: 3), [
            // WB: commit result, advance PC, signal retire or halt (all selects
            // pure FFs!).
            If(isHaltQ, then: [
              haltedQ < Const(1),
              retireQ < Const(1),
            ], orElse: [
              If(writesAnyQ, then: [
                wbEnQ < Const(1),
                wbAddrQ < dstRegQ,
                wbDataQ < mux<Logic>(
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
              ]),
              pcQ < mux<Logic>(brTakenQ, brAdd.sum, nextPcQ),
              retireQ < Const(1),
              stateQ < Const(0, width: 3),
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
    addOutput('imemRe') <= stateQ.eq(Const(0, width: 3)) & ~haltedQ;
    addOutput('dmemAddr', width: dmemAddrWidth) <= dmemAddrQ;
    addOutput('dmemRe') <= dmemReQ;
    addOutput('dmemWe') <= dmemWeQ;
    addOutput('dmemWData', width: 32) <= dmemWDataQ;
    addOutput('dmemWMask', width: 32) <= dmemWMaskQ;
    addOutput('retireValid') <= retireQ;
    addOutput('dbgWbEn') <= wbEnQ & d1.validOut.or() | wbEnQ;
    addOutput('dbgWbAddr', width: 4) <= wbAddrQ;
    addOutput('dbgWbData', width: 32) <= wbDataQ;
  }

  final int pcWidth;
  final int imemAddrWidth;
  final int dmemAddrWidth;
}
