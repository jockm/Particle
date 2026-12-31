# ==============================================================================
# File: asic/particle_core/config.mk
# Description: ORFS design configuration for one Particle core on its own, the
#              ASIC baseline (road_to_ghz.md step A, row 28). Adapted from
#              MicroRISC4's asic/mr4.
# ==============================================================================
#
# Run it with the Makefile (ORFS in Docker):
#   make asic-baseline ASIC_CORE=single      # the full core
#   make asic-baseline ASIC_CORE=core1       # Parcore's lean stage core
#   make asic-report ASIC_CORE=single
#
# The design is ParticleCpuCore alone (make asic-preflight writes it with
# hdl/parcore/bin/generate_asic_core.dart): its memory ports are pins, timed
# in constraint.sdc as a FakeRAM45 SRAM answering in one cycle, which is what
# today's core expects. The TCM, the network interface and the UART aren't
# part of it.
#
# ASIC_CORE=ghz is the GHz core instead (road_to_ghz.md step B; ghzfull
# with every option, step B2): ParticleGhzTop, ParticleGhzCore with its
# instruction and data memories, each one macro's worth of the platform's
# SRAM (572, "Three nodes"; MicroRISC4's asic/mr4_fakeram and asic/mr4_sram
# settings):
#   nangate45   one fakeram45_1024x32 each (4 KiB), at a 1.0 ns target
#   ihp-sg13g2  two RM_IHPSG13_1P_1024x16_c2_bm_bist each, side by side
#               (4 KiB), at 2.0 ns
#   sky130hd    one OpenRAM sky130_sram_2kbyte_1rw1r_32x512_8 each (2 KiB;
#               make asic-sram-fetch downloads it), at 2.0 ns
#   asap7       four fakeram7_2048x39 each, one per byte lane (8 KiB; 575a:
#               FakeRAM7 has no write mask), at 400 ps
# The 130 nm macros read in about 4 ns (IHP 4.25 ns), which caps a core that
# reads in one of its cycles near 200 MHz (574a: measured as is first).
# PARTICLE_SRAM_CYCLES=2 (the Makefile's ASIC_SRAM_CYCLES, step D1, 585):
# the SRAM has two cycles for a read, each memory in two banks; on
# ihp-sg13g2 two RM_IHPSG13_1P_256x64_c2_bm_bist a memory (a 3.3 ns read),
# and constraint.sdc gives the macros' outputs two cycles.

PARTICLE_ASIC_DIR  := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
PARTICLE_REPO_ROOT := $(abspath $(PARTICLE_ASIC_DIR)/../..)

# Which configuration: single, conductor, core0, core1, core2, core3, ghz,
# ghzfull, deep (the deep core, step D)
PARTICLE_ASIC_CORE ?= single

export DESIGN_NICKNAME = particle_core_$(PARTICLE_ASIC_CORE)
ifneq ($(filter ghz ghzfull deep,$(PARTICLE_ASIC_CORE)),)
  export DESIGN_NAME = ParticleGhzTop
else
  export DESIGN_NAME = ParticleCpuCore
endif
export PLATFORM       ?= nangate45
export PARTICLE_SRAM_CYCLES ?= 1

export VERILOG_FILES   = $(PARTICLE_REPO_ROOT)/build/asic/$(DESIGN_NICKNAME)/particle_core.sv
export SDC_FILE        = $(PARTICLE_ASIC_DIR)/constraint.sdc

# The register file's two 16 x 32 banks become flip-flops (ORFS's default
# limit, 4096 bits, covers them)
export SYNTH_MEMORY_MAX_BITS ?= 4096

# The deep core's Kogge-Stone adders (ks_adder.dart) keep their hierarchy
# through ABC, each mapped alone. Mapped with the whole core, ABC lets every
# path but the deepest grow toward it to save area, and made them ripple
# carry chains (16 bits: about 3 ns on IHP)
# (and the GHz core's with ASIC_KS_ADDERS=1, 592c)
export PARTICLE_KS_ADDERS ?= 0
ifneq ($(filter deep,$(PARTICLE_ASIC_CORE))$(filter 1,$(PARTICLE_KS_ADDERS)),)
  export SYNTH_KEEP_MODULES ?= ParticleKsAdd* ParticleKeepReg* ParticleSramDivClock* ParticleMulticycleSram*
endif

export PLACE_DENSITY_LB_ADDON ?= 0.15

ifneq ($(filter ghz ghzfull deep,$(PARTICLE_ASIC_CORE)),)
  ifeq ($(PLATFORM),nangate45)
    # Two fakeram45_1024x32 macros (152.19 x 107.80 um, 16,406 um^2 each)
    # and the core's cells. The die is fixed, as macros need: 380 x 380 um
    export GDS_ALLOW_EMPTY     ?= fakeram.*
    export MACRO_PLACE_HALO    ?= 5 5
    export MACRO_PLACE_CHANNEL ?= 15 15
    export DIE_AREA            ?= 0 0 380 380
    export CORE_AREA           ?= 10 10 370 370
    FAKERAM45_LEF := $(abspath $(firstword $(shell find platforms/nangate45 -name "fakeram45_1024x32.lef" 2>/dev/null | sort)))
    FAKERAM45_LIB := $(abspath $(firstword $(shell find platforms/nangate45 -name "fakeram45_1024x32.lib" 2>/dev/null | sort)))
    $(info [PARTICLE_GHZ] nangate45 LEF=$(FAKERAM45_LEF) LIB=$(FAKERAM45_LIB))
    export ADDITIONAL_LEFS += $(FAKERAM45_LEF)
    export ADDITIONAL_LIBS += $(FAKERAM45_LIB)
    # The goal: a GHz
    export CLOCK_PERIOD ?= 1.0
  else ifeq ($(PLATFORM),ihp-sg13g2)
    # Four RM_IHPSG13_1P_1024x16_c2_bm_bist (236.8 x 336.46 um, 79,673 um^2
    # each: 319k um^2) from the platform, and the core's cells; the halo and
    # channel are MicroRISC4's
    # (two RM_IHPSG13_1P_256x64_c2_bm_bist each, 784.48 x 118.78 um, with
    # PARTICLE_SRAM_CYCLES=2)
    IHP_SRAM      := $(if $(filter 2,$(PARTICLE_SRAM_CYCLES)),RM_IHPSG13_1P_256x64_c2_bm_bist,RM_IHPSG13_1P_1024x16_c2_bm_bist)
    IHP_SRAM_LEF  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).lef" 2>/dev/null | sort)))
    IHP_SRAM_TYP  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*typ*.lib" 2>/dev/null | sort)))
    IHP_SRAM_FAST := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*fast*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
    IHP_SRAM_SLOW := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM)*slow*.lib" 2>/dev/null | sort) $(IHP_SRAM_TYP)))
    IHP_SRAM_GDS  := $(abspath $(firstword $(shell find platforms/ihp-sg13g2 -name "$(IHP_SRAM).gds" 2>/dev/null | sort)))
    $(info [PARTICLE_GHZ] ihp-sg13g2 LEF=$(IHP_SRAM_LEF) LIB=$(IHP_SRAM_TYP) GDS=$(IHP_SRAM_GDS))
    export ADDITIONAL_LEFS      += $(IHP_SRAM_LEF)
    export ADDITIONAL_LIBS      += $(IHP_SRAM_TYP)
    export ADDITIONAL_TYP_LIBS  += $(IHP_SRAM_TYP)
    export ADDITIONAL_FAST_LIBS += $(IHP_SRAM_FAST)
    export ADDITIONAL_SLOW_LIBS += $(IHP_SRAM_SLOW)
    ifneq ($(IHP_SRAM_GDS),)
      export ADDITIONAL_GDS += $(IHP_SRAM_GDS)
    endif
    export MACRO_PLACE_HALO    ?= 15 15
    export MACRO_PLACE_CHANNEL ?= 30 30
    # The deep core (step D) has more logic: with the four 256x64 macros
    # (784 um wide, not two side by side) 1.3 mm failed global routing
    # with congestion. At 1.7 mm it failed again, all of it in the bottom
    # 300 um: the macro placer had stacked the four macros there, two rows
    # of two, and each macro has its 346 signal pins on one long edge.
    # macros_ihp_deep.tcl puts two along the bottom and two along the top,
    # pins facing the core, and the I/O pins (361 of them) go on the left
    # and right edges, 8 um apart (412 places). The GHz core with two-cycle
    # SRAM reads has the same four macros: with its Kogge-Stone adders kept
    # apart (592c) it failed global routing at 1.3 mm too, so it gets the
    # same floorplan
    ifeq ($(PARTICLE_SRAM_CYCLES),2)
      export DIE_AREA          ?= 0 0 1700 1700
      export CORE_AREA         ?= 25 25 1675 1675
      export MACRO_PLACEMENT_TCL ?= $(PARTICLE_REPO_ROOT)/asic/particle_core/macros_ihp_deep.tcl
      export PLACE_PINS_ARGS   ?= -min_distance 8 -exclude top:* -exclude bottom:*
    else ifeq ($(PARTICLE_ASIC_CORE),deep)
      export DIE_AREA          ?= 0 0 1700 1700
      export CORE_AREA         ?= 25 25 1675 1675
    else
      export DIE_AREA          ?= 0 0 1300 1300
      export CORE_AREA         ?= 25 25 1275 1275
    endif
    # The I/O pins at least 10 um apart (at most one per 7.2 um routing
    # cell). Packed 2 tracks apart, the placer crowded them on one edge,
    # where the power ring's via stacks down to every row's Metal1 rail
    # (each 7.56 um) leave the cells between them no room: global routing
    # overflowed there and nowhere else
    export PLACE_PINS_ARGS     ?= -min_distance 10
    export CLOCK_PERIOD ?= 2.0
  else ifeq ($(PLATFORM),sky130hd)
    # Two OpenRAM sky130_sram_2kbyte_1rw1r_32x512_8 (683.1 x 416.54 um,
    # 284.5k um^2 each), fetched into build/asic/macros/sky130 by make
    # asic-sram-fetch, and the core's cells; MicroRISC4's power grid for
    # the macros (pdn_sky130hd.tcl)
    SKY130_SRAM     := sky130_sram_2kbyte_1rw1r_32x512_8
    SKY130_SRAM_DIR := $(PARTICLE_REPO_ROOT)/build/asic/macros/sky130
    SKY130_SRAM_LEF := $(firstword $(wildcard $(SKY130_SRAM_DIR)/$(SKY130_SRAM).lef))
    SKY130_SRAM_LIB := $(firstword $(wildcard $(SKY130_SRAM_DIR)/$(SKY130_SRAM)_TT_1p8V_25C.lib))
    SKY130_SRAM_GDS := $(firstword $(wildcard $(SKY130_SRAM_DIR)/$(SKY130_SRAM).gds))
    ifeq ($(SKY130_SRAM_LEF),)
      $(error $(SKY130_SRAM) not found in $(SKY130_SRAM_DIR): run make asic-sram-fetch)
    endif
    $(info [PARTICLE_GHZ] sky130hd LEF=$(SKY130_SRAM_LEF) LIB=$(SKY130_SRAM_LIB) GDS=$(SKY130_SRAM_GDS))
    export ADDITIONAL_LEFS += $(SKY130_SRAM_LEF)
    export ADDITIONAL_LIBS += $(SKY130_SRAM_LIB)
    ifneq ($(SKY130_SRAM_GDS),)
      export ADDITIONAL_GDS += $(SKY130_SRAM_GDS)
    endif
    export MACRO_PLACE_HALO    ?= 15 15
    export MACRO_PLACE_CHANNEL ?= 30 30
    export DIE_AREA            ?= 0 0 1500 1500
    export CORE_AREA           ?= 20 20 1480 1480
    export PDN_TCL             ?= $(PARTICLE_ASIC_DIR)/pdn_sky130hd.tcl
    export CLOCK_PERIOD ?= 2.0
  else ifeq ($(PLATFORM),asap7)
    # Eight fakeram7_2048x39 (20.33 x 166.60 um, 3,387 um^2 each: 27k um^2),
    # four per memory, one per byte lane (575a), and the core's cells; the
    # halo and channel are MicroRISC4's. Picoseconds
    export GDS_ALLOW_EMPTY     ?= fakeram.*
    FAKERAM7_LEF := $(abspath $(firstword $(shell find platforms/asap7 -name "fakeram7_2048x39.lef" 2>/dev/null | sort)))
    FAKERAM7_LIB := $(abspath $(firstword $(shell find platforms/asap7 -name "fakeram7_2048x39.lib" 2>/dev/null | sort)))
    $(info [PARTICLE_GHZ] asap7 LEF=$(FAKERAM7_LEF) LIB=$(FAKERAM7_LIB))
    export ADDITIONAL_LEFS += $(FAKERAM7_LEF)
    export ADDITIONAL_LIBS += $(FAKERAM7_LIB)
    export MACRO_PLACE_HALO    ?= 2 2
    export MACRO_PLACE_CHANNEL ?= 6 6
    export DIE_AREA            ?= 0 0 300 300
    export CORE_AREA           ?= 5 5 295 295
    # 2.5 GHz
    export CLOCK_PERIOD ?= 400
  else
    $(error ASIC_CORE=$(PARTICLE_ASIC_CORE) has SRAM macros for nangate45, ihp-sg13g2, sky130hd and asap7 only (PLATFORM=$(PLATFORM)))
  endif
else
  export CORE_UTILIZATION  ?= 40
  export CORE_ASPECT_RATIO ?= 1
  export CORE_MARGIN       ?= 2
endif

ifeq ($(PLATFORM),asap7)
  # Picoseconds in ORFS's ASAP7 platform
  export CLOCK_PERIOD ?= 1000
else ifneq ($(filter ihp-sg13g2 sky130hd,$(PLATFORM)),)
  # Nanoseconds; 130 nm: MicroRISC4 passes 480 MHz on ihp-sg13g2
  export CLOCK_PERIOD ?= 2.0
else
  # Nanoseconds. The baseline is expected near 300-350 MHz (road_to_ghz.md):
  # a 3.0 ns target keeps the repair steps from churning; the report gives
  # the core's real period either way. make asic-baseline
  # ASIC_CLOCK_PERIOD=1.0 asks for a GHz.
  export CLOCK_PERIOD ?= 3.0
endif
