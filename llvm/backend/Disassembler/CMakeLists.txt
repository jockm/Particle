add_llvm_component_library(LLVMParticleDisassembler
  ParticleDisassembler.cpp

  LINK_COMPONENTS
  MCDisassembler
  ParticleInfo
  Support

  ADD_TO_COMPONENT
  Particle
)
