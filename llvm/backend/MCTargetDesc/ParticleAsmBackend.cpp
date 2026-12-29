//===-- ParticleAsmBackend.cpp - Particle Assembler Backend ---------------===//

#include "ParticleFixupKinds.h"
#include "ParticleMCTargetDesc.h"
#include "llvm/MC/MCAsmBackend.h"
#include "llvm/MC/MCContext.h"
#include "llvm/MC/MCFixup.h"
#include "llvm/MC/MCObjectWriter.h"
#include "llvm/Support/raw_ostream.h"

using namespace llvm;

namespace {

class ParticleAsmBackend : public MCAsmBackend {
  uint8_t OSABI;

public:
  ParticleAsmBackend(uint8_t OSABI)
      : MCAsmBackend(llvm::endianness::little), OSABI(OSABI) {}

  std::unique_ptr<MCObjectTargetWriter>
  createObjectTargetWriter() const override {
    return createParticleELFObjectWriter(OSABI);
  }

  unsigned getNumFixupKinds() const override {
    return Particle::NumTargetFixupKinds;
  }

  MCFixupKindInfo getFixupKindInfo(MCFixupKind Kind) const override {
    static const MCFixupKindInfo Infos[Particle::NumTargetFixupKinds] = {
        {"fixup_particle_br_fwd4", 0, 4, 0},
        {"fixup_particle_br_back4", 0, 4, 0},
        {"fixup_particle_br_fwd8", 0, 8, 0},
        {"fixup_particle_br_back8", 0, 8, 0},
        {"fixup_particle_br_16", 0, 16, 0},
        {"fixup_particle_pcrel_16", 0, 16, 0},
        {"fixup_particle_abs_b0", 0, 8, 0},
        {"fixup_particle_abs_b1", 0, 8, 0},
        {"fixup_particle_abs_b2", 0, 8, 0},
        {"fixup_particle_abs_b3", 0, 8, 0},
    };
    if (Kind < FirstTargetFixupKind)
      return MCAsmBackend::getFixupKindInfo(Kind);
    assert(static_cast<unsigned>(Kind - FirstTargetFixupKind) <
               Particle::NumTargetFixupKinds &&
           "invalid fixup kind");
    return Infos[Kind - FirstTargetFixupKind];
  }

  void applyFixup(const MCFragment &F, const MCFixup &Fixup,
                  const MCValue &Target, uint8_t *Data, uint64_t Value,
                  bool IsResolved) override {
    if (!Value)
      return;
    MCFixupKind Kind = Fixup.getKind();
    unsigned Offset = Fixup.getOffset();

    switch (Kind) {
    case Particle::fixup_particle_br_fwd4: {
      int64_t Disp = static_cast<int64_t>(Value) / 2;
      Data[Offset] = (Data[Offset] & 0xF0) | (static_cast<uint8_t>(Disp) & 0x0F);
      return;
    }
    case Particle::fixup_particle_br_back4: {
      int64_t Disp = -static_cast<int64_t>(Value) / 2;
      Data[Offset] = (Data[Offset] & 0xF0) | (static_cast<uint8_t>(Disp) & 0x0F);
      return;
    }
    case Particle::fixup_particle_br_fwd8: {
      int64_t Disp = static_cast<int64_t>(Value) / 2;
      Data[Offset] = static_cast<uint8_t>(Disp & 0xFF);
      return;
    }
    case Particle::fixup_particle_br_back8: {
      int64_t Disp = -static_cast<int64_t>(Value) / 2;
      Data[Offset] = static_cast<uint8_t>(Disp & 0xFF);
      return;
    }
    case Particle::fixup_particle_br_16: {
      // Displacement in halfwords relative to the branch instruction's PC.
      // Offset is 2 (Word 1), so add 2 back when calculating from Word 1.
      int64_t Disp = static_cast<int64_t>(Value + 2) / 2;
      Data[Offset] = static_cast<uint8_t>(Disp & 0xFF);
      Data[Offset + 1] = static_cast<uint8_t>((Disp >> 8) & 0xFF);
      return;
    }
    case Particle::fixup_particle_pcrel_16: {
      // Displacement in bytes relative to LEA's PC (Offset is 2 -> add 2).
      int64_t Disp = static_cast<int64_t>(Value + 2);
      Data[Offset] = static_cast<uint8_t>(Disp & 0xFF);
      Data[Offset + 1] = static_cast<uint8_t>((Disp >> 8) & 0xFF);
      return;
    }
    case Particle::fixup_particle_abs_b0:
      Data[Offset] = static_cast<uint8_t>(Value & 0xFF);
      return;
    case Particle::fixup_particle_abs_b1:
      Data[Offset] = static_cast<uint8_t>((Value >> 8) & 0xFF);
      return;
    case Particle::fixup_particle_abs_b2:
      Data[Offset] = static_cast<uint8_t>((Value >> 16) & 0xFF);
      return;
    case Particle::fixup_particle_abs_b3:
      Data[Offset] = static_cast<uint8_t>((Value >> 24) & 0xFF);
      return;
    case FK_Data_4:
      for (unsigned i = 0; i < 4; ++i)
        Data[Offset + i] = static_cast<uint8_t>((Value >> (8 * i)) & 0xFF);
      return;
    case FK_Data_2:
      Data[Offset] = static_cast<uint8_t>(Value & 0xFF);
      Data[Offset + 1] = static_cast<uint8_t>((Value >> 8) & 0xFF);
      return;
    case FK_Data_1:
      Data[Offset] = static_cast<uint8_t>(Value & 0xFF);
      return;
    default:
      llvm_unreachable("unhandled Particle fixup kind");
    }
  }

  bool writeNopData(raw_ostream &OS, uint64_t Count,
                    const MCSubtargetInfo *STI) const override {
    if (Count % 2 != 0)
      return false;
    // Canonical NOP is LD R0, R0 (0x0000).
    for (uint64_t i = 0; i < Count; ++i)
      OS << '\0';
    return true;
  }
};

} // end anonymous namespace

MCAsmBackend *llvm::createParticleAsmBackend(const Target &T,
                                             const MCSubtargetInfo &STI,
                                             const MCRegisterInfo &MRI,
                                             const MCTargetOptions &Options) {
  return new ParticleAsmBackend(ELF::ELFOSABI_NONE);
}
