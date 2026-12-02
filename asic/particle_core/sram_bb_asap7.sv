// =============================================================================
// File: asic/particle_core/sram_bb_asap7.sv
// Description: A black box for ASAP7's fakeram7_2048x39 SRAM macro, for make
//              asic-preflight's Yosys check of ASIC_CORE=ghz on
//              ASIC_PLATFORM=asap7 (ORFS takes the macro from the platform's
//              LEF and Liberty files instead). From MicroRISC4's
//              asic/mr4_fakeram/bb/fakeram_bb.sv.
// =============================================================================
//
// One port, 2048 x 39, no write mask: ParticleSram1p uses four, one per byte
// lane.

(* blackbox *)
module fakeram7_2048x39 (
  input  logic        clk,
  input  logic        ce_in,
  input  logic        we_in,
  input  logic [10:0] addr_in,
  input  logic [38:0] wd_in,
  output logic [38:0] rd_out
);
endmodule
