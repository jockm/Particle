//===-- ParticleDisassembler.cpp - Disassembler for Particle --------------===//

#include "MCTargetDesc/ParticleMCTargetDesc.h"
#include "TargetInfo/ParticleTargetInfo.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCDecoder/MCDecoderMacros.h"
#include "llvm/MC/MCDisassembler/MCDisassembler.h"
#include "llvm/MC/MCInst.h"
#include "llvm/MC/MCInstrInfo.h"
#include "llvm/MC/MCSubtargetInfo.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Support/Endian.h"

using namespace llvm;

#define DEBUG_TYPE "particle-disassembler"

typedef MCDisassembler::DecodeStatus DecodeStatus;

static const MCPhysReg GPRDecoderTable[] = {
    Particle::R0,  Particle::R1,  Particle::R2,  Particle::R3,
    Particle::R4,  Particle::R5,  Particle::R6,  Particle::R7,
    Particle::R8,  Particle::R9,  Particle::R10, Particle::R11,
    Particle::R12, Particle::R13, Particle::R14, Particle::R15,
};

static DecodeStatus DecodeGPRRegisterClass(MCInst &Inst, uint64_t RegNo,
                                           uint64_t Address,
                                           const MCDisassembler *Decoder) {
  if (RegNo >= std::size(GPRDecoderTable))
    return MCDisassembler::Fail;
  Inst.addOperand(MCOperand::createReg(GPRDecoderTable[RegNo]));
  return MCDisassembler::Success;
}

template <unsigned N>
static DecodeStatus decodeUImmOperand(MCInst &Inst, uint64_t Imm,
                                      uint64_t Address,
                                      const MCDisassembler *Decoder) {
  Inst.addOperand(MCOperand::createImm(Imm & ((1ULL << N) - 1)));
  return MCDisassembler::Success;
}

template <unsigned N>
static DecodeStatus decodeSImmOperand(MCInst &Inst, uint64_t Imm,
                                      uint64_t Address,
                                      const MCDisassembler *Decoder) {
  Inst.addOperand(MCOperand::createImm(SignExtend64<N>(Imm)));
  return MCDisassembler::Success;
}

template <unsigned N>
static DecodeStatus decodeNegImmOperand(MCInst &Inst, uint64_t Imm,
                                        uint64_t Address,
                                        const MCDisassembler *Decoder) {
  Inst.addOperand(MCOperand::createImm(-static_cast<int64_t>(Imm)));
  return MCDisassembler::Success;
}

static DecodeStatus decodeJTBLSizeOperand(MCInst &Inst, uint64_t Imm,
                                          uint64_t Address,
                                          const MCDisassembler *Decoder) {
  if (Imm > 3)
    return MCDisassembler::Fail;
  Inst.addOperand(MCOperand::createImm(Imm));
  return MCDisassembler::Success;
}

static DecodeStatus decodeImplicitR14Insn(MCInst &Inst, uint64_t Insn,
                                          uint64_t Address,
                                          const MCDisassembler *Decoder) {
  unsigned Imm8 = static_cast<unsigned>(Insn & 0xFF);
  unsigned Opcode = Inst.getOpcode();

  // Add implicit R14 output (and tied input for ALU_r14i forms).
  Inst.addOperand(MCOperand::createReg(Particle::R14));
  switch (Opcode) {
  case Particle::PUSH8:
  case Particle::SLTI8:
  case Particle::SLTNI8:
  case Particle::SSLTI8:
  case Particle::SSLTNI8:
    Inst.addOperand(MCOperand::createReg(Particle::R14));
    break;
  default:
    break;
  }

  // Decode Imm8 operand according to instruction semantics.
  switch (Opcode) {
  case Particle::LDN8:
  case Particle::SLTNI8:
  case Particle::SSLTNI8:
    Inst.addOperand(MCOperand::createImm(-static_cast<int64_t>(Imm8)));
    break;
  case Particle::SSLTI8:
    Inst.addOperand(MCOperand::createImm(SignExtend64<8>(Imm8)));
    break;
  default:
    Inst.addOperand(MCOperand::createImm(Imm8));
    break;
  }
  return MCDisassembler::Success;
}

#include "ParticleGenDisassemblerTables.inc"

namespace {

class ParticleDisassembler : public MCDisassembler {
public:
  ParticleDisassembler(const MCSubtargetInfo &STI, MCContext &Ctx)
      : MCDisassembler(STI, Ctx) {}

  DecodeStatus getInstruction(MCInst &Instr, uint64_t &Size,
                              ArrayRef<uint8_t> Bytes, uint64_t Address,
                              raw_ostream &CStream) const override;
};

} // end anonymous namespace

static bool isTwoWordOpcode(uint8_t Op) {
  return Op == 0x07 || Op == 0x08 || Op == 0x09 || Op == 0x8D ||
         (Op >= 0xBC && Op <= 0xBF) || (Op >= 0xCC && Op <= 0xCF);
}

DecodeStatus ParticleDisassembler::getInstruction(MCInst &Instr, uint64_t &Size,
                                                  ArrayRef<uint8_t> Bytes,
                                                  uint64_t Address,
                                                  raw_ostream &CStream) const {
  if (Bytes.size() < 2) {
    Size = 0;
    return MCDisassembler::Fail;
  }

  uint16_t Word0 = support::endian::read16le(Bytes.data());
  uint8_t Op = static_cast<uint8_t>(Word0 >> 8);

  if (isTwoWordOpcode(Op)) {
    if (Bytes.size() < 4) {
      Size = 0;
      return MCDisassembler::Fail;
    }
    uint16_t Word1 = support::endian::read16le(Bytes.data() + 2);
    uint32_t Insn = static_cast<uint32_t>(Word0) |
                    (static_cast<uint32_t>(Word1) << 16);
    Size = 4;
    return decodeInstruction(DecoderTable32, Instr, Insn, Address, this, STI);
  }

  Size = 2;
  return decodeInstruction(DecoderTable16, Instr, Word0, Address, this, STI);
}

static MCDisassembler *createParticleDisassembler(const Target &T,
                                                  const MCSubtargetInfo &STI,
                                                  MCContext &Ctx) {
  return new ParticleDisassembler(STI, Ctx);
}

extern "C" LLVM_EXTERNAL_VISIBILITY void LLVMInitializeParticleDisassembler() {
  TargetRegistry::RegisterMCDisassembler(getTheParticleTarget(),
                                         createParticleDisassembler);
}
