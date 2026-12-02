// =============================================================================
// File: hdl/particle/lib/ghz/sram_2p.dart
// Architecture: Particle 32-bit RISC
// Description: ParticleSram1p with a second port: a behavioural memory for
//              ParticleGhzCore in Parcore (567), where the conductor loads
//              and reads a core's memory through port B while the core is
//              held. For Verilator and simulation, not for the ASIC.
// =============================================================================
//
// Port A is ParticleSram1p's (the core's): ce, we, the word address, data,
// a bit mask; the data comes out the cycle after a read. Port B is the
// conductor's, as ParcoreTcm's port B: the word address, data, byte enables,
// write and read enables; its data too comes the cycle after. One port at a
// time writes (the conductor only while the core is held).
//
// [initFile] ($readmemh, one 32-bit word a line from word 0) gives the
// generated memory its contents without regenerating it; [initialWords]
// gives the Dart model's.

import 'package:rohd/rohd.dart';

class ParticleSram2p extends Module with SystemVerilog {
  Logic get rdOut => output('rd_out');
  Logic get rdB => output('rd_b');

  final int depthWords;
  final List<int>? initialWords;
  final String? initFile;
  late final List<int> _words;

  ParticleSram2p({
    required Logic clk,
    required Logic ce,
    required Logic we,
    required Logic addr,
    required Logic wData,
    required Logic wMask,
    required Logic addrB,
    required Logic wDataB,
    required Logic bEnB,
    required Logic wEnB,
    required Logic rEnB,
    required this.depthWords,
    this.initialWords,
    this.initFile,
    super.name = 'particle_sram_2p',
  }) : super(definitionName: 'ParticleSram2p_${depthWords}x32') {
    final addrBits = (depthWords - 1).bitLength;
    if (depthWords != 1 << addrBits) {
      throw ArgumentError('depthWords must be a power of two: $depthWords');
    }
    addInput('clk', clk);
    addInput('ce_in', ce);
    addInput('we_in', we);
    addInput('addr_in', addr, width: addrBits);
    addInput('wd_in', wData, width: 32);
    addInput('w_mask_in', wMask, width: 32);
    addInput('addr_b', addrB, width: addrBits);
    addInput('wd_b', wDataB, width: 32);
    addInput('ben_b', bEnB, width: 4);
    addInput('wen_b', wEnB);
    addInput('ren_b', rEnB);
    addOutput('rd_out', width: 32);
    addOutput('rd_b', width: 32);
    _buildModel();
  }

  /// The word at index [i] (simulation).
  int peekWord(int i) => _words[i % depthWords];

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
    final names = [
      'ce_in', 'we_in', 'addr_in', 'wd_in', 'w_mask_in',
      'addr_b', 'wd_b', 'ben_b', 'wen_b', 'ren_b',
    ];
    final cap = {
      for (final n in names)
        n: Logic(name: 'cap_$n', width: input(n).width),
    };
    Sequential(input('clk'), [for (final n in names) cap[n]! < input(n)]);
    rdOut.put(0);
    rdB.put(0);
    int? v(String n) {
      final x = cap[n]!.value;
      return x.isValid ? x.toInt() : null;
    }

    clk() => input('clk');
    clk().posedge.listen((_) {
      if (v('ce_in') == 1 && v('addr_in') != null) {
        final i = v('addr_in')! % depthWords;
        if (v('we_in') == 1) {
          final m = v('w_mask_in'), d = v('wd_in');
          if (m != null && d != null) {
            _words[i] = (_words[i] & ~m) | (d & m);
          }
        } else {
          rdOut.put(_words[i]);
        }
      }
      if (v('addr_b') != null) {
        final i = v('addr_b')! % depthWords;
        if (v('wen_b') == 1) {
          final be = v('ben_b') ?? 0, d = v('wd_b') ?? 0;
          var m = 0;
          for (var b = 0; b < 4; b++) {
            if (be & (1 << b) != 0) m |= 0xFF << (8 * b);
          }
          _words[i] = (_words[i] & ~m) | (d & m);
        }
        if (v('ren_b') == 1) rdB.put(_words[i]);
      }
    });
  }

  @override
  String instantiationVerilog(
      String instanceType, String instanceName, Map<String, String> ports) {
    final p = instanceName;
    final aW = input('addr_in').width;
    final init = StringBuffer();
    if (initFile != null) {
      init.writeln('initial \$readmemh("$initFile", ${p}_mem);');
    } else if (initialWords != null) {
      init.writeln('initial begin');
      final words = initialWords!;
      for (var i = 0; i < words.length && i < depthWords; i++) {
        if (words[i] != 0) {
          init.writeln("  ${p}_mem[$i] = 32'h${words[i].toRadixString(16).padLeft(8, '0')};");
        }
      }
      init.writeln('end');
    }
    String q(String n) => ports[n]!;
    return '''
// ---- $p: ParticleSram2p, $depthWords x 32: the core's port and the conductor's ----
logic [31:0] ${p}_mem [0:${depthWords - 1}];
logic [31:0] ${p}_rd;
logic [31:0] ${p}_rdb;
$init
wire [${aW - 1}:0] ${p}_addr = ${q('addr_in')};
wire [${aW - 1}:0] ${p}_addrb = ${q('addr_b')};
wire [31:0] ${p}_mb = {{8{${q('ben_b')}[3]}}, {8{${q('ben_b')}[2]}}, {8{${q('ben_b')}[1]}}, {8{${q('ben_b')}[0]}}};
always_ff @(posedge ${q('clk')}) begin
  if (${q('ce_in')}) begin
    if (${q('we_in')})
      ${p}_mem[${p}_addr] <= (${p}_mem[${p}_addr] & ~${q('w_mask_in')}) | (${q('wd_in')} & ${q('w_mask_in')});
    else
      ${p}_rd <= ${p}_mem[${p}_addr];
  end
  if (${q('wen_b')})
    ${p}_mem[${p}_addrb] <= (${p}_mem[${p}_addrb] & ~${p}_mb) | (${q('wd_b')} & ${p}_mb);
  if (${q('ren_b')})
    ${p}_rdb <= ${p}_mem[${p}_addrb];
end
assign ${q('rd_out')} = ${p}_rd;
assign ${q('rd_b')} = ${p}_rdb;''';
  }

  /// A $readmemh file of [bytes] loaded at byte [loadOffset] of a memory of
  /// [depthWords] words.
  static String hexFile(List<int> bytes, {int loadOffset = 0, required int depthWords}) {
    final words = List<int>.filled(depthWords, 0);
    for (var i = 0; i < bytes.length; i++) {
      final a = loadOffset + i;
      if (a >> 2 >= depthWords) break;
      words[a >> 2] |= (bytes[i] & 0xFF) << ((a & 3) * 8);
    }
    return [for (final w in words) w.toRadixString(16).padLeft(8, '0')].join('\n');
  }
}
