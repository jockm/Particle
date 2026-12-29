//===-- ParticleTargetInfo.cpp - Particle Target Implementation ----------===//

#include "TargetInfo/ParticleTargetInfo.h"
#include "llvm/MC/TargetRegistry.h"

using namespace llvm;

Target &llvm::getTheParticleTarget() {
  static Target TheParticleTarget;
  return TheParticleTarget;
}

extern "C" LLVM_EXTERNAL_VISIBILITY void LLVMInitializeParticleTargetInfo() {
  RegisterTarget<Triple::particle, /*HasJIT=*/false> X(
      getTheParticleTarget(), "particle", "Particle 32-bit RISC", "Particle");
}
