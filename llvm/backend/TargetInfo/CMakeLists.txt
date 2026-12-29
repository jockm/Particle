add_llvm_component_library(LLVMParticleInfo
  ParticleTargetInfo.cpp

  LINK_COMPONENTS
  MC
  Support

  ADD_TO_COMPONENT
  Particle
)
