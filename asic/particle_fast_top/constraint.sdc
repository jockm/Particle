# SDC for ParticleFastTop_d4_w64 (700 MHz core_clk, sramDiv=4 generated clock).
set clk_period [expr {[info exists ::env(CLOCK_PERIOD)] ? $::env(CLOCK_PERIOD) : 1.43}]
set sram_div   4
set clk_uncertainty_setup [expr {min(0.25, $clk_period * 0.05)}]
set clk_uncertainty_hold  0.05
set clk_slew [expr {min(0.20, $clk_period * 0.08)}]
set io_slew  [expr {min(0.25, $clk_period * 0.10)}]
set out_load 0.05

set clk_port [get_ports "clk"]
create_clock -name core_clk -period $clk_period $clk_port
set_clock_uncertainty -setup $clk_uncertainty_setup [get_clocks core_clk]
set_clock_uncertainty -hold  $clk_uncertainty_hold  [get_clocks core_clk]
set_clock_transition         $clk_slew              [get_clocks core_clk]

set all_ins [lsearch -inline -all -not -exact [all_inputs] $clk_port]
set_input_delay  -clock core_clk -max [expr {$clk_period * 0.20}] $all_ins
set_input_delay  -clock core_clk -min [expr {$clk_period * 0.05}] $all_ins
set_input_transition $io_slew $all_ins

set_output_delay -clock core_clk -max [expr {$clk_period * 0.20}] [all_outputs]
set_output_delay -clock core_clk -min [expr {$clk_period * 0.05}] [all_outputs]
set_load $out_load [all_outputs]

# Decoupled SRAM clock (div = 4) with exact -end / -start multicycle edges.
set sram_clk_pin [get_pins -quiet -hierarchical "*sram_clk_q*/Q"]
if {[llength $sram_clk_pin] > 0} {
    create_generated_clock -name sram_clk \
        -source [get_ports clk] \
        -divide_by $sram_div \
        $sram_clk_pin
    set_multicycle_path -setup -end   $sram_div                 -from [get_clocks sram_clk] -to [get_clocks core_clk]
    set_multicycle_path -hold  -end   [expr {$sram_div - 1}]    -from [get_clocks sram_clk] -to [get_clocks core_clk]
    set_multicycle_path -setup -start $sram_div                 -from [get_clocks core_clk] -to [get_clocks sram_clk]
    set_multicycle_path -hold  -start [expr {$sram_div - 1}]    -from [get_clocks core_clk] -to [get_clocks sram_clk]
}
