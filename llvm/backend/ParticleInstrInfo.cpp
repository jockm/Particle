//===-- ParticleInstrInfo.cpp - Particle Instruction Information ----------===//

#include "ParticleInstrInfo.h"
#include "ParticleSubtarget.h"
#include "llvm/CodeGen/MachineFrameInfo.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"

using namespace llvm;

#define GET_INSTRINFO_CTOR_DTOR
#include "ParticleGenInstrInfo.inc"

ParticleInstrInfo::ParticleInstrInfo(const ParticleSubtarget &STI)
    : ParticleGenInstrInfo(STI, STI.getRegisterInfo(),
                           Particle::ADJCALLSTACKDOWN,
                           Particle::ADJCALLSTACKUP),
      STI(STI) {}

void ParticleInstrInfo::copyPhysReg(MachineBasicBlock &MBB,
                                    MachineBasicBlock::iterator MI,
                                    const DebugLoc &DL, Register DestReg,
                                    Register SrcReg, bool KillSrc,
                                    bool RenamableDest,
                                    bool RenamableSrc) const {
  BuildMI(MBB, MI, DL, get(Particle::LDrr), DestReg)
      .addReg(SrcReg, getKillRegState(KillSrc));
}

void ParticleInstrInfo::storeRegToStackSlot(
    MachineBasicBlock &MBB, MachineBasicBlock::iterator MBBI, Register SrcReg,
    bool isKill, int FrameIndex, const TargetRegisterClass *RC, Register VReg,
    MachineInstr::MIFlag Flags) const {
  DebugLoc DL;
  if (MBBI != MBB.end())
    DL = MBBI->getDebugLoc();
  BuildMI(MBB, MBBI, DL, get(Particle::PseudoST32FI))
      .addReg(SrcReg, getKillRegState(isKill))
      .addFrameIndex(FrameIndex);
}

void ParticleInstrInfo::loadRegFromStackSlot(
    MachineBasicBlock &MBB, MachineBasicBlock::iterator MBBI, Register DestReg,
    int FrameIndex, const TargetRegisterClass *RC, Register VReg,
    unsigned SubIdx, MachineInstr::MIFlag Flags) const {
  DebugLoc DL;
  if (MBBI != MBB.end())
    DL = MBBI->getDebugLoc();
  BuildMI(MBB, MBBI, DL, get(Particle::PseudoLD32FI), DestReg)
      .addFrameIndex(FrameIndex);
}

bool ParticleInstrInfo::analyzeBranch(MachineBasicBlock &MBB,
                                      MachineBasicBlock *&TBB,
                                      MachineBasicBlock *&FBB,
                                      SmallVectorImpl<MachineOperand> &Cond,
                                      bool AllowModify) const {
  TBB = nullptr;
  FBB = nullptr;
  Cond.clear();

  MachineBasicBlock::iterator I = MBB.end();
  while (I != MBB.begin()) {
    --I;
    if (I->isDebugInstr())
      continue;
    if (!I->isTerminator())
      break;
    if (I->getOpcode() == Particle::PseudoBR) {
      if (!Cond.empty()) {
        FBB = TBB;
      }
      TBB = I->getOperand(0).getMBB();
      continue;
    }
    if (I->getOpcode() == Particle::PseudoBRZ ||
        I->getOpcode() == Particle::PseudoBRNZ ||
        I->getOpcode() == Particle::PseudoBRN ||
        I->getOpcode() == Particle::PseudoBRP) {
      if (!Cond.empty())
        return true; // Multiple conditional branches.
      Cond.push_back(MachineOperand::CreateImm(I->getOpcode()));
      Cond.push_back(I->getOperand(0));
      FBB = TBB;
      TBB = I->getOperand(1).getMBB();
      continue;
    }
    return true;
  }
  return false;
}

unsigned ParticleInstrInfo::removeBranch(MachineBasicBlock &MBB,
                                         int *BytesRemoved) const {
  MachineBasicBlock::iterator I = MBB.end();
  unsigned Count = 0;
  int Removed = 0;
  while (I != MBB.begin()) {
    --I;
    if (I->isDebugInstr())
      continue;
    unsigned Op = I->getOpcode();
    if (Op != Particle::PseudoBR && Op != Particle::PseudoBRZ &&
        Op != Particle::PseudoBRNZ && Op != Particle::PseudoBRN &&
        Op != Particle::PseudoBRP)
      break;
    Removed += getInstSizeInBytes(*I);
    I = MBB.erase(I);
    ++Count;
  }
  if (BytesRemoved)
    *BytesRemoved = Removed;
  return Count;
}

unsigned ParticleInstrInfo::insertBranch(MachineBasicBlock &MBB,
                                         MachineBasicBlock *TBB,
                                         MachineBasicBlock *FBB,
                                         ArrayRef<MachineOperand> Cond,
                                         const DebugLoc &DL,
                                         int *BytesAdded) const {
  assert(TBB && "insertBranch must have a target block");
  unsigned Count = 0;
  int Added = 0;
  if (Cond.empty()) {
    BuildMI(&MBB, DL, get(Particle::PseudoBR)).addMBB(TBB);
    Added += 4;
    Count = 1;
  } else {
    unsigned Op = static_cast<unsigned>(Cond[0].getImm());
    BuildMI(&MBB, DL, get(Op)).add(Cond[1]).addMBB(TBB);
    Added += 4;
    Count = 1;
    if (FBB) {
      BuildMI(&MBB, DL, get(Particle::PseudoBR)).addMBB(FBB);
      Added += 4;
      Count = 2;
    }
  }
  if (BytesAdded)
    *BytesAdded = Added;
  return Count;
}

unsigned ParticleInstrInfo::getInstSizeInBytes(const MachineInstr &MI) const {
  if (MI.isInlineAsm())
    return 4;
  unsigned Op = MI.getOpcode();
  switch (Op) {
  case Particle::PseudoLA:
    return STI.hasLongBranches() ? 4 : 8;
  case Particle::PseudoCALL:
    return STI.hasLongBranches() ? 4 : 10;
  case Particle::PseudoBR:
  case Particle::PseudoBRZ:
  case Particle::PseudoBRNZ:
  case Particle::PseudoBRN:
  case Particle::PseudoBRP:
    return STI.hasLongBranches() ? 4 : 2;
  case Particle::PseudoLD8FI:
  case Particle::PseudoLD16FI:
  case Particle::PseudoLD32FI:
  case Particle::PseudoST8FI:
  case Particle::PseudoST16FI:
  case Particle::PseudoST32FI:
  case Particle::PseudoFRAMEADDR:
    return 8;
  default:
    return get(Op).getSize();
  }
}
