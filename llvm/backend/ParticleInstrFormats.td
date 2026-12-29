//===-- ParticleInstrFormats.td - Particle instruction formats -*- tablegen -*-===//
//
// Standard instructions are 16 bits: [15:8] opcode | [7:4] Rr | [3:0] Rl/Imm4
// Imm8 forms use [7:0] for the immediate and have an implicit R14 operand.
//
// Two-word instructions are 32 bits (two little-endian 16-bit words):
//   Word 0 at PC     -> Inst{15-0}:  [15:8] opcode | [7:4] Rr | [3:0] Rl
//   Word 1 at PC + 2 -> Inst{31-16}: 16-bit immediate or signed displacement
//
//===----------------------------------------------------------------------===//

class ParticleInst<dag outs, dag ins, string asmstr, list<dag> pattern>
    : Instruction {
  field bits<16> Inst;
  field bits<16> SoftFail = 0;

  let Namespace = "Particle";
  let DecoderNamespace = "Particle";
  let Size = 2;

  let OutOperandList = outs;
  let InOperandList  = ins;
  let AsmString      = asmstr;
  let Pattern        = pattern;

  // guessInstructionProperties = 0, so set conservative defaults here and
  // override per instruction.
  let hasSideEffects = 0;
  let mayLoad        = 0;
  let mayStore       = 0;
}

class ParticleInst32<dag outs, dag ins, string asmstr, list<dag> pattern>
    : Instruction {
  field bits<32> Inst;
  field bits<32> SoftFail = 0;

  let Namespace = "Particle";
  let DecoderNamespace = "Particle";
  let Size = 4;

  let OutOperandList = outs;
  let InOperandList  = ins;
  let AsmString      = asmstr;
  let Pattern        = pattern;

  let hasSideEffects = 0;
  let mayLoad        = 0;
  let mayStore       = 0;
}

// [15:8] op | [7:4] rr | [3:0] rl
class FRR<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst<outs, ins, asmstr, pat> {
  bits<4> rr;
  bits<4> rl;
  let Inst{15-8} = op;
  let Inst{7-4}  = rr;
  let Inst{3-0}  = rl;
}

// [15:8] op | [7:4] rr | [3:0] imm4
class FRI4<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst<outs, ins, asmstr, pat> {
  bits<4> rr;
  bits<4> imm;
  let Inst{15-8} = op;
  let Inst{7-4}  = rr;
  let Inst{3-0}  = imm;
}

// [15:8] op | [7:4] rr | [3:0] 0000      (unary register ops)
class FR<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst<outs, ins, asmstr, pat> {
  bits<4> rr;
  let Inst{15-8} = op;
  let Inst{7-4}  = rr;
  let Inst{3-0}  = 0;
}

// [15:8] op | [7:4] 0000 | [3:0] imm4    (TRAP Imm4)
class FI4<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst<outs, ins, asmstr, pat> {
  bits<4> imm;
  let Inst{15-8} = op;
  let Inst{7-4}  = 0;
  let Inst{3-0}  = imm;
}

// [15:8] op | [7:0] imm8                 (implicit R14, FBRA/BBRA Imm8)
class FI8<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst<outs, ins, asmstr, pat> {
  bits<8> imm;
  let Inst{15-8} = op;
  let Inst{7-0}  = imm;
}

// [15:8] op | [7:0] 0                    (XCHGALL, XCHGMOST, RETI, EI, DI, ...)
class FN<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst<outs, ins, asmstr, pat> {
  let Inst{15-8} = op;
  let Inst{7-0}  = 0;
}

//===----------------------------------------------------------------------===//
// 32-bit (2-word) instruction formats
//===----------------------------------------------------------------------===//

// Word 0: [15:8] op | [7:4] 0000 | [3:0] rl
// Word 1: [31:16] imm16 / disp16         (LDI, LDIS, LEA)
class FI16<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst32<outs, ins, asmstr, pat> {
  bits<4> rl;
  bits<16> imm;
  let Inst{31-16} = imm;
  let Inst{15-8}  = op;
  let Inst{7-4}   = 0;
  let Inst{3-0}   = rl;
}

// Word 0: [15:8] op | [7:0] 0
// Word 1: [31:16] disp16                 (BRA disp16)
class FBR16<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst32<outs, ins, asmstr, pat> {
  bits<16> disp;
  let Inst{31-16} = disp;
  let Inst{15-8}  = op;
  let Inst{7-0}   = 0;
}

// Word 0: [15:8] op | [7:4] rr | [3:0] 0000
// Word 1: [31:16] disp16                 (BRA.Z/NZ/N/P Rr, disp16)
class FRBR16<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst32<outs, ins, asmstr, pat> {
  bits<4> rr;
  bits<16> disp;
  let Inst{31-16} = disp;
  let Inst{15-8}  = op;
  let Inst{7-4}   = rr;
  let Inst{3-0}   = 0;
}

// Word 0: [15:8] op | [7:4] 0000 | [3:0] rl
// Word 1: [31:16] disp16                 (RJUMP disp16, Rl)
class FRLBR16<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst32<outs, ins, asmstr, pat> {
  bits<4> rl;
  bits<16> disp;
  let Inst{31-16} = disp;
  let Inst{15-8}  = op;
  let Inst{7-4}   = 0;
  let Inst{3-0}   = rl;
}

// Word 0: [15:8] op | [7:4] rr | [3:0] rl
// Word 1: [31:16] disp16                 (BEQ, BNE)
class FRRBR16<bits<8> op, dag outs, dag ins, string asmstr, list<dag> pat>
    : ParticleInst32<outs, ins, asmstr, pat> {
  bits<4> rr;
  bits<4> rl;
  bits<16> disp;
  let Inst{31-16} = disp;
  let Inst{15-8}  = op;
  let Inst{7-4}   = rr;
  let Inst{3-0}   = rl;
}

// Word 0: [15:8] op | [7:4] rr | [3:0] rl
// Word 1: [31] is_signed | [30:26] 0 | [25:21] len | [20:16] pos
class FBEXTR16<bits<8> op, bit is_signed, dag outs, dag ins,
               string asmstr, list<dag> pat>
    : ParticleInst32<outs, ins, asmstr, pat> {
  bits<4> rr;
  bits<4> rl;
  bits<5> pos;
  bits<5> len;
  let Inst{31}    = is_signed;
  let Inst{30-26} = 0;
  let Inst{25-21} = len;
  let Inst{20-16} = pos;
  let Inst{15-8}  = op;
  let Inst{7-4}   = rr;
  let Inst{3-0}   = rl;
}

// Codegen-only pseudo. Expanded in C++ (or via PseudoInstExpansion).
class Pseudo<dag outs, dag ins, list<dag> pattern, string asmstr = "">
    : ParticleInst<outs, ins, asmstr, pattern> {
  let isPseudo = 1;
  let isCodeGenOnly = 1;
}
