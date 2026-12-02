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
# with every option, step B2):
# ParticleGhzTop, ParticleGhzCore with its instruction and data memories,
# each a fakeram45_1024x32 macro from the platform (MicroRISC4's
# asic/mr4_fakeram settings), at a 1.0 ns target.

PARTICLE_ASIC_DIR  := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
PARTICLE_REPO_ROOT := $(abspath $(PARTICLE_ASIC_DIR)/../..)

# Which configuration: single, conductor, core0, core1, core2, core3, ghz,
# ghzfull
PARTICLE_ASIC_CORE ?= single

export DESIGN_NICKNAME = particle_core_$(PARTICLE_ASIC_CORE)
ifneq ($(filter ghz ghzfull,$(PARTICLE_ASIC_CORE)),)
  export DESIGN_NAME = ParticleGhzTop
else
  export DESIGN_NAME = ParticleCpuCore
endif
export PLATFORM       ?= nangate45

export VERILOG_FILES   = $(PARTICLE_REPO_ROOT)/build/asic/$(DESIGN_NICKNAME)/particle_core.sv
export SDC_FILE        = $(PARTICLE_ASIC_DIR)/constraint.sdc

# The register file's two 16 x 32 banks become flip-flops (ORFS's default
# limit, 4096 bits, covers them)
export SYNTH_MEMORY_MAX_BITS ?= 4096

export PLACE_DENSITY_LB_ADDON ?= 0.15

ifneq ($(filter ghz ghzfull,$(PARTICLE_ASIC_CORE)),)
  # Two fakeram45_1024x32 macros (152.19 x 107.80 um, 16,406 um^2 each)
  # and the core's cells. The die is fixed, as macros need: 380 x 380 um
  export GDS_ALLOW_EMPTY     ?= fakeram.*
  export MACRO_PLACE_HALO    ?= 5 5
  export MACRO_PLACE_CHANNEL ?= 15 15
  export DIE_AREA            ?= 0 0 380 380
  export CORE_AREA           ?= 10 10 370 370
  ifneq ($(PLATFORM),asap7)
    FAKERAM45_LEF := $(abspath $(firstword $(shell find platforms/nangate45 -name "fakeram45_1024x32.lef" 2>/dev/null | sort)))
    FAKERAM45_LIB := $(abspath $(firstword $(shell find platforms/nangate45 -name "fakeram45_1024x32.lib" 2>/dev/null | sort)))
    $(info [PARTICLE_GHZ] nangate45 LEF=$(FAKERAM45_LEF) LIB=$(FAKERAM45_LIB))
    export ADDITIONAL_LEFS += $(FAKERAM45_LEF)
    export ADDITIONAL_LIBS += $(FAKERAM45_LIB)
    # The goal: a GHz
    export CLOCK_PERIOD ?= 1.0
  endif
else
  export CORE_UTILIZATION  ?= 40
  export CORE_ASPECT_RATIO ?= 1
  export CORE_MARGIN       ?= 2
endif

ifeq ($(PLATFORM),asap7)
  # Picoseconds in ORFS's ASAP7 platform
  export CLOCK_PERIOD ?= 1000
else
  # Nanoseconds. The baseline is expected near 300-350 MHz (road_to_ghz.md):
  # a 3.0 ns target keeps the repair steps from churning; the report gives
  # the core's real period either way. make asic-baseline
  # ASIC_CLOCK_PERIOD=1.0 asks for a GHz.
  export CLOCK_PERIOD ?= 3.0
endif
