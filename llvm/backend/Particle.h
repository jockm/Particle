//===-- Particle.h - Top-level interface for Particle ----------*- C++ -*-===//
//
// Declares entry points shared across the Particle LLVM backend.
// Target LLVM version: 23.1.5.
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_PARTICLE_PARTICLE_H
#define LLVM_LIB_TARGET_PARTICLE_PARTICLE_H

#include "MCTargetDesc/ParticleMCTargetDesc.h"
#include "llvm/Support/CodeGen.h"

namespace llvm {
class ParticleTargetMachine;
class FunctionPass;

namespace ParticleISD {
enum NodeType : unsigned {
  FIRST_NUMBER = 0, // Replaced with ISD::BUILTIN_OP_END in Phase 3 ISel.
  CALL,
  RET_GLUE,
  WRAPPER,
};
} // namespace ParticleISD

} // namespace llvm

#endif // LLVM_LIB_TARGET_PARTICLE_PARTICLE_H
