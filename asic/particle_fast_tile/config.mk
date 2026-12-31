# ==============================================================================
# File: asic/particle_fast_tile/config.mk
# Description: Standalone ORFS config for ParticleFastTile (core + 64w L0 +
#              sramDiv=4 + IHP SRAM macros + DivSplit32 + MeshRouterXY).
# ==============================================================================

export DESIGN_NAME          := ParticleFastTile_x2_y3
export DESIGN_NICKNAME      := particle_fast_tile
export PLATFORM             ?= ihp-sg13g2
export VERILOG_FILES        := /work/particle/build/asic/fast_blocks/particle_fast_tile.sv
export SDC_FILE             := /work/particle/asic/particle_fast_tile/constraint.sdc

IHP_SRAM      := RM_IHPSG13_1P_1024x16_c2_bm_bist
IHP_SRAM_LEF  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).lef" 2>/dev/null | sort)))
IHP_SRAM_TYP  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*typ*.lib" 2>/dev/null | sort)))
IHP_SRAM_FAST := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*fast*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
IHP_SRAM_SLOW := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*slow*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
IHP_SRAM_GDS  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).gds" 2>/dev/null | sort)))
$(info [PARTICLE_FAST_TILE] LEF=$(IHP_SRAM_LEF) LIB=$(IHP_SRAM_TYP) GDS=$(IHP_SRAM_GDS))
export ADDITIONAL_LEFS      += $(IHP_SRAM_LEF)
export ADDITIONAL_LIBS      += $(IHP_SRAM_TYP)
export ADDITIONAL_TYP_LIBS  += $(IHP_SRAM_TYP)
export ADDITIONAL_FAST_LIBS += $(IHP_SRAM_FAST)
export ADDITIONAL_SLOW_LIBS += $(IHP_SRAM_SLOW)
ifneq ($(IHP_SRAM_GDS),)
  export ADDITIONAL_GDS += $(IHP_SRAM_GDS)
endif
export MACRO_PLACE_HALO     ?= 15 15
export MACRO_PLACE_CHANNEL  ?= 30 30
export DIE_AREA             ?= 0 0 1550 1550
export CORE_AREA            ?= 40 40 1510 1510

export SYNTH_HIERARCHICAL   := 1
export SYNTH_KEEP_MODULES   := ParticleKsAdd* ParticleKsSplit32* ParticleSramDivClock*
export CLOCK_PERIOD         ?= 1.43
export PLACE_DENSITY_LB_ADDON ?= 0.15
