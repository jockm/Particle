# ==============================================================================
# File: asic/particle_fast_tile/config.mk
# Description: Standalone ORFS config for ParticleFastTile (core + 64w L0 +
#              sramDiv=4 + SRAM macros + DivSplit32 + MeshRouterXY).
# ==============================================================================

export DESIGN_NAME          := ParticleFastTile_x2_y3
export DESIGN_NICKNAME      := particle_fast_tile
export PLATFORM             ?= ihp-sg13g2
export SDC_FILE             := /work/particle/asic/particle_fast_tile/constraint.sdc

ifeq ($(PLATFORM),nangate45)
  export VERILOG_FILES        ?= /work/particle/build/asic/fast_blocks/particle_fast_tile_nangate45.sv
  export GDS_ALLOW_EMPTY      ?= fakeram.*
  FAKERAM45_LEF := $(abspath $(firstword $(shell find platforms/nangate45 -name "fakeram45_1024x32.lef" 2>/dev/null | sort)))
  FAKERAM45_LIB := $(abspath $(firstword $(shell find platforms/nangate45 -name "fakeram45_1024x32.lib" 2>/dev/null | sort)))
  $(info [PARTICLE_FAST_TILE] nangate45 LEF=$(FAKERAM45_LEF) LIB=$(FAKERAM45_LIB))
  export ADDITIONAL_LEFS      += $(FAKERAM45_LEF)
  export ADDITIONAL_LIBS      += $(FAKERAM45_LIB)
  export MACRO_PLACE_HALO     ?= 10 10
  export MACRO_PLACE_CHANNEL  ?= 20 20
  export DIE_AREA             ?= 0 0 480 480
  export CORE_AREA            ?= 10 10 470 470
  export CLOCK_PERIOD         ?= 0.65
else ifeq ($(PLATFORM),ihp-sg13g2)
  export VERILOG_FILES        ?= /work/particle/build/asic/fast_blocks/particle_fast_tile.sv
  IHP_SRAM      := RM_IHPSG13_1P_1024x16_c2_bm_bist
  IHP_SRAM_LEF  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).lef" 2>/dev/null | sort)))
  IHP_SRAM_TYP  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*typ*.lib" 2>/dev/null | sort)))
  IHP_SRAM_FAST := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*fast*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
  IHP_SRAM_SLOW := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*slow*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
  IHP_SRAM_GDS  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).gds" 2>/dev/null | sort)))
  $(info [PARTICLE_FAST_TILE] ihp-sg13g2 LEF=$(IHP_SRAM_LEF) LIB=$(IHP_SRAM_TYP) GDS=$(IHP_SRAM_GDS))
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
  export CLOCK_PERIOD         ?= 1.43
else
  $(error particle_fast_tile supports nangate45 and ihp-sg13g2 (got PLATFORM=$(PLATFORM)))
endif

export SYNTH_HIERARCHICAL     := 1
export SYNTH_KEEP_MODULES     := ParticleKsAdd* ParticleKsSplit32* ParticleSramDivClock*
export PLACE_DENSITY_LB_ADDON ?= 0.15
