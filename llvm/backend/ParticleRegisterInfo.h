//===-- ParticleRegisterInfo.h - Particle Register Information -*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_PARTICLEREGISTERINFO_H
#define LLVM_LIB_TARGET_PARTICLE_PARTICLEREGISTERINFO_H

#define GET_REGINFO_HEADER
#include "ParticleGenRegisterInfo.inc"

namespace llvm {

struct ParticleRegisterInfo : public ParticleGenRegisterInfo {
  ParticleRegisterInfo();

  const MCPhysReg *getCalleeSavedRegs(const MachineFunction *MF) const override;
  BitVector getReservedRegs(const MachineFunction &MF) const override;

  bool eliminateFrameIndex(MachineBasicBlock::iterator MI, int SPAdj,
                           unsigned FIOperandNum,
                           RegScavenger *RS = nullptr) const override;

  Register getFrameRegister(const MachineFunction &MF) const override;
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_PARTICLEREGISTERINFO_H
