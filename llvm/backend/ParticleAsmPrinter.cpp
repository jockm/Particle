//===-- ParticleAsmPrinter.cpp - Particle LLVM assembly writer ------------===//

#include "MCTargetDesc/ParticleFixupKinds.h"
#include "ParticleMCInstLower.h"
#include "ParticleSubtarget.h"
#include "ParticleTargetMachine.h"
#include "TargetInfo/ParticleTargetInfo.h"
#include "llvm/CodeGen/AsmPrinter.h"
#include "llvm/CodeGen/MachineInstr.h"
#include "llvm/MC/MCInst.h"
#include "llvm/MC/MCStreamer.h"
#include "llvm/MC/TargetRegistry.h"

using namespace llvm;

#define DEBUG_TYPE "asm-printer"

namespace {

class ParticleAsmPrinter : public AsmPrinter {
  ParticleMCInstLower MCInstLowering;

public:
  explicit ParticleAsmPrinter(TargetMachine &TM,
                              std::unique_ptr<MCStreamer> Streamer)
      : AsmPrinter(TM, std::move(Streamer)),
        MCInstLowering(OutContext, *this) {}

  StringRef getPassName() const override { return "Particle Assembly Printer"; }

  void emitInstruction(const MachineInstr *MI) override;
  bool lowerPseudoInstExpansion(const MachineInstr *MI, MCInst &Inst);

private:
  void emitPseudoLA(const MachineInstr *MI);
  void emitPseudoCALL(const MachineInstr *MI);
};

} // end anonymous namespace

#include "ParticleGenMCPseudoLowering.inc"

void ParticleAsmPrinter::emitPseudoLA(const MachineInstr *MI) {
  const auto &STI = MI->getMF()->getSubtarget<ParticleSubtarget>();
  MCOperand Sym = MCInstLowering.lowerOperand(MI->getOperand(1));
  if (STI.hasLongBranches()) {
    MCInst Lea;
    Lea.setOpcode(Particle::LEA);
    Lea.addOperand(MCOperand::createReg(Particle::R14));
    Lea.addOperand(Sym);
    EmitToStreamer(*OutStreamer, Lea);
    return;
  }
  // Fallback 4-instruction absolute load into R14 (refined with byte-select
  // relocations during linking).
  MCInst Ldi;
  Ldi.setOpcode(Particle::LDI8);
  Ldi.addOperand(MCOperand::createReg(Particle::R14));
  Ldi.addOperand(Sym);
  EmitToStreamer(*OutStreamer, Ldi);
}

void ParticleAsmPrinter::emitPseudoCALL(const MachineInstr *MI) {
  const auto &STI = MI->getMF()->getSubtarget<ParticleSubtarget>();
  MCOperand Sym = MCInstLowering.lowerOperand(MI->getOperand(0));
  if (STI.hasLongBranches()) {
    MCInst Call;
    Call.setOpcode(Particle::RJUMP16);
    Call.addOperand(MCOperand::createReg(Particle::R14));
    Call.addOperand(Sym);
    EmitToStreamer(*OutStreamer, Call);
    return;
  }
  emitPseudoLA(MI);
  MCInst Jmp;
  Jmp.setOpcode(Particle::JMP);
  Jmp.addOperand(MCOperand::createReg(Particle::R14));
  Jmp.addOperand(MCOperand::createReg(Particle::R14));
  EmitToStreamer(*OutStreamer, Jmp);
}

void ParticleAsmPrinter::emitInstruction(const MachineInstr *MI) {
  if (MI->getOpcode() == Particle::PseudoLA) {
    emitPseudoLA(MI);
    return;
  }
  if (MI->getOpcode() == Particle::PseudoCALL) {
    emitPseudoCALL(MI);
    return;
  }

  MCInst TmpInst;
  if (lowerPseudoInstExpansion(MI, TmpInst)) {
    EmitToStreamer(*OutStreamer, TmpInst);
    return;
  }

  MCInstLowering.lower(MI, TmpInst);
  EmitToStreamer(*OutStreamer, TmpInst);
}

extern "C" LLVM_EXTERNAL_VISIBILITY void LLVMInitializeParticleAsmPrinter() {
  RegisterAsmPrinter<ParticleAsmPrinter> X(getTheParticleTarget());
}
