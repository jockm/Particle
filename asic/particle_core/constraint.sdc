# ==============================================================================
# File: asic/particle_core/constraint.sdc
# Description: Timing for one Particle core on its own (config.mk). Adapted
#              from MicroRISC4's asic/mr4_fakeram constraints.
# ==============================================================================
#
# The memory ports are timed as an SRAM macro answering in one cycle, as
# today's core expects of its TCM: the read data arrives the macro's
# clock-to-output after the clock edge (an input delay), and the address,
# write data and enables must be there the macro's setup time before the next
# edge (an output delay). The defaults are Nangate45's fakeram45_1024x32
# (0.309 ns and 0.050 ns); PARTICLE_SRAM_CLK_TO_Q and PARTICLE_SRAM_SETUP
# override them. The other ports (the network interface's FIFO and MBOX
# signals) get 20% of the period each way, as MicroRISC4's do.
#
# ParticleGhzTop (ASIC_CORE=ghz) has its memories inside, as macros the
# Liberty files time: it has no memory ports, and only the 20% applies.

set current_platform "nangate45"
if {[info exists ::env(PLATFORM)]} {
    set current_platform $::env(PLATFORM)
}

if {$current_platform eq "asap7"} {
    set clk_period            [expr {[info exists ::env(CLOCK_PERIOD)] ? $::env(CLOCK_PERIOD) : 1000.0}]
    set clk_uncertainty_setup [expr {min(25.0, $clk_period * 0.04)}]
    set clk_uncertainty_hold  10.0
    set clk_slew              [expr {min(25.0, $clk_period * 0.05)}]
    set io_slew               [expr {min(25.0, $clk_period * 0.05)}]
    set out_load              5.0
    set sram_clk_to_q         [expr {[info exists ::env(PARTICLE_SRAM_CLK_TO_Q)] ? $::env(PARTICLE_SRAM_CLK_TO_Q) : 100.0}]
    set sram_setup            [expr {[info exists ::env(PARTICLE_SRAM_SETUP)] ? $::env(PARTICLE_SRAM_SETUP) : 20.0}]
} elseif {$current_platform eq "ihp-sg13g2" || $current_platform eq "sky130hd"} {
    # 130 nm, nanoseconds, loads in pF: MicroRISC4's asic/mr4_sram values.
    # Only ParticleGhzTop runs here; its memories are macros the Liberty
    # files time, so the SRAM port delays below go unused
    set clk_period            [expr {[info exists ::env(CLOCK_PERIOD)] ? $::env(CLOCK_PERIOD) : 2.0}]
    set clk_uncertainty_setup [expr {min(0.25, $clk_period * 0.05)}]
    set clk_uncertainty_hold  0.05
    set clk_slew              [expr {min(0.20, $clk_period * 0.08)}]
    set io_slew               [expr {min(0.25, $clk_period * 0.10)}]
    set out_load              0.05
    set sram_clk_to_q         [expr {[info exists ::env(PARTICLE_SRAM_CLK_TO_Q)] ? $::env(PARTICLE_SRAM_CLK_TO_Q) : 4.3}]
    set sram_setup            [expr {[info exists ::env(PARTICLE_SRAM_SETUP)] ? $::env(PARTICLE_SRAM_SETUP) : 0.2}]
} else {
    set clk_period            [expr {[info exists ::env(CLOCK_PERIOD)] ? $::env(CLOCK_PERIOD) : 3.0}]
    set clk_uncertainty_setup [expr {min(0.05, $clk_period * 0.04)}]
    set clk_uncertainty_hold  0.02
    set clk_slew              0.04
    set io_slew               0.05
    set out_load              5.0
    set sram_clk_to_q         [expr {[info exists ::env(PARTICLE_SRAM_CLK_TO_Q)] ? $::env(PARTICLE_SRAM_CLK_TO_Q) : 0.309}]
    set sram_setup            [expr {[info exists ::env(PARTICLE_SRAM_SETUP)] ? $::env(PARTICLE_SRAM_SETUP) : 0.050}]
}

set clk_port [get_ports "clk"]
create_clock -name core_clk -period $clk_period $clk_port
set_clock_uncertainty -setup $clk_uncertainty_setup [get_clocks core_clk]
set_clock_uncertainty -hold  $clk_uncertainty_hold  [get_clocks core_clk]
set_clock_transition         $clk_slew              [get_clocks core_clk]

# The memory's read data (memPortARData, memPortARDataNext, memPortBRData)
set mem_inputs  [get_ports {memPortARData* memPortBRData*}]
# The memory's address, write data and enables (memPortAAddr,
# memPortABank0Addr, memPortBAddr, memPortBWData, memPortBBEn, memPortBWEn,
# memPortBREn)
set mem_outputs [get_ports {memPortAAddr* memPortABank0Addr* memPortBAddr* memPortBWData* memPortBBEn* memPortBWEn memPortBREn}]

set io_delay_max [expr {$clk_period * 0.20}]
set io_delay_min [expr {$clk_period * 0.05}]

set all_ins [lsearch -inline -all -not -exact [all_inputs] $clk_port]
set_input_delay  -clock core_clk -max $io_delay_max $all_ins
set_input_delay  -clock core_clk -min $io_delay_min $all_ins
set_input_transition $io_slew $all_ins
if {[llength $mem_inputs] > 0} {
    set_input_delay  -clock core_clk -max $sram_clk_to_q $mem_inputs
}

set_output_delay -clock core_clk -max $io_delay_max [all_outputs]
set_output_delay -clock core_clk -min $io_delay_min [all_outputs]
set_load $out_load [all_outputs]
if {[llength $mem_outputs] > 0} {
    set_output_delay -clock core_clk -max $sram_setup $mem_outputs
}

# Two-cycle SRAM reads (PARTICLE_SRAM_CYCLES 2, step D1, 585): each memory is
# two banks (ParticleSram1p's imem_bank0/1, dmem_bank0/1), and the core uses
# a read's data only in the second cycle after the edge that started it (a
# bank isn't accessed in between), so the macros' outputs have two cycles
if {[info exists ::env(PARTICLE_SRAM_CYCLES)] && $::env(PARTICLE_SRAM_CYCLES) == 2} {
    set sram_banks [get_cells -quiet {imem_bank0 imem_bank1 dmem_bank0 dmem_bank1}]
    if {[llength $sram_banks] > 0} {
        set_multicycle_path -setup 2 -from $sram_banks
        set_multicycle_path -hold 1 -from $sram_banks
    }
}

# Decoupled SRAM clock divider (PARTICLE_SRAM_DIV >= 2, row 43, MR4
# multicycle_sram.dart): create_generated_clock attaches directly to the
# sram_clk_q FF's /Q pin (no set_dont_touch so CTS/repair can size it).
if {[info exists ::env(PARTICLE_SRAM_DIV)] && $::env(PARTICLE_SRAM_DIV) >= 2} {
    set sram_div $::env(PARTICLE_SRAM_DIV)
    set sram_clk_pin [get_pins -quiet -hierarchical "*sram_clk_q*/Q"]
    if {[llength $sram_clk_pin] > 0} {
        create_generated_clock -name sram_clk \
            -source [get_ports clk] \
            -divide_by $sram_div \
            $sram_clk_pin
        set_multicycle_path -setup -end $sram_div -from [get_clocks sram_clk] -to [get_clocks core_clk]
        set_multicycle_path -hold  -end [expr {$sram_div - 1}] -from [get_clocks sram_clk] -to [get_clocks core_clk]
        set_multicycle_path -setup -start $sram_div -from [get_clocks core_clk] -to [get_clocks sram_clk]
        set_multicycle_path -hold  -start [expr {$sram_div - 1}] -from [get_clocks core_clk] -to [get_clocks sram_clk]
    }
}
