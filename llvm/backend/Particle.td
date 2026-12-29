//===-- Particle.td - Describe the Particle target ---------*- tablegen -*-===//
//
// Top-level TableGen file for the Particle 32-bit RISC processor.
// Target LLVM version: 23.1.5.
//
//===----------------------------------------------------------------------===//

include "llvm/Target/Target.td"

//===----------------------------------------------------------------------===//
// Subtarget features (mirror CPUINFO CAPS0 bits in particle_spec.md 4.10)
//===----------------------------------------------------------------------===//

def FeatureMul
    : SubtargetFeature<"mul", "HasMul", "true",
                       "CAPS0 bit 0: Hardware multiplier">;
def FeatureDiv
    : SubtargetFeature<"div", "HasDiv", "true",
                       "CAPS0 bit 1: Hardware divider">;
def FeaturePointerModes
    : SubtargetFeature<"pointer-modes", "HasPointerModes", "true",
                       "CAPS0 bit 2: Pre/post inc/dec load and store modes">;
def FeatureSubword
    : SubtargetFeature<"subword", "HasSubword", "true",
                       "CAPS0 bit 3: Byte and halfword loads and stores">;
def FeatureShadowBank
    : SubtargetFeature<"shadow-bank", "HasShadowBank", "true",
                       "CAPS0 bit 4: Shadow register bank (XCHG*)" >;
def FeatureLongBranches
    : SubtargetFeature<"long-branches", "HasLongBranches", "true",
                       "CAPS0 bit 5: 2-word PC-relative LEA and long branches">;
def FeatureImmBextr
    : SubtargetFeature<"imm-bextr", "HasImmBextr", "true",
                       "CAPS0 bit 6: 2-word immediate BEXTR/SBEXTR">;
def FeatureWaitHalt
    : SubtargetFeature<"wait-halt", "HasWaitHalt", "true",
                       "CAPS0 bit 7: WAIT and HALT instructions">;
def FeatureMboxReceive
    : SubtargetFeature<"mbox-receive", "HasMboxReceive", "true",
                       "CAPS0 bit 8: Taking asynchronous MBOX traps">;
def FeatureLoadOverlap
    : SubtargetFeature<"load-overlap", "HasLoadOverlap", "true",
                       "CAPS0 bit 9: Timing feature (load overlap)">;
def FeatureWideFetch
    : SubtargetFeature<"wide-fetch", "HasWideFetch", "true",
                       "CAPS0 bit 10: Timing feature (1-cycle 2-word fetch)">;

//===----------------------------------------------------------------------===//
// Target components
//===----------------------------------------------------------------------===//

include "ParticleRegisterInfo.td"
include "ParticleCallingConv.td"
include "ParticleInstrInfo.td"

def ParticleInstrInfo : InstrInfo {
  let guessInstructionProperties = 0;
}

defm : RemapAllTargetPseudoPointerOperands<GPR>;

def ParticleAsmParser : AsmParser {
  // Accept "sp", "lr", "zero" as register names.
  let ShouldEmitMatchRegisterAltName = 1;
}

def ParticleAsmWriter : AsmWriter;

//===----------------------------------------------------------------------===//
// Processors
//===----------------------------------------------------------------------===//

// Full ISA feature set used by ParticleMan workers and default full cores.
defvar ParticleFullFeatures = [
  FeatureMul,
  FeatureDiv,
  FeaturePointerModes,
  FeatureSubword,
  FeatureShadowBank,
  FeatureLongBranches,
  FeatureImmBextr,
  FeatureWaitHalt,
  FeatureMboxReceive
];

// Single-issue in-order cores; scheduling models can be added later.
def : ProcessorModel<"generic",            NoSchedModel, ParticleFullFeatures>;
def : ProcessorModel<"particleman-worker", NoSchedModel, ParticleFullFeatures>;
def : ProcessorModel<"particleman-io",     NoSchedModel, [
  FeaturePointerModes, FeatureSubword, FeatureLongBranches,
  FeatureWaitHalt, FeatureMboxReceive
]>;
def : ProcessorModel<"panog2c",            NoSchedModel, ParticleFullFeatures>;
def : ProcessorModel<"parcore-stage",      NoSchedModel, ParticleFullFeatures>;
def : ProcessorModel<"parcore-conductor",  NoSchedModel, ParticleFullFeatures>;
def : ProcessorModel<"ulx3s",              NoSchedModel, ParticleFullFeatures>;

def Particle : Target {
  let InstructionSet        = ParticleInstrInfo;
  let AssemblyParsers       = [ParticleAsmParser];
  let AssemblyWriters       = [ParticleAsmWriter];
  let AllowRegisterRenaming = 1;
}
