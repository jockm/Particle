//===-- ParticleFrameLowering.h - Define FrameLowering ----------*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_PARTICLEFRAMELOWERING_H
#define LLVM_LIB_TARGET_PARTICLE_PARTICLEFRAMELOWERING_H

#include "llvm/CodeGen/TargetFrameLowering.h"

namespace llvm {
class ParticleSubtarget;

class ParticleFrameLowering : public TargetFrameLowering {
  const ParticleSubtarget &STI;

public:
  explicit ParticleFrameLowering(const ParticleSubtarget &STI)
      : TargetFrameLowering(StackGrowsDown, Align(4), 0, Align(4)), STI(STI) {}

  void emitPrologue(MachineFunction &MF, MachineBasicBlock &MBB) const override;
  void emitEpilogue(MachineFunction &MF, MachineBasicBlock &MBB) const override;

  bool hasFPImpl(const MachineFunction &MF) const override { return false; }

  MachineBasicBlock::iterator
  eliminateCallFramePseudoInstr(MachineFunction &MF, MachineBasicBlock &MBB,
                                MachineBasicBlock::iterator MI) const override;
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_PARTICLEFRAMELOWERING_H
