// =============================================================================
// File: hdl/particleman/lib/particleman_board.dart
// Description: The boards ParticleMan is built for (PM-699): each board's
//              pins, clock, PHY and flash, its top level (Verilog around
//              ParticleManTop) and its constraints (UCF). A build names its
//              board once (make: PM_BOARD); the firmware takes the same
//              board's constants. Documentation/ParticleMan/boards.md.
// =============================================================================

import 'package:particle_rohd/panog2_board.dart' show Spartan6PllSettings;

/// A board's SPI flash: its pins, and where the factory data block that
/// holds the board's MAC address may be (tried in order; PM-697)
class ParticleManFlash {
  final String cs, sck, mosi, miso;
  final int bytes;
  final List<int> factoryBlocks;
  const ParticleManFlash({
    required this.cs,
    required this.sck,
    required this.mosi,
    required this.miso,
    required this.bytes,
    this.factoryBlocks = const [],
  });
}

/// One board
class ParticleManBoard {
  /// The name a build gives (PM_BOARD)
  final String name;
  final String description;

  /// The FPGA, as ISE names it
  final String part;

  /// The clock pin, and its frequency with the PHY held in reset and out of
  /// it (the Pano G2's clock comes from its Ethernet PHY)
  final String clockPin;
  final int clockHzPhyInReset;
  final int clockHzPhyOut;

  /// The PHY's reset (active low), null if the board has none to drive
  final String? phyResetPin;

  /// The console's pins, the button's and the LED's (red, green, blue)
  final String uartRx, uartTx, button;
  final List<String> leds;
  final ParticleManFlash? flash;

  const ParticleManBoard({
    required this.name,
    required this.description,
    required this.part,
    required this.clockPin,
    required this.clockHzPhyInReset,
    required this.clockHzPhyOut,
    required this.phyResetPin,
    required this.uartRx,
    required this.uartTx,
    required this.button,
    required this.leds,
    this.flash,
  });

  /// The Pano Logic G2, rev C (XC6SLX100): pins from LiteX's platform and
  /// pano_ldr's constraints (boards.md, 2)
  static const panoG2C = ParticleManBoard(
    name: 'panog2c',
    description: 'Pano Logic G2 rev C',
    part: 'xc6slx100-3-fgg484',
    clockPin: 'Y13',
    clockHzPhyInReset: 25000000,
    clockHzPhyOut: 125000000,
    phyResetPin: 'R11',
    uartRx: 'C17',
    uartTx: 'C14',
    button: 'H12',
    leds: ['E12', 'F13', 'H13'],
    flash: ParticleManFlash(
      cs: 'T5',
      sck: 'Y21',
      mosi: 'AB20',
      miso: 'AA20',
      bytes: 8 * 1024 * 1024,
      factoryBlocks: [0x6b0000, 0x6c0000],
    ),
  );

  static const all = [panoG2C];

  static ParticleManBoard byName(String name) => all.firstWhere((b) => b.name == name,
      orElse: () => throw ArgumentError(
          'no board called "$name" (the boards: ${all.map((b) => b.name).join(', ')})'));

  /// The clock the board's pin gives
  int clockPinHz({required bool phyOut}) => phyOut ? clockHzPhyOut : clockHzPhyInReset;

  /// Each build is constrained this much faster than it runs, for margin
  /// (PM-693: some builds with less hung on the board)
  static const timingMargin = 1.25;

  /// The constraints: the pins, and the clock pin's period divided by
  /// [timingMargin] (with a PLL, ISE carries it to the system clock, so the
  /// system keeps the same margin)
  String ucf({required bool phyOut}) {
    final ns = 1e9 / clockPinHz(phyOut: phyOut) / timingMargin;
    String net(String n, String pin) => 'NET "$n"'.padRight(16) + 'LOC = "$pin" | IOSTANDARD = LVCMOS33;';
    return '''
# =============================================================================
# The constraints of ParticleMan on the $description ($name), written by
# hdl/particleman's generate_particleman_panog2.dart from its board file
# (lib/particleman_board.dart). The clock pin gives ${clockPinHz(phyOut: phyOut) ~/ 1000000} MHz (the PHY
# ${phyOut ? 'out of reset' : 'held in reset'}); it is constrained ${timingMargin}x faster, ${ns.toStringAsFixed(1)} ns, for margin (PM-693).
# =============================================================================

${net('clk', clockPin)}
NET "clk"       TNM_NET = "clk";
TIMESPEC "TS_clk" = PERIOD "clk" ${ns.toStringAsFixed(1)} ns HIGH 50%;

${net('uart_rx', uartRx)}
${net('uart_tx', uartTx)}
${net('button', button)}
${net('led_red', leds[0])}
${net('led_green', leds[1])}
${net('led_blue', leds[2])}
${phyResetPin == null ? '' : net('eth_rst_n', phyResetPin!)}
${phyOut ? '''
# The PLL's reset and its LOCKED aren't timed: the reset waits on a counter
# of the pin's clock, and LOCKED is taken into the system's clock through two
# flip-flops (ISE would otherwise time a path from the counter, through the
# PLL's reset and LOCKED, to every flip-flop the system's reset reaches)
NET "pll_locked" TIG;
''' : ''}''';
  }

  /// The top level, `particleman_board`, around [coreModule]
  /// (ParticleManTop's definition). With [phyOut] the PHY leaves reset at
  /// once, and a PLL makes [systemHz] from its clock; the PLL is reset
  /// until the PHY's clock has settled (a counter on the pin's clock: the
  /// clock changes from the PHY's 25 MHz to 125 MHz as it leaves reset), and
  /// the system until the PLL locks. Without, the PHY stays in reset and
  /// the system runs on the pin's 25 MHz. The light: red while the system is
  /// in reset (so red that stays on means no lock), green a heartbeat, blue
  /// the console's traffic.
  String topVerilog({required String coreModule, required int systemHz, required bool phyOut}) {
    if (phyOut && phyResetPin == null) {
      throw ArgumentError('$name has no PHY reset to drive');
    }
    final pinHz = clockPinHz(phyOut: phyOut);
    final pll = pinHz == systemHz ? null : Spartan6PllSettings.find(pinHz, systemHz);
    final ck = pll == null ? 'clk' : 'clk_sys';
    final debounce = systemHz ~/ 100; // 10 ms
    final flash = systemHz ~/ 20; // 50 ms
    final settle = phyOut ? 22 : 4; // the pin's cycles to wait: 2^22, 34 ms at 125 MHz
    final pllText = pll == null
        ? '  wire locked_s2 = 1\'b1;\n'
        : '''
  // ---- The PLL: reset until the pin's clock has settled ----
  reg [${settle}:0] settle = ${settle + 1}'d0;
  always @(posedge clk)
    if (!settle[$settle])
      settle <= settle + ${settle + 1}'d1;
  wire pll_fb, pll_clk0, clk_sys;
  (* KEEP = "TRUE" *) wire pll_locked;  // kept by name, for the constraints' TIG
  PLL_BASE #(
    .BANDWIDTH("OPTIMIZED"),
    .CLK_FEEDBACK("CLKFBOUT"),
    .COMPENSATION("INTERNAL"),
    .DIVCLK_DIVIDE(${pll.divclkDivide}),
    .CLKFBOUT_MULT(${pll.clkfboutMult}),
    .CLKFBOUT_PHASE(0.0),
    .CLKOUT0_DIVIDE(${pll.clkout0Divide}),
    .CLKOUT0_PHASE(0.0),
    .CLKOUT0_DUTY_CYCLE(0.5),
    .CLKIN_PERIOD(${(1e9 / pll.inputHz).toStringAsFixed(1)}),
    .REF_JITTER(0.010)
  ) pll (
    .CLKIN(clk),
    .CLKFBIN(pll_fb),
    .RST(!settle[$settle]),
    .CLKFBOUT(pll_fb),
    .CLKOUT0(pll_clk0),
    .CLKOUT1(),
    .CLKOUT2(),
    .CLKOUT3(),
    .CLKOUT4(),
    .CLKOUT5(),
    .LOCKED(pll_locked)
  );
  BUFG clk_bufg (.I(pll_clk0), .O(clk_sys));
  // LOCKED comes from the PLL as it likes: taken into the system's clock
  // through two flip-flops (the constraints make its path a false one)
  reg locked_s1 = 1'b0, locked_s2 = 1'b0;
  always @(posedge clk_sys) begin
    locked_s1 <= pll_locked;
    locked_s2 <= locked_s1;
  end
''';
    return '''
// The top level of ParticleMan on the $description ($name), written by
// hdl/particleman's generate_particleman_panog2.dart from its board file
// (lib/particleman_board.dart): the system at ${systemHz / 1e6} MHz, ${pll == null ? 'on the clock pin' : 'from a PLL (${pll.divclkDivide}, ${pll.clkfboutMult}, ${pll.clkout0Divide}) on the pin\'s ${pinHz ~/ 1000000} MHz'}; the PHY ${phyOut ? 'out of reset' : 'held in reset'}.
module particleman_board (
  input  wire clk,
  input  wire uart_rx,
  output wire uart_tx,
  input  wire button,
  output wire led_red,
  output wire led_green,
  output wire led_blue${phyResetPin == null ? '' : ',\n  output wire eth_rst_n'}
);
${phyResetPin == null ? '' : '  assign eth_rst_n = 1\'b${phyOut ? 1 : 0};\n'}$pllText
  // ---- The button: its idle level, then debounced presses ----
  reg        btn_s1 = 1'b0, btn_s2 = 1'b0;
  reg        btn_known = 1'b0;
  reg        btn_idle = 1'b0;
  reg        btn_pressed = 1'b0;
  reg [23:0] btn_count = 24'd0;
  always @(posedge $ck) begin
    btn_s1 <= button;
    btn_s2 <= btn_s1;
    if (!btn_known) begin
      if (btn_count == 24'd$debounce) begin
        btn_known <= 1'b1;
        btn_idle  <= btn_s2;
        btn_count <= 24'd0;
      end else begin
        btn_count <= btn_count + 24'd1;
      end
    end else if ((btn_s2 != btn_idle) != btn_pressed) begin
      if (btn_count == 24'd$debounce) begin
        btn_pressed <= ~btn_pressed;
        btn_count   <= 24'd0;
      end else begin
        btn_count <= btn_count + 24'd1;
      end
    end else begin
      btn_count <= 24'd0;
    end
  end
  wire in_reset = !btn_known || btn_pressed || !locked_s2;

  // ---- The system ----
  $coreModule core_top (
    .clk($ck),
    .reset_n(~in_reset),
    .ftdi_rx_pin(uart_rx),
    .gpio_rx_pin(1'b1),
    .ftdi_tx_pin(uart_tx),
    .gpio_tx_pin(),
    .leds()
  );

  // ---- The light ----
  reg [24:0] beat = 25'd0;
  always @(posedge $ck)
    beat <= beat + 25'd1;
  reg        rx_s1 = 1'b1, rx_s2 = 1'b1;
  reg [23:0] traffic = 24'd0;
  always @(posedge $ck) begin
    rx_s1 <= uart_rx;
    rx_s2 <= rx_s1;
    if (!rx_s2 || !uart_tx)
      traffic <= 24'd$flash;
    else if (traffic != 24'd0)
      traffic <= traffic - 24'd1;
  end
  assign led_red   = in_reset;
  assign led_green = !in_reset && beat[24];
  assign led_blue  = (traffic != 24'd0);
endmodule
''';
  }
}
