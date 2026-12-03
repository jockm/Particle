// =============================================================================
// File: asic/particle_core/sram_bb_ihp-sg13g2.sv
// Description: A black box for IHP SG13G2's RM_IHPSG13_1P_1024x16_c2_bm_bist
//              SRAM macro, for make asic-preflight's Yosys check of
//              ASIC_CORE=ghz on ASIC_PLATFORM=ihp-sg13g2 (ORFS takes the
//              macro from the platform's LEF and Liberty files instead).
//              From MicroRISC4's asic/mr4_sram/bb/ihp_sg13g2_sram_bb.sv.
// =============================================================================
//
// One port, 1024 x 16, a bit mask (A_BM) for writes. ParticleSram1p puts two
// side by side for a 32-bit memory. With two-cycle SRAM reads (585) it uses
// two RM_IHPSG13_1P_256x64_c2_bm_bist instead, one a bank (below).

(* blackbox *)
module RM_IHPSG13_1P_1024x16_c2_bm_bist (
  input  logic        A_CLK,
  input  logic        A_MEN,
  input  logic        A_WEN,
  input  logic        A_REN,
  input  logic [9:0]  A_ADDR,
  input  logic [15:0] A_DIN,
  output logic [15:0] A_DOUT,
  input  logic [15:0] A_BM,
  input  logic        A_DLY,
  input  logic        A_BIST_CLK,
  input  logic        A_BIST_EN,
  input  logic        A_BIST_MEN,
  input  logic        A_BIST_WEN,
  input  logic        A_BIST_REN,
  input  logic [9:0]  A_BIST_ADDR,
  input  logic [15:0] A_BIST_DIN,
  input  logic [15:0] A_BIST_BM
);
endmodule

(* blackbox *)
module RM_IHPSG13_1P_256x64_c2_bm_bist (
  input  logic        A_CLK,
  input  logic        A_MEN,
  input  logic        A_WEN,
  input  logic        A_REN,
  input  logic [7:0]  A_ADDR,
  input  logic [63:0] A_DIN,
  output logic [63:0] A_DOUT,
  input  logic [63:0] A_BM,
  input  logic        A_DLY,
  input  logic        A_BIST_CLK,
  input  logic        A_BIST_EN,
  input  logic        A_BIST_MEN,
  input  logic        A_BIST_WEN,
  input  logic        A_BIST_REN,
  input  logic [7:0]  A_BIST_ADDR,
  input  logic [63:0] A_BIST_DIN,
  input  logic [63:0] A_BIST_BM
);
endmodule
