//===-- ParticleMCTargetDesc.cpp - Particle Target Descriptions ----------===//

#include "ParticleMCTargetDesc.h"
#include "ParticleInstPrinter.h"
#include "ParticleMCAsmInfo.h"
#include "TargetInfo/ParticleTargetInfo.h"
#include "llvm/MC/MCInstrInfo.h"
#include "llvm/MC/MCRegisterInfo.h"
#include "llvm/MC/MCSubtargetInfo.h"
#include "llvm/MC/TargetRegistry.h"

using namespace llvm;

#define GET_INSTRINFO_MC_DESC
#include "ParticleGenInstrInfo.inc"

#define GET_REGINFO_MC_DESC
#include "ParticleGenRegisterInfo.inc"

#define GET_SUBTARGETINFO_MC_DESC
#include "ParticleGenSubtargetInfo.inc"

static MCInstrInfo *createParticleMCInstrInfo() {
  auto *X = new MCInstrInfo();
  InitParticleMCInstrInfo(X);
  return X;
}

static MCRegisterInfo *createParticleMCRegisterInfo(const Triple &TT) {
  auto *X = new MCRegisterInfo();
  InitParticleMCRegisterInfo(X, Particle::R14);
  return X;
}

static MCSubtargetInfo *
createParticleMCSubtargetInfo(const Triple &TT, StringRef CPU, StringRef FS) {
  if (CPU.empty())
    CPU = "generic";
  return createParticleMCSubtargetInfoImpl(TT, CPU, /*TuneCPU=*/CPU, FS);
}

static MCAsmInfo *createParticleMCAsmInfo(const MCRegisterInfo &MRI,
                                          const Triple &TT,
                                          const MCTargetOptions &Options) {
  return new ParticleMCAsmInfo(TT);
}

static MCInstPrinter *createParticleMCInstPrinter(const Triple &T,
                                                  unsigned SyntaxVariant,
                                                  const MCAsmInfo &MAI,
                                                  const MCInstrInfo &MII,
                                                  const MCRegisterInfo &MRI) {
  return new ParticleInstPrinter(MAI, MII, MRI);
}

extern "C" LLVM_EXTERNAL_VISIBILITY void LLVMInitializeParticleTargetMC() {
  Target &T = getTheParticleTarget();
  RegisterMCAsmInfoFn X(T, createParticleMCAsmInfo);
  TargetRegistry::RegisterMCInstrInfo(T, createParticleMCInstrInfo);
  TargetRegistry::RegisterMCRegInfo(T, createParticleMCRegisterInfo);
  TargetRegistry::RegisterMCSubtargetInfo(T, createParticleMCSubtargetInfo);
  TargetRegistry::RegisterMCInstPrinter(T, createParticleMCInstPrinter);
  TargetRegistry::RegisterMCCodeEmitter(T, createParticleMCCodeEmitter);
  TargetRegistry::RegisterMCAsmBackend(T, createParticleAsmBackend);
}
