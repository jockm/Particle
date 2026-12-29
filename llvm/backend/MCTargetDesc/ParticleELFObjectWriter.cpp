//===-- ParticleELFObjectWriter.cpp - Particle ELF Writer -----------------===//

#include "ParticleFixupKinds.h"
#include "ParticleMCTargetDesc.h"
#include "llvm/BinaryFormat/ELF.h"
#include "llvm/MC/MCELFObjectWriter.h"
#include "llvm/MC/MCObjectWriter.h"
#include "llvm/MC/MCValue.h"

using namespace llvm;

namespace {

class ParticleELFObjectWriter : public MCELFObjectTargetWriter {
public:
  explicit ParticleELFObjectWriter(uint8_t OSABI)
      : MCELFObjectTargetWriter(/*Is64Bit=*/false, OSABI, ELF::EM_PARTICLE,
                                /*HasRelocationAddend=*/true) {}

protected:
  unsigned getRelocType(const MCFixup &Fixup, const MCValue &Target,
                        bool IsPCRel) const override {
    switch (Fixup.getKind()) {
    case FK_NONE:
      return ELF::R_PARTICLE_NONE;
    case FK_Data_4:
      return ELF::R_PARTICLE_32;
    case Particle::fixup_particle_br_fwd4:
      return ELF::R_PARTICLE_BR_FWD4;
    case Particle::fixup_particle_br_back4:
      return ELF::R_PARTICLE_BR_BACK4;
    case Particle::fixup_particle_br_fwd8:
      return ELF::R_PARTICLE_BR_FWD8;
    case Particle::fixup_particle_br_back8:
      return ELF::R_PARTICLE_BR_BACK8;
    case Particle::fixup_particle_br_16:
      return ELF::R_PARTICLE_BR_16;
    case Particle::fixup_particle_pcrel_16:
      return ELF::R_PARTICLE_PCREL_16;
    case Particle::fixup_particle_abs_b0:
      return ELF::R_PARTICLE_ABS_B0;
    case Particle::fixup_particle_abs_b1:
      return ELF::R_PARTICLE_ABS_B1;
    case Particle::fixup_particle_abs_b2:
      return ELF::R_PARTICLE_ABS_B2;
    case Particle::fixup_particle_abs_b3:
      return ELF::R_PARTICLE_ABS_B3;
    default:
      llvm_unreachable("unhandled Particle relocation kind");
    }
  }
};

} // end anonymous namespace

std::unique_ptr<MCObjectTargetWriter>
llvm::createParticleELFObjectWriter(uint8_t OSABI) {
  return std::make_unique<ParticleELFObjectWriter>(OSABI);
}
