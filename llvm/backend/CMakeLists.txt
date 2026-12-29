# llvm/lib/Target/Particle/CMakeLists.txt
#
# Target LLVM version: 23.1.5
# See llvm/patches/README.md for the minimal edits needed in the LLVM tree.

add_llvm_component_group(Particle)

set(LLVM_TARGET_DEFINITIONS Particle.td)

tablegen(LLVM ParticleGenAsmMatcher.inc          -gen-asm-matcher)
tablegen(LLVM ParticleGenAsmWriter.inc           -gen-asm-writer)
tablegen(LLVM ParticleGenCallingConv.inc         -gen-callingconv)
tablegen(LLVM ParticleGenDAGISel.inc             -gen-dag-isel)
tablegen(LLVM ParticleGenDisassemblerTables.inc  -gen-disassembler)
tablegen(LLVM ParticleGenInstrInfo.inc           -gen-instr-info)
tablegen(LLVM ParticleGenMCCodeEmitter.inc       -gen-emitter)
tablegen(LLVM ParticleGenMCPseudoLowering.inc    -gen-pseudo-lowering)
tablegen(LLVM ParticleGenRegisterInfo.inc        -gen-register-info)
tablegen(LLVM ParticleGenSubtargetInfo.inc       -gen-subtarget)

add_public_tablegen_target(ParticleCommonTableGen)

add_subdirectory(AsmParser)
add_subdirectory(Disassembler)
add_subdirectory(MCTargetDesc)
add_subdirectory(TargetInfo)

# add_llvm_target(ParticleCodeGen ...C++ sources...) is added in Phase 3.
