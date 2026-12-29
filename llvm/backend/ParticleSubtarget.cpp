//===-- ParticleSubtarget.cpp - Particle Subtarget Information ------------===//

#include "ParticleSubtarget.h"
#include "llvm/MC/TargetRegistry.h"

using namespace llvm;

#define DEBUG_TYPE "particle-subtarget"

#define GET_SUBTARGETINFO_TARGET_DESC
#define GET_SUBTARGETINFO_CTOR
#include "ParticleGenSubtargetInfo.inc"

ParticleSubtarget::ParticleSubtarget(const Triple &TT, StringRef CPU,
                                     StringRef FS, const TargetMachine &TM)
    : ParticleGenSubtargetInfo(TT, CPU, /*TuneCPU=*/CPU, FS),
      RegInfo(),
      InstrInfo(*this),
      FrameLowering(*this),
      TLInfo(TM, *this) {
  ParseSubtargetFeatures(CPU, /*TuneCPU=*/CPU, FS);
}
