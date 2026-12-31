// =============================================================================
// File: hdl/particle/lib/fast/d1_decode.dart
// Description: Clean-sheet registered D1 decode stage for ParticleFastCore
//              (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Converts one 16-bit Particle instruction halfword into compact fixed-width
// micro-op FFs. Zero forwarding, zero stall logic, zero redirect fanout —
// designed to pass <= 1.0 ns (~6-7 cells) on IHP SG13G2.

import 'package:rohd/rohd.dart';

/// Compact execution unit class produced by [D1Decode].
abstract class FastOpClass {
  static const int imm = 0;
  static const int memLd = 1;
  static const int memSt = 2;
  static const int aluAdd = 3; // ADD/SUB/SADD/SSUB/NEG/logic
  static const int aluShift = 4; // SHL/SHR/SAR/ROL/ROR
  static const int aluMul = 5; // MULL/MULH/SMULH/MULHSU
  static const int aluDiv = 6; // DIV/MOD/SDIV/SMOD
  static const int aluBit = 7; // BEXTR/CLZ/BSET/BCLR/BINV/BGET/REV32/SEXT
  static const int cmp = 8; // SLT/SSLT/SEQ/SNE/SLE/SSLE
  static const int branch = 9; // FBRA/BBRA/BRA*/BEQ/BNE
  static const int jump = 10; // JMP/RJUMP/JTBL/TRAP/RETI
  static const int fifo = 11; // FIFO.*/MBOX*
  static const int sys = 12; // XCHG/EI/DI/WAIT/HALT/CPUINFO/TAS
  static const int illegal = 15;
}

/// Registered D1 decode stage (pure-FF inputs -> compact micro-op FFs).
class D1Decode extends Module {
  Logic get validOut => output('validOut');
  Logic get opClass => output('opClass');
  Logic get isTwoWord => output('isTwoWord');
  Logic get isWrite => output('isWrite');
  Logic get isBranch => output('isBranch');
  Logic get isMem => output('isMem');
  Logic get memSize => output('memSize'); // 0=byte, 1=half, 2=word
  Logic get rsA => output('rsA');
  Logic get rsB => output('rsB');
  Logic get rd => output('rd');
  Logic get imm8 => output('imm8');

  D1Decode({
    required Logic clk,
    required Logic reset,
    required Logic validIn,
    required Logic hw0,
    super.name = 'd1_decode',
  }) : super(definitionName: 'ParticleD1Decode') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    validIn = addInput('validIn', validIn);
    hw0 = addInput('hw0', hw0, width: 16);

    final op = hw0.getRange(8, 16);
    final hi = op.getRange(4, 8);
    final lo = op.getRange(0, 4);
    final rl = hw0.getRange(4, 8);
    final rr = hw0.getRange(0, 4);

    // Shallow nibble-based decode (4-bit compares run in parallel).
    final hi0 = hi.eq(Const(0x0, width: 4));
    final hi1 = hi.eq(Const(0x1, width: 4));
    final hi2 = hi.eq(Const(0x2, width: 4));
    final hi3 = hi.eq(Const(0x3, width: 4));
    final hi4 = hi.eq(Const(0x4, width: 4));
    final hi5 = hi.eq(Const(0x5, width: 4));
    final hi6 = hi.eq(Const(0x6, width: 4));
    final hi7 = hi.eq(Const(0x7, width: 4));
    final hi8 = hi.eq(Const(0x8, width: 4));
    final hi9 = hi.eq(Const(0x9, width: 4));
    final hiA = hi.eq(Const(0xA, width: 4));
    final hiB = hi.eq(Const(0xB, width: 4));
    final hiC = hi.eq(Const(0xC, width: 4));
    final hiD = hi.eq(Const(0xD, width: 4));
    final hiE = hi.eq(Const(0xE, width: 4));

    final isMemLd = (hi1 | hi2 | hi3) & lo.lt(Const(5, width: 4));
    final isMemSt = (hi1 | hi2 | hi3) & (lo.gte(Const(5, width: 4)) & lo.lte(Const(9, width: 4)));
    final isMem = isMemLd | isMemSt;
    final memSz = mux<Logic>(
      hi3,
      Const(2, width: 2),
      mux<Logic>(hi2, Const(1, width: 2), Const(0, width: 2)),
    );

    final isDivOp = (hi4 | hi5) & (lo.eq(Const(2, width: 4)) | lo.eq(Const(3, width: 4)) | lo.eq(Const(6, width: 4)) | lo.eq(Const(7, width: 4)));
    final isMulOp = hi7 & lo.gte(Const(8, width: 4));
    final isShiftOp = hi6 & (lo.eq(Const(0, width: 4)) | (lo.gte(Const(2, width: 4)) & lo.lte(Const(5, width: 4))) | lo.eq(Const(9, width: 4)) | (lo.gte(Const(0xB, width: 4)) & lo.lte(Const(0xE, width: 4))));
    final isBitOp = (hi6 & (lo.eq(Const(1, width: 4)) | lo.eq(Const(0xA, width: 4)))) | (hi8 & ~lo.eq(Const(1, width: 4)) & ~lo.eq(Const(0xB, width: 4)));
    final isCmpOp = hi9;
    final isBranchOp = hiB | hiC;
    final isJumpOp = hiA | (hi8 & lo.eq(Const(1, width: 4))) | (hiE & lo.eq(Const(3, width: 4)));
    final isFifoOp = hiE & (lo.lte(Const(2, width: 4)) | (lo.gte(Const(4, width: 4)) & lo.lte(Const(7, width: 4))));
    final isSysOp = hiD | (hi8 & lo.eq(Const(0xB, width: 4))) | (hiE & lo.gte(Const(8, width: 4)));
    final isImmOp = hi0;
    final isAddLogicOp = ((hi4 | hi5) & ~isDivOp) | ((hi6 | hi7) & ~isShiftOp & ~isMulOp & ~(hi6 & (lo.eq(Const(1, width: 4)) | lo.eq(Const(0xA, width: 4)))));

    // 2-word instructions: LDI(07), LDIS(08), LEA(09), BEXTR.I(8D),
    // BRA*Disp16(BC..BF), BRA/RJUMP/BEQ/BNE Disp16(CC..CF).
    final twoW = (hi0 & (lo.eq(Const(7, width: 4)) | lo.eq(Const(8, width: 4)) | lo.eq(Const(9, width: 4)))) |
        (hi8 & lo.eq(Const(0xD, width: 4))) |
        ((hiB | hiC) & lo.gte(Const(0xC, width: 4)));

    // Compact opClass encoding (priority OR-mux).
    Logic cls = Const(FastOpClass.illegal, width: 4);
    cls = mux<Logic>(isSysOp, Const(FastOpClass.sys, width: 4), cls);
    cls = mux<Logic>(isFifoOp, Const(FastOpClass.fifo, width: 4), cls);
    cls = mux<Logic>(isJumpOp, Const(FastOpClass.jump, width: 4), cls);
    cls = mux<Logic>(isBranchOp, Const(FastOpClass.branch, width: 4), cls);
    cls = mux<Logic>(isCmpOp, Const(FastOpClass.cmp, width: 4), cls);
    cls = mux<Logic>(isBitOp, Const(FastOpClass.aluBit, width: 4), cls);
    cls = mux<Logic>(isDivOp, Const(FastOpClass.aluDiv, width: 4), cls);
    cls = mux<Logic>(isMulOp, Const(FastOpClass.aluMul, width: 4), cls);
    cls = mux<Logic>(isShiftOp, Const(FastOpClass.aluShift, width: 4), cls);
    cls = mux<Logic>(isAddLogicOp, Const(FastOpClass.aluAdd, width: 4), cls);
    cls = mux<Logic>(isMemSt, Const(FastOpClass.memSt, width: 4), cls);
    cls = mux<Logic>(isMemLd, Const(FastOpClass.memLd, width: 4), cls);
    cls = mux<Logic>(isImmOp, Const(FastOpClass.imm, width: 4), cls);

    final writesRd = isImmOp | isMemLd | isAddLogicOp | isShiftOp | isMulOp | isDivOp | isBitOp | isCmpOp;

    // Pure output FFs.
    final vQ = Logic(name: 'vQ');
    final clsQ = Logic(name: 'clsQ', width: 4);
    final twoWQ = Logic(name: 'twoWQ');
    final wrQ = Logic(name: 'wrQ');
    final brQ = Logic(name: 'brQ');
    final memQ = Logic(name: 'memQ');
    final memSzQ = Logic(name: 'memSzQ', width: 2);
    final rsAQ = Logic(name: 'rsAQ', width: 4);
    final rsBQ = Logic(name: 'rsBQ', width: 4);
    final rdQ = Logic(name: 'rdQ', width: 4);
    final imm8Q = Logic(name: 'imm8Q', width: 8);

    Sequential(clk, reset: reset, resetValues: {
      vQ: Const(0),
      clsQ: Const(0, width: 4),
      twoWQ: Const(0),
      wrQ: Const(0),
      brQ: Const(0),
      memQ: Const(0),
      memSzQ: Const(0, width: 2),
      rsAQ: Const(0, width: 4),
      rsBQ: Const(0, width: 4),
      rdQ: Const(0, width: 4),
      imm8Q: Const(0, width: 8),
    }, [
      vQ < validIn,
      clsQ < cls,
      twoWQ < twoW,
      wrQ < writesRd,
      brQ < isBranchOp,
      memQ < isMem,
      memSzQ < memSz,
      rsAQ < rl,
      rsBQ < rr,
      rdQ < rr,
      imm8Q < hw0.getRange(0, 8),
    ]);

    addOutput('validOut') <= vQ;
    addOutput('opClass', width: 4) <= clsQ;
    addOutput('isTwoWord') <= twoWQ;
    addOutput('isWrite') <= wrQ;
    addOutput('isBranch') <= brQ;
    addOutput('isMem') <= memQ;
    addOutput('memSize', width: 2) <= memSzQ;
    addOutput('rsA', width: 4) <= rsAQ;
    addOutput('rsB', width: 4) <= rsBQ;
    addOutput('rd', width: 4) <= rdQ;
    addOutput('imm8', width: 8) <= imm8Q;
  }
}
