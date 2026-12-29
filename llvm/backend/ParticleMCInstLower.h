//===-- ParticleMCInstLower.h - Lower MachineInstr to MCInst ----*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_PARTICLEMCINSTLOWER_H
#define LLVM_LIB_TARGET_PARTICLE_PARTICLEMCINSTLOWER_H

#include "llvm/Support/Compiler.h"

namespace llvm {
class AsmPrinter;
class MCContext;
class MCInst;
class MCOperand;
class MachineInstr;
class MachineOperand;

class LLVM_LIBRARY_VISIBILITY ParticleMCInstLower {
  MCContext &Ctx;
  AsmPrinter &Printer;

public:
  ParticleMCInstLower(MCContext &Ctx, AsmPrinter &Printer)
      : Ctx(Ctx), Printer(Printer) {}

  void lower(const MachineInstr *MI, MCInst &OutMI) const;
  MCOperand lowerOperand(const MachineOperand &MO) const;
  MCOperand lowerSymbolOperand(const MachineOperand &MO) const;
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_PARTICLEMCINSTLOWER_H
