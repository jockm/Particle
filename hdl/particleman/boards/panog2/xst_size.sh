#!/bin/bash
# =============================================================================
# File: hdl/particleman/boards/panog2/xst_size.sh
# Description: Runs in the ISE 14.7 VM (make particleman-cache-synth copies it
#              there): XST alone, with no I/O buffers (so a design's pins
#              needn't fit the package), then prints the design's size from
#              XST's report (phase 10, step 3; PM-615).
#
# usage: bash xst_size.sh TOP PART VERILOG...
#   PANO_ISE is ISE's directory (default /opt/Xilinx/14.7/ISE_DS). Leaves
#   TOP.syr here.
# =============================================================================
set -e
ISE=${PANO_ISE:-/opt/Xilinx/14.7/ISE_DS}
if [ $# -lt 3 ]; then
    echo "usage: bash xst_size.sh TOP PART VERILOG..." >&2
    exit 2
fi
top=$1
part=$2
shift 2
if [ ! -f "$ISE/settings64.sh" ]; then
    echo "[FAIL] $ISE/settings64.sh not found (set PANO_ISE)" >&2
    exit 1
fi
load_ise() { . "$ISE/settings64.sh"; }
set +e
load_ise > /dev/null
set -e
rm -rf "xst_$top"
mkdir -p "xst_$top/tmp"
: > "$top.prj"
for f in "$@"; do
    echo "verilog work \"$f\"" >> "$top.prj"
done
cat > "$top.xst" <<XST
set -tmpdir "xst_$top/tmp"
set -xsthdpdir "xst_$top"
run
-ifn $top.prj
-ifmt mixed
-ofn $top
-ofmt NGC
-p $part
-top $top
-opt_mode Speed
-opt_level 1
-iobuf NO
XST
xst -intstyle silent -ifn "$top.xst" -ofn "$top.syr"
echo "==> $top"
grep -E "Number of Slice Registers|Number of Slice LUTs|Number used as Memory|Number of Block RAM/FIFO|Number of DSP48A1s" "$top.syr" | sed 's/^ */    /' || true
