add_llvm_component_library(LLVMParticleDesc
  ParticleAsmBackend.cpp
  ParticleELFObjectWriter.cpp
  ParticleInstPrinter.cpp
  ParticleMCAsmInfo.cpp
  ParticleMCCodeEmitter.cpp
  ParticleMCTargetDesc.cpp

  LINK_COMPONENTS
  MC
  MCDisassembler
  ParticleInfo
  Support
  TargetParser

  ADD_TO_COMPONENT
  Particle
)
