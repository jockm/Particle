// =============================================================================
// File: asic/particle_core/sram_bb_sky130hd.sv
// Description: A black box for the OpenRAM sky130_sram_2kbyte_1rw1r_32x512_8
//              SRAM macro, for make asic-preflight's Yosys check of
//              ASIC_CORE=ghz on ASIC_PLATFORM=sky130hd (ORFS takes the macro
//              from the files make asic-sram-fetch downloads instead). From
//              MicroRISC4's asic/mr4_sram/bb/sky130_sram_bb.sv.
// =============================================================================
//
// 512 x 32: port 0 reads or writes (csb0, web0 active low; a byte mask,
// wmask0), port 1 only reads (csb1). ParticleSram1p writes on port 0 and
// reads on port 1.

(* blackbox *)
module sky130_sram_2kbyte_1rw1r_32x512_8 (
  input  logic        clk0,
  input  logic        csb0,
  input  logic        web0,
  input  logic [3:0]  wmask0,
  input  logic [8:0]  addr0,
  input  logic [31:0] din0,
  output logic [31:0] dout0,
  input  logic        clk1,
  input  logic        csb1,
  input  logic [8:0]  addr1,
  output logic [31:0] dout1
);
endmodule
