//===-- ParticleRegisterInfo.cpp - Particle Register Information ----------===//

#include "ParticleRegisterInfo.h"
#include "Particle.h"
#include "ParticleInstrInfo.h"
#include "ParticleSubtarget.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"
#include "llvm/CodeGen/RegisterScavenging.h"
#include "llvm/CodeGen/TargetFrameLowering.h"

using namespace llvm;

#define GET_REGINFO_TARGET_DESC
#include "ParticleGenRegisterInfo.inc"

ParticleRegisterInfo::ParticleRegisterInfo()
    : ParticleGenRegisterInfo(Particle::R14) {}

const MCPhysReg *
ParticleRegisterInfo::getCalleeSavedRegs(const MachineFunction *MF) const {
  return CSR_Particle_SaveList;
}

BitVector ParticleRegisterInfo::getReservedRegs(const MachineFunction &MF) const {
  BitVector Reserved(getNumRegs());
  Reserved.set(Particle::R0);  // Hardwired zero
  Reserved.set(Particle::R15); // Stack pointer
  return Reserved;
}

// Materialize (SP + Offset) into AddrReg using ADD/SUB/LDI/LDIS.
static void buildSPAddress(MachineBasicBlock &MBB,
                           MachineBasicBlock::iterator II, const DebugLoc &DL,
                           const ParticleInstrInfo &TII, Register AddrReg,
                           int64_t Offset, Register ScratchReg) {
  BuildMI(MBB, II, DL, TII.get(Particle::LDrr), AddrReg).addReg(Particle::R15);
  if (Offset == 0)
    return;
  if (Offset > 0 && Offset <= 15) {
    BuildMI(MBB, II, DL, TII.get(Particle::ADDI), AddrReg)
        .addReg(AddrReg)
        .addImm(Offset);
    return;
  }
  if (Offset < 0 && Offset >= -15) {
    BuildMI(MBB, II, DL, TII.get(Particle::SUBI), AddrReg)
        .addReg(AddrReg)
        .addImm(-Offset);
    return;
  }
  Register OffReg = ScratchReg.isValid() ? ScratchReg : Particle::R13;
  if (Offset > 0 && Offset <= 0xFFFF) {
    BuildMI(MBB, II, DL, TII.get(Particle::LDI), OffReg).addImm(Offset);
  } else {
    BuildMI(MBB, II, DL, TII.get(Particle::LDIS), OffReg).addImm(Offset);
  }
  BuildMI(MBB, II, DL, TII.get(Particle::ADD), AddrReg)
      .addReg(AddrReg)
      .addReg(OffReg);
}

bool ParticleRegisterInfo::eliminateFrameIndex(MachineBasicBlock::iterator II,
                                               int SPAdj,
                                               unsigned FIOperandNum,
                                               RegScavenger *RS) const {
  MachineInstr &MI = *II;
  MachineBasicBlock &MBB = *MI.getParent();
  MachineFunction &MF = *MBB.getParent();
  const ParticleSubtarget &STI = MF.getSubtarget<ParticleSubtarget>();
  const ParticleInstrInfo &TII = *STI.getInstrInfo();
  DebugLoc DL = MI.getDebugLoc();

  int FrameIndex = MI.getOperand(FIOperandNum).getIndex();
  uint64_t StackSize = MF.getFrameInfo().getStackSize();
  int64_t Offset = MF.getFrameInfo().getObjectOffset(FrameIndex) + StackSize + SPAdj;

  unsigned Opcode = MI.getOpcode();
  switch (Opcode) {
  case Particle::PseudoFRAMEADDR: {
    Register Dst = MI.getOperand(0).getReg();
    buildSPAddress(MBB, II, DL, TII, Dst, Offset, Particle::R13);
    MI.eraseFromParent();
    return true;
  }
  case Particle::PseudoLD8FI:
  case Particle::PseudoLD16FI:
  case Particle::PseudoLD32FI: {
    Register Dst = MI.getOperand(0).getReg();
    unsigned RealOp = Opcode == Particle::PseudoLD8FI
                          ? Particle::LD8
                          : (Opcode == Particle::PseudoLD16FI ? Particle::LD16
                                                              : Particle::LD32);
    buildSPAddress(MBB, II, DL, TII, Dst, Offset, Particle::R13);
    BuildMI(MBB, II, DL, TII.get(RealOp), Dst).addReg(Dst);
    MI.eraseFromParent();
    return true;
  }
  case Particle::PseudoST8FI:
  case Particle::PseudoST16FI:
  case Particle::PseudoST32FI: {
    Register Src = MI.getOperand(0).getReg();
    unsigned RealOp = Opcode == Particle::PseudoST8FI
                          ? Particle::ST8
                          : (Opcode == Particle::PseudoST16FI ? Particle::ST16
                                                              : Particle::ST32);
    Register AddrReg = Particle::R13;
    if (Src == AddrReg)
      AddrReg = Particle::R11;
    buildSPAddress(MBB, II, DL, TII, AddrReg, Offset, Particle::R12);
    BuildMI(MBB, II, DL, TII.get(RealOp)).addReg(AddrReg).addReg(Src);
    MI.eraseFromParent();
    return true;
  }
  default:
    llvm_unreachable("unexpected frame index instruction");
  }
}

Register ParticleRegisterInfo::getFrameRegister(const MachineFunction &MF) const {
  return Particle::R15;
}
