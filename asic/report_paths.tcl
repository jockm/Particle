# ==============================================================================
# File: asic/report_paths.tcl
# Description: The worst setup paths of a finished ORFS run (make asic-paths):
#              how many paths are near the worst, and where they go, which
#              one worst path (make asic-report) doesn't show.
# ==============================================================================
#
# Run by ORFS's `run` target, with its environment (SCRIPTS_DIR, RESULTS_DIR
# and the platform's). Prints:
#   1. the 30 worst endpoints over all paths, start and end and slack;
#   2. the 30 worst register-to-register endpoints (no input or output delay
#      in them: the core's own logic);
#   3. the 3 worst register-to-register paths in full.
# With two-cycle SRAM reads (PARTICLE_SRAM_CYCLES 2, 585) the SRAM banks'
# paths have two cycles, so sorted by slack they would hide the worst
# one-cycle paths: 2 and 3 leave them out, and 2b and 3b list them apart.

source $::env(SCRIPTS_DIR)/load.tcl
# load_design takes the SDC too in older ORFS releases
if {[llength [info args load_design]] == 2} {
    load_design 6_final.odb 6_final.sdc
} else {
    load_design 6_final.odb
}
if {[file exists $::env(RESULTS_DIR)/6_final.spef]} {
    read_spef $::env(RESULTS_DIR)/6_final.spef
} else {
    estimate_parasitics -placement
}

puts "\n=== 1. The 30 worst endpoints, all paths ==="
report_checks -path_delay max -group_path_count 30 -endpoint_path_count 1 -format summary

set regs [all_registers]
set banks {}
if {[info exists ::env(PARTICLE_SRAM_CYCLES)] && $::env(PARTICLE_SRAM_CYCLES) == 2} {
    set banks [get_cells -quiet {imem_bank0 imem_bank1 dmem_bank0 dmem_bank1}]
    set kept {}
    foreach r $regs {
        if {![string match "*_bank?" [get_full_name $r]]} {
            lappend kept $r
        }
    }
    set regs $kept
}
set apart [expr {[llength $banks] > 0 ? " (one cycle: the SRAM banks' two-cycle paths are in 2b)" : ""}]

puts "\n=== 2. The 30 worst register-to-register endpoints$apart ==="
report_checks -path_delay max -from $regs -to [all_registers] \
    -group_path_count 30 -endpoint_path_count 1 -format summary

if {[llength $banks] > 0} {
    puts "\n=== 2b. The 10 worst paths from the SRAM banks (two cycles) ==="
    report_checks -path_delay max -from $banks -to [all_registers] \
        -group_path_count 10 -endpoint_path_count 1 -format summary
}

puts "\n=== 3. The 3 worst register-to-register paths$apart ==="
report_checks -path_delay max -from $regs -to [all_registers] \
    -group_path_count 3 -endpoint_path_count 1 -fields {fanout} -digits 3

if {[llength $banks] > 0} {
    puts "\n=== 3b. The worst path from the SRAM banks (two cycles) ==="
    report_checks -path_delay max -from $banks -to [all_registers] \
        -group_path_count 1 -endpoint_path_count 1 -fields {fanout} -digits 3
}
