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

puts "\n=== 2. The 30 worst register-to-register endpoints ==="
report_checks -path_delay max -from [all_registers] -to [all_registers] \
    -group_path_count 30 -endpoint_path_count 1 -format summary

puts "\n=== 3. The 3 worst register-to-register paths ==="
report_checks -path_delay max -from [all_registers] -to [all_registers] \
    -group_path_count 3 -endpoint_path_count 1 -fields {fanout} -digits 3
