add_llvm_component_library(LLVMParticleAsmParser
  ParticleAsmParser.cpp

  LINK_COMPONENTS
  MC
  MCParser
  ParticleDesc
  ParticleInfo
  Support

  ADD_TO_COMPONENT
  Particle
)
