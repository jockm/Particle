//===-- ParticleMCTargetDesc.h - Particle Target Descriptions --*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEMCTARGETDESC_H
#define LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEMCTARGETDESC_H

#include "llvm/Support/DataTypes.h"
#include <memory>

namespace llvm {
class MCAsmBackend;
class MCCodeEmitter;
class MCContext;
class MCInstrInfo;
class MCObjectTargetWriter;
class MCRegisterInfo;
class MCSubtargetInfo;
class MCTargetOptions;
class Target;

MCCodeEmitter *createParticleMCCodeEmitter(const MCInstrInfo &MCII,
                                           MCContext &Ctx);

MCAsmBackend *createParticleAsmBackend(const Target &T,
                                       const MCSubtargetInfo &STI,
                                       const MCRegisterInfo &MRI,
                                       const MCTargetOptions &Options);

std::unique_ptr<MCObjectTargetWriter>
createParticleELFObjectWriter(uint8_t OSABI);

} // namespace llvm

// Defines symbolic names for Particle registers and instructions.
#define GET_REGINFO_ENUM
#include "ParticleGenRegisterInfo.inc"

#define GET_INSTRINFO_ENUM
#include "ParticleGenInstrInfo.inc"

#define GET_SUBTARGETINFO_ENUM
#include "ParticleGenSubtargetInfo.inc"

#endif // LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEMCTARGETDESC_H
