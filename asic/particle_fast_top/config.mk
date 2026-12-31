# ==============================================================================
# File: asic/particle_fast_top/config.mk
# Description: Standalone ORFS config for ParticleFastTop (IHP SG13G2 macros
#              + 64-word 4-banked L0Icache2s + sramDiv=4).
# ==============================================================================

export DESIGN_NAME          := ParticleFastTop_d4_w64
export DESIGN_NICKNAME      := particle_fast_top
export PLATFORM             ?= ihp-sg13g2
export VERILOG_FILES        := /work/particle/build/asic/fast_blocks/particle_fast_top.sv
export SDC_FILE             := /work/particle/asic/particle_fast_top/constraint.sdc

IHP_SRAM      := RM_IHPSG13_1P_1024x16_c2_bm_bist
IHP_SRAM_LEF  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).lef" 2>/dev/null | sort)))
IHP_SRAM_TYP  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*typ*.lib" 2>/dev/null | sort)))
IHP_SRAM_FAST := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*fast*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
IHP_SRAM_SLOW := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*slow*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
IHP_SRAM_GDS  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).gds" 2>/dev/null | sort)))
$(info [PARTICLE_FAST_TOP] LEF=$(IHP_SRAM_LEF) LIB=$(IHP_SRAM_TYP) GDS=$(IHP_SRAM_GDS))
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
export DIE_AREA             ?= 0 0 1400 1400
export CORE_AREA            ?= 40 40 1360 1360

export SYNTH_HIERARCHICAL   := 1
export SYNTH_KEEP_MODULES   := ParticleKsAdd* ParticleKsSplit32* ParticleSramDivClock*
export CLOCK_PERIOD         ?= 1.43
export PLACE_DENSITY_LB_ADDON ?= 0.15
