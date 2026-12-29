//===-- ParticleTargetMachine.cpp - Define TargetMachine for Particle -----===//

#include "ParticleTargetMachine.h"
#include "Particle.h"
#include "TargetInfo/ParticleTargetInfo.h"
#include "llvm/CodeGen/TargetLoweringObjectFileImpl.h"
#include "llvm/CodeGen/TargetPassConfig.h"
#include "llvm/MC/TargetRegistry.h"

using namespace llvm;

extern "C" LLVM_EXTERNAL_VISIBILITY void LLVMInitializeParticleTarget() {
  RegisterTargetMachine<ParticleTargetMachine> X(getTheParticleTarget());
}

static Reloc::Model getEffectiveRelocModel(std::optional<Reloc::Model> RM) {
  return RM.value_or(Reloc::Static);
}

static std::string computeDataLayout() {
  // Little-endian, ELF mangling, 32-bit pointers, 32-bit native int, 32-bit stack.
  return "e-m:e-p:32:32-i32:32-n32-S32";
}

ParticleTargetMachine::ParticleTargetMachine(
    const Target &T, const Triple &TT, StringRef CPU, StringRef FS,
    const TargetOptions &Options, std::optional<Reloc::Model> RM,
    std::optional<CodeModel::Model> CM, CodeGenOptLevel OL, bool JIT)
    : CodeGenTargetMachineImpl(T, computeDataLayout(), TT, CPU, FS, Options,
                               getEffectiveRelocModel(RM),
                               getEffectiveCodeModel(CM, CodeModel::Small), OL),
      TLOF(std::make_unique<TargetLoweringObjectFileELF>()),
      Subtarget(TT, CPU.empty() ? "generic" : CPU, FS, *this) {
  initAsmInfo();
}

namespace {
class ParticlePassConfig : public TargetPassConfig {
public:
  ParticlePassConfig(ParticleTargetMachine &TM, PassManagerBase &PM)
      : TargetPassConfig(TM, PM) {}

  ParticleTargetMachine &getParticleTargetMachine() const {
    return getTM<ParticleTargetMachine>();
  }

  bool addInstSelector() override {
    addPass(createParticleISelDag(getParticleTargetMachine(), getOptLevel()));
    return false;
  }

  void addPreEmitPass2() override {
    addPass(createParticleBranchRelaxationPass());
  }
};
} // end anonymous namespace

TargetPassConfig *ParticleTargetMachine::createPassConfig(PassManagerBase &PM) {
  return new ParticlePassConfig(*this, PM);
}
