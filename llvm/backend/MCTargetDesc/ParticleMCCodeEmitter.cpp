//===-- ParticleMCCodeEmitter.cpp - Convert Particle MCInst to machine code ==//

#include "ParticleFixupKinds.h"
#include "ParticleMCTargetDesc.h"
#include "llvm/MC/MCCodeEmitter.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCExpr.h"
#include "llvm/MC/MCFixup.h"
#include "llvm/MC/MCInst.h"
#include "llvm/MC/MCInstrInfo.h"
#include "llvm/MC/MCRegisterInfo.h"
#include "llvm/MC/MCSubtargetInfo.h"
#include "llvm/Support/Casting.h"
#include "llvm/Support/EndianStream.h"
#include "llvm/Support/raw_ostream.h"

using namespace llvm;

#define DEBUG_TYPE "mccodeemitter"

namespace {

class ParticleMCCodeEmitter : public MCCodeEmitter {
  const MCInstrInfo &MCII;
  MCContext &Ctx;

public:
  ParticleMCCodeEmitter(const MCInstrInfo &MCII, MCContext &Ctx)
      : MCII(MCII), Ctx(Ctx) {}

  void encodeInstruction(const MCInst &MI, SmallVectorImpl<char> &CB,
                         SmallVectorImpl<MCFixup> &Fixups,
                         const MCSubtargetInfo &STI) const override;

  // TableGen-generated entry point.
  uint64_t getBinaryCodeForInstr(const MCInst &MI,
                                 SmallVectorImpl<MCFixup> &Fixups,
                                 const MCSubtargetInfo &STI) const;

  unsigned getMachineOpValue(const MCInst &MI, const MCOperand &MO,
                             SmallVectorImpl<MCFixup> &Fixups,
                             const MCSubtargetInfo &STI) const;

  unsigned getNegImmOpValue(const MCInst &MI, unsigned OpNo,
                            SmallVectorImpl<MCFixup> &Fixups,
                            const MCSubtargetInfo &STI) const;

  unsigned getBranchTargetOpValue(const MCInst &MI, unsigned OpNo,
                                  SmallVectorImpl<MCFixup> &Fixups,
                                  const MCSubtargetInfo &STI) const;

  unsigned getLongBranchTargetOpValue(const MCInst &MI, unsigned OpNo,
                                      SmallVectorImpl<MCFixup> &Fixups,
                                      const MCSubtargetInfo &STI) const;

  unsigned getPCRelTargetOpValue(const MCInst &MI, unsigned OpNo,
                                 SmallVectorImpl<MCFixup> &Fixups,
                                 const MCSubtargetInfo &STI) const;
};

} // end anonymous namespace

static Particle::Fixups getShortBranchFixupKind(unsigned Opcode) {
  switch (Opcode) {
  case Particle::FBRA:
  case Particle::FBRA_Z8:
  case Particle::FBRA_N8:
  case Particle::FBRA_P8:
  case Particle::FBRA_NZ8:
    return Particle::fixup_particle_br_fwd8;
  case Particle::BBRA:
  case Particle::BBRA_Z8:
  case Particle::BBRA_N8:
  case Particle::BBRA_P8:
  case Particle::BBRA_NZ8:
    return Particle::fixup_particle_br_back8;
  case Particle::FBRA_Z:
  case Particle::FBRA_N:
  case Particle::FBRA_P:
  case Particle::FBRA_NZ:
    return Particle::fixup_particle_br_fwd4;
  case Particle::BBRA_Z:
  case Particle::BBRA_N:
  case Particle::BBRA_P:
  case Particle::BBRA_NZ:
    return Particle::fixup_particle_br_back4;
  default:
    llvm_unreachable("unexpected short branch opcode");
  }
}

void ParticleMCCodeEmitter::encodeInstruction(
    const MCInst &MI, SmallVectorImpl<char> &CB,
    SmallVectorImpl<MCFixup> &Fixups, const MCSubtargetInfo &STI) const {
  const MCInstrDesc &Desc = MCII.get(MI.getOpcode());
  unsigned Size = Desc.getSize();
  uint64_t Bits = getBinaryCodeForInstr(MI, Fixups, STI);

  if (Size == 2) {
    support::endian::write<uint16_t>(CB, static_cast<uint16_t>(Bits),
                                     llvm::endianness::little);
    return;
  }
  if (Size == 4) {
    support::endian::write<uint16_t>(CB, static_cast<uint16_t>(Bits & 0xFFFF),
                                     llvm::endianness::little);
    support::endian::write<uint16_t>(
        CB, static_cast<uint16_t>((Bits >> 16) & 0xFFFF),
        llvm::endianness::little);
    return;
  }
  llvm_unreachable("unexpected Particle instruction size");
}

unsigned ParticleMCCodeEmitter::getMachineOpValue(
    const MCInst &MI, const MCOperand &MO, SmallVectorImpl<MCFixup> &Fixups,
    const MCSubtargetInfo &STI) const {
  if (MO.isReg())
    return Ctx.getRegisterInfo()->getEncodingValue(MO.getReg());
  if (MO.isImm())
    return static_cast<unsigned>(MO.getImm());
  llvm_unreachable("unhandled operand type in getMachineOpValue");
}

unsigned ParticleMCCodeEmitter::getNegImmOpValue(
    const MCInst &MI, unsigned OpNo, SmallVectorImpl<MCFixup> &Fixups,
    const MCSubtargetInfo &STI) const {
  const MCOperand &MO = MI.getOperand(OpNo);
  assert(MO.isImm() && "negative immediate operand must be constant");
  return static_cast<unsigned>(-MO.getImm());
}

unsigned ParticleMCCodeEmitter::getBranchTargetOpValue(
    const MCInst &MI, unsigned OpNo, SmallVectorImpl<MCFixup> &Fixups,
    const MCSubtargetInfo &STI) const {
  const MCOperand &MO = MI.getOperand(OpNo);
  if (MO.isImm())
    return static_cast<unsigned>(MO.getImm());
  assert(MO.isExpr() && "branch target must be imm or expr");
  Particle::Fixups Kind = getShortBranchFixupKind(MI.getOpcode());
  Fixups.push_back(MCFixup::create(0, MO.getExpr(), Kind, MI.getLoc()));
  return 0;
}

unsigned ParticleMCCodeEmitter::getLongBranchTargetOpValue(
    const MCInst &MI, unsigned OpNo, SmallVectorImpl<MCFixup> &Fixups,
    const MCSubtargetInfo &STI) const {
  const MCOperand &MO = MI.getOperand(OpNo);
  if (MO.isImm())
    return static_cast<unsigned>(MO.getImm()) & 0xFFFF;
  assert(MO.isExpr() && "long branch target must be imm or expr");
  Fixups.push_back(MCFixup::create(2, MO.getExpr(),
                                   Particle::fixup_particle_br_16,
                                   MI.getLoc()));
  return 0;
}

unsigned ParticleMCCodeEmitter::getPCRelTargetOpValue(
    const MCInst &MI, unsigned OpNo, SmallVectorImpl<MCFixup> &Fixups,
    const MCSubtargetInfo &STI) const {
  const MCOperand &MO = MI.getOperand(OpNo);
  if (MO.isImm())
    return static_cast<unsigned>(MO.getImm()) & 0xFFFF;
  assert(MO.isExpr() && "LEA target must be imm or expr");
  Fixups.push_back(MCFixup::create(2, MO.getExpr(),
                                   Particle::fixup_particle_pcrel_16,
                                   MI.getLoc()));
  return 0;
}

#include "ParticleGenMCCodeEmitter.inc"

MCCodeEmitter *llvm::createParticleMCCodeEmitter(const MCInstrInfo &MCII,
                                                 MCContext &Ctx) {
  return new ParticleMCCodeEmitter(MCII, Ctx);
}
