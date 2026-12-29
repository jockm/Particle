//===-- ParticleMCAsmInfo.h - Particle asm properties ----------*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEMCASMINFO_H
#define LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEMCASMINFO_H

#include "llvm/MC/MCAsmInfoELF.h"

namespace llvm {
class Triple;

class ParticleMCAsmInfo : public MCAsmInfoELF {
public:
  explicit ParticleMCAsmInfo(const Triple &TT);
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEMCASMINFO_H
