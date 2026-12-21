#!/bin/bash
# =============================================================================
# File: hdl/particleman/boards/panog2/ddr/mig_gen.sh
# Description: Runs in the ISE 14.7 VM (make particleman-mig copies it there):
#              generates the Pano G2's two DDR2 controllers with MIG 3.92 in
#              batch mode, from pano_ddr2.prj, with no window (phase 10,
#              step 3; PM-691).
#
# usage: bash mig_gen.sh SRC OUT
#   SRC holds pano_ddr2.prj and mig_batch.in; OUT receives:
#     OUT/example/rtl/...        MIG's example design (both controllers, each
#                                with its traffic generator), for the DDR2 test
#     OUT/example/pano_ddr2.ucf  its constraints, its instance paths under u_ex
#     OUT/user/rtl/...           the controllers alone (pano_ddr2.v), for
#                                ParticleMan's design, adapted as the example
#                                (below; no traffic generator there)
#     OUT/user/pano_ddr2.ucf     their constraints, as MIG wrote them
#     OUT/user/pano_ddr2_board.ucf  the same for ParticleMan's top level:
#                                the controllers' instance is u_ddr
#     OUT/mig.log                MIG's log
#   PANO_ISE is ISE's directory (default /opt/Xilinx/14.7/ISE_DS).
#
# Adapted from avpanasyuk/pano-mandelbrot's scripts/mig_gen.sh (MIT licence),
# which brought up this board's DDR2 with the same MIG project (ours is for
# the -3 part). What it changes in MIG's example design, for the board:
#   - both controllers run from one 25 MHz clock (the PHY's clock pin while the
#     PHY is held in reset): the top buffers it once, so MIG's IBUFG becomes a
#     wire, and each controller's PLL multiplies by 25 (VCO 625 MHz, twice the
#     312.5 MHz memory clock);
#   - the traffic generator covers the whole memory (HW_TESTING), not MIG's
#     small simulation window;
#   - calib_done and error are given for each controller, {c3, c1}, rather
#     than MIG's AND and OR of the two.
# The project uses uncalibrated termination: pano-mandelbrot found that with
# MIG's calibrated termination one chip read back all zeros, which fits a
# missing RZQ resistor on this board.
#
# The VM's shared folder refuses a file replaced by renaming (sed -i, perl
# -i), so each edit is written to a temporary file and copied back in place.
# =============================================================================
set -euo pipefail
if [ $# -ne 2 ]; then
    echo "usage: bash mig_gen.sh SRC OUT" >&2
    exit 2
fi
src=$(readlink -f "$1")
out=$(readlink -f -m "$2")
ISE=${PANO_ISE:-/opt/Xilinx/14.7/ISE_DS}
if [ ! -f "$ISE/settings64.sh" ]; then
    echo "[FAIL] $ISE/settings64.sh not found (set PANO_ISE)" >&2
    exit 1
fi
load_ise() { . "$ISE/settings64.sh"; }
set +eu
load_ise > /dev/null
set -eu
mig=$XILINX/coregen/ip/xilinx/other/com/xilinx/ip/mig_v3_92/bin/lin64
if [ ! -x "$mig/mig" ]; then
    echo "[FAIL] MIG 3.92 not found at $mig" >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
sed "s|@PRJ@|$src/pano_ddr2.prj|" "$src/mig_batch.in" > in.txt
echo "==> MIG 3.92 (batch): $src/pano_ddr2.prj"
LD_LIBRARY_PATH=$mig:${LD_LIBRARY_PATH:-} "$mig/mig" -cg_exc_inp in.txt -cg_exc_out out.txt > mig.log 2>&1 || true
mkdir -p "$out"
cp mig.log "$out/mig.log"
ex=tmp/_cg/pano_ddr2/example_design
us=tmp/_cg/pano_ddr2/user_design
for d in "$ex/rtl/example_top.v" "$us/rtl/pano_ddr2.v"; do
    if [ ! -s "$d" ]; then
        echo "[FAIL] MIG produced no $d (its log: $out/mig.log)" >&2
        tail -20 mig.log >&2
        exit 1
    fi
done

# Writes stdin over file $1 in place (see above)
put() { cat > "$work/put.tmp" && cat "$work/put.tmp" > "$1"; }

rm -rf "$out/example" "$out/user"
mkdir -p "$out/example" "$out/user"
cp -r "$ex/rtl" "$out/example/rtl"
cp -r "$us/rtl" "$out/user/rtl"
cp "$us/par/pano_ddr2.ucf" "$out/user/pano_ddr2.ucf"

# The example design, adapted for the board (above)
r=$out/example/rtl
grep -q 'IBUFG  u_ibufg_sys_clk' "$r/infrastructure.v"
perl -0pe 's/IBUFG\s+u_ibufg_sys_clk\s*\(\s*\.I\s*\(sys_clk\),\s*\.O\s*\(sys_clk_ibufg\)\s*\);/assign sys_clk_ibufg = sys_clk;/' \
    "$r/infrastructure.v" | put "$r/infrastructure.v"
grep -q 'assign sys_clk_ibufg = sys_clk;' "$r/infrastructure.v"
sed -E 's/(localparam C[13]_CLKFBOUT_MULT +=) 2;/\1 25;/;
        s/(parameter C[13]_HW_TESTING +=) "FALSE"/\1 "TRUE"/;
        s/^( +output) +(calib_done|error),$/\1 [1:0] \2,/;
        s/^assign error = c1_error \| c3_error;/assign error = {c3_error, c1_error};/;
        s/^assign calib_done = c1_calib_done & c3_calib_done;/assign calib_done = {c3_calib_done, c1_calib_done};/' \
    "$r/example_top.v" | put "$r/example_top.v"
# Each change made exactly where expected, or stop
[ "$(grep -cE 'localparam C[13]_CLKFBOUT_MULT += 25;' "$r/example_top.v")" = 2 ]
[ "$(grep -cE 'parameter C[13]_HW_TESTING += "TRUE"' "$r/example_top.v")" = 2 ]
[ "$(grep -cE '^ +output \[1:0\] (calib_done|error),$' "$r/example_top.v")" = 2 ]
[ "$(grep -cE '^assign (error|calib_done) = \{c3_' "$r/example_top.v")" = 2 ]

# Its constraints: without MIG's sys_clk and sys_rst pins and their 3.2 ns
# periods (the top constrains the clock pin) and its calib_done and error
# pins (inside the top), with the example design's paths under u_ex/
grep -vE 'c[13]_sys_(clk|rst_i)"|sys_clk_ibufg|TS_SYS_CLK[13]|NET +"(calib_done|error)"' \
    "$ex/par/example_top.ucf" |
    sed -E 's#NET "memc\?_#NET "u_ex/memc?_#; s#INST "memc\?_#INST "u_ex/memc?_#; s#NET "c\?_pll_lock"#NET "u_ex/c?_pll_lock"#' \
    > "$out/example/pano_ddr2.ucf"

# The controllers alone, for ParticleMan's design (make particleman-pano
# with PM_PANO_DDR=1): the same clock (our 25 MHz, buffered by the top, so
# MIG's IBUFG becomes a wire; each controller's PLL multiplies by 25), and
# the constraints with their paths under u_ddr/
u=$out/user/rtl
grep -q 'IBUFG  u_ibufg_sys_clk' "$u/infrastructure.v"
perl -0pe 's/IBUFG\s+u_ibufg_sys_clk\s*\(\s*\.I\s*\(sys_clk\),\s*\.O\s*\(sys_clk_ibufg\)\s*\);/assign sys_clk_ibufg = sys_clk;/' \
    "$u/infrastructure.v" | put "$u/infrastructure.v"
grep -q 'assign sys_clk_ibufg = sys_clk;' "$u/infrastructure.v"
sed -E 's/(localparam C[13]_CLKFBOUT_MULT +=) 2;/\1 25;/' "$u/pano_ddr2.v" | put "$u/pano_ddr2.v"
[ "$(grep -cE 'localparam C[13]_CLKFBOUT_MULT += 25;' "$u/pano_ddr2.v")" = 2 ]
grep -vE 'c[13]_sys_(clk|rst_i)"|sys_clk_ibufg|TS_SYS_CLK[13]' "$us/par/pano_ddr2.ucf" |
    sed -E 's#NET "memc\?_#NET "u_ddr/memc?_#; s#INST "memc\?_#INST "u_ddr/memc?_#; s#NET "c\?_pll_lock"#NET "u_ddr/c?_pll_lock"#' \
    > "$out/user/pano_ddr2_board.ucf"
grep -q 'NET "u_ddr/c?_pll_lock" TIG' "$out/user/pano_ddr2_board.ucf"
echo "==> MIG output in $out: example/ (the DDR2 test's), user/ (the controllers alone)"
find "$out" -name '*.v' | wc -l | xargs echo "    Verilog files:"
