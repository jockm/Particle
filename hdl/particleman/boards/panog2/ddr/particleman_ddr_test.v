// =============================================================================
// File: hdl/particleman/boards/panog2/ddr/particleman_ddr_test.v
// Description: The Pano G2's DDR2 test (phase 10, step 3): MIG's example
//              design, both memory controllers, each with its traffic
//              generator writing and checking the whole of its chip, run from
//              the clock pin's 25 MHz (the PHY held in reset). The LED shows
//              the result. Built by make particleman-ddr-test.
//
// The LED, a cycle of about 5.4 s in four phases of 1.3 s:
//   1. chip A (controller 1) steady   2. dark
//   3. chip B (controller 3) blinking 4. dark
// Each chip's colour: green = calibrated, no error; red = an error (kept once
// seen); yellow (red and green) = not calibrated. Both chips should be green
// within a second of loading, and stay so.
//
// Adapted from avpanasyuk/pano-mandelbrot's rtl/ddr/ddr_test.v (MIT licence),
// without its screen (ParticleMan's console uses the DVI connector's pins).
// =============================================================================
module particleman_ddr_test (
    input  wire        SYSCLK,          // Y13: 25 MHz while the PHY is held in reset
    output wire        GMII_RST_,       // R11: the PHY's reset, held low
    output wire        LED_RED,
    output wire        LED_GREEN,
    output wire        LED_BLUE,
    inout  wire [15:0] mcb1_dram_dq,
    output wire [12:0] mcb1_dram_a,
    output wire [1:0]  mcb1_dram_ba,
    output wire        mcb1_dram_ras_n,
    output wire        mcb1_dram_cas_n,
    output wire        mcb1_dram_we_n,
    output wire        mcb1_dram_odt,
    output wire        mcb1_dram_cke,
    output wire        mcb1_dram_dm,
    output wire        mcb1_dram_udm,
    inout  wire        mcb1_dram_dqs,
    inout  wire        mcb1_dram_dqs_n,
    inout  wire        mcb1_dram_udqs,
    inout  wire        mcb1_dram_udqs_n,
    output wire        mcb1_dram_ck,
    output wire        mcb1_dram_ck_n,
    inout  wire        mcb1_rzq,
    inout  wire [15:0] mcb3_dram_dq,
    output wire [12:0] mcb3_dram_a,
    output wire [1:0]  mcb3_dram_ba,
    output wire        mcb3_dram_ras_n,
    output wire        mcb3_dram_cas_n,
    output wire        mcb3_dram_we_n,
    output wire        mcb3_dram_odt,
    output wire        mcb3_dram_cke,
    output wire        mcb3_dram_dm,
    output wire        mcb3_dram_udm,
    inout  wire        mcb3_dram_dqs,
    inout  wire        mcb3_dram_dqs_n,
    inout  wire        mcb3_dram_udqs,
    inout  wire        mcb3_dram_udqs_n,
    output wire        mcb3_dram_ck,
    output wire        mcb3_dram_ck_n,
    inout  wire        mcb3_rzq
);
    assign GMII_RST_ = 1'b0;

    wire clk_ibufg, clk25;
    IBUFG u_ibufg (.I(SYSCLK), .O(clk_ibufg));
    BUFG  u_bufg  (.I(clk_ibufg), .O(clk25));

    // Reset for the first 65,535 clocks after configuration
    reg [15:0] por = 16'd0;
    always @(posedge clk25) if (por != 16'hffff) por <= por + 16'd1;
    wire rst = (por != 16'hffff);

    wire [1:0] calib_done, error;    // {controller 3, controller 1}
    example_top u_ex (
        .calib_done(calib_done), .error(error),
        .c1_sys_clk(clk25), .c1_sys_rst_i(rst),
        .c3_sys_clk(clk25), .c3_sys_rst_i(rst),
        .mcb1_dram_dq(mcb1_dram_dq), .mcb1_dram_a(mcb1_dram_a), .mcb1_dram_ba(mcb1_dram_ba),
        .mcb1_dram_ras_n(mcb1_dram_ras_n), .mcb1_dram_cas_n(mcb1_dram_cas_n), .mcb1_dram_we_n(mcb1_dram_we_n),
        .mcb1_dram_odt(mcb1_dram_odt), .mcb1_dram_cke(mcb1_dram_cke), .mcb1_dram_dm(mcb1_dram_dm),
        .mcb1_dram_udm(mcb1_dram_udm), .mcb1_dram_dqs(mcb1_dram_dqs), .mcb1_dram_dqs_n(mcb1_dram_dqs_n),
        .mcb1_dram_udqs(mcb1_dram_udqs), .mcb1_dram_udqs_n(mcb1_dram_udqs_n),
        .mcb1_dram_ck(mcb1_dram_ck), .mcb1_dram_ck_n(mcb1_dram_ck_n), .mcb1_rzq(mcb1_rzq),
        .mcb3_dram_dq(mcb3_dram_dq), .mcb3_dram_a(mcb3_dram_a), .mcb3_dram_ba(mcb3_dram_ba),
        .mcb3_dram_ras_n(mcb3_dram_ras_n), .mcb3_dram_cas_n(mcb3_dram_cas_n), .mcb3_dram_we_n(mcb3_dram_we_n),
        .mcb3_dram_odt(mcb3_dram_odt), .mcb3_dram_cke(mcb3_dram_cke), .mcb3_dram_dm(mcb3_dram_dm),
        .mcb3_dram_udm(mcb3_dram_udm), .mcb3_dram_dqs(mcb3_dram_dqs), .mcb3_dram_dqs_n(mcb3_dram_dqs_n),
        .mcb3_dram_udqs(mcb3_dram_udqs), .mcb3_dram_udqs_n(mcb3_dram_udqs_n),
        .mcb3_dram_ck(mcb3_dram_ck), .mcb3_dram_ck_n(mcb3_dram_ck_n), .mcb3_rzq(mcb3_rzq));

    // calib_done and error come from the controllers' own clocks: taken into
    // clk25 through two flip-flops; an error is kept once its controller has
    // calibrated
    (* ASYNC_REG = "TRUE" *) reg [1:0] err_s0 = 2'b00, err_s1 = 2'b00, cal_s0 = 2'b00, cal_s1 = 2'b00;
    reg [1:0] err_l = 2'b00;
    always @(posedge clk25) begin
        err_s0 <= error;      err_s1 <= err_s0;
        cal_s0 <= calib_done; cal_s1 <= cal_s0;
        err_l  <= err_l | (err_s1 & cal_s1);
    end

    reg [26:0] cnt = 27'd0;
    always @(posedge clk25) cnt <= cnt + 27'd1;
    wire chip = cnt[26];                          // phases 1-2: chip A, 3-4: chip B
    wire show = ~cnt[25] & (~chip | cnt[22]);     // dark in phases 2 and 4; chip B blinks
    wire cal  = cal_s1[chip];
    wire err  = err_l[chip];

    assign LED_GREEN = show & (~cal | ~err);
    assign LED_RED   = show & (~cal |  err);
    assign LED_BLUE  = 1'b0;
endmodule
