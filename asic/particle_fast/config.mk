# ==============================================================================
# File: asic/particle_fast/config.mk
# Description: Standalone ORFS config for ParticleFastCore (IHP SG13G2).
# ==============================================================================

export DESIGN_NAME          := ParticleFastCore
export DESIGN_NICKNAME      := particle_fast_core
export PLATFORM             ?= ihp-sg13g2
export VERILOG_FILES        := /work/particle/build/asic/fast_blocks/particle_fast_core.sv
export SDC_FILE             := /work/particle/asic/particle_fast/constraint.sdc

export SYNTH_HIERARCHICAL   := 1
export SYNTH_KEEP_MODULES   := ParticleKsAdd* ParticleKsSplit32*
export CLOCK_PERIOD         ?= 1.43
export CORE_UTILIZATION     ?= 45
export PLACE_DENSITY_LB_ADDON ?= 0.15
