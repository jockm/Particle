// =============================================================================
// File: hdl/particleman/lib/particleman_dual_clock_ram.dart
// Description: A simple dual-port RAM with a clock for each port, as FPGA
//              block RAM provides: one port writes 32-bit words on its clock,
//              the other reads on its own. It carries frames between the
//              system's clock and the Ethernet PHY's (particleman_mii_mac).
// =============================================================================
//
// Both ports are synchronous: the address (and data) present before a rising
// edge of their clock are taken at that edge; read data appears after it, for
// the next cycle. A read of a word written in the same instant gives either;
// the MAC never does that (it reads only what is committed).

import 'package:rohd/rohd.dart';

class ParticleManDualClockRam extends Module with SystemVerilog {
  Logic get wClk => input('wClk');
  Logic get wEn => input('wEn');
  Logic get wAddr => input('wAddr');
  Logic get wData => input('wData');
  Logic get rClk => input('rClk');
  Logic get rAddr => input('rAddr');
  Logic get rData => output('rData');

  final int depthWords;
  late final List<int> _words;

  ParticleManDualClockRam({
    required Logic wClk,
    required Logic wEn,
    required Logic wAddr,
    required Logic wData,
    required Logic rClk,
    required Logic rAddr,
    required this.depthWords,
    super.name = 'particleman_dual_clock_ram',
  }) {
    final bits = (depthWords - 1).bitLength;
    if (depthWords != 1 << bits) {
      throw ArgumentError('depthWords must be a power of two: $depthWords');
    }
    if (wAddr.width != bits || rAddr.width != bits || wData.width != 32) {
      throw ArgumentError('For $depthWords words the addresses are $bits bits and the data 32');
    }
    addInput('wClk', wClk);
    addInput('wEn', wEn);
    addInput('wAddr', wAddr, width: bits);
    addInput('wData', wData, width: 32);
    addInput('rClk', rClk);
    addInput('rAddr', rAddr, width: bits);
    addOutput('rData', width: 32);
    _buildModel();
  }

  void _buildModel() {
    _words = List<int>.filled(depthWords, 0);
    // The inputs as they were at each port's last edge (see block_ram_tdp.dart:
    // edge listeners run after the Sequential blocks have moved on)
    final capW = Logic(name: 'capW');
    final capWAddr = Logic(name: 'capWAddr', width: input('wAddr').width);
    final capWData = Logic(name: 'capWData', width: 32);
    final capRAddr = Logic(name: 'capRAddr', width: input('rAddr').width);
    Sequential(wClk, [capW < wEn, capWAddr < wAddr, capWData < wData]);
    Sequential(rClk, [capRAddr < rAddr]);
    rData.put(0);
    wClk.posedge.listen((_) {
      final w = capW.value, a = capWAddr.value, d = capWData.value;
      if (w.isValid && w.toInt() == 1 && a.isValid && d.isValid) {
        _words[a.toInt()] = d.toInt();
      }
    });
    rClk.posedge.listen((_) {
      final a = capRAddr.value;
      rData.put(a.isValid ? _words[a.toInt()] : 0);
    });
  }

  @override
  String instantiationVerilog(String instanceType, String instanceName, Map<String, String> ports) {
    final p = instanceName;
    final bits = (depthWords - 1).bitLength;
    return '''
// ---- $p: ParticleManDualClockRam, $depthWords words, a clock for each port ----
logic [31:0] ${p}_mem [0:${depthWords - 1}];
wire ${p}_wClk = ${ports['wClk']};
wire ${p}_rClk = ${ports['rClk']};
wire [${bits - 1}:0] ${p}_wAddr = ${ports['wAddr']};
wire [${bits - 1}:0] ${p}_rAddr = ${ports['rAddr']};
logic [31:0] ${p}_q;
always_ff @(posedge ${p}_wClk)
  if (${ports['wEn']}) ${p}_mem[${p}_wAddr] <= ${ports['wData']};
always_ff @(posedge ${p}_rClk)
  ${p}_q <= ${p}_mem[${p}_rAddr];
assign ${ports['rData']} = ${p}_q;
// ---- end $p ----''';
  }
}
