// =============================================================================
// File: hdl/parcore/lib/parcore_tcm.dart
// Architecture: Parcore Dual-Port Tightly-Coupled Memory with Preloading
// Framework: Intel ROHD (Dart sdk >= 3.0.0)
// =============================================================================
//
// A core's tightly-coupled memory: ParticleBlockRamTdp (synchronous, two
// 16-bit banks) with its contents placed at [loadOffset] (0x100, the reset
// vector). Port A reads 16-bit halfwords (halfword address); port B reads and
// writes 32-bit words (word address) with byte enables. Read data appears the
// cycle after the address, as the Particle core expects.
//
// Contents at start-up: [initialBytes] in simulation; in the generated
// SystemVerilog, [initFileBank0]/[initFileBank1] ($readmemh, written with
// ParticleBlockRamTdp.bankFiles) when given, otherwise [initialBytes].
//
// With [wideA] port A also gives the halfword after (rDataANext), for a core
// with CpuConfig.enableWideFetch; bank 0's word index then comes from addrA0
// (the core's memPortABank0Addr).

import 'package:particle_rohd/block_ram_tdp.dart';
import 'package:rohd/rohd.dart';

class ParcoreTcm extends Module {
  Logic get clk => input('clk');

  // Port A: 16-bit half-word fetch interface
  Logic get addrA => input('addrA');
  Logic get rDataA => output('rDataA');

  /// The halfword after rDataA's (only with [wideA]).
  Logic get rDataANext => output('rDataANext');

  /// Bank 0's port A word index (only with [wideA]).
  Logic get addrA0 => input('addrA0');

  // Port B: 32-bit word data interface with byte enables
  Logic get addrB => input('addrB');
  Logic get wDataB => input('wDataB');
  Logic get bEnB => input('bEnB');
  Logic get wEnB => input('wEnB');
  Logic get rEnB => input('rEnB');
  Logic get rDataB => output('rDataB');

  final int depthWords;
  final int loadOffset;
  final List<int>? initialBytes;
  final bool wideA;
  late final ParticleBlockRamTdp _ram;

  ParcoreTcm({
    required Logic clk,
    required Logic addrA,
    Logic? addrA0,
    required Logic addrB,
    required Logic wDataB,
    required Logic bEnB,
    required Logic wEnB,
    required Logic rEnB,
    this.depthWords = 4096,
    this.loadOffset = 0x00000100,
    this.initialBytes,
    String? initFileBank0,
    String? initFileBank1,
    this.wideA = false,
    super.name = 'parcore_tcm',
  }) {
    clk = addInput('clk', clk);
    addrA = addInput('addrA', addrA, width: addrA.width);
    addOutput('rDataA', width: 16);
    if (wideA) {
      if (addrA0 == null) throw ArgumentError('wideA needs addrA0');
      addrA0 = addInput('addrA0', addrA0, width: addrA0.width);
      addOutput('rDataANext', width: 16);
    }
    addrB = addInput('addrB', addrB, width: addrB.width);
    wDataB = addInput('wDataB', wDataB, width: 32);
    bEnB = addInput('bEnB', bEnB, width: 4);
    wEnB = addInput('wEnB', wEnB);
    rEnB = addInput('rEnB', rEnB);
    addOutput('rDataB', width: 32);

    _ram = ParticleBlockRamTdp(
      clk: clk,
      addrA: addrA,
      addrA0: wideA ? addrA0 : null,
      addrB: addrB,
      wDataB: wDataB,
      bEnB: bEnB,
      wEnB: wEnB,
      rEnB: rEnB,
      depthWords: depthWords,
      initialBytes: initialBytes,
      loadOffset: loadOffset,
      initFileBank0: initFileBank0,
      initFileBank1: initFileBank1,
      wideA: wideA,
      name: 'ram',
    );
    rDataA <= _ram.rDataA;
    if (wideA) rDataANext <= _ram.rDataANext;
    rDataB <= _ram.rDataB;
  }

  /// Reads a 32-bit word from the simulation model (for tests).
  int readWord(int byteAddr) => _ram.peekWord(byteAddr & ~3);
}
