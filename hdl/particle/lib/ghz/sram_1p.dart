// =============================================================================
// File: hdl/particle/lib/ghz/sram_1p.dart
// Architecture: Particle 32-bit RISC
// Description: A single-port synchronous SRAM, 32 bits wide, with a write
//              mask for every bit: the memory of ParticleGhzCore
//              (road_to_ghz.md step B), shaped like OpenROAD's FakeRAM
//              macros (fakeram45_1024x32 on Nangate45).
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
// In simulation the memory is a Dart list (peek and poke for tests). In the
// generated SystemVerilog it is either the FakeRAM macro, by name
// ([macroName], a black box that ORFS places), or, without one, a
// behavioural memory (for Verilator and FPGAs), with [initialWords] as
// initial contents, or [initFile] ($readmemh, one 32-bit word a line from
// word 0) to give it its contents without regenerating it.

import 'package:rohd/rohd.dart';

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

  /// The FakeRAM macro the generated SystemVerilog instantiates, such as
  /// `fakeram45_1024x32`; null for a behavioural memory.
  final String? macroName;

  /// Initial contents, one entry per word from word 0 (simulation, and the
  /// behavioural memory).
  final List<int>? initialWords;

  /// A $readmemh file for the behavioural memory's contents (in place of
  /// [initialWords] in the generated SystemVerilog).
  final String? initFile;

  late final List<int> _words;

  ParticleSram1p({
    required Logic clk,
    required Logic ce,
    required Logic we,
    required Logic addr,
    required Logic wData,
    required Logic wMask,
    required this.depthWords,
    this.macroName,
    this.initialWords,
    this.initFile,
    super.name = 'particle_sram_1p',
  }) : super(definitionName: macroName ?? 'ParticleSram1p_${depthWords}x32') {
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
    clk.posedge.listen((_) {
      final ce = capCe.value;
      if (!ce.isValid || ce.toInt() != 1) return;
      final a = capAddr.value;
      if (!a.isValid) return;
      final i = a.toInt() % depthWords;
      final we = capWe.value;
      if (we.isValid && we.toInt() == 1) {
        final m = capMask.value;
        final d = capWd.value;
        if (m.isValid && d.isValid) {
          final mask = m.toInt();
          _words[i] = (_words[i] & ~mask) | (d.toInt() & mask);
        }
      } else {
        rdOut.put(_words[i]);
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
    final macro = macroName;
    if (macro != null) {
      return '// ---- $p: $macro (FakeRAM black box) ----\n'
          '$macro $p ($conns);';
    }
    final aW = addrIn.width;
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
}
