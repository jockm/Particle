// =============================================================================
// File: asic/particle_core/fakeram_bb.sv
// Description: A black box for Nangate45's fakeram45_1024x32 SRAM macro, for
//              make asic-preflight's Yosys check of ASIC_CORE=ghz (ORFS takes
//              the macro from the platform's LEF and Liberty files instead).
//              From MicroRISC4's asic/mr4_fakeram/bb/fakeram_bb.sv.
// =============================================================================
//
// One port, 1024 x 32: with ce_in, a write (we_in, the bits of w_mask_in) or a
// read, whose data is on rd_out after the clock edge.

(* blackbox *)
module fakeram45_1024x32 (
  input  logic        clk,
  input  logic        ce_in,
  input  logic        we_in,
  input  logic [9:0]  addr_in,
  input  logic [31:0] wd_in,
  input  logic [31:0] w_mask_in,
  output logic [31:0] rd_out
);
endmodule
