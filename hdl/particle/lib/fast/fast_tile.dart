// =============================================================================
// File: hdl/particle/lib/fast/fast_tile.dart
// Description: Phase 4 tile combining ParticleFastTop (core + 64w 4-banked L0
//              + sramDiv=4 + SRAM macros) with the pipelined 2D XY mesh NoC
//              router (MeshRouterXY, 0.855 ns).
// =============================================================================
//
// Designed to tile seamlessly into:
//   * 16x16 = 256 cores per die (a node)
//   * 256 nodes per package (a cluster) and beyond
//   * Multiple Parcore RISC-V-emulating groups on a die
// All N/S/E/W inter-tile ports are pure flip-flop outputs (zero combinational
// wires cross tile boundaries).

import 'package:rohd/rohd.dart';

import '../ghz/sram_1p.dart';
import 'mesh_router.dart';
import 'particle_fast_top.dart';

class ParticleFastTile extends Module {
  final int tileX;
  final int tileY;
  final int flitWidth;

  // Core status/debug
  Logic get halted => output('halted');
  Logic get retireValid => output('retireValid');
  Logic get dbgWbEn => output('dbgWbEn');
  Logic get dbgWbAddr => output('dbgWbAddr');
  Logic get dbgWbData => output('dbgWbData');

  // Registered inter-tile NoC outputs
  Logic get outNValid => output('outNValid');
  Logic get outNFlit => output('outNFlit');
  Logic get outSValid => output('outSValid');
  Logic get outSFlit => output('outSFlit');
  Logic get outEValid => output('outEValid');
  Logic get outEFlit => output('outEFlit');
  Logic get outWValid => output('outWValid');
  Logic get outWFlit => output('outWFlit');

  // Local NoC ejection port (to NI / FIFO bridge)
  Logic get outLocalValid => output('outLocalValid');
  Logic get outLocalFlit => output('outLocalFlit');

  ParticleFastTile({
    required Logic clk,
    required Logic reset,
    required Logic inNValid,
    required Logic inNFlit,
    required Logic inSValid,
    required Logic inSFlit,
    required Logic inEValid,
    required Logic inEFlit,
    required Logic inWValid,
    required Logic inWFlit,
    required Logic inLocalValid,
    required Logic inLocalFlit,
    required this.tileX,
    required this.tileY,
    this.flitWidth = 64,
    int sramDiv = 4,
    int l0Words = 64,
    int depthWords = 1024,
    int addrBits = 10,
    ParticleSramMacro? macro,
    List<int>? initialWordsImem,
    super.name = 'particle_fast_tile',
  }) : super(definitionName: 'ParticleFastTile_x${tileX}_y${tileY}') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    inNValid = addInput('inNValid', inNValid);
    inNFlit = addInput('inNFlit', inNFlit, width: flitWidth);
    inSValid = addInput('inSValid', inSValid);
    inSFlit = addInput('inSFlit', inSFlit, width: flitWidth);
    inEValid = addInput('inEValid', inEValid);
    inEFlit = addInput('inEFlit', inEFlit, width: flitWidth);
    inWValid = addInput('inWValid', inWValid);
    inWFlit = addInput('inWFlit', inWFlit, width: flitWidth);
    inLocalValid = addInput('inLocalValid', inLocalValid);
    inLocalFlit = addInput('inLocalFlit', inLocalFlit, width: flitWidth);

    final top = ParticleFastTop(
      clk: clk,
      reset: reset,
      sramDiv: sramDiv,
      l0Words: l0Words,
      depthWords: depthWords,
      addrBits: addrBits,
      macro: macro,
      initialWordsImem: initialWordsImem,
      name: 'fast_top',
    );

    final router = MeshRouterXY(
      clk: clk,
      reset: reset,
      inLocalValid: inLocalValid,
      inLocalFlit: inLocalFlit,
      inNValid: inNValid,
      inNFlit: inNFlit,
      inSValid: inSValid,
      inSFlit: inSFlit,
      inEValid: inEValid,
      inEFlit: inEFlit,
      inWValid: inWValid,
      inWFlit: inWFlit,
      tileX: tileX,
      tileY: tileY,
      flitWidth: flitWidth,
      name: 'noc_router',
    );

    addOutput('halted') <= top.halted;
    addOutput('retireValid') <= top.retireValid;
    addOutput('dbgWbEn') <= top.dbgWbEn;
    addOutput('dbgWbAddr', width: 4) <= top.dbgWbAddr;
    addOutput('dbgWbData', width: 32) <= top.dbgWbData;

    addOutput('outNValid') <= router.outNValid;
    addOutput('outNFlit', width: flitWidth) <= router.outNFlit;
    addOutput('outSValid') <= router.outSValid;
    addOutput('outSFlit', width: flitWidth) <= router.outSFlit;
    addOutput('outEValid') <= router.outEValid;
    addOutput('outEFlit', width: flitWidth) <= router.outEFlit;
    addOutput('outWValid') <= router.outWValid;
    addOutput('outWFlit', width: flitWidth) <= router.outWFlit;
    addOutput('outLocalValid') <= router.outLocalValid;
    addOutput('outLocalFlit', width: flitWidth) <= router.outLocalFlit;
  }
}
