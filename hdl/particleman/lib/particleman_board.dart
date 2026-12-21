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

/// A board's Ethernet PHY: its MII pins (100 Mbit/s: 4 bits each way, the
/// PHY's TX and RX clocks) and MDIO's (PM-695, PM-696)
class ParticleManMiiPins {
  final String txClk, rxClk, txEn, txEr, rxDv, rxEr, mdc, mdio;
  final List<String> txd, rxd; // bits 0 to 3
  const ParticleManMiiPins({
    required this.txClk,
    required this.rxClk,
    required this.txEn,
    required this.txEr,
    required this.rxDv,
    required this.rxEr,
    required this.mdc,
    required this.mdio,
    required this.txd,
    required this.rxd,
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
  final ParticleManMiiPins? mii;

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
    this.mii,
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
    // The GMII pins' MII half (pano_blocks' eth_g2.ucf, LiteX's platform)
    mii: ParticleManMiiPins(
      txClk: 'Y11',
      rxClk: 'AB11',
      txEn: 'AA8',
      txEr: 'AB8',
      rxDv: 'Y7',
      rxEr: 'Y8',
      mdc: 'AB6',
      mdio: 'AA2',
      txd: ['AB2', 'AB3', 'AB4', 'AB7'],
      rxd: ['Y3', 'Y4', 'R9', 'R7'],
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
  String ucf({required bool phyOut, bool ethernet = false, bool flash = false, bool dram = false, int? systemHz}) {
    if (dram && systemHz == null) throw ArgumentError('$name: DDR2\'s constraints need the system\'s clock');
    if (dram && !phyOut) throw ArgumentError('$name: DDR2 needs the system\'s clock from the PLL');
    if (ethernet && (mii == null || !phyOut)) {
      throw ArgumentError('$name: Ethernet needs the PHY\'s pins, and the PHY out of reset');
    }
    if (flash && this.flash == null) throw ArgumentError('$name has no SPI flash');
    final ns = 1e9 / clockPinHz(phyOut: phyOut) / timingMargin;
    // With DDR2 the margin is the system clock's alone: MIG's clocks come
    // from the pin's real period (with it, their 625 MHz would be timed at
    // 781, beyond what the chip's clock buffers can do)
    final pinNs = dram ? 1e9 / clockPinHz(phyOut: phyOut) : ns;
    final sysNs = 1e9 / (systemHz ?? clockPinHz(phyOut: phyOut)) / timingMargin;
    String net(String n, String pin) => '${'NET "$n"'.padRight(15)} LOC = "$pin" | IOSTANDARD = LVCMOS33;';
    return '''
# =============================================================================
# The constraints of ParticleMan on the $description ($name), written by
# hdl/particleman's generate_particleman_panog2.dart from its board file
# (lib/particleman_board.dart). The clock pin gives ${clockPinHz(phyOut: phyOut) ~/ 1000000} MHz (the PHY
# ${phyOut ? 'out of reset' : 'held in reset'}); ${dram ? 'the system\'s clock is constrained ${timingMargin}x faster than it runs, ${sysNs.toStringAsFixed(1)} ns, for margin (PM-693); the pin, and so MIG\'s clocks, at their real periods' : 'it is constrained ${timingMargin}x faster, ${ns.toStringAsFixed(1)} ns, for margin (PM-693)'}.
# =============================================================================

${net('clk', clockPin)}
NET "clk"       TNM_NET = "clk";
TIMESPEC "TS_clk" = PERIOD "clk" ${pinNs.toStringAsFixed(1)} ns HIGH 50%;
${dram ? '''# The system's clock (the PLL's CLKOUT0): its own period, with the margin;
# ISE derives none for a PLL output that has one
NET "pll_clk0"  TNM_NET = "sys";
TIMESPEC "TS_sys" = PERIOD "sys" ${sysNs.toStringAsFixed(1)} ns HIGH 50%;
''' : ''}
${net('uart_rx', uartRx)}
${net('uart_tx', uartTx)}
${net('button', button)}
${net('led_red', leds[0])}
${net('led_green', leds[1])}
${net('led_blue', leds[2])}
${phyResetPin == null ? '' : net('eth_rst_n', phyResetPin!)}
${ethernet ? _miiUcf(net) : ''}${flash ? _flashUcf(net) : ''}${dram ? _dramUcf : ''}${phyOut ? '''
# The PLL's reset and its LOCKED aren't timed: the reset waits on a counter
# of the pin's clock, and LOCKED is taken into the system's clock through two
# flip-flops (ISE would otherwise time a path from the counter, through the
# PLL's reset and LOCKED, to every flip-flop the system's reset reaches)
NET "pll_locked" TIG;
''' : ''}''';
  }

  /// The Ethernet PHY's pins and clocks: TX_CLK and RX_CLK are 25 MHz at 100
  /// Mbit/s, constrained with the same margin; the crossings between them
  /// and the system's clock go through the MAC's Gray-coded pointers, so
  /// they aren't timed
  String _miiUcf(String Function(String, String) net) {
    final m = mii!;
    final ns = (40 / timingMargin).toStringAsFixed(1);
    return '''
# The Ethernet PHY (MII, 100 Mbit/s)
${net('mii_tx_clk', m.txClk)}
${net('mii_rx_clk', m.rxClk)}
${net('mii_tx_en', m.txEn)}
${net('mii_tx_er', m.txEr)}
${[for (var i = 0; i < 4; i++) net('mii_txd<$i>', m.txd[i])].join('\n')}
${net('mii_rx_dv', m.rxDv)}
${net('mii_rx_er', m.rxEr)}
${[for (var i = 0; i < 4; i++) net('mii_rxd<$i>', m.rxd[i])].join('\n')}
${net('mdc', m.mdc)}
${net('mdio', m.mdio)}
NET "mii_tx_clk_g" TNM_NET = "mii_tx";
NET "mii_rx_clk_g" TNM_NET = "mii_rx";
NET "clk_sys" TNM_NET = "sys";
TIMESPEC "TS_mii_tx" = PERIOD "mii_tx" $ns ns HIGH 50%;
TIMESPEC "TS_mii_rx" = PERIOD "mii_rx" $ns ns HIGH 50%;
TIMESPEC "TS_sys_to_mii_tx" = FROM "sys" TO "mii_tx" TIG;
TIMESPEC "TS_mii_tx_to_sys" = FROM "mii_tx" TO "sys" TIG;
TIMESPEC "TS_sys_to_mii_rx" = FROM "sys" TO "mii_rx" TIG;
TIMESPEC "TS_mii_rx_to_sys" = FROM "mii_rx" TO "sys" TIG;
''';
  }

  /// DDR2 (phase 10, step 3): the controllers' pins and their own
  /// constraints are MIG's (make adds them after these). Their reset, and
  /// their calibrated flags, cross between the system's clock and theirs
  /// through two flip-flops, so they aren't timed
  static const _dramUcf = '''
# DDR2 (MIG's controllers, u_ddr: their pins and constraints follow these)
NET "ddr_rst" TIG;
NET "ddr_calib_c1" TIG;
NET "ddr_calib_c3" TIG;
''';

  /// The SPI flash (PM-698): read only, by core 0's port; its pins are the
  /// FPGA's configuration pins, free once it is configured
  String _flashUcf(String Function(String, String) net) {
    final f = flash!;
    return '''
# The SPI flash (read only: core 0's SPI flash port, PM-698)
${net('flash_cs_n', f.cs)}
${net('flash_sck', f.sck)}
${net('flash_mosi', f.mosi)}
${net('flash_miso', f.miso)}
''';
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
  String topVerilog(
      {required String coreModule,
      required int systemHz,
      required bool phyOut,
      bool ethernet = false,
      bool flash = false,
      List<int> dramControllers = const []}) {
    if (flash && this.flash == null) throw ArgumentError('$name has no SPI flash');
    final dram = dramControllers.isNotEmpty;
    if (dram && !phyOut) throw ArgumentError('$name: DDR2 needs the system\'s clock from the PLL');
    if (phyOut && phyResetPin == null) {
      throw ArgumentError('$name has no PHY reset to drive');
    }
    if (ethernet && (mii == null || !phyOut)) {
      throw ArgumentError('$name: Ethernet needs the PHY\'s pins, and the PHY out of reset');
    }
    if (ethernet && pinHzIsSystem(phyOut: phyOut, systemHz: systemHz)) {
      throw ArgumentError('$name: Ethernet needs the system\'s clock from the PLL');
    }
    final pinHz = clockPinHz(phyOut: phyOut);
    final pll = pinHz == systemHz ? null : Spartan6PllSettings.find(pinHz, systemHz);
    final ck = pll == null ? 'clk' : 'clk_sys';
    final debounce = systemHz ~/ 100; // 10 ms
    final blink = systemHz ~/ 20; // 50 ms
    final settle = phyOut ? 22 : 4; // the pin's cycles to wait: 2^22, 34 ms at 125 MHz
    final pllText = pll == null
        ? '  wire locked_s2 = 1\'b1;\n'
        : '''
  // ---- The PLL: reset until the pin's clock has settled ----
  reg [${settle}:0] settle = ${settle + 1}'d0;
  always @(posedge clk)
    if (!settle[$settle])
      settle <= settle + ${settle + 1}'d1;
  wire pll_fb, ${dram ? 'pll_clk1;\n  (* KEEP = "TRUE" *) wire pll_clk0;    // kept by name, for the constraints\' TNM' : 'pll_clk0;'}
  (* KEEP = "TRUE" *) wire clk_sys;     // kept by name, for the constraints' TNM${dram ? '''

  // The same clock again, for MIG's controllers' PLLs: its own net, so that
  // ISE times their clocks from the pin's real period, not with the system's
  // margin
  (* KEEP = "TRUE" *) wire clk_ddr;''' : ''}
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
    .CLKOUT0_DUTY_CYCLE(0.5),${dram ? '''

    .CLKOUT1_DIVIDE(${pll.clkout0Divide}),
    .CLKOUT1_PHASE(0.0),
    .CLKOUT1_DUTY_CYCLE(0.5),''' : ''}
    .CLKIN_PERIOD(${(1e9 / pll.inputHz).toStringAsFixed(1)}),
    .REF_JITTER(0.010)
  ) pll (
    .CLKIN(clk),
    .CLKFBIN(pll_fb),
    .RST(!settle[$settle]),
    .CLKFBOUT(pll_fb),
    .CLKOUT0(pll_clk0),
    .CLKOUT1(${dram ? 'pll_clk1' : ''}),
    .CLKOUT2(),
    .CLKOUT3(),
    .CLKOUT4(),
    .CLKOUT5(),
    .LOCKED(pll_locked)
  );
  BUFG clk_bufg (.I(pll_clk0), .O(clk_sys));
${dram ? '  BUFG ddr_bufg (.I(pll_clk1), .O(clk_ddr));\n' : ''}  // LOCKED comes from the PLL as it likes: taken into the system's clock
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
  output wire led_blue${phyResetPin == null ? '' : ',\n  output wire eth_rst_n'}${ethernet ? _miiPorts : ''}${flash ? _flashPorts : ''}${dram ? _dramPorts : ''}
);
${phyResetPin == null ? '' : '  assign eth_rst_n = 1\'b${phyOut ? 1 : 0};\n'}${ethernet ? _miiWires : ''}$pllText${dram ? _dramText(dramControllers) : ''}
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
  wire in_reset = !btn_known || btn_pressed || !locked_s2${dram ? ' || !ddr_ready' : ''};

  // ---- The system ----
  $coreModule core_top (
    .clk($ck),
    .reset_n(~in_reset),
    .ftdi_rx_pin(uart_rx),
    .gpio_rx_pin(1'b1),
    .ftdi_tx_pin(uart_tx),
    .gpio_tx_pin(),
    .leds()${ethernet ? _miiConnections : ''}${flash ? _flashConnections : ''}${dram ? _dramConnections(dramControllers) : ''}
  );${ethernet ? _miiBuffers : ''}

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
      traffic <= 24'd$blink;
    else if (traffic != 24'd0)
      traffic <= traffic - 24'd1;
  end
  assign led_red   = in_reset;
  assign led_green = !in_reset && beat[24];
  assign led_blue  = (traffic != 24'd0);
endmodule
''';
  }

  /// The DDR2 chips' pins: controllers 1 and 3, MIG's names (its
  /// constraints place them)
  static String get _dramPorts => [
        for (final c in [1, 3])
          '''
  inout  wire [15:0] mcb${c}_dram_dq,
  output wire [12:0] mcb${c}_dram_a,
  output wire [1:0]  mcb${c}_dram_ba,
  output wire        mcb${c}_dram_ras_n,
  output wire        mcb${c}_dram_cas_n,
  output wire        mcb${c}_dram_we_n,
  output wire        mcb${c}_dram_odt,
  output wire        mcb${c}_dram_cke,
  output wire        mcb${c}_dram_dm,
  output wire        mcb${c}_dram_udm,
  inout  wire        mcb${c}_dram_dqs,
  inout  wire        mcb${c}_dram_dqs_n,
  inout  wire        mcb${c}_dram_udqs,
  inout  wire        mcb${c}_dram_udqs_n,
  output wire        mcb${c}_dram_ck,
  output wire        mcb${c}_dram_ck_n,
  inout  wire        mcb${c}_rzq'''
      ].map((t) => ',\n$t').join();

  /// MIG's controllers (pano_ddr2, the user design of make particleman-mig),
  /// both on clk_ddr, the PLL's second output, the system's 25 MHz on a net
  /// of its own (each controller's PLL multiplies it by 25), reset
  /// until our PLL locks; the system is held in reset until both have
  /// calibrated. Port 0 of each controller in [used] is the design's
  /// (ParticleManTop.mcbPort); the other ports are idle. All the ports run on
  /// the system's clock.
  static String _dramText(List<int> used) {
    final ports = StringBuffer();
    for (final c in [1, 3]) {
      for (final p in [0, 1]) {
        final ours = p == 0 && used.contains(c);
        final pre = 'c${c}_p$p';
        ports.write('''
    .${pre}_cmd_clk(clk_sys), .${pre}_wr_clk(clk_sys), .${pre}_rd_clk(clk_sys),
''');
        if (ours) {
          ports.write('''
    .${pre}_cmd_en(${pre}_cmd_en), .${pre}_cmd_instr(${pre}_cmd_instr), .${pre}_cmd_bl(${pre}_cmd_bl),
    .${pre}_cmd_byte_addr(${pre}_cmd_byte_addr), .${pre}_cmd_empty(), .${pre}_cmd_full(${pre}_cmd_full),
    .${pre}_wr_en(${pre}_wr_en), .${pre}_wr_mask(${pre}_wr_mask), .${pre}_wr_data(${pre}_wr_data),
    .${pre}_wr_full(${pre}_wr_full), .${pre}_wr_empty(), .${pre}_wr_count(), .${pre}_wr_underrun(), .${pre}_wr_error(),
    .${pre}_rd_en(${pre}_rd_en), .${pre}_rd_data(${pre}_rd_data), .${pre}_rd_full(), .${pre}_rd_empty(${pre}_rd_empty),
    .${pre}_rd_count(), .${pre}_rd_overflow(), .${pre}_rd_error(),
''');
        } else {
          ports.write('''
    .${pre}_cmd_en(1'b0), .${pre}_cmd_instr(3'd0), .${pre}_cmd_bl(6'd0), .${pre}_cmd_byte_addr(30'd0),
    .${pre}_cmd_empty(), .${pre}_cmd_full(),
    .${pre}_wr_en(1'b0), .${pre}_wr_mask(8'd0), .${pre}_wr_data(64'd0), .${pre}_wr_full(), .${pre}_wr_empty(),
    .${pre}_wr_count(), .${pre}_wr_underrun(), .${pre}_wr_error(),
    .${pre}_rd_en(1'b0), .${pre}_rd_data(), .${pre}_rd_full(), .${pre}_rd_empty(), .${pre}_rd_count(),
    .${pre}_rd_overflow(), .${pre}_rd_error(),
''');
        }
      }
    }
    final pins = [
      for (final c in [1, 3])
        for (final n in [
          'dram_dq', 'dram_a', 'dram_ba', 'dram_ras_n', 'dram_cas_n', 'dram_we_n', 'dram_odt', 'dram_cke',
          'dram_dm', 'dram_udm', 'dram_dqs', 'dram_dqs_n', 'dram_udqs', 'dram_udqs_n', 'dram_ck', 'dram_ck_n', 'rzq'
        ])
          '.mcb${c}_$n(mcb${c}_$n)'
    ];
    final wires = [
      for (final c in used) ...[
        'wire c${c}_p0_cmd_en, c${c}_p0_wr_en, c${c}_p0_rd_en, c${c}_p0_cmd_full, c${c}_p0_wr_full, c${c}_p0_rd_empty;',
        'wire [2:0] c${c}_p0_cmd_instr;',
        'wire [5:0] c${c}_p0_cmd_bl;',
        'wire [29:0] c${c}_p0_cmd_byte_addr;',
        'wire [7:0] c${c}_p0_wr_mask;',
        'wire [63:0] c${c}_p0_wr_data, c${c}_p0_rd_data;',
      ]
    ];
    return '''

  // ---- DDR2: MIG's two controllers (pano_ddr2, instance u_ddr) ----
  // Reset until our PLL locks (the name kept for the constraints' TIG)
  (* KEEP = "TRUE" *) wire ddr_rst = !locked_s2;
  (* KEEP = "TRUE" *) wire ddr_calib_c1, ddr_calib_c3;
${wires.map((w) => '  $w').join('\n')}
  pano_ddr2 u_ddr (
    .c1_sys_clk(clk_ddr), .c1_sys_rst_i(ddr_rst), .c1_calib_done(ddr_calib_c1), .c1_clk0(), .c1_rst0(),
    .c3_sys_clk(clk_ddr), .c3_sys_rst_i(ddr_rst), .c3_calib_done(ddr_calib_c3), .c3_clk0(), .c3_rst0(),
$ports    ${pins.join(', ')}
  );
  // Both calibrated: taken into the system's clock through two flip-flops
  reg [1:0] ddr_cal_s1 = 2'b00, ddr_cal_s2 = 2'b00;
  always @(posedge clk_sys) begin
    ddr_cal_s1 <= {ddr_calib_c3, ddr_calib_c1};
    ddr_cal_s2 <= ddr_cal_s1;
  end
  wire ddr_ready = &ddr_cal_s2;
''';
  }

  /// The design's ports for each controller in [used]: its port 0
  static String _dramConnections(List<int> used) => [
        for (final c in used)
          for (final n in [
            'cmd_en', 'cmd_instr', 'cmd_bl', 'cmd_byte_addr', 'wr_en', 'wr_mask', 'wr_data', 'rd_en',
            'cmd_full', 'wr_full', 'rd_empty', 'rd_data'
          ])
            ',\n    .c${c}_p0_$n(c${c}_p0_$n)'
      ].join();

  bool pinHzIsSystem({required bool phyOut, required int systemHz}) => clockPinHz(phyOut: phyOut) == systemHz;

  static const _flashPorts = ''',
  output wire flash_cs_n,
  output wire flash_sck,
  output wire flash_mosi,
  input  wire flash_miso''';

  static const _flashConnections = ''',
    .flash_miso(flash_miso),
    .flash_cs_n(flash_cs_n),
    .flash_sck(flash_sck),
    .flash_mosi(flash_mosi)''';

  static const _miiPorts = ''',
  input  wire mii_tx_clk,
  input  wire mii_rx_clk,
  output wire mii_tx_en,
  output wire mii_tx_er,
  output wire [3:0] mii_txd,
  input  wire mii_rx_dv,
  input  wire mii_rx_er,
  input  wire [3:0] mii_rxd,
  output wire mdc,
  inout  wire mdio''';

  // Declared before the system's instance uses them (XST refuses a net
  // declared after an implicit use)
  static const _miiWires = '''  wire mii_tx_clk_g, mii_rx_clk_g;
  wire mdio_out, mdio_oe;
''';

  static const _miiConnections = ''',
    .mii_tx_clk(mii_tx_clk_g),
    .mii_rx_clk(mii_rx_clk_g),
    .mii_rx_dv(mii_rx_dv),
    .mii_rx_er(mii_rx_er),
    .mii_rxd(mii_rxd),
    .mdio_in(mdio),
    .mii_tx_en(mii_tx_en),
    .mii_txd(mii_txd),
    .mdc(mdc),
    .mdio_out(mdio_out),
    .mdio_oe(mdio_oe)''';

  static const _miiBuffers = '''

  // ---- The Ethernet PHY: its clocks on global buffers, MDIO both ways ----
  BUFG mii_tx_bufg (.I(mii_tx_clk), .O(mii_tx_clk_g));
  BUFG mii_rx_bufg (.I(mii_rx_clk), .O(mii_rx_clk_g));
  assign mdio = mdio_oe ? mdio_out : 1'bz;
  assign mii_tx_er = 1'b0;''';
}
