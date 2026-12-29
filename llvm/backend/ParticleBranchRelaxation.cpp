//===-- ParticleBranchRelaxation.cpp - Expand PseudoBR* to real branches --===//
//
// Pre-emit pass converting direction-agnostic PseudoBR* instructions into
// either short FBRA/BBRA forms or 2-word PC-relative BRA* long branches.
//
//===----------------------------------------------------------------------===//

#include "Particle.h"
#include "ParticleInstrInfo.h"
#include "ParticleSubtarget.h"
#include "llvm/CodeGen/MachineBasicBlock.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/MachineFunctionPass.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"

using namespace llvm;

#define DEBUG_TYPE "particle-branch-relax"

namespace {

class ParticleBranchRelaxation : public MachineFunctionPass {
public:
  static char ID;
  ParticleBranchRelaxation() : MachineFunctionPass(ID) {}

  bool runOnMachineFunction(MachineFunction &MF) override;
  StringRef getPassName() const override {
    return "Particle Branch Relaxation";
  }
};

} // end anonymous namespace

char ParticleBranchRelaxation::ID = 0;

bool ParticleBranchRelaxation::runOnMachineFunction(MachineFunction &MF) {
  const auto &STI = MF.getSubtarget<ParticleSubtarget>();
  const auto &TII = *STI.getInstrInfo();
  bool Changed = false;

  for (MachineBasicBlock &MBB : MF) {
    for (auto I = MBB.begin(), E = MBB.end(); I != E;) {
      MachineInstr &MI = *I++;
      unsigned Op = MI.getOpcode();
      DebugLoc DL = MI.getDebugLoc();

      // Default to 2-word long branches when available (always safe within
      // +-64 KiB); short FBRA/BBRA selection can tighten them later.
      if (STI.hasLongBranches()) {
        switch (Op) {
        case Particle::PseudoBR:
          BuildMI(MBB, MI, DL, TII.get(Particle::BRA))
              .addMBB(MI.getOperand(0).getMBB());
          MI.eraseFromParent();
          Changed = true;
          continue;
        case Particle::PseudoBRZ:
          BuildMI(MBB, MI, DL, TII.get(Particle::BRA_Z))
              .addReg(MI.getOperand(0).getReg())
              .addMBB(MI.getOperand(1).getMBB());
          MI.eraseFromParent();
          Changed = true;
          continue;
        case Particle::PseudoBRNZ:
          BuildMI(MBB, MI, DL, TII.get(Particle::BRA_NZ))
              .addReg(MI.getOperand(0).getReg())
              .addMBB(MI.getOperand(1).getMBB());
          MI.eraseFromParent();
          Changed = true;
          continue;
        case Particle::PseudoBRN:
          BuildMI(MBB, MI, DL, TII.get(Particle::BRA_N))
              .addReg(MI.getOperand(0).getReg())
              .addMBB(MI.getOperand(1).getMBB());
          MI.eraseFromParent();
          Changed = true;
          continue;
        case Particle::PseudoBRP:
          BuildMI(MBB, MI, DL, TII.get(Particle::BRA_P))
              .addReg(MI.getOperand(0).getReg())
              .addMBB(MI.getOperand(1).getMBB());
          MI.eraseFromParent();
          Changed = true;
          continue;
        default:
          continue;
        }
      }

      // Fallback when long-branches is disabled: emit forward short forms.
      switch (Op) {
      case Particle::PseudoBR:
        BuildMI(MBB, MI, DL, TII.get(Particle::FBRA))
            .addMBB(MI.getOperand(0).getMBB());
        MI.eraseFromParent();
        Changed = true;
        break;
      case Particle::PseudoBRZ:
        BuildMI(MBB, MI, DL, TII.get(Particle::FBRA_Z))
            .addReg(MI.getOperand(0).getReg())
            .addMBB(MI.getOperand(1).getMBB());
        MI.eraseFromParent();
        Changed = true;
        break;
      case Particle::PseudoBRNZ:
        BuildMI(MBB, MI, DL, TII.get(Particle::FBRA_NZ))
            .addReg(MI.getOperand(0).getReg())
            .addMBB(MI.getOperand(1).getMBB());
        MI.eraseFromParent();
        Changed = true;
        break;
      case Particle::PseudoBRN:
        BuildMI(MBB, MI, DL, TII.get(Particle::FBRA_N))
            .addReg(MI.getOperand(0).getReg())
            .addMBB(MI.getOperand(1).getMBB());
        MI.eraseFromParent();
        Changed = true;
        break;
      case Particle::PseudoBRP:
        BuildMI(MBB, MI, DL, TII.get(Particle::FBRA_P))
            .addReg(MI.getOperand(0).getReg())
            .addMBB(MI.getOperand(1).getMBB());
        MI.eraseFromParent();
        Changed = true;
        break;
      default:
        break;
      }
    }
  }
  return Changed;
}

FunctionPass *llvm::createParticleBranchRelaxationPass() {
  return new ParticleBranchRelaxation();
}
