//===-- ParticleFixupKinds.h - Particle Specific Fixup Entries -*- C++ -*-===//

#ifndef LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEFIXUPKINDS_H
#define LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEFIXUPKINDS_H

#include "llvm/MC/MCFixup.h"

namespace llvm::Particle {

enum Fixups {
  // 4-bit unsigned halfword forward/backward branch displacements.
  fixup_particle_br_fwd4 = FirstTargetFixupKind,
  fixup_particle_br_back4,

  // 8-bit unsigned halfword forward/backward branch displacements.
  fixup_particle_br_fwd8,
  fixup_particle_br_back8,

  // 16-bit signed halfword displacement (Word 1 of long branches / RJUMP16).
  fixup_particle_br_16,

  // 16-bit signed byte displacement (Word 1 of LEA).
  fixup_particle_pcrel_16,

  // Byte-select fixups for absolute 32-bit LDI8 + 3x PUSH8 sequences.
  fixup_particle_abs_b0,
  fixup_particle_abs_b1,
  fixup_particle_abs_b2,
  fixup_particle_abs_b3,

  // Marker.
  LastTargetFixupKind,
  NumTargetFixupKinds = LastTargetFixupKind - FirstTargetFixupKind
};

} // namespace llvm::Particle

#endif // LLVM_LIB_TARGET_PARTICLE_MCTARGETDESC_PARTICLEFIXUPKINDS_H
