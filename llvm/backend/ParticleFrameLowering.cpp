//===-- ParticleFrameLowering.cpp - Particle Frame Information ------------===//

#include "ParticleFrameLowering.h"
#include "ParticleInstrInfo.h"
#include "ParticleSubtarget.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"
#include "llvm/Support/MathExtras.h"

using namespace llvm;

static void adjustSP(MachineBasicBlock &MBB, MachineBasicBlock::iterator MBBI,
                     const DebugLoc &DL, const ParticleInstrInfo &TII,
                     int64_t Amount) {
  if (Amount == 0)
    return;
  bool IsSub = Amount < 0;
  uint64_t Mag = static_cast<uint64_t>(IsSub ? -Amount : Amount);
  unsigned OpImm = IsSub ? Particle::SUBI : Particle::ADDI;
  unsigned OpReg = IsSub ? Particle::SUB : Particle::ADD;

  if (Mag <= 15) {
    BuildMI(MBB, MBBI, DL, TII.get(OpImm), Particle::R15)
        .addReg(Particle::R15)
        .addImm(Mag);
    return;
  }
  if (Mag <= 0xFFFF) {
    BuildMI(MBB, MBBI, DL, TII.get(Particle::LDI), Particle::R13).addImm(Mag);
    BuildMI(MBB, MBBI, DL, TII.get(OpReg), Particle::R15)
        .addReg(Particle::R15)
        .addReg(Particle::R13);
    return;
  }
  // 32-bit fallback using repeated chunks (rare for Particle stack frames).
  while (Mag > 0) {
    uint64_t Step = std::min<uint64_t>(Mag, 0xFFFF);
    BuildMI(MBB, MBBI, DL, TII.get(Particle::LDI), Particle::R13).addImm(Step);
    BuildMI(MBB, MBBI, DL, TII.get(OpReg), Particle::R15)
        .addReg(Particle::R15)
        .addReg(Particle::R13);
    Mag -= Step;
  }
}

void ParticleFrameLowering::emitPrologue(MachineFunction &MF,
                                         MachineBasicBlock &MBB) const {
  MachineFrameInfo &MFI = MF.getFrameInfo();
  const ParticleInstrInfo &TII = *STI.getInstrInfo();
  MachineBasicBlock::iterator MBBI = MBB.begin();
  DebugLoc DL;

  uint64_t StackSize = alignTo(MFI.getStackSize(), getStackAlign());
  MFI.setStackSize(StackSize);
  adjustSP(MBB, MBBI, DL, TII, -static_cast<int64_t>(StackSize));
}

void ParticleFrameLowering::emitEpilogue(MachineFunction &MF,
                                         MachineBasicBlock &MBB) const {
  MachineFrameInfo &MFI = MF.getFrameInfo();
  const ParticleInstrInfo &TII = *STI.getInstrInfo();
  MachineBasicBlock::iterator MBBI = MBB.getFirstTerminator();
  DebugLoc DL = (MBBI != MBB.end()) ? MBBI->getDebugLoc() : DebugLoc();

  uint64_t StackSize = MFI.getStackSize();
  adjustSP(MBB, MBBI, DL, TII, static_cast<int64_t>(StackSize));
}

MachineBasicBlock::iterator
ParticleFrameLowering::eliminateCallFramePseudoInstr(
    MachineFunction &MF, MachineBasicBlock &MBB,
    MachineBasicBlock::iterator MI) const {
  const ParticleInstrInfo &TII = *STI.getInstrInfo();
  int64_t Amount = MI->getOperand(0).getImm();
  if (Amount != 0) {
    if (MI->getOpcode() == Particle::ADJCALLSTACKDOWN)
      Amount = -Amount;
    adjustSP(MBB, MI, MI->getDebugLoc(), TII, Amount);
  }
  return MBB.erase(MI);
}
