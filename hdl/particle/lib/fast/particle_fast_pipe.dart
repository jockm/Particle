// =============================================================================
// File: hdl/particle/lib/fast/particle_fast_pipe.dart
// Description: Overlapped in-order pipelined ParticleFastCore (Phase 1 of
//              turning the 1.43 GHz / 544 MHz full-ISA FSM slice into a
//              ~1.2-1.5 CPI overlapped pipeline).
// =============================================================================
//
// Stages (every boundary is a pure flip-flop; zero all-to-all forwarding tree):
//   F0  : Issue fetch at fPcQ (predict not-taken; pc advances +2 every cycle)
//   F1  : Small 2-entry fetch buffer (hw0 / hw1) feeding D1 without stalling F0
//   D1  : Pre-decode 16-bit op into compact micro-op FFs (captures 2nd word hw1)
//   D2  : Pure-FF 16-bit scoreboard (busyQ) + 2-stage flat one-hot RF read
//         (issues immediately when sources are ready -> 1 instr/cycle peak!)
//   EX  : Dispatch to simple/KS (2-stage 16+16)/Shift (2-stage)/Mul/Div/Mem/Br
//   WB  : Commit single result to RfFlat16, clear busyQ[dst], assert retireValid
//
// Reuses the verified <= 1.0 ns building blocks:
//   RfFlat16, KsSplit32Pipe, ShiftSplit32Pipe, MulSplit64, DivSplit32.
//
// Start with exact Particle ISA encoding (proven 12/12 vs psim):
//   [7:4] = Rr (dst/target), [3:0] = Rl (src/ptr/link/imm4).

import 'package:rohd/rohd.dart';

import '../constants.dart';
import 'div_split32.dart';
import 'ks_split32.dart';
import 'mul_split64.dart';
import 'rf_flat.dart';
import 'shift_split.dart';

class ParticleFastPipe extends Module {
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

  ParticleFastPipe({
    required Logic clk,
    required Logic reset,
    required Logic imemRData, // 16-bit halfword return (1-cycle latency)
    required Logic imemValid,
    Logic? dmemRData, // 32-bit word data return
    Logic? dmemValid,
    this.pcWidth = 32,
    this.imemAddrWidth = 15,
    this.dmemAddrWidth = 14,
    this.coreId = 0,
    this.tcmBytes = 4096,
    this.trapBase = 0x100,
    this.trapStrideBytes = 16,
    super.name = 'particle_fast_pipe',
  }) : super(definitionName: 'ParticleFastPipe') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    imemRData = addInput('imemRData', imemRData, width: 16);
    imemValid = addInput('imemValid', imemValid);
    final dRData = addInput('dmemRData', dmemRData ?? Const(0, width: 32), width: 32);
    final dValid = addInput('dmemValid', dmemValid ?? Const(1));

    // =========================================================================
    // F0 / F1: Overlapped Fetch Queue (4 halfword entries, pure FFs)
    // =========================================================================
    // Keeps fetching +2 every cycle whenever space >= 2 (room for in-flight req).
    final fPcQ = Logic(name: 'fPcQ', width: pcWidth);
    final fReqValidQ = Logic(name: 'fReqValidQ');
    final fReqPcQ = Logic(name: 'fReqPcQ', width: pcWidth);
    final fqData0 = Logic(name: 'fqData0', width: 16);
    final fqData1 = Logic(name: 'fqData1', width: 16);
    final fqData2 = Logic(name: 'fqData2', width: 16);
    final fqData3 = Logic(name: 'fqData3', width: 16);
    final fqPc0 = Logic(name: 'fqPc0', width: pcWidth);
    final fqPc1 = Logic(name: 'fqPc1', width: pcWidth);
    final fqPc2 = Logic(name: 'fqPc2', width: pcWidth);
    final fqPc3 = Logic(name: 'fqPc3', width: pcWidth);
    final fqHeadQ = Logic(name: 'fqHeadQ', width: 2);
    final fqTailQ = Logic(name: 'fqTailQ', width: 2);
    final fqCountQ = Logic(name: 'fqCountQ', width: 3);
    final haltedQ = Logic(name: 'haltedQ');

    // Redirect signal from EX/WB (registered, single source -> zero comb fanout).
    final redirectEn = Logic(name: 'redirectEn');
    final redirectPc = Logic(name: 'redirectPc', width: pcWidth);

    // Fetch queue head read (pure 4:1 mux).
    final fqHeadData = mux<Logic>(
      fqHeadQ[1],
      mux<Logic>(fqHeadQ[0], fqData3, fqData2),
      mux<Logic>(fqHeadQ[0], fqData1, fqData0),
    );
    final fqHeadPc = mux<Logic>(
      fqHeadQ[1],
      mux<Logic>(fqHeadQ[0], fqPc3, fqPc2),
      mux<Logic>(fqHeadQ[0], fqPc1, fqPc0),
    );

    // =========================================================================
    // D1: Decode / 2-word assembler (pops from fetch queue whenever D2 ready)
    // =========================================================================
    final d1ValidQ = Logic(name: 'd1ValidQ');
    final d1PcQ = Logic(name: 'd1PcQ', width: pcWidth);
    final d1Hw0Q = Logic(name: 'd1Hw0Q', width: 16);
    final d1Hw1Q = Logic(name: 'd1Hw1Q', width: 16);
    final d1NeedHw1Q = Logic(name: 'd1NeedHw1Q');

    final d1Op = d1Hw0Q.getRange(8, 16);
    final d1Rr = d1Hw0Q.getRange(4, 8);
    final d1Rl = d1Hw0Q.getRange(0, 4);
    final d1Imm8 = d1Hw0Q.getRange(0, 8);

    Logic isOp(Logic op, int code) => op.eq(Const(code, width: 8));
    Logic isTwoWordOpCode(Logic op) =>
        isOp(op, ParticleOpcodes.ldi) |
        isOp(op, ParticleOpcodes.ldis) |
        isOp(op, ParticleOpcodes.lea) |
        isOp(op, ParticleOpcodes.bextrImm) |
        isOp(op, ParticleOpcodes.braZDisp16) |
        isOp(op, ParticleOpcodes.braNZDisp16) |
        isOp(op, ParticleOpcodes.braNDisp16) |
        isOp(op, ParticleOpcodes.braPDisp16) |
        isOp(op, ParticleOpcodes.braDisp16) |
        isOp(op, ParticleOpcodes.rjumpDisp16) |
        isOp(op, ParticleOpcodes.beqDisp16) |
        isOp(op, ParticleOpcodes.bneDisp16);

    final d1IsReady = d1ValidQ & ~d1NeedHw1Q;

    // Decode D1 micro-op properties (shallow checks on d1Op).
    final d1IsImm4 = isOp(d1Op, ParticleOpcodes.ldImm4);
    final d1IsImm8 = isOp(d1Op, ParticleOpcodes.ldImm8);
    final d1IsNegImm4 = isOp(d1Op, ParticleOpcodes.ldNegImm4);
    final d1IsNegImm8 = isOp(d1Op, ParticleOpcodes.ldNegImm8);
    final d1IsPush4 = isOp(d1Op, ParticleOpcodes.push4);
    final d1IsPush8 = isOp(d1Op, ParticleOpcodes.push8);
    final d1IsLdi = isOp(d1Op, ParticleOpcodes.ldi);
    final d1IsLdis = isOp(d1Op, ParticleOpcodes.ldis);
    final d1IsLea = isOp(d1Op, ParticleOpcodes.lea);
    final d1IsLdReg = isOp(d1Op, ParticleOpcodes.ld);

    final d1IsAdd = isOp(d1Op, ParticleOpcodes.add) | isOp(d1Op, ParticleOpcodes.sadd);
    final d1IsAddI4 = isOp(d1Op, ParticleOpcodes.addImm4) | isOp(d1Op, ParticleOpcodes.saddImm4);
    final d1IsSub = isOp(d1Op, ParticleOpcodes.sub) | isOp(d1Op, ParticleOpcodes.ssub);
    final d1IsSubI4 = isOp(d1Op, ParticleOpcodes.subImm4) | isOp(d1Op, ParticleOpcodes.ssubImm4);
    final d1IsNeg = isOp(d1Op, ParticleOpcodes.neg);
    final d1IsAnd = isOp(d1Op, ParticleOpcodes.andOp);
    final d1IsOr = isOp(d1Op, ParticleOpcodes.orOp);
    final d1IsXor = isOp(d1Op, ParticleOpcodes.xorOp);
    final d1IsAndI4 = isOp(d1Op, ParticleOpcodes.andImm4);
    final d1IsOrI4 = isOp(d1Op, ParticleOpcodes.orImm4);
    final d1IsXorI4 = isOp(d1Op, ParticleOpcodes.xorImm4);
    final d1IsNot = isOp(d1Op, ParticleOpcodes.notOp);
    final d1IsNez = isOp(d1Op, ParticleOpcodes.nezOp);

    final d1IsShl = isOp(d1Op, ParticleOpcodes.shiftL);
    final d1IsShr = isOp(d1Op, ParticleOpcodes.shiftR);
    final d1IsSar = isOp(d1Op, ParticleOpcodes.ashiftR);
    final d1IsRol = isOp(d1Op, ParticleOpcodes.rotL);
    final d1IsRor = isOp(d1Op, ParticleOpcodes.rotR);
    final d1IsShlI4 = isOp(d1Op, ParticleOpcodes.shiftLImm4);
    final d1IsShrI4 = isOp(d1Op, ParticleOpcodes.shiftRImm4);
    final d1IsSarI4 = isOp(d1Op, ParticleOpcodes.ashiftRImm4);
    final d1IsRolI4 = isOp(d1Op, ParticleOpcodes.rotLImm4);
    final d1IsRorI4 = isOp(d1Op, ParticleOpcodes.rotRImm4);
    final d1IsShiftAny = d1IsShl | d1IsShr | d1IsSar | d1IsRol | d1IsRor |
        d1IsShlI4 | d1IsShrI4 | d1IsSarI4 | d1IsRolI4 | d1IsRorI4;
    final d1IsShiftImm = d1IsShlI4 | d1IsShrI4 | d1IsSarI4 | d1IsRolI4 | d1IsRorI4;

    final d1IsMull = isOp(d1Op, ParticleOpcodes.mull);
    final d1IsMulh = isOp(d1Op, ParticleOpcodes.mulh);
    final d1IsSmulh = isOp(d1Op, ParticleOpcodes.smulh);
    final d1IsMulhsu = isOp(d1Op, ParticleOpcodes.mulhsu);
    final d1IsMullI4 = isOp(d1Op, ParticleOpcodes.mullImm4);
    final d1IsMulhI4 = isOp(d1Op, ParticleOpcodes.mulhImm4);
    final d1IsSmulhI4 = isOp(d1Op, ParticleOpcodes.smulhImm4);
    final d1IsMulhsuI4 = isOp(d1Op, ParticleOpcodes.mulhsuImm4);
    final d1IsMulAny = d1IsMull | d1IsMulh | d1IsSmulh | d1IsMulhsu |
        d1IsMullI4 | d1IsMulhI4 | d1IsSmulhI4 | d1IsMulhsuI4;

    final d1IsDiv = isOp(d1Op, ParticleOpcodes.div);
    final d1IsMod = isOp(d1Op, ParticleOpcodes.mod);
    final d1IsSdiv = isOp(d1Op, ParticleOpcodes.sdiv);
    final d1IsSmod = isOp(d1Op, ParticleOpcodes.smod);
    final d1IsDivI4 = isOp(d1Op, ParticleOpcodes.divImm4);
    final d1IsModI4 = isOp(d1Op, ParticleOpcodes.modImm4);
    final d1IsSdivI4 = isOp(d1Op, ParticleOpcodes.sdivImm4);
    final d1IsSmodI4 = isOp(d1Op, ParticleOpcodes.smodImm4);
    final d1IsDivAny = d1IsDiv | d1IsMod | d1IsSdiv | d1IsSmod |
        d1IsDivI4 | d1IsModI4 | d1IsSdivI4 | d1IsSmodI4;

    final d1IsSlt = isOp(d1Op, ParticleOpcodes.slt);
    final d1IsSslt = isOp(d1Op, ParticleOpcodes.sslt);
    final d1IsSeq = isOp(d1Op, ParticleOpcodes.seq);
    final d1IsSne = isOp(d1Op, ParticleOpcodes.sne);
    final d1IsSle = isOp(d1Op, ParticleOpcodes.sle);
    final d1IsSsle = isOp(d1Op, ParticleOpcodes.ssle);
    final d1IsSltI4 = isOp(d1Op, ParticleOpcodes.sltImm4);
    final d1IsSsltI4 = isOp(d1Op, ParticleOpcodes.ssltImm4);
    final d1IsSltNegI4 = isOp(d1Op, ParticleOpcodes.sltNegImm4);
    final d1IsSsltNegI4 = isOp(d1Op, ParticleOpcodes.ssltNegImm4);
    final d1IsSltR14I8 = isOp(d1Op, ParticleOpcodes.sltR14Imm8);
    final d1IsSsltR14I8 = isOp(d1Op, ParticleOpcodes.ssltR14Imm8);
    final d1IsSltR14NegI8 = isOp(d1Op, ParticleOpcodes.sltR14NegImm8);
    final d1IsSsltR14NegI8 = isOp(d1Op, ParticleOpcodes.ssltR14NegImm8);
    final d1IsCmpR14 = d1IsSltR14I8 | d1IsSsltR14I8 | d1IsSltR14NegI8 | d1IsSsltR14NegI8;
    final d1IsCmpAny = d1IsSlt | d1IsSslt | d1IsSeq | d1IsSne | d1IsSle | d1IsSsle |
        d1IsSltI4 | d1IsSsltI4 | d1IsSltNegI4 | d1IsSsltNegI4 | d1IsCmpR14;

    final d1OpHi = d1Op.getRange(4, 8);
    final d1OpLo = d1Op.getRange(0, 4);
    final d1IsMemRange = d1OpHi.eq(Const(0x1, width: 4)) |
        d1OpHi.eq(Const(0x2, width: 4)) |
        d1OpHi.eq(Const(0x3, width: 4));
    final d1IsMemLd = d1IsMemRange & d1OpLo.lt(Const(5, width: 4));
    final d1IsMemSt = d1IsMemRange & d1OpLo.gte(Const(5, width: 4)) & d1OpLo.lte(Const(9, width: 4));
    final d1IsMemAny = d1IsMemLd | d1IsMemSt;
    final d1IsMemModPtr = d1IsMemRange &
        (d1OpLo.eq(Const(1, width: 4)) | d1OpLo.eq(Const(2, width: 4)) |
         d1OpLo.eq(Const(3, width: 4)) | d1OpLo.eq(Const(4, width: 4)) |
         d1OpLo.eq(Const(6, width: 4)) | d1OpLo.eq(Const(7, width: 4)) |
         d1OpLo.eq(Const(8, width: 4)) | d1OpLo.eq(Const(9, width: 4)));

    final d1IsSext8 = isOp(d1Op, ParticleOpcodes.sext8);
    final d1IsSext16 = isOp(d1Op, ParticleOpcodes.sext16);
    final d1IsRev32 = isOp(d1Op, ParticleOpcodes.rev32);
    final d1IsBextr = isOp(d1Op, ParticleOpcodes.bextr);
    final d1IsBextrImm = isOp(d1Op, ParticleOpcodes.bextrImm);
    final d1IsClz = isOp(d1Op, ParticleOpcodes.clz);
    final d1IsBset = isOp(d1Op, ParticleOpcodes.bset);
    final d1IsBclr = isOp(d1Op, ParticleOpcodes.bclr);
    final d1IsBinv = isOp(d1Op, ParticleOpcodes.binv);
    final d1IsBget = isOp(d1Op, ParticleOpcodes.bget);
    final d1IsBsetI4 = isOp(d1Op, ParticleOpcodes.bsetImm4);
    final d1IsBclrI4 = isOp(d1Op, ParticleOpcodes.bclrImm4);
    final d1IsBinvI4 = isOp(d1Op, ParticleOpcodes.binvImm4);
    final d1IsBgetI4 = isOp(d1Op, ParticleOpcodes.bgetImm4);
    final d1IsBitImm4 = d1IsBsetI4 | d1IsBclrI4 | d1IsBinvI4 | d1IsBgetI4;
    final d1IsBitAny = d1IsBset | d1IsBclr | d1IsBinv | d1IsBget | d1IsBitImm4;

    final d1IsFbra = isOp(d1Op, ParticleOpcodes.fbraImm8);
    final d1IsBbra = isOp(d1Op, ParticleOpcodes.bbraImm8);
    final d1IsCondBrR = isOp(d1Op, ParticleOpcodes.fbraZR) | isOp(d1Op, ParticleOpcodes.fbraNR) |
        isOp(d1Op, ParticleOpcodes.fbraPR) | isOp(d1Op, ParticleOpcodes.bbraZR) |
        isOp(d1Op, ParticleOpcodes.bbraNR) | isOp(d1Op, ParticleOpcodes.bbraPR);
    final d1IsCondBrI4 = isOp(d1Op, ParticleOpcodes.fbraZImm4) | isOp(d1Op, ParticleOpcodes.fbraNImm4) |
        isOp(d1Op, ParticleOpcodes.fbraPImm4) | isOp(d1Op, ParticleOpcodes.fbraNZImm4) |
        isOp(d1Op, ParticleOpcodes.bbraZImm4) | isOp(d1Op, ParticleOpcodes.bbraNImm4) |
        isOp(d1Op, ParticleOpcodes.bbraPImm4) | isOp(d1Op, ParticleOpcodes.bbraNZImm4);
    final d1IsCondBrI8 = isOp(d1Op, ParticleOpcodes.fbraZImm8) | isOp(d1Op, ParticleOpcodes.fbraNImm8) |
        isOp(d1Op, ParticleOpcodes.fbraPImm8) | isOp(d1Op, ParticleOpcodes.fbraNZImm8) |
        isOp(d1Op, ParticleOpcodes.bbraZImm8) | isOp(d1Op, ParticleOpcodes.bbraNImm8) |
        isOp(d1Op, ParticleOpcodes.bbraPImm8) | isOp(d1Op, ParticleOpcodes.bbraNZImm8);
    final d1IsDisp16Br = isOp(d1Op, ParticleOpcodes.braDisp16) | isOp(d1Op, ParticleOpcodes.rjumpDisp16) |
        isOp(d1Op, ParticleOpcodes.braZDisp16) | isOp(d1Op, ParticleOpcodes.braNZDisp16) |
        isOp(d1Op, ParticleOpcodes.braNDisp16) | isOp(d1Op, ParticleOpcodes.braPDisp16) |
        isOp(d1Op, ParticleOpcodes.beqDisp16) | isOp(d1Op, ParticleOpcodes.bneDisp16);
    final d1IsJmp = isOp(d1Op, ParticleOpcodes.jmp);
    final d1IsRjump = isOp(d1Op, ParticleOpcodes.rjump);
    final d1IsRjumpD16 = isOp(d1Op, ParticleOpcodes.rjumpDisp16);
    final d1IsBranchReg = isOp(d1Op, ParticleOpcodes.branch);
    final d1IsJtbl = isOp(d1Op, ParticleOpcodes.jtbl);
    final d1IsAnyCtl = d1IsFbra | d1IsBbra | d1IsCondBrR | d1IsCondBrI4 | d1IsCondBrI8 |
        d1IsDisp16Br | d1IsJmp | d1IsRjump | d1IsBranchReg | d1IsJtbl;

    final d1IsHalt = isOp(d1Op, ParticleOpcodes.haltOp);
    final d1IsTas = isOp(d1Op, ParticleOpcodes.tas);
    final d1IsCpuinfo = isOp(d1Op, ParticleOpcodes.cpuinfo);
    final d1IsXchg = isOp(d1Op, ParticleOpcodes.xchg);
    final d1IsXchgAll = isOp(d1Op, ParticleOpcodes.xchgAll);
    final d1IsXchgMost = isOp(d1Op, ParticleOpcodes.xchgMost);
    final d1IsXchgAny = d1IsXchg | d1IsXchgAll | d1IsXchgMost;

    final d1UseR14A = d1IsPush8 | d1IsCmpR14 | d1IsCondBrI8;
    final d1SrcA = mux<Logic>(d1UseR14A, Const(14, width: 4), d1Rl);
    final d1SrcB = d1Rr;
    final d1Dst = mux<Logic>(
      d1IsJmp | d1IsRjump | d1IsRjumpD16 | d1IsLea | d1IsLdi | d1IsLdis | d1IsTas,
      d1Rl,
      mux<Logic>(
        d1IsImm8 | d1IsNegImm8 | d1IsPush8 | d1IsCmpR14,
        Const(14, width: 4),
        d1Rr,
      ),
    );
    final d1UseKs = d1IsAdd | d1IsAddI4 | d1IsSub | d1IsSubI4 | d1IsNeg;
    final d1SimpleWrites = d1IsLdReg | d1IsImm4 | d1IsImm8 | d1IsNegImm4 | d1IsNegImm8 |
        d1IsLdi | d1IsLdis | d1IsAnd | d1IsAndI4 | d1IsOr | d1IsOrI4 |
        d1IsXor | d1IsXorI4 | d1IsNot | d1IsNez;
    final d1IsLinkOp = d1IsJmp | d1IsRjump | d1IsRjumpD16;
    final d1IsMisc = d1IsSext8 | d1IsSext16 | d1IsRev32 | d1IsBitAny | d1IsLinkOp |
        d1IsPush4 | d1IsPush8 | d1IsLea | d1IsBextr | d1IsBextrImm | d1IsClz;
    final d1WritesRd = d1SimpleWrites | d1UseKs | d1IsShiftAny | d1IsMulAny |
        d1IsDivAny | d1IsCmpAny | d1IsMemLd | d1IsTas | d1IsMisc | d1IsCpuinfo;
    final d1NeedsA = ~(d1IsImm4 | d1IsImm8 | d1IsNegImm4 | d1IsNegImm8 | d1IsLdi |
        d1IsLdis | d1IsLea | d1IsFbra | d1IsBbra | d1IsHalt | d1IsXchgAny |
        d1IsCpuinfo | d1IsRjump | d1IsRjumpD16 | d1IsBranchReg | d1IsJtbl |
        d1IsCondBrI4 | d1IsDisp16Br | d1IsPush4 | d1IsSext8 | d1IsSext16 |
        d1IsRev32 | d1IsBitImm4 | d1IsShiftImm | d1IsAddI4 | d1IsSubI4 |
        d1IsAndI4 | d1IsOrI4 | d1IsXorI4 | d1IsMullI4 | d1IsMulhI4 |
        d1IsSmulhI4 | d1IsMulhsuI4 | d1IsDivI4 | d1IsModI4 | d1IsSdivI4 |
        d1IsSmodI4 | d1IsSltI4 | d1IsSsltI4 | d1IsSltNegI4 | d1IsSsltNegI4 |
        d1IsJmp);
    final d1ReadsA = d1NeedsA | d1IsMemLd | d1IsMemSt | d1IsTas | d1IsClz |
        d1IsBextrImm | d1IsCondBrR | d1IsCondBrI8 | d1IsPush8 | d1IsCmpR14 |
        isOp(d1Op, ParticleOpcodes.beqDisp16) | isOp(d1Op, ParticleOpcodes.bneDisp16);
    final d1ReadsB = ~(d1IsImm4 | d1IsImm8 | d1IsNegImm4 | d1IsNegImm8 | d1IsLdi |
        d1IsLdis | d1IsLea | d1IsFbra | d1IsBbra | d1IsHalt | d1IsXchgAll |
        d1IsXchgMost | d1IsCpuinfo | d1IsPush8 | d1IsCmpR14 | d1IsCondBrI8 |
        d1IsClz | d1IsBextrImm);

    // =========================================================================
    // Pure-FF Scoreboard (1 bit per register; R0 always 0) + Single RF Write Port
    // =========================================================================
    // Mul/Div/KS/Shift are ALL non-blocking (launch in 1 cycle, complete out-of-order via busyQ!).
    // Only dmem / TAS still holds EX Phase 2.
    final d1IsMultiCycle = d1IsMemAny | d1IsTas;
    final d1IsSerialize = d1IsAnyCtl | d1IsHalt | d1IsXchgAny;
    // Also serialize on `r1` being a multi-cycle op? No: r1 moves into EX while D1 waits only if EX stalls.
    // 1-deep RF1 stage register between D1 and EX (matches RfFlat16's 2-cycle read!).
    final r1ValidQ = Logic(name: 'r1ValidQ');
    final r1OpQ = Logic(name: 'r1OpQ', width: 8);
    final r1PcQ = Logic(name: 'r1PcQ', width: pcWidth);
    final r1RrQ = Logic(name: 'r1RrQ', width: 4);
    final r1RlQ = Logic(name: 'r1RlQ', width: 4);
    final r1Imm8Q = Logic(name: 'r1Imm8Q', width: 8);
    final r1Hw1Q = Logic(name: 'r1Hw1Q', width: 16);
    final r1DstQ = Logic(name: 'r1DstQ', width: 4);
    final r1WritesQ = Logic(name: 'r1WritesQ');
    final r1IsTwoWordQ = Logic(name: 'r1IsTwoWordQ');
    final r1IsMultiQ = Logic(name: 'r1IsMultiQ');
    final r1IsSerQ = Logic(name: 'r1IsSerQ');
    final exIsMultiQ = Logic(name: 'exIsMultiQ');
    final exIsSerQ = Logic(name: 'exIsSerQ');

    final busyQ = Logic(name: 'busyQ', width: 16);
    final exBusyQ = Logic(name: 'exBusyQ'); // 1 when exPhaseQ != 0
    final rfStageQ = Logic(name: 'rfStageQ'); // kept for minimal diff
    final d2ValidQ = Logic(name: 'd2ValidQ');

    // Check hazards against pure-FF busyQ (zero 32-bit bypass mux!).
    Logic busyAt(Logic idx) {
      Logic acc = Const(0);
      for (var i = 1; i < 16; i++) {
        acc = acc | (busyQ[i] & idx.eq(Const(i, width: 4)));
      }
      return acc;
    }

    final exPhaseQ = Logic(name: 'exPhaseQ', width: 2); // 0=idle, 1=exec, 2=wait
    final r1SrcAQ = Logic(name: 'r1SrcAQ', width: 4);
    final r1SrcBQ = Logic(name: 'r1SrcBQ', width: 4);
    // Non-blocking MulSplit64 & DivSplit32 state (out-of-order completion via busyQ!).
    final mulInFlightQ = Logic(name: 'mulInFlightQ');
    final mulDstQ = Logic(name: 'mulDstQ', width: 4);
    final mulPendQ = Logic(name: 'mulPendQ');
    final mulResQ = Logic(name: 'mulResQ', width: 32);
    final divInFlightQ = Logic(name: 'divInFlightQ');
    final divDstQ = Logic(name: 'divDstQ', width: 4);
    final divRemQ = Logic(name: 'divRemQ');
    final divPendQ = Logic(name: 'divPendQ');
    final divResQ = Logic(name: 'divResQ', width: 32);
    // Non-blocking KsSplit32Pipe & ShiftSplit32Pipe state (out-of-order completion via busyQ!).
    final ksInFlightQ = Logic(name: 'ksInFlightQ');
    final ksCntQ = Logic(name: 'ksCntQ', width: 2);
    final ksDstQ = Logic(name: 'ksDstQ', width: 4);
    final ksIsCmpQ = Logic(name: 'ksIsCmpQ');
    final ksCmpOpQ = Logic(name: 'ksCmpOpQ', width: 3); // 0=LTU,1=LTS,2=EQ,3=NE,4=LEU,5=LES
    final ksCmpSDiffQ = Logic(name: 'ksCmpSDiffQ');
    final ksCmpASignQ = Logic(name: 'ksCmpASignQ');
    final ksPendQ = Logic(name: 'ksPendQ');
    final ksResQ = Logic(name: 'ksResQ', width: 32);
    final shInFlightQ = Logic(name: 'shInFlightQ');
    final shCntQ = Logic(name: 'shCntQ', width: 2);
    final shDstQ = Logic(name: 'shDstQ', width: 4);
    final shPendQ = Logic(name: 'shPendQ');
    final shResQ = Logic(name: 'shResQ', width: 32);

    final exHold = exPhaseQ.eq(Const(2, width: 2)) |
        (exPhaseQ.eq(Const(1, width: 2)) & exIsMultiQ);
    final serInFlight = (r1ValidQ & r1IsSerQ) | (exPhaseQ.gt(Const(0, width: 2)) & exIsSerQ);
    final r1ReadyToAdvance = r1ValidQ & ~exHold;
    final d1NeedsKs = d1UseKs | d1IsCmpAny | d1IsMemModPtr;
    final r1IsMulQ = Logic(name: 'r1IsMulQ');
    final r1IsDivQ = Logic(name: 'r1IsDivQ');
    final r1NeedsKsQ = Logic(name: 'r1NeedsKsQ');
    final r1IsShiftQ = Logic(name: 'r1IsShiftQ');
    final exIsMulQ = Logic(name: 'exIsMulQ');
    final exIsDivQ = Logic(name: 'exIsDivQ');
    final exNeedsKsQ = Logic(name: 'exNeedsKsQ');
    final exIsShiftQ = Logic(name: 'exIsShiftQ');
    final exP1 = exPhaseQ.eq(Const(1, width: 2));
    final allUnitsIdle = ~busyQ.or() & ~r1ValidQ & ~exBusyQ &
        ~mulInFlightQ & ~mulPendQ & ~divInFlightQ & ~divPendQ &
        ~ksInFlightQ & ~ksPendQ & ~shInFlightQ & ~shPendQ;
    final d1SrcHazard = (d1ReadsA & busyAt(d1SrcA)) | (d1ReadsB & busyAt(d1SrcB)) |
        (d1WritesRd & busyAt(d1Dst)) |
        (d1IsMulAny & (mulInFlightQ | mulPendQ | (r1ValidQ & r1IsMulQ) | (exP1 & exIsMulQ))) |
        (d1IsDivAny & (divInFlightQ | divPendQ | (r1ValidQ & r1IsDivQ) | (exP1 & exIsDivQ))) |
        (d1NeedsKs & (ksInFlightQ | ksPendQ | (r1ValidQ & r1NeedsKsQ) | (exP1 & exNeedsKsQ))) |
        (d1IsShiftAny & (shInFlightQ | shPendQ | (r1ValidQ & r1IsShiftQ) | (exP1 & exIsShiftQ))) |
        ((d1IsXchgAny | d1IsHalt) & ~allUnitsIdle);
    // True overlapped D1 -> RF1 -> EX issue!
    final d1CanIssue = d1IsReady & ~d1SrcHazard & ~serInFlight &
        ~(r1ValidQ & exHold) & ~exHold & ~redirectEn & ~haltedQ;

    // Flat one-hot 16x32 RF (with shadow bank).
    // Keep refreshing r1's registers while r1 waits on exHold so dataAQ/dataBQ
    // are always 100% aligned when r1 enters EX!
    final rfRsA = mux<Logic>(r1ValidQ & exHold, r1SrcAQ, d1SrcA);
    final rfRsB = mux<Logic>(r1ValidQ & exHold, r1SrcBQ, d1SrcB);
    final wbEnQ = Logic(name: 'wbEnQ');
    final wbAddrQ = Logic(name: 'wbAddrQ', width: 4);
    final wbDataQ = Logic(name: 'wbDataQ', width: 32);
    final xchgEnQ = Logic(name: 'xchgEnQ');
    final xchgAllQ = Logic(name: 'xchgAllQ');
    final xchgMostQ = Logic(name: 'xchgMostQ');
    final xchgIdxQ = Logic(name: 'xchgIdxQ', width: 4);

    final rf = RfFlat16(
      clk: clk,
      reset: reset,
      rsA: rfRsA,
      rsB: rfRsB,
      wrEn: wbEnQ,
      wrAddr: wbAddrQ,
      wrData: wbDataQ,
      enableShadowBank: true,
      xchgEn: xchgEnQ,
      xchgAllEn: xchgAllQ,
      xchgMostEn: xchgMostQ,
      xchgRegIdx: xchgIdxQ,
    );

    // =========================================================================
    // D2 -> EX: Issued instruction registers (pure FFs!)
    // =========================================================================
    final exOpQ = Logic(name: 'exOpQ', width: 8);
    final exPcQ = Logic(name: 'exPcQ', width: pcWidth);
    final exRrQ = Logic(name: 'exRrQ', width: 4);
    final exRlQ = Logic(name: 'exRlQ', width: 4);
    final exImm8Q = Logic(name: 'exImm8Q', width: 8);
    final exHw1Q = Logic(name: 'exHw1Q', width: 16);
    final exDstQ = Logic(name: 'exDstQ', width: 4);
    final exWritesQ = Logic(name: 'exWritesQ');
    final exIsTwoWordQ = Logic(name: 'exIsTwoWordQ');
    final rfA = rf.rDataA;
    final rfB = rf.rDataB;
    final exRegAQ = Logic(name: 'exRegAQ', width: 32);
    final exRegBQ = Logic(name: 'exRegBQ', width: 32);
    // In EX Phase 1, read live RF FF outputs (rfA/rfB); in Phase 2, read latched exRegAQ/exRegBQ!
    final curA = mux<Logic>(exPhaseQ.eq(Const(1, width: 2)), rfA, exRegAQ);
    final curB = mux<Logic>(exPhaseQ.eq(Const(1, width: 2)), rfB, exRegBQ);

    // Execution op decode on exOpQ.
    final opQ = exOpQ;
    final rrQ = exRrQ;
    final rlQ = exRlQ;
    final imm8Q = exImm8Q;
    final hw1Q = exHw1Q;

    final isImm4 = isOp(opQ, ParticleOpcodes.ldImm4);
    final isImm8 = isOp(opQ, ParticleOpcodes.ldImm8);
    final isNegImm4 = isOp(opQ, ParticleOpcodes.ldNegImm4);
    final isNegImm8 = isOp(opQ, ParticleOpcodes.ldNegImm8);
    final isPush4 = isOp(opQ, ParticleOpcodes.push4);
    final isPush8 = isOp(opQ, ParticleOpcodes.push8);
    final isLdi = isOp(opQ, ParticleOpcodes.ldi);
    final isLdis = isOp(opQ, ParticleOpcodes.ldis);
    final isLea = isOp(opQ, ParticleOpcodes.lea);
    final isLdReg = isOp(opQ, ParticleOpcodes.ld);

    final isAdd = isOp(opQ, ParticleOpcodes.add) | isOp(opQ, ParticleOpcodes.sadd);
    final isAddI4 = isOp(opQ, ParticleOpcodes.addImm4) | isOp(opQ, ParticleOpcodes.saddImm4);
    final isSub = isOp(opQ, ParticleOpcodes.sub) | isOp(opQ, ParticleOpcodes.ssub);
    final isSubI4 = isOp(opQ, ParticleOpcodes.subImm4) | isOp(opQ, ParticleOpcodes.ssubImm4);
    final isNeg = isOp(opQ, ParticleOpcodes.neg);
    final isAnd = isOp(opQ, ParticleOpcodes.andOp);
    final isOr = isOp(opQ, ParticleOpcodes.orOp);
    final isXor = isOp(opQ, ParticleOpcodes.xorOp);
    final isAndI4 = isOp(opQ, ParticleOpcodes.andImm4);
    final isOrI4 = isOp(opQ, ParticleOpcodes.orImm4);
    final isXorI4 = isOp(opQ, ParticleOpcodes.xorImm4);
    final isNot = isOp(opQ, ParticleOpcodes.notOp);
    final isNez = isOp(opQ, ParticleOpcodes.nezOp);
    final isUseKs = isAdd | isAddI4 | isSub | isSubI4 | isNeg;

    final isShl = isOp(opQ, ParticleOpcodes.shiftL);
    final isShr = isOp(opQ, ParticleOpcodes.shiftR);
    final isSar = isOp(opQ, ParticleOpcodes.ashiftR);
    final isRol = isOp(opQ, ParticleOpcodes.rotL);
    final isRor = isOp(opQ, ParticleOpcodes.rotR);
    final isShlI4 = isOp(opQ, ParticleOpcodes.shiftLImm4);
    final isShrI4 = isOp(opQ, ParticleOpcodes.shiftRImm4);
    final isSarI4 = isOp(opQ, ParticleOpcodes.ashiftRImm4);
    final isRolI4 = isOp(opQ, ParticleOpcodes.rotLImm4);
    final isRorI4 = isOp(opQ, ParticleOpcodes.rotRImm4);
    final isShiftAny = isShl | isShr | isSar | isRol | isRor |
        isShlI4 | isShrI4 | isSarI4 | isRolI4 | isRorI4;
    final isShImm = isShlI4 | isShrI4 | isSarI4 | isRolI4 | isRorI4;

    final isMull = isOp(opQ, ParticleOpcodes.mull);
    final isMulh = isOp(opQ, ParticleOpcodes.mulh);
    final isSmulh = isOp(opQ, ParticleOpcodes.smulh);
    final isMulhsu = isOp(opQ, ParticleOpcodes.mulhsu);
    final isMullI4 = isOp(opQ, ParticleOpcodes.mullImm4);
    final isMulhI4 = isOp(opQ, ParticleOpcodes.mulhImm4);
    final isSmulhI4 = isOp(opQ, ParticleOpcodes.smulhImm4);
    final isMulhsuI4 = isOp(opQ, ParticleOpcodes.mulhsuImm4);
    final isMulAny = isMull | isMulh | isSmulh | isMulhsu |
        isMullI4 | isMulhI4 | isSmulhI4 | isMulhsuI4;
    final isMulImm4 = isMullI4 | isMulhI4 | isSmulhI4 | isMulhsuI4;
    final isMulHigh = isMulh | isSmulh | isMulhsu | isMulhI4 | isSmulhI4 | isMulhsuI4;
    final isMulASigned = isSmulh | isMulhsu | isSmulhI4 | isMulhsuI4;
    final isMulBSigned = isSmulh | isSmulhI4;

    final isDiv = isOp(opQ, ParticleOpcodes.div);
    final isMod = isOp(opQ, ParticleOpcodes.mod);
    final isSdiv = isOp(opQ, ParticleOpcodes.sdiv);
    final isSmod = isOp(opQ, ParticleOpcodes.smod);
    final isDivI4 = isOp(opQ, ParticleOpcodes.divImm4);
    final isModI4 = isOp(opQ, ParticleOpcodes.modImm4);
    final isSdivI4 = isOp(opQ, ParticleOpcodes.sdivImm4);
    final isSmodI4 = isOp(opQ, ParticleOpcodes.smodImm4);
    final isDivAny = isDiv | isMod | isSdiv | isSmod |
        isDivI4 | isModI4 | isSdivI4 | isSmodI4;
    final isDivImm4 = isDivI4 | isModI4 | isSdivI4 | isSmodI4;
    final isDivSigned = isSdiv | isSmod | isSdivI4 | isSmodI4;
    final isDivRem = isMod | isSmod | isModI4 | isSmodI4;

    final isSlt = isOp(opQ, ParticleOpcodes.slt);
    final isSslt = isOp(opQ, ParticleOpcodes.sslt);
    final isSeq = isOp(opQ, ParticleOpcodes.seq);
    final isSne = isOp(opQ, ParticleOpcodes.sne);
    final isSle = isOp(opQ, ParticleOpcodes.sle);
    final isSsle = isOp(opQ, ParticleOpcodes.ssle);
    final isSltI4 = isOp(opQ, ParticleOpcodes.sltImm4);
    final isSsltI4 = isOp(opQ, ParticleOpcodes.ssltImm4);
    final isSltNegI4 = isOp(opQ, ParticleOpcodes.sltNegImm4);
    final isSsltNegI4 = isOp(opQ, ParticleOpcodes.ssltNegImm4);
    final isSltR14I8 = isOp(opQ, ParticleOpcodes.sltR14Imm8);
    final isSsltR14I8 = isOp(opQ, ParticleOpcodes.ssltR14Imm8);
    final isSltR14NegI8 = isOp(opQ, ParticleOpcodes.sltR14NegImm8);
    final isSsltR14NegI8 = isOp(opQ, ParticleOpcodes.ssltR14NegImm8);
    final isCmpR14 = isSltR14I8 | isSsltR14I8 | isSltR14NegI8 | isSsltR14NegI8;
    final isCmpNegImm = isSltNegI4 | isSsltNegI4 | isSltR14NegI8 | isSsltR14NegI8;
    final isCmpAny = isSlt | isSslt | isSeq | isSne | isSle | isSsle |
        isSltI4 | isSsltI4 | isSltNegI4 | isSsltNegI4 | isCmpR14;

    final opHi = opQ.getRange(4, 8);
    final opLo = opQ.getRange(0, 4);
    final isMem8 = opHi.eq(Const(0x1, width: 4));
    final isMem16 = opHi.eq(Const(0x2, width: 4));
    final isMem32 = opHi.eq(Const(0x3, width: 4));
    final isMemRange = isMem8 | isMem16 | isMem32;
    final isMemLd = isMemRange & opLo.lt(Const(5, width: 4));
    final isMemSt = isMemRange & opLo.gte(Const(5, width: 4)) & opLo.lte(Const(9, width: 4));
    final isMemAny = isMemLd | isMemSt;
    final isMemPre = isMemRange &
        (opLo.eq(Const(1, width: 4)) | opLo.eq(Const(3, width: 4)) |
         opLo.eq(Const(6, width: 4)) | opLo.eq(Const(8, width: 4)));
    final isMemDec = isMemRange &
        (opLo.eq(Const(3, width: 4)) | opLo.eq(Const(4, width: 4)) |
         opLo.eq(Const(8, width: 4)) | opLo.eq(Const(9, width: 4)));
    final isMemModPtr = isMemRange & ~opLo.eq(Const(0, width: 4)) & ~opLo.eq(Const(5, width: 4));
    final memSize = mux<Logic>(isMem32, Const(2, width: 2), mux<Logic>(isMem16, Const(1, width: 2), Const(0, width: 2)));

    final isSext8 = isOp(opQ, ParticleOpcodes.sext8);
    final isSext16 = isOp(opQ, ParticleOpcodes.sext16);
    final isRev32 = isOp(opQ, ParticleOpcodes.rev32);
    final isBextr = isOp(opQ, ParticleOpcodes.bextr);
    final isBextrImm = isOp(opQ, ParticleOpcodes.bextrImm);
    final isClz = isOp(opQ, ParticleOpcodes.clz);
    final isBset = isOp(opQ, ParticleOpcodes.bset);
    final isBclr = isOp(opQ, ParticleOpcodes.bclr);
    final isBinv = isOp(opQ, ParticleOpcodes.binv);
    final isBget = isOp(opQ, ParticleOpcodes.bget);
    final isBsetI4 = isOp(opQ, ParticleOpcodes.bsetImm4);
    final isBclrI4 = isOp(opQ, ParticleOpcodes.bclrImm4);
    final isBinvI4 = isOp(opQ, ParticleOpcodes.binvImm4);
    final isBgetI4 = isOp(opQ, ParticleOpcodes.bgetImm4);
    final isBitImm4 = isBsetI4 | isBclrI4 | isBinvI4 | isBgetI4;
    final isBitAny = isBset | isBclr | isBinv | isBget | isBitImm4;

    final isFbra = isOp(opQ, ParticleOpcodes.fbraImm8);
    final isBbra = isOp(opQ, ParticleOpcodes.bbraImm8);
    final isFbraZR = isOp(opQ, ParticleOpcodes.fbraZR);
    final isFbraNR = isOp(opQ, ParticleOpcodes.fbraNR);
    final isFbraPR = isOp(opQ, ParticleOpcodes.fbraPR);
    final isBbraZR = isOp(opQ, ParticleOpcodes.bbraZR);
    final isBbraNR = isOp(opQ, ParticleOpcodes.bbraNR);
    final isBbraPR = isOp(opQ, ParticleOpcodes.bbraPR);
    final isFbraZI4 = isOp(opQ, ParticleOpcodes.fbraZImm4);
    final isFbraNI4 = isOp(opQ, ParticleOpcodes.fbraNImm4);
    final isFbraPI4 = isOp(opQ, ParticleOpcodes.fbraPImm4);
    final isFbraNZI4 = isOp(opQ, ParticleOpcodes.fbraNZImm4);
    final isBbraZI4 = isOp(opQ, ParticleOpcodes.bbraZImm4);
    final isBbraNI4 = isOp(opQ, ParticleOpcodes.bbraNImm4);
    final isBbraPI4 = isOp(opQ, ParticleOpcodes.bbraPImm4);
    final isBbraNZI4 = isOp(opQ, ParticleOpcodes.bbraNZImm4);
    final isFbraZI8 = isOp(opQ, ParticleOpcodes.fbraZImm8);
    final isFbraNI8 = isOp(opQ, ParticleOpcodes.fbraNImm8);
    final isFbraPI8 = isOp(opQ, ParticleOpcodes.fbraPImm8);
    final isFbraNZI8 = isOp(opQ, ParticleOpcodes.fbraNZImm8);
    final isBbraZI8 = isOp(opQ, ParticleOpcodes.bbraZImm8);
    final isBbraNI8 = isOp(opQ, ParticleOpcodes.bbraNImm8);
    final isBbraPI8 = isOp(opQ, ParticleOpcodes.bbraPImm8);
    final isBbraNZI8 = isOp(opQ, ParticleOpcodes.bbraNZImm8);
    final isBraZDisp16 = isOp(opQ, ParticleOpcodes.braZDisp16);
    final isBraNZDisp16 = isOp(opQ, ParticleOpcodes.braNZDisp16);
    final isBraNDisp16 = isOp(opQ, ParticleOpcodes.braNDisp16);
    final isBraPDisp16 = isOp(opQ, ParticleOpcodes.braPDisp16);
    final isBraDisp16 = isOp(opQ, ParticleOpcodes.braDisp16);
    final isRjumpDisp16 = isOp(opQ, ParticleOpcodes.rjumpDisp16);
    final isBeqDisp16 = isOp(opQ, ParticleOpcodes.beqDisp16);
    final isBneDisp16 = isOp(opQ, ParticleOpcodes.bneDisp16);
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
    final isJmp = isOp(opQ, ParticleOpcodes.jmp);
    final isRjump = isOp(opQ, ParticleOpcodes.rjump);
    final isBranchReg = isOp(opQ, ParticleOpcodes.branch);
    final isJtbl = isOp(opQ, ParticleOpcodes.jtbl);
    final isLinkOp = isJmp | isRjump | isRjumpDisp16;
    final isHalt = isOp(opQ, ParticleOpcodes.haltOp);
    final isTas = isOp(opQ, ParticleOpcodes.tas);
    final isCpuinfo = isOp(opQ, ParticleOpcodes.cpuinfo);
    final isXchg = isOp(opQ, ParticleOpcodes.xchg);
    final isXchgAll = isOp(opQ, ParticleOpcodes.xchgAll);
    final isXchgMost = isOp(opQ, ParticleOpcodes.xchgMost);

    // =========================================================================
    // Functional Units (verified <= 1.0 ns blocks!)
    // =========================================================================
    final ksAQ = Logic(name: 'ksAQ', width: 32);
    final ksBQ = Logic(name: 'ksBQ', width: 32);
    final ksCinQ = Logic(name: 'ksCinQ');
    final ks = KsSplit32Pipe(clk: clk, reset: reset, a: ksAQ, b: ksBQ, cin: ksCinQ);

    final shStartQ = Logic(name: 'shStartQ');
    final shOpQ = Logic(name: 'shOpQ', width: 3);
    final shamtQ = Logic(name: 'shamtQ', width: 5);
    final shDataQ = Logic(name: 'shDataQ', width: 32);
    final sh = ShiftSplit32Pipe(
      clk: clk,
      reset: reset,
      validIn: shStartQ,
      data: shDataQ,
      shamt: shamtQ,
      op: shOpQ,
    );

    final mulStartQ = Logic(name: 'mulStartQ');
    final mulAQ = Logic(name: 'mulAQ', width: 33);
    final mulBQ = Logic(name: 'mulBQ', width: 33);
    final mulHighQ = Logic(name: 'mulHighQ');
    final mul = MulSplit64(
      clk: clk,
      reset: reset,
      start: mulStartQ,
      a33: mulAQ,
      b33: mulBQ,
      wantHigh: mulHighQ,
    );

    final divStartQ = Logic(name: 'divStartQ');
    final divAQ = Logic(name: 'divAQ', width: 32);
    final divBQ = Logic(name: 'divBQ', width: 32);
    final divSignedQ = Logic(name: 'divSignedQ');
    final div = DivSplit32(
      clk: clk,
      reset: reset,
      start: divStartQ,
      isSigned: divSignedQ,
      dividend: divAQ,
      divisor: divBQ,
    );

    // Pure-FF data memory request outputs.
    final dmemReQ = Logic(name: 'dmemReQ');
    final dmemWeQ = Logic(name: 'dmemWeQ');
    final dmemAddrQ = Logic(name: 'dmemAddrQ', width: dmemAddrWidth);
    final dmemWDataQ = Logic(name: 'dmemWDataQ', width: 32);
    final dmemWMaskQ = Logic(name: 'dmemWMaskQ', width: 32);
    final memByteOffQ = Logic(name: 'memByteOffQ', width: 2);
    final memWaitQ = Logic(name: 'memWaitQ');
    final memKsCntQ = Logic(name: 'memKsCntQ', width: 2);
    final memIssuedQ = Logic(name: 'memIssuedQ');
    final memPtrNextQ = Logic(name: 'memPtrNextQ', width: 32);
    final memPtrWbQ = Logic(name: 'memPtrWbQ');
    final exWaitCntQ = Logic(name: 'exWaitCntQ', width: 2);
    final retireQ = Logic(name: 'retireQ');
    final lastPcQ = Logic(name: 'lastPcQ', width: pcWidth);
    final exResQ = Logic(name: 'exResQ', width: 32);
    final redirectEnQ = Logic(name: 'redirectEnQ');
    final redirectPcQ = Logic(name: 'redirectPcQ', width: pcWidth);
    redirectEn <= redirectEnQ;
    redirectPc <= redirectPcQ;

    // Operand preparation (pure combinational on exRegAQ/exRegBQ FFs).
    final imm4Z = rlQ.zeroExtend(32);
    final imm8Z = imm8Q.zeroExtend(32);
    final imm4Neg = Const(0, width: 32) - imm4Z;
    final imm8Neg = Const(0, width: 32) - imm8Z;
    final useSub = isSub | isSubI4 | isNeg | isCmpAny;
    final useImm4B = isAddI4 | isSubI4 | isAndI4 | isOrI4 | isXorI4 | isSltI4 | isSsltI4;
    final swapForSub = useImm4B | isSltNegI4 | isSsltNegI4 | isSub | (isCmpAny & ~isCmpR14);
    final cmpImm = mux<Logic>(
      isCmpR14,
      mux<Logic>(isCmpNegImm, imm8Neg, imm8Z),
      mux<Logic>(isCmpNegImm, imm4Neg, imm4Z),
    );
    final aluA = mux<Logic>(isNeg, Const(0, width: 32), mux<Logic>(swapForSub, curB, curA));
    final aluRawB = mux<Logic>(
      useImm4B | isSltNegI4 | isSsltNegI4 | isCmpR14,
      cmpImm,
      mux<Logic>(isSub | isCmpAny, curA, curB),
    );
    final aluB = mux<Logic>(useSub, ~aluRawB, aluRawB);

    final memSizeVal = mux<Logic>(isTas, Const(2, width: 2), memSize);
    final memStep = mux<Logic>(
      memSizeVal.eq(Const(2, width: 2)),
      Const(4, width: 32),
      mux<Logic>(memSizeVal.eq(Const(1, width: 2)), Const(2, width: 32), Const(1, width: 32)),
    );
    final memBase = mux<Logic>(isMemSt | isTas, curB, curA);
    final memStepB = mux<Logic>(isMemDec, ~memStep, memStep);

    final shiftOpVal = mux<Logic>(
      isShr | isShrI4,
      Const(1, width: 3),
      mux<Logic>(
        isSar | isSarI4,
        Const(2, width: 3),
        mux<Logic>(
          isRor | isRorI4,
          Const(3, width: 3),
          mux<Logic>(isRol | isRolI4, Const(4, width: 3), Const(0, width: 3)),
        ),
      ),
    );
    final shiftAmtVal = mux<Logic>(isShImm, [Const(0), rlQ].concat(), curB.getRange(0, 5));
    final shiftDataVal = mux<Logic>(isShImm, curB, curA);

    final mulAVal = mux<Logic>(isMulImm4, curB, curA);
    final mulBVal = mux<Logic>(isMulImm4, imm4Z, curB);
    final mulA33 = [mux<Logic>(isMulASigned, mulAVal[31], Const(0)), mulAVal].concat();
    final mulB33 = [mux<Logic>(isMulBSigned, mulBVal[31], Const(0)), mulBVal].concat();

    // Simple 1-cycle result mux.
    final rawSimpleB = mux<Logic>(useImm4B, imm4Z, curB);
    Logic simpleOut = curA;
    simpleOut = mux<Logic>(isImm4, imm4Z, simpleOut);
    simpleOut = mux<Logic>(isImm8, imm8Z, simpleOut);
    simpleOut = mux<Logic>(isNegImm4, imm4Neg, simpleOut);
    simpleOut = mux<Logic>(isNegImm8, imm8Neg, simpleOut);
    simpleOut = mux<Logic>(isLdi, hw1Q.zeroExtend(32), simpleOut);
    simpleOut = mux<Logic>(isLdis, hw1Q.signExtend(32), simpleOut);
    simpleOut = mux<Logic>(isAnd | isAndI4, curA & rawSimpleB, simpleOut);
    simpleOut = mux<Logic>(isOr | isOrI4, curA | rawSimpleB, simpleOut);
    simpleOut = mux<Logic>(isXor | isXorI4, curA ^ rawSimpleB, simpleOut);
    simpleOut = mux<Logic>(isNot, ~curA, simpleOut);
    simpleOut = mux<Logic>(isNez, curA.or().zeroExtend(32), simpleOut);
    simpleOut = mux<Logic>(isPush4, [curB.getRange(0, 28), rlQ].concat(), simpleOut);
    simpleOut = mux<Logic>(isPush8, [curA.getRange(0, 24), imm8Q].concat(), simpleOut);
    simpleOut = mux<Logic>(isSext8, curB.getRange(0, 8).signExtend(32), simpleOut);
    simpleOut = mux<Logic>(isSext16, curB.getRange(0, 16).signExtend(32), simpleOut);
    simpleOut = mux<Logic>(
      isRev32,
      [curB.getRange(0, 8), curB.getRange(8, 16), curB.getRange(16, 24), curB.getRange(24, 32)].concat(),
      simpleOut,
    );
    simpleOut = mux<Logic>(isJmp | isRjump, exPcQ + Const(2, width: pcWidth), simpleOut);
    simpleOut = mux<Logic>(isRjumpDisp16, exPcQ + Const(4, width: pcWidth), simpleOut);
    simpleOut = mux<Logic>(isLea, exPcQ + hw1Q.signExtend(pcWidth), simpleOut);
    // Bit ops.
    final bitIdx = mux<Logic>(isBitImm4, [Const(0), rlQ].concat(), curA.getRange(0, 5));
    final bitMask = [for (var i = 31; i >= 0; i--) bitIdx.eq(Const(i, width: 5))].concat();
    final bitOut = mux<Logic>(
      isBget | isBgetI4,
      (curB & bitMask).or().zeroExtend(32),
      mux<Logic>(
        isBinv | isBinvI4,
        curB ^ bitMask,
        mux<Logic>(isBclr | isBclrI4, curB & ~bitMask, curB | bitMask),
      ),
    );
    simpleOut = mux<Logic>(isBitAny, bitOut, simpleOut);
    // CLZ.
    Logic clzOut = Const(32, width: 32);
    for (var i = 0; i < 32; i++) {
      clzOut = mux<Logic>(curA[i], Const(31 - i, width: 32), clzOut);
    }
    simpleOut = mux<Logic>(isClz, clzOut, simpleOut);
    // BEXTR / BEXTR.I (1-step inside simple? For Phase 1 pipeline keep clean).
    final bxVal = mux<Logic>(isBextrImm, curA, curB);
    final bxAux = mux<Logic>(isBextrImm, hw1Q.zeroExtend(32), curA);
    final bxPos = bxAux.getRange(0, 5);
    final bxLen = bxAux.getRange(5, 10);
    final bxSgn = bxAux[15];
    final bxSh = bxVal >>> bxPos;
    final bxM = (Const(1, width: 32) << bxLen) - Const(1, width: 32);
    final bxZero = bxLen.eq(Const(0, width: 5));
    final bxTop = mux<Logic>(bxZero, Const(31, width: 5), bxLen - Const(1, width: 5));
    final bxMasked = mux<Logic>(bxZero, Const(0, width: 32), bxSh & bxM);
    final bxOut = mux<Logic>(bxSgn & (bxSh >> bxTop)[0] & ~bxZero, bxMasked | ~bxM, bxMasked);
    simpleOut = mux<Logic>(isBextr | isBextrImm, bxOut, simpleOut);
    // CPUINFO.
    final cpuinfoOut = mux<Logic>(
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
    simpleOut = mux<Logic>(isCpuinfo, cpuinfoOut, simpleOut);

    // Branch evaluation.
    final condVal = mux<Logic>(isCondBrI8, curA, curB);
    final cvZ = ~condVal.or();
    final cvN = condVal[31];
    final cvP = ~cvZ & ~cvN;
    final cvEq = curA.eq(curB);
    final brCond = (isFbraZR | isBbraZR | isFbraZI4 | isBbraZI4 | isFbraZI8 | isBbraZI8 | isBraZDisp16) & cvZ |
        (isFbraNR | isBbraNR | isFbraNI4 | isBbraNI4 | isFbraNI8 | isBbraNI8 | isBraNDisp16) & cvN |
        (isFbraPR | isBbraPR | isFbraPI4 | isBbraPI4 | isFbraPI8 | isBbraPI8 | isBraPDisp16) & cvP |
        (isFbraNZI4 | isBbraNZI4 | isFbraNZI8 | isBbraNZI8 | isBraNZDisp16) & ~cvZ |
        isBeqDisp16 & cvEq |
        isBneDisp16 & ~cvEq;
    final brTaken = isFbra | isBbra | isBraDisp16 | isRjump | isRjumpDisp16 | isBranchReg | isJtbl | isJmp | brCond;
    final jtblSh = mux<Logic>(
      rlQ[1],
      mux<Logic>(
        rlQ[0],
        [curB.getRange(0, pcWidth - 4), Const(0, width: 4)].concat(),
        [curB.getRange(0, pcWidth - 3), Const(0, width: 3)].concat(),
      ),
      mux<Logic>(
        rlQ[0],
        [curB.getRange(0, pcWidth - 2), Const(0, width: 2)].concat(),
        [curB.getRange(0, pcWidth - 1), Const(0)].concat(),
      ),
    );
    final disp16Bytes = [hw1Q.signExtend(pcWidth).getRange(0, pcWidth - 1), Const(0)].concat();
    final brOff = mux<Logic>(
      isJtbl,
      jtblSh,
      mux<Logic>(
        isCondBrR,
        [curA.getRange(0, pcWidth - 1), Const(0)].concat(),
        mux<Logic>(
          isRjump | isBranchReg,
          [curB.getRange(0, pcWidth - 1), Const(0)].concat(),
          mux<Logic>(
            isDisp16Br,
            disp16Bytes,
            mux<Logic>(
              isCondBrI4,
              [rlQ, Const(0)].concat().zeroExtend(pcWidth),
              [imm8Q, Const(0)].concat().zeroExtend(pcWidth),
            ),
          ),
        ),
      ),
    );
    final brTarget = mux<Logic>(
      isJmp,
      curB,
      mux<Logic>(
        isJtbl,
        exPcQ + Const(2, width: pcWidth) + brOff,
        mux<Logic>(isBrBack, exPcQ - brOff, exPcQ + brOff),
      ),
    );

    // Compare result off KS outputs.
    final cmpAVal = mux<Logic>(isCmpR14, curA, curB);
    final cmpBVal = mux<Logic>(
      isCmpR14,
      mux<Logic>(isCmpNegImm, imm8Neg, imm8Z),
      mux<Logic>(
        isSltI4 | isSsltI4,
        imm4Z,
        mux<Logic>(isSltNegI4 | isSsltNegI4, imm4Neg, curA),
      ),
    );
    final cmpSignedDiff = cmpAVal[31] ^ cmpBVal[31];
    final cmpLtu = ~ks.carry;
    final cmpLts = mux<Logic>(cmpSignedDiff, cmpAVal[31], cmpLtu);
    final cmpRes = mux<Logic>(
      isSeq,
      ks.zero,
      mux<Logic>(
        isSne,
        ~ks.zero,
        mux<Logic>(
          isSle,
          cmpLtu | ks.zero,
          mux<Logic>(
            isSsle,
            cmpLts | ks.zero,
            mux<Logic>(isSslt | isSsltI4 | isSsltNegI4 | isSsltR14I8 | isSsltR14NegI8, cmpLts, cmpLtu),
          ),
        ),
      ),
    );

    // Load extract / store align helpers.
    final ldByte = mux<Logic>(
      memByteOffQ[1],
      mux<Logic>(memByteOffQ[0], dRData.getRange(24, 32), dRData.getRange(16, 24)),
      mux<Logic>(memByteOffQ[0], dRData.getRange(8, 16), dRData.getRange(0, 8)),
    ).zeroExtend(32);
    final ldHalf = mux<Logic>(memByteOffQ[1], dRData.getRange(16, 32), dRData.getRange(0, 16)).zeroExtend(32);
    final ldVal = mux<Logic>(memSizeVal.eq(Const(2, width: 2)), dRData, mux<Logic>(memSizeVal.eq(Const(1, width: 2)), ldHalf, ldByte));

    // Fetch enqueue/dequeue control.
    final canFetch = ~haltedQ & ~redirectEn & fqCountQ.lt(Const(2, width: 3));
    final doDeq = ~redirectEn & fqCountQ.gt(Const(0, width: 3)) & (~d1ValidQ | d1NeedHw1Q | d1CanIssue);
    final doEnq = ~redirectEn & imemValid & fReqValidQ;

    // Next fetch-queue occupancy.
    final fqNextCnt = fqCountQ + doEnq.zeroExtend(3) - doDeq.zeroExtend(3);

    // Build busyQ clear/set helpers (non-blocking mul/div clear via wbAddrQ!).
    Logic oneHotBit(Logic idx) => [for (var i = 15; i >= 0; i--) i == 0 ? Const(0) : idx.eq(Const(i, width: 4))].concat();
    final setBusyMask = mux<Logic>(d1CanIssue & d1WritesRd, oneHotBit(d1Dst), Const(0, width: 16)) |
        mux<Logic>(d1CanIssue & d1IsMemModPtr, oneHotBit(mux<Logic>(d1IsMemSt, d1Rr, d1Rl)), Const(0, width: 16));
    final clrBusyMask = mux<Logic>(wbEnQ, oneHotBit(wbAddrQ), Const(0, width: 16));
    // Track whether EX is driving wbEnQ this cycle (so pending mul/div/ks/sh take idle WB slots cleanly).
    final exWbThisCycle = (exPhaseQ.eq(Const(1, width: 2)) & ~isHalt & ~(isXchg | isXchgAll | isXchgMost) &
            ~(isUseKs | isCmpAny | isMulAny | isDivAny | isShiftAny | isMemAny | isTas) & exWritesQ) |
        (exPhaseQ.eq(Const(2, width: 2)) & (memPtrWbQ |
            (memWaitQ & ~isMemModPtr & memIssuedQ & (isMemSt | dValid) & (isMemLd | isTas)) |
            (memWaitQ & isMemModPtr & memKsCntQ.eq(Const(3, width: 2)) & memIssuedQ & (isMemSt | dValid) & (isMemLd | isTas))));
    // Registered compare result for non-blocking KsSplit32Pipe.
    final ksCmpLtu = ~ks.carry;
    final ksCmpLts = mux<Logic>(ksCmpSDiffQ, ksCmpASignQ, ksCmpLtu);
    final ksCmpOut = mux<Logic>(
      ksCmpOpQ.eq(Const(2, width: 3)),
      ks.zero,
      mux<Logic>(
        ksCmpOpQ.eq(Const(3, width: 3)),
        ~ks.zero,
        mux<Logic>(
          ksCmpOpQ.eq(Const(4, width: 3)),
          ksCmpLtu | ks.zero,
          mux<Logic>(
            ksCmpOpQ.eq(Const(5, width: 3)),
            ksCmpLts | ks.zero,
            mux<Logic>(ksCmpOpQ.eq(Const(1, width: 3)), ksCmpLts, ksCmpLtu),
          ),
        ),
      ),
    );
    Logic cmpOpEnc = Const(0, width: 3);
    cmpOpEnc = mux<Logic>(isSslt | isSsltI4 | isSsltNegI4 | isSsltR14I8 | isSsltR14NegI8, Const(1, width: 3), cmpOpEnc);
    cmpOpEnc = mux<Logic>(isSeq, Const(2, width: 3), cmpOpEnc);
    cmpOpEnc = mux<Logic>(isSne, Const(3, width: 3), cmpOpEnc);
    cmpOpEnc = mux<Logic>(isSle, Const(4, width: 3), cmpOpEnc);
    cmpOpEnc = mux<Logic>(isSsle, Const(5, width: 3), cmpOpEnc);

    // =========================================================================
    // Sequential Pipeline State
    // =========================================================================
    Sequential(clk, reset: reset, resetValues: {
      fPcQ: Const(0x100, width: pcWidth),
      fReqValidQ: Const(0),
      fReqPcQ: Const(0, width: pcWidth),
      fqData0: Const(0, width: 16), fqData1: Const(0, width: 16),
      fqData2: Const(0, width: 16), fqData3: Const(0, width: 16),
      fqPc0: Const(0, width: pcWidth), fqPc1: Const(0, width: pcWidth),
      fqPc2: Const(0, width: pcWidth), fqPc3: Const(0, width: pcWidth),
      fqHeadQ: Const(0, width: 2),
      fqTailQ: Const(0, width: 2),
      fqCountQ: Const(0, width: 3),
      haltedQ: Const(0),
      d1ValidQ: Const(0),
      d1PcQ: Const(0, width: pcWidth),
      d1Hw0Q: Const(0, width: 16),
      d1Hw1Q: Const(0, width: 16),
      d1NeedHw1Q: Const(0),
      busyQ: Const(0, width: 16),
      exBusyQ: Const(0),
      rfStageQ: Const(0),
      d2ValidQ: Const(0),
      r1ValidQ: Const(0),
      r1SrcAQ: Const(0, width: 4),
      r1SrcBQ: Const(0, width: 4),
      r1OpQ: Const(0, width: 8),
      r1PcQ: Const(0, width: pcWidth),
      r1RrQ: Const(0, width: 4),
      r1RlQ: Const(0, width: 4),
      r1Imm8Q: Const(0, width: 8),
      r1Hw1Q: Const(0, width: 16),
      r1DstQ: Const(0, width: 4),
      r1WritesQ: Const(0),
      r1IsTwoWordQ: Const(0),
      r1IsMultiQ: Const(0),
      r1IsSerQ: Const(0),
      r1IsMulQ: Const(0),
      r1IsDivQ: Const(0),
      r1NeedsKsQ: Const(0),
      r1IsShiftQ: Const(0),
      exIsMultiQ: Const(0),
      exIsSerQ: Const(0),
      exIsMulQ: Const(0),
      exIsDivQ: Const(0),
      exNeedsKsQ: Const(0),
      exIsShiftQ: Const(0),
      exOpQ: Const(0, width: 8),
      exPcQ: Const(0, width: pcWidth),
      exRrQ: Const(0, width: 4),
      exRlQ: Const(0, width: 4),
      exImm8Q: Const(0, width: 8),
      exHw1Q: Const(0, width: 16),
      exDstQ: Const(0, width: 4),
      exWritesQ: Const(0),
      exIsTwoWordQ: Const(0),
      exRegAQ: Const(0, width: 32),
      exRegBQ: Const(0, width: 32),
      exPhaseQ: Const(0, width: 2),
      ksAQ: Const(0, width: 32),
      ksBQ: Const(0, width: 32),
      ksCinQ: Const(0),
      shStartQ: Const(0),
      shOpQ: Const(0, width: 3),
      shamtQ: Const(0, width: 5),
      shDataQ: Const(0, width: 32),
      mulStartQ: Const(0),
      mulAQ: Const(0, width: 33),
      mulBQ: Const(0, width: 33),
      mulHighQ: Const(0),
      mulInFlightQ: Const(0),
      mulDstQ: Const(0, width: 4),
      mulPendQ: Const(0),
      mulResQ: Const(0, width: 32),
      divStartQ: Const(0),
      divAQ: Const(0, width: 32),
      divBQ: Const(0, width: 32),
      divSignedQ: Const(0),
      divInFlightQ: Const(0),
      divDstQ: Const(0, width: 4),
      divRemQ: Const(0),
      divPendQ: Const(0),
      divResQ: Const(0, width: 32),
      ksInFlightQ: Const(0),
      ksCntQ: Const(0, width: 2),
      ksDstQ: Const(0, width: 4),
      ksIsCmpQ: Const(0),
      ksCmpOpQ: Const(0, width: 3),
      ksCmpSDiffQ: Const(0),
      ksCmpASignQ: Const(0),
      ksPendQ: Const(0),
      ksResQ: Const(0, width: 32),
      shInFlightQ: Const(0),
      shCntQ: Const(0, width: 2),
      shDstQ: Const(0, width: 4),
      shPendQ: Const(0),
      shResQ: Const(0, width: 32),
      dmemReQ: Const(0),
      dmemWeQ: Const(0),
      dmemAddrQ: Const(0, width: dmemAddrWidth),
      dmemWDataQ: Const(0, width: 32),
      dmemWMaskQ: Const(0, width: 32),
      memByteOffQ: Const(0, width: 2),
      memWaitQ: Const(0),
      memKsCntQ: Const(0, width: 2),
      memIssuedQ: Const(0),
      memPtrNextQ: Const(0, width: 32),
      memPtrWbQ: Const(0),
      exWaitCntQ: Const(0, width: 2),
      wbEnQ: Const(0),
      wbAddrQ: Const(0, width: 4),
      wbDataQ: Const(0, width: 32),
      xchgEnQ: Const(0),
      xchgAllQ: Const(0),
      xchgMostQ: Const(0),
      xchgIdxQ: Const(0, width: 4),
      retireQ: Const(0),
      lastPcQ: Const(0x100, width: pcWidth),
      exResQ: Const(0, width: 32),
      redirectEnQ: Const(0),
      redirectPcQ: Const(0x100, width: pcWidth),
    }, [
      // One-cycle pulses.
      wbEnQ < Const(0),
      retireQ < Const(0),
      shStartQ < Const(0),
      mulStartQ < Const(0),
      divStartQ < Const(0),
      dmemReQ < Const(0),
      dmemWeQ < Const(0),
      xchgEnQ < Const(0),
      xchgAllQ < Const(0),
      xchgMostQ < Const(0),
      redirectEnQ < Const(0),
      busyQ < ((busyQ & ~clrBusyMask) | setBusyMask),

      // Redirect flushes F0/F1/D1 cleanly.
      If(redirectEn, then: [
        fPcQ < redirectPc,
        fReqValidQ < Const(0),
        fqHeadQ < Const(0, width: 2),
        fqTailQ < Const(0, width: 2),
        fqCountQ < Const(0, width: 3),
        d1ValidQ < Const(0),
        d1NeedHw1Q < Const(0),
      ], orElse: [
        // F0: issue next fetch whenever room in fetch queue.
        If(canFetch, then: [
          fReqValidQ < Const(1),
          fReqPcQ < fPcQ,
          fPcQ < fPcQ + Const(2, width: pcWidth),
        ], orElse: [
          If(doEnq, then: [fReqValidQ < Const(0)]),
        ]),
        // F1 enqueue.
        If(doEnq, then: [
          Case(fqTailQ, [
            CaseItem(Const(0, width: 2), [fqData0 < imemRData, fqPc0 < fReqPcQ]),
            CaseItem(Const(1, width: 2), [fqData1 < imemRData, fqPc1 < fReqPcQ]),
            CaseItem(Const(2, width: 2), [fqData2 < imemRData, fqPc2 < fReqPcQ]),
            CaseItem(Const(3, width: 2), [fqData3 < imemRData, fqPc3 < fReqPcQ]),
          ]),
          fqTailQ < fqTailQ + Const(1, width: 2),
        ]),
        // D1 dequeue / 2-word assembly.
        If(doDeq, then: [
          fqHeadQ < fqHeadQ + Const(1, width: 2),
          If(d1NeedHw1Q, then: [
            d1Hw1Q < fqHeadData,
            d1NeedHw1Q < Const(0),
          ], orElse: [
            d1ValidQ < Const(1),
            d1PcQ < fqHeadPc,
            d1Hw0Q < fqHeadData,
            d1NeedHw1Q < isTwoWordOpCode(fqHeadData.getRange(8, 16)),
          ]),
        ], orElse: [
          If(d1CanIssue, then: [
            d1ValidQ < Const(0),
          ]),
        ]),
        fqCountQ < fqNextCnt,
      ]),

      // Overlapped D1 -> RF1 -> EX: record RF1 fill (advance to EX runs AFTER
      // EX Phase 1 below so back-to-back 1-cycle ops overwrite exPhaseQ <= 1!).
      If(d1CanIssue, then: [
        r1ValidQ < Const(1),
        r1SrcAQ < d1SrcA,
        r1SrcBQ < d1SrcB,
        r1OpQ < d1Op,
        r1PcQ < d1PcQ,
        r1RrQ < d1Rr,
        r1RlQ < d1Rl,
        r1Imm8Q < d1Imm8,
        r1Hw1Q < d1Hw1Q,
        r1DstQ < d1Dst,
        r1WritesQ < d1WritesRd,
        r1IsTwoWordQ < isTwoWordOpCode(d1Op),
        r1IsMultiQ < d1IsMultiCycle,
        r1IsSerQ < d1IsSerialize,
        r1IsMulQ < d1IsMulAny,
        r1IsDivQ < d1IsDivAny,
        r1NeedsKsQ < d1NeedsKs,
        r1IsShiftQ < d1IsShiftAny,
      ], orElse: [
        If(r1ReadyToAdvance, then: [
          r1ValidQ < Const(0),
        ]),
      ]),

      // Capture non-blocking mul/div/ks/sh completions & commit on any idle WB slot!
      If(mulInFlightQ & mul.done, then: [
        mulInFlightQ < Const(0),
        mulPendQ < Const(1),
        mulResQ < mul.product,
      ]),
      If(divInFlightQ & div.done, then: [
        divInFlightQ < Const(0),
        divPendQ < Const(1),
        divResQ < mux<Logic>(divRemQ, div.remainder, div.quotient),
      ]),
      If(ksInFlightQ, then: [
        If(ksCntQ.eq(Const(2, width: 2)), then: [
          ksInFlightQ < Const(0),
          ksPendQ < Const(1),
          ksResQ < mux<Logic>(ksIsCmpQ, ksCmpOut.zeroExtend(32), ks.sum),
          ksCntQ < Const(0, width: 2),
        ], orElse: [
          ksCntQ < ksCntQ + Const(1, width: 2),
        ]),
      ]),
      If(shInFlightQ, then: [
        If(shCntQ.eq(Const(2, width: 2)), then: [
          shInFlightQ < Const(0),
          shPendQ < Const(1),
          shResQ < sh.result,
          shCntQ < Const(0, width: 2),
        ], orElse: [
          shCntQ < shCntQ + Const(1, width: 2),
        ]),
      ]),
      If(~exWbThisCycle & ksPendQ, then: [
        wbEnQ < Const(1),
        wbAddrQ < ksDstQ,
        wbDataQ < ksResQ,
        ksPendQ < Const(0),
      ], orElse: [
        If(~exWbThisCycle & shPendQ, then: [
          wbEnQ < Const(1),
          wbAddrQ < shDstQ,
          wbDataQ < shResQ,
          shPendQ < Const(0),
        ], orElse: [
          If(~exWbThisCycle & mulPendQ, then: [
            wbEnQ < Const(1),
            wbAddrQ < mulDstQ,
            wbDataQ < mulResQ,
            mulPendQ < Const(0),
          ], orElse: [
            If(~exWbThisCycle & divPendQ, then: [
              wbEnQ < Const(1),
              wbAddrQ < divDstQ,
              wbDataQ < divResQ,
              divPendQ < Const(0),
            ]),
          ]),
        ]),
      ]),

      // EX Phase 1: launch unit or complete 1-cycle op!
      If(exPhaseQ.eq(Const(1, width: 2)), then: [
        exRegAQ < rfA,
        exRegBQ < rfB,
        If(isHalt, then: [
          haltedQ < Const(1),
          retireQ < Const(1),
          lastPcQ < exPcQ,
          exPhaseQ < Const(0, width: 2),
          exBusyQ < Const(0),
        ], orElse: [
          If(isXchg | isXchgAll | isXchgMost, then: [
            xchgEnQ < isXchg,
            xchgAllQ < isXchgAll,
            xchgMostQ < isXchgMost,
            xchgIdxQ < rrQ,
            retireQ < Const(1),
            lastPcQ < exPcQ + Const(2, width: pcWidth),
            exPhaseQ < Const(0, width: 2),
            exBusyQ < Const(0),
          ], orElse: [
            If(isMulAny | isDivAny | isUseKs | isCmpAny | isShiftAny, then: [
              // Non-blocking launch! busyQ[exDstQ] stays set until completion WB.
              If(isMulAny, then: [
                mulStartQ < Const(1),
                mulAQ < mulA33,
                mulBQ < mulB33,
                mulHighQ < isMulHigh,
                mulInFlightQ < Const(1),
                mulDstQ < exDstQ,
              ], orElse: [
                If(isDivAny, then: [
                  divStartQ < Const(1),
                  divAQ < curB,
                  divBQ < mux<Logic>(isDivImm4, mux<Logic>(isDivSigned, rlQ.signExtend(32), imm4Z), curA),
                  divSignedQ < isDivSigned,
                  divInFlightQ < Const(1),
                  divDstQ < exDstQ,
                  divRemQ < isDivRem,
                ], orElse: [
                  If(isShiftAny, then: [
                    shStartQ < Const(1),
                    shOpQ < shiftOpVal,
                    shamtQ < shiftAmtVal,
                    shDataQ < shiftDataVal,
                    shInFlightQ < Const(1),
                    shCntQ < Const(0, width: 2),
                    shDstQ < exDstQ,
                  ], orElse: [
                    ksAQ < aluA,
                    ksBQ < aluB,
                    ksCinQ < useSub,
                    ksInFlightQ < Const(1),
                    ksCntQ < Const(0, width: 2),
                    ksDstQ < exDstQ,
                    ksIsCmpQ < isCmpAny,
                    ksCmpOpQ < cmpOpEnc,
                    ksCmpSDiffQ < cmpSignedDiff,
                    ksCmpASignQ < cmpAVal[31],
                  ]),
                ]),
              ]),
              retireQ < Const(1),
              lastPcQ < exPcQ + Const(2, width: pcWidth),
              exPhaseQ < Const(0, width: 2),
              exBusyQ < Const(0),
            ], orElse: [
            If(isMemAny | isTas, then: [
              // Memory path (pre/post inc/dec reuses KsSplit32Pipe).
              ksAQ < memBase,
              ksBQ < memStepB,
              ksCinQ < isMemDec,
              memWaitQ < Const(1),
              memKsCntQ < Const(0, width: 2),
              memIssuedQ < ~isMemModPtr,
              If(~isMemModPtr, then: [
                dmemAddrQ < memBase.getRange(2, 2 + dmemAddrWidth),
                memByteOffQ < memBase.getRange(0, 2),
                dmemReQ < (isMemLd | isTas),
                dmemWeQ < isMemSt,
                dmemWDataQ < mux<Logic>(
                  memSizeVal.eq(Const(2, width: 2)),
                  curA,
                  mux<Logic>(memSizeVal.eq(Const(1, width: 2)), curA.getRange(0, 16).replicate(2), curA.getRange(0, 8).replicate(4)),
                ),
                dmemWMaskQ < mux<Logic>(
                  memSizeVal.eq(Const(2, width: 2)),
                  Const(0xFFFFFFFF, width: 32),
                  mux<Logic>(
                    memSizeVal.eq(Const(1, width: 2)),
                    mux<Logic>(memBase[1], Const(0xFFFF0000, width: 32), Const(0x0000FFFF, width: 32)),
                    [
                      mux<Logic>(memBase.getRange(0, 2).eq(Const(3, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                      mux<Logic>(memBase.getRange(0, 2).eq(Const(2, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                      mux<Logic>(memBase.getRange(0, 2).eq(Const(1, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                      mux<Logic>(memBase.getRange(0, 2).eq(Const(0, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                    ].concat(),
                  ),
                ),
              ]),
              exWaitCntQ < Const(0, width: 2),
              exPhaseQ < Const(2, width: 2),
            ], orElse: [
              // 1-cycle complete!
              If(exWritesQ, then: [
                wbEnQ < Const(1),
                wbAddrQ < exDstQ,
                wbDataQ < simpleOut,
              ]),
              If(brTaken, then: [
                redirectEnQ < Const(1),
                redirectPcQ < brTarget,
                lastPcQ < brTarget,
              ], orElse: [
                lastPcQ < exPcQ + mux<Logic>(exIsTwoWordQ, Const(4, width: pcWidth), Const(2, width: pcWidth)),
              ]),
              retireQ < Const(1),
              exPhaseQ < Const(0, width: 2),
              exBusyQ < Const(0),
            ]),
            ]),
          ]),
        ]),
      ]),

      // EX Phase 2: wait for KS / Shift / Mul / Div / Mem.
      If(exPhaseQ.eq(Const(2, width: 2)), then: [
        If(memPtrWbQ, then: [
          wbEnQ < Const(1),
          wbAddrQ < mux<Logic>(isMemSt, rrQ, rlQ),
          wbDataQ < memPtrNextQ,
          memPtrWbQ < Const(0),
          retireQ < Const(1),
          lastPcQ < exPcQ + Const(2, width: pcWidth),
          exPhaseQ < Const(0, width: 2),
          exBusyQ < Const(0),
        ], orElse: [
          If(isMulAny, then: [
            If(mul.done, then: [
              wbEnQ < Const(1),
              wbAddrQ < exDstQ,
              wbDataQ < mul.product,
              retireQ < Const(1),
              lastPcQ < exPcQ + Const(2, width: pcWidth),
              exPhaseQ < Const(0, width: 2),
              exBusyQ < Const(0),
            ]),
          ], orElse: [
            If(isDivAny, then: [
              If(div.done, then: [
                wbEnQ < Const(1),
                wbAddrQ < exDstQ,
                wbDataQ < mux<Logic>(isDivRem, div.remainder, div.quotient),
                retireQ < Const(1),
                lastPcQ < exPcQ + Const(2, width: pcWidth),
                exPhaseQ < Const(0, width: 2),
                exBusyQ < Const(0),
              ]),
            ], orElse: [
              If(memWaitQ, then: [
                If(isMemModPtr & memKsCntQ.lt(Const(2, width: 2)), then: [
                  // Wait 2 cycles for KsSplit32Pipe (ksAQ -> sumLoQ -> sumQ).
                  memKsCntQ < memKsCntQ + Const(1, width: 2),
                ], orElse: [
                  If(isMemModPtr & memKsCntQ.eq(Const(2, width: 2)), then: [
                    memPtrNextQ < ks.sum,
                    memKsCntQ < Const(3, width: 2),
                    dmemAddrQ < mux<Logic>(isMemPre, ks.sum, memBase).getRange(2, 2 + dmemAddrWidth),
                    memByteOffQ < mux<Logic>(isMemPre, ks.sum, memBase).getRange(0, 2),
                    dmemReQ < isMemLd,
                    dmemWeQ < isMemSt,
                    dmemWDataQ < mux<Logic>(
                      memSizeVal.eq(Const(2, width: 2)),
                      mux<Logic>(rlQ.eq(rrQ), ks.sum, exRegAQ),
                      mux<Logic>(
                        memSizeVal.eq(Const(1, width: 2)),
                        mux<Logic>(rlQ.eq(rrQ), ks.sum, exRegAQ).getRange(0, 16).replicate(2),
                        mux<Logic>(rlQ.eq(rrQ), ks.sum, exRegAQ).getRange(0, 8).replicate(4),
                      ),
                    ),
                    dmemWMaskQ < mux<Logic>(
                      memSizeVal.eq(Const(2, width: 2)),
                      Const(0xFFFFFFFF, width: 32),
                      mux<Logic>(
                        memSizeVal.eq(Const(1, width: 2)),
                        mux<Logic>(mux<Logic>(isMemPre, ks.sum, memBase)[1], Const(0xFFFF0000, width: 32), Const(0x0000FFFF, width: 32)),
                        [
                          mux<Logic>(mux<Logic>(isMemPre, ks.sum, memBase).getRange(0, 2).eq(Const(3, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                          mux<Logic>(mux<Logic>(isMemPre, ks.sum, memBase).getRange(0, 2).eq(Const(2, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                          mux<Logic>(mux<Logic>(isMemPre, ks.sum, memBase).getRange(0, 2).eq(Const(1, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                          mux<Logic>(mux<Logic>(isMemPre, ks.sum, memBase).getRange(0, 2).eq(Const(0, width: 2)), Const(0xFF, width: 8), Const(0, width: 8)),
                        ].concat(),
                      ),
                    ),
                    memIssuedQ < Const(1),
                  ], orElse: [
                    If(memIssuedQ & (isMemSt | dValid), then: [
                      memWaitQ < Const(0),
                      memIssuedQ < Const(0),
                      memKsCntQ < Const(0, width: 2),
                      If(isMemLd | isTas, then: [
                        wbEnQ < Const(1),
                        wbAddrQ < exDstQ,
                        wbDataQ < ldVal,
                      ]),
                      If(isTas, then: [
                        dmemWeQ < Const(1),
                        dmemWDataQ < exRegAQ,
                        dmemWMaskQ < Const(0xFFFFFFFF, width: 32),
                      ]),
                      If(isMemModPtr & ~(isMemLd & exDstQ.eq(rlQ)), then: [
                        memPtrWbQ < Const(1),
                      ], orElse: [
                        retireQ < Const(1),
                        lastPcQ < exPcQ + Const(2, width: pcWidth),
                        exPhaseQ < Const(0, width: 2),
                        exBusyQ < Const(0),
                      ]),
                    ]),
                  ]),
                ]),
              ], orElse: [
                // 2-stage KS or Shift.
                If(exWaitCntQ.eq(Const(2, width: 2)), then: [
                  wbEnQ < Const(1),
                  wbAddrQ < exDstQ,
                  wbDataQ < mux<Logic>(
                    isShiftAny,
                    sh.result,
                    mux<Logic>(isCmpAny, cmpRes.zeroExtend(32), ks.sum),
                  ),
                  retireQ < Const(1),
                  lastPcQ < exPcQ + Const(2, width: pcWidth),
                  exPhaseQ < Const(0, width: 2),
                  exBusyQ < Const(0),
                ], orElse: [
                  exWaitCntQ < exWaitCntQ + Const(1, width: 2),
                ]),
              ]),
            ]),
          ]),
        ]),
      ]),
      // Advance RF1 -> EX last so back-to-back 1-cycle ops stream at 1.0 CPI!
      If(r1ReadyToAdvance & ~redirectEn, then: [
        exOpQ < r1OpQ,
        exPcQ < r1PcQ,
        exRrQ < r1RrQ,
        exRlQ < r1RlQ,
        exImm8Q < r1Imm8Q,
        exHw1Q < r1Hw1Q,
        exDstQ < r1DstQ,
        exWritesQ < r1WritesQ,
        exIsTwoWordQ < r1IsTwoWordQ,
        exIsMultiQ < r1IsMultiQ,
        exIsSerQ < r1IsSerQ,
        exIsMulQ < r1IsMulQ,
        exIsDivQ < r1IsDivQ,
        exNeedsKsQ < r1NeedsKsQ,
        exIsShiftQ < r1IsShiftQ,
        exPhaseQ < Const(1, width: 2),
        exBusyQ < Const(1),
      ]),
    ]);

    addOutput('pc', width: pcWidth) <= lastPcQ;
    addOutput('halted') <= haltedQ;
    addOutput('imemAddr', width: imemAddrWidth) <= fPcQ.getRange(1, 1 + imemAddrWidth);
    addOutput('imemRe') <= canFetch;
    addOutput('dmemAddr', width: dmemAddrWidth) <= dmemAddrQ;
    addOutput('dmemRe') <= dmemReQ;
    addOutput('dmemWe') <= dmemWeQ;
    addOutput('dmemWData', width: 32) <= dmemWDataQ;
    addOutput('dmemWMask', width: 32) <= dmemWMaskQ;
    addOutput('retireValid') <= retireQ;
    addOutput('dbgWbEn') <= wbEnQ & exResQ.or() | wbEnQ;
    addOutput('dbgWbAddr', width: 4) <= wbAddrQ;
    addOutput('dbgWbData', width: 32) <= wbDataQ;
  }

  final int pcWidth;
  final int imemAddrWidth;
  final int dmemAddrWidth;
  final int coreId;
  final int tcmBytes;
  final int trapBase;
  final int trapStrideBytes;
}
