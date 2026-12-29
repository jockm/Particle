//===-- ParticleTargetMachine.h - Define TargetMachine ----------*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_PARTICLETARGETMACHINE_H
#define LLVM_LIB_TARGET_PARTICLE_PARTICLETARGETMACHINE_H

#include "ParticleSubtarget.h"
#include "llvm/CodeGen/CodeGenTargetMachineImpl.h"
#include "llvm/Target/TargetMachine.h"
#include <optional>

namespace llvm {

class ParticleTargetMachine : public CodeGenTargetMachineImpl {
  std::unique_ptr<TargetLoweringObjectFile> TLOF;
  ParticleSubtarget Subtarget;

public:
  ParticleTargetMachine(const Target &T, const Triple &TT, StringRef CPU,
                        StringRef FS, const TargetOptions &Options,
                        std::optional<Reloc::Model> RM,
                        std::optional<CodeModel::Model> CM,
                        CodeGenOptLevel OL, bool JIT);

  const ParticleSubtarget *getSubtargetImpl() const { return &Subtarget; }
  const ParticleSubtarget *getSubtargetImpl(const Function &) const override {
    return &Subtarget;
  }

  TargetPassConfig *createPassConfig(PassManagerBase &PM) override;

  TargetLoweringObjectFile *getObjFileLowering() const override {
    return TLOF.get();
  }
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_PARTICLETARGETMACHINE_H
