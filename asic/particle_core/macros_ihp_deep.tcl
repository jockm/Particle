# The four SRAM macros on IHP with two-cycle reads, the deep core's and the
# GHz core's (PARTICLE_SRAM_CYCLES=2: two
# RM_IHPSG13_1P_256x64_c2_bm_bist banks for each memory, 784.48 x 118.78 um).
#
# Each macro has all 346 of its signal pins on one long edge (its bottom, in
# Metal2, which runs vertically on IHP). The automatic placer stacked all four
# along the die's bottom edge, two rows of two, so the pins of one row faced
# the die's edge and the other row's faced a 30 um channel: global routing
# overflowed there and nowhere else (the deep run at 1.7 mm).
#
# Here the instruction memory's banks sit side by side along the core's
# bottom edge, mirrored (MX) so their pins face up into the core, and the
# data memory's along the top edge, unmirrored (R0), their pins facing down.
# The core's logic fills the space between, open to every pin. The I/O pins
# go on the left and right edges (config.mk's PLACE_PINS_ARGS).

set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]
set core  [$block getCoreArea]
set coreLx [expr {[$core xMin] / double($dbu)}]
set coreLy [expr {[$core yMin] / double($dbu)}]
set coreUx [expr {[$core xMax] / double($dbu)}]
set coreUy [expr {[$core yMax] / double($dbu)}]
set halo   [lindex $::env(MACRO_PLACE_HALO) 0]

foreach inst [$block getInsts] {
  set master [$inst getMaster]
  if {![$master isBlock]} {
    continue
  }
  set name [$inst getName]
  set w [expr {[$master getWidth] / double($dbu)}]
  set h [expr {[$master getHeight] / double($dbu)}]
  if {[string match "*imem_bank0*" $name]} {
    set x [expr {$coreLx + $halo}]
    set y [expr {$coreLy + $halo}]
    set orient MX
  } elseif {[string match "*imem_bank1*" $name]} {
    set x [expr {$coreUx - $halo - $w}]
    set y [expr {$coreLy + $halo}]
    set orient MX
  } elseif {[string match "*dmem_bank0*" $name]} {
    set x [expr {$coreLx + $halo}]
    set y [expr {$coreUy - $halo - $h}]
    set orient R0
  } elseif {[string match "*dmem_bank1*" $name]} {
    set x [expr {$coreUx - $halo - $w}]
    set y [expr {$coreUy - $halo - $h}]
    set orient R0
  } else {
    utl::error FLW 9001 "macros_ihp_deep.tcl: no place for macro $name"
  }
  puts "Particle: $name at ($x, $y) $orient"
  place_macro -macro_name $name -location [list $x $y] -orientation $orient
}
