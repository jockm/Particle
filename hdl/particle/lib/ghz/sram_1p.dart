// =============================================================================
// File: hdl/particle/lib/ghz/sram_1p.dart
// Architecture: Particle 32-bit RISC
// Description: A single-port synchronous SRAM, 32 bits wide, with a write
//              mask for every bit: the memory of ParticleGhzCore
//              (road_to_ghz.md step B), shaped like OpenROAD's FakeRAM
//              macros (fakeram45_1024x32 on Nangate45), and each node's
//              SRAM macros in the ASIC.
// =============================================================================
//
// Ports, as the FakeRAM macros':
//   clk
//   ce_in       the chip enable: an access this cycle
//   we_in       a write (else a read)
//   addr_in     the word address
//   wd_in       write data
//   w_mask_in   which bits a write changes (1: written)
//   rd_out      a read's data, from the clock edge after the read until the
//               next read
//
// One access a cycle, read or write: a read's data comes out the cycle
// after the address. ParticleGhzCore registers it before using it, so a
// read takes two cycles (memReadLatency = 2 in MicroRISC4's terms).
//
// Two banks ([banked], CpuConfig.sramCycles 2, 585): even words in bank 0,
// odd in bank 1, each with its own read data. rd_out is then the data of
// the read started two clock edges before (the bank that read is
// registered twice), so the SRAM has two cycles to answer. A bank mustn't
// be accessed in the cycle after an access (the core makes sure); if it is,
// the earlier read's data is lost (simulation and the behavioural memory
// put 0xDEADBEEF there, and count it in [bankConflicts]).
//
// In simulation the memory is a Dart list (peek and poke for tests). In the
// generated SystemVerilog it is either a node's SRAM macros ([macro], black
// boxes that ORFS places; ParticleSramMacro), or, without one, a
// behavioural memory (for Verilator and FPGAs), with [initialWords] as
// initial contents, or [initFile] ($readmemh, one 32-bit word a line from
// word 0) to give it its contents without regenerating it.

import 'package:rohd/rohd.dart';

/// The SRAM macros a ParticleSram1p becomes in an ASIC, one kind per node
/// (road_to_ghz.md, "Three nodes"; 572: each memory is one macro's worth,
/// at 32 bits wide). [depthWords] is the memory's depth in 32-bit words.
enum ParticleSramMacro {
  /// Nangate45: one fakeram45_1024x32 (4 KiB), the FakeRAM's own ports.
  fakeram45('nangate45', 1024),

  /// IHP 130 nm: two RM_IHPSG13_1P_1024x16_c2_bm_bist side by side (4 KiB),
  /// bits 15:0 and 31:16, each with its half of the bit mask (A_BM). In
  /// two banks (CpuConfig.sramCycles 2), two RM_IHPSG13_1P_256x64_c2_bm_bist
  /// instead (a 3.3 ns read, against 4.5): bank b holds the words with bit 0
  /// b, row address bits 8:1, and bit 9 picking the macro's low or high 32
  /// bits.
  ihpSg13g2('ihp-sg13g2', 1024),

  /// SkyWater 130 nm: one OpenRAM sky130_sram_2kbyte_1rw1r_32x512_8
  /// (2 KiB): writes on port 0 (1RW) with its byte mask, reads on port 1
  /// (1R), so the read data changes only on a read.
  sky130('sky130hd', 512),

  /// ASAP7: four fakeram7_2048x39 (8 KiB), one per byte lane, as FakeRAM7
  /// has no write mask (575a).
  fakeram7('asap7', 2048);

  final String platform;
  final int depthWords;
  const ParticleSramMacro(this.platform, this.depthWords);

  /// The macro for ORFS platform [platform], or null if it has none.
  static ParticleSramMacro? forPlatform(String platform) {
    for (final m in values) {
      if (m.platform == platform) return m;
    }
    return null;
  }

  /// The macro cell names, for black boxes and reports ([banked]: the
  /// two-bank memory's).
  List<String> cellsFor({bool banked = false}) =>
      banked && this == ihpSg13g2 ? ['RM_IHPSG13_1P_256x64_c2_bm_bist'] : cells;

  /// The macro cell names, for black boxes and reports.
  List<String> get cells => switch (this) {
        fakeram45 => ['fakeram45_1024x32'],
        ihpSg13g2 => ['RM_IHPSG13_1P_1024x16_c2_bm_bist'],
        sky130 => ['sky130_sram_2kbyte_1rw1r_32x512_8'],
        fakeram7 => ['fakeram7_2048x39'],
      };
}

class ParticleSram1p extends Module with SystemVerilog {
  Logic get clk => input('clk');
  Logic get ceIn => input('ce_in');
  Logic get weIn => input('we_in');
  Logic get addrIn => input('addr_in');
  Logic get wdIn => input('wd_in');
  Logic get wMaskIn => input('w_mask_in');
  Logic get rdOut => output('rd_out');

  /// Number of 32-bit words (a power of two).
  final int depthWords;

  /// The SRAM macros the generated SystemVerilog instantiates (null: a
  /// behavioural memory).
  final ParticleSramMacro? macro;

  /// Initial contents, one entry per word from word 0 (simulation, and the
  /// behavioural memory).
  final List<int>? initialWords;

  /// A $readmemh file for the behavioural memory's contents (in place of
  /// [initialWords] in the generated SystemVerilog).
  final String? initFile;

  /// Two banks, a read's data two edges after it (CpuConfig.sramCycles 2).
  final bool banked;

  /// Accesses to a bank in the cycle after one (simulation): always 0 from
  /// a correct core.
  int bankConflicts = 0;

  late final List<int> _words;

  ParticleSram1p({
    required Logic clk,
    required Logic ce,
    required Logic we,
    required Logic addr,
    required Logic wData,
    required Logic wMask,
    required this.depthWords,
    this.macro,
    this.initialWords,
    this.initFile,
    this.banked = false,
    super.name = 'particle_sram_1p',
  }) : super(
            definitionName: (macro == null
                    ? 'ParticleSram1p_${depthWords}x32'
                    : 'ParticleSram1p_${macro.name}') +
                (banked ? '_banked' : '')) {
    if (banked && macro != null && macro != ParticleSramMacro.ihpSg13g2) {
      throw ArgumentError('Two banks (sramCycles 2) have macros on '
          'ihp-sg13g2 only (got ${macro!.platform})');
    }
    if (macro != null && depthWords != macro!.depthWords) {
      throw ArgumentError('${macro!.cells.first} memories are '
          '${macro!.depthWords} words (got $depthWords)');
    }
    final addrBits = (depthWords - 1).bitLength;
    if (depthWords != 1 << addrBits) {
      throw ArgumentError('depthWords must be a power of two: $depthWords');
    }
    if (addr.width != addrBits) {
      throw ArgumentError('For $depthWords words the address is $addrBits '
          'bits (got ${addr.width})');
    }
    addInput('clk', clk);
    addInput('ce_in', ce);
    addInput('we_in', we);
    addInput('addr_in', addr, width: addrBits);
    addInput('wd_in', wData, width: 32);
    addInput('w_mask_in', wMask, width: 32);
    addOutput('rd_out', width: 32);
    _buildModel();
  }

  /// The word at index [i] (simulation).
  int peekWord(int i) => _words[i % depthWords];

  /// Sets the word at index [i] (simulation).
  void pokeWord(int i, int value) =>
      _words[i % depthWords] = value & 0xFFFFFFFF;

  /// The byte at byte address [a] (simulation; little-endian).
  int peekByte(int a) => (peekWord(a >> 2) >> ((a & 3) * 8)) & 0xFF;

  void _buildModel() {
    _words = List<int>.filled(depthWords, 0);
    final init = initialWords;
    if (init != null) {
      for (var i = 0; i < init.length && i < depthWords; i++) {
        _words[i] = init[i] & 0xFFFFFFFF;
      }
    }
    // The inputs as they were at the last rising edge (see
    // ParticleBlockRamTdp: edge listeners run after the registers change)
    final capCe = Logic(name: 'capCe');
    final capWe = Logic(name: 'capWe');
    final capAddr = Logic(name: 'capAddr', width: addrIn.width);
    final capWd = Logic(name: 'capWd', width: 32);
    final capMask = Logic(name: 'capMask', width: 32);
    Sequential(clk, [
      capCe < ceIn,
      capWe < weIn,
      capAddr < addrIn,
      capWd < wdIn,
      capMask < wMaskIn,
    ]);
    rdOut.put(0);
    // Two banks: each bank's read data, the bank the last edge accessed (-1:
    // none), and the bank each of the last two edges' accesses went to
    final bankRd = [0, 0];
    var lastBank = -1;
    var s1 = 0, s2 = 0;
    clk.posedge.listen((_) {
      s2 = s1;
      final ce = capCe.value;
      final a = capAddr.value;
      final on = ce.isValid && ce.toInt() == 1 && a.isValid;
      if (!on) {
        lastBank = -1;
        if (banked) rdOut.put(bankRd[s2]);
        return;
      }
      final i = a.toInt() % depthWords;
      final we = capWe.value;
      if (we.isValid && we.toInt() == 1) {
        final m = capMask.value;
        final d = capWd.value;
        if (m.isValid && d.isValid) {
          final mask = m.toInt();
          _words[i] = (_words[i] & ~mask) | (d.toInt() & mask);
        }
      } else if (banked) {
        bankRd[i & 1] = _words[i];
      } else {
        rdOut.put(_words[i]);
      }
      if (banked) {
        final b = i & 1;
        if (lastBank == b) {
          bankConflicts++;
          bankRd[b] = 0xDEADBEEF;
        }
        lastBank = b;
        s1 = b;
        rdOut.put(bankRd[s2]);
      }
    });
  }

  @override
  String instantiationVerilog(
      String instanceType, String instanceName, Map<String, String> ports) {
    final p = instanceName;
    final conns = [
      for (final n in ['clk', 'ce_in', 'we_in', 'addr_in', 'wd_in', 'w_mask_in', 'rd_out'])
        '.$n(${ports[n]})',
    ].join(', ');
    final m = macro;
    if (m != null) return _macroVerilog(m, p, ports, conns);
    final aW = addrIn.width;
    if (banked && depthWords < 2) throw ArgumentError('Two banks need two words');
    final init = StringBuffer();
    final words = initialWords;
    if (initFile != null) {
      init.write('initial \$readmemh("$initFile", ${p}_mem);');
    } else if (words != null) {
      init.writeln('initial begin');
      for (var i = 0; i < words.length && i < depthWords; i++) {
        if (words[i] != 0) {
          init.writeln("  ${p}_mem[$i] = 32'h${words[i].toRadixString(16).padLeft(8, '0')};");
        }
      }
      init.write('end');
    }
    if (banked) {
      return '''
// ---- $p: ParticleSram1p, $depthWords x 32, two banks (even and odd words), read data two edges after ----
logic [31:0] ${p}_mem [0:${depthWords - 1}];
logic [31:0] ${p}_rd0, ${p}_rd1;
logic ${p}_s1, ${p}_s2, ${p}_lastV, ${p}_lastB;
$init
wire [${aW - 1}:0] ${p}_addr = ${ports['addr_in']};
always_ff @(posedge ${ports['clk']}) begin
  ${p}_s1 <= ${p}_addr[0];
  ${p}_s2 <= ${p}_s1;
  ${p}_lastV <= ${ports['ce_in']};
  ${p}_lastB <= ${p}_addr[0];
  if (${ports['ce_in']}) begin
    if (${ports['we_in']})
      ${p}_mem[${p}_addr] <= (${p}_mem[${p}_addr] & ~${ports['w_mask_in']}) | (${ports['wd_in']} & ${ports['w_mask_in']});
    else if (${p}_addr[0])
      ${p}_rd1 <= ${p}_mem[${p}_addr];
    else
      ${p}_rd0 <= ${p}_mem[${p}_addr];
    // A bank accessed in the cycle after an access loses that read
    if (${p}_lastV && ${p}_lastB == ${p}_addr[0]) begin
      if (${p}_addr[0]) ${p}_rd1 <= 32'hDEADBEEF;
      else ${p}_rd0 <= 32'hDEADBEEF;
    end
  end
end
assign ${ports['rd_out']} = ${p}_s2 ? ${p}_rd1 : ${p}_rd0;''';
    }
    return '''
// ---- $p: ParticleSram1p, $depthWords x 32, single port, read data the cycle after ----
logic [31:0] ${p}_mem [0:${depthWords - 1}];
logic [31:0] ${p}_rd;
$init
wire [${aW - 1}:0] ${p}_addr = ${ports['addr_in']};
always_ff @(posedge ${ports['clk']}) begin
  if (${ports['ce_in']}) begin
    if (${ports['we_in']})
      ${p}_mem[${p}_addr] <= (${p}_mem[${p}_addr] & ~${ports['w_mask_in']}) | (${ports['wd_in']} & ${ports['w_mask_in']});
    else
      ${p}_rd <= ${p}_mem[${p}_addr];
  end
end
assign ${ports['rd_out']} = ${p}_rd;''';
  }

  /// A node's SRAM macros in place of the memory (ParticleSramMacro).
  String _macroVerilog(ParticleSramMacro m, String p, Map<String, String> ports,
      String conns) {
    String q(String n) => ports[n]!;
    switch (m) {
      case ParticleSramMacro.fakeram45:
        return '// ---- $p: fakeram45_1024x32 (FakeRAM black box) ----\n'
            'fakeram45_1024x32 $p ($conns);';
      case ParticleSramMacro.ihpSg13g2 when banked:
        // Bank b: the words with bit 0 b; row bits 8:1; bit 9 the macro's
        // low or high 32 bits. Which bank and half the read two edges ago
        // went to picks rd_out (constraint.sdc gives the macros' outputs two
        // cycles: PARTICLE_SRAM_CYCLES 2)
        final a = q('addr_in'), ce = q('ce_in'), we = q('we_in');
        final mask = q('w_mask_in'), wd = q('wd_in');
        String bank(int b) => '''
RM_IHPSG13_1P_256x64_c2_bm_bist ${p}_bank$b (
  .A_CLK(${q('clk')}), .A_MEN($ce & ${b == 1 ? '' : '~'}$a[0]),
  .A_WEN($ce & ${b == 1 ? '' : '~'}$a[0] & $we), .A_REN($ce & ${b == 1 ? '' : '~'}$a[0] & ~$we),
  .A_ADDR($a[8:1]), .A_DIN({$wd, $wd}), .A_DOUT(${p}_d$b),
  .A_BM($a[9] ? {$mask, 32'd0} : {32'd0, $mask}),
  .A_DLY(1'b1), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
  .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(8'd0),
  .A_BIST_DIN(64'd0), .A_BIST_BM(64'd0));''';
        return '''
// ---- $p: two RM_IHPSG13_1P_256x64_c2_bm_bist, even and odd words, read data two edges after ----
logic [63:0] ${p}_d0, ${p}_d1;
logic ${p}_s1b, ${p}_s2b, ${p}_s1h, ${p}_s2h;
always_ff @(posedge ${q('clk')}) begin
  ${p}_s1b <= $a[0];
  ${p}_s2b <= ${p}_s1b;
  ${p}_s1h <= $a[9];
  ${p}_s2h <= ${p}_s1h;
end
${bank(0)}
${bank(1)}
wire [63:0] ${p}_d = ${p}_s2b ? ${p}_d1 : ${p}_d0;
assign ${q('rd_out')} = ${p}_s2h ? ${p}_d[63:32] : ${p}_d[31:0];''';
      case ParticleSramMacro.ihpSg13g2:
        // A_DLY tied high and the BIST pins low, as the IHP datasheet asks
        // (MicroRISC4's memory_factory.dart)
        String half(String n, int hi, int lo) => '''
RM_IHPSG13_1P_1024x16_c2_bm_bist ${p}_$n (
  .A_CLK(${q('clk')}), .A_MEN(${q('ce_in')}), .A_WEN(${q('ce_in')} & ${q('we_in')}),
  .A_REN(${q('ce_in')} & ~${q('we_in')}), .A_ADDR(${q('addr_in')}),
  .A_DIN(${q('wd_in')}[$hi:$lo]), .A_DOUT(${p}_rd[$hi:$lo]), .A_BM(${q('w_mask_in')}[$hi:$lo]),
  .A_DLY(1'b1), .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0),
  .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0), .A_BIST_ADDR(10'd0),
  .A_BIST_DIN(16'd0), .A_BIST_BM(16'd0));''';
        return '''
// ---- $p: two RM_IHPSG13_1P_1024x16_c2_bm_bist (bits 15:0, 31:16) ----
logic [31:0] ${p}_rd;
${half('lo', 15, 0)}
${half('hi', 31, 16)}
assign ${q('rd_out')} = ${p}_rd;''';
      case ParticleSramMacro.sky130:
        final mask = q('w_mask_in');
        return '''
// ---- $p: sky130_sram_2kbyte_1rw1r_32x512_8 (writes on port 0, reads on port 1) ----
logic [31:0] ${p}_dout0;
sky130_sram_2kbyte_1rw1r_32x512_8 $p (
  .clk0(${q('clk')}), .csb0(~(${q('ce_in')} & ${q('we_in')})), .web0(1'b0),
  .wmask0({$mask[24], $mask[16], $mask[8], $mask[0]}),
  .addr0(${q('addr_in')}), .din0(${q('wd_in')}), .dout0(${p}_dout0),
  .clk1(${q('clk')}), .csb1(~(${q('ce_in')} & ~${q('we_in')})),
  .addr1(${q('addr_in')}), .dout1(${q('rd_out')}));''';
      case ParticleSramMacro.fakeram7:
        // No write mask on FakeRAM7 (575a): byte lane i is its own macro, 8
        // of its 39 bits used. A lane takes part in a read, or in a write
        // that changes its byte, so a write leaves the other lanes' read
        // data as it was
        final ce = q('ce_in'), we = q('we_in'), mask = q('w_mask_in');
        final lanes = StringBuffer();
        for (var i = 0; i < 4; i++) {
          final lo = i * 8, hi = lo + 7;
          lanes.writeln('''logic [38:0] ${p}_rd$i;
fakeram7_2048x39 ${p}_lane$i (
  .clk(${q('clk')}), .ce_in($ce & (~$we | $mask[$lo])), .we_in($we),
  .addr_in(${q('addr_in')}), .wd_in({31'd0, ${q('wd_in')}[$hi:$lo]}), .rd_out(${p}_rd$i));''');
        }
        return '''
// ---- $p: four fakeram7_2048x39, one per byte lane ----
${lanes.toString().trimRight()}
assign ${q('rd_out')} = {${p}_rd3[7:0], ${p}_rd2[7:0], ${p}_rd1[7:0], ${p}_rd0[7:0]};''';
    }
  }
}
