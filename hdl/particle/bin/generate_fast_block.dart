// =============================================================================
// File: hdl/particle/bin/generate_fast_block.dart
// Description: Emits standalone SystemVerilog for individual ParticleFastCore
//              building blocks so asic_depth.py --budget 1.0 can verify each
//              stage in isolation before core integration (decision 619).
// =============================================================================

import 'dart:io';

import 'package:particle_rohd/fast/d1_decode.dart';
import 'package:particle_rohd/fast/fast_tile.dart';
import 'package:particle_rohd/fast/ks_split32.dart';
import 'package:particle_rohd/fast/l0_icache_2s.dart';
import 'package:particle_rohd/fast/mesh_router.dart';
import 'package:particle_rohd/fast/mul_split64.dart';
import 'package:particle_rohd/fast/particle_fast_core.dart';
import 'package:particle_rohd/fast/particle_fast_top.dart';
import 'package:particle_rohd/ghz/sram_1p.dart';
import 'package:particle_rohd/fast/rf_flat.dart';
import 'package:particle_rohd/fast/shift_split.dart';
import 'package:rohd/rohd.dart';

Future<void> main(List<String> args) async {
  final outDir = args.isNotEmpty ? args[0] : '../../build/asic/fast_blocks';
  Directory(outDir).createSync(recursive: true);

  Logic p(String n, [int w = 1]) => Logic(name: n, width: w);

  final blocks = <(String, Module)>[
    (
      'ks_split32_pipe',
      KsSplit32Pipe(
        clk: p('clk'),
        reset: p('reset'),
        a: p('a', 32),
        b: p('b', 32),
        cin: p('cin'),
      ),
    ),
    (
      'mul_split64',
      MulSplit64(
        clk: p('clk'),
        reset: p('reset'),
        start: p('start'),
        a33: p('a33', 33),
        b33: p('b33', 33),
        wantHigh: p('wantHigh'),
      ),
    ),
    (
      'l0_icache_2s',
      L0Icache2s(
        clk: p('clk'),
        reset: p('reset'),
        reqValid: p('reqValid'),
        reqWe: p('reqWe'),
        reqAddr: p('reqAddr', 10),
        reqWData: p('reqWData', 32),
        reqWMask: p('reqWMask', 32),
        refillValid: p('refillValid'),
        refillAddr: p('refillAddr', 10),
        refillData: p('refillData', 32),
        addrBits: 10,
        words: 64,
      ),
    ),
    (
      'shift_split32_pipe',
      ShiftSplit32Pipe(
        clk: p('clk'),
        reset: p('reset'),
        validIn: p('validIn'),
        data: p('data', 32),
        shamt: p('shamt', 5),
        op: p('op', 3),
      ),
    ),
    (
      'rf_flat16',
      RfFlat16(
        clk: p('clk'),
        reset: p('reset'),
        rsA: p('rsA', 4),
        rsB: p('rsB', 4),
        wrEn: p('wrEn'),
        wrAddr: p('wrAddr', 4),
        wrData: p('wrData', 32),
      ),
    ),
    (
      'mesh_router_xy',
      MeshRouterXY(
        clk: p('clk'),
        reset: p('reset'),
        inLocalValid: p('inLocalValid'),
        inLocalFlit: p('inLocalFlit', 64),
        inNValid: p('inNValid'),
        inNFlit: p('inNFlit', 64),
        inSValid: p('inSValid'),
        inSFlit: p('inSFlit', 64),
        inEValid: p('inEValid'),
        inEFlit: p('inEFlit', 64),
        inWValid: p('inWValid'),
        inWFlit: p('inWFlit', 64),
        tileX: 5,
        tileY: 6,
      ),
    ),
    (
      'd1_decode',
      D1Decode(
        clk: p('clk'),
        reset: p('reset'),
        validIn: p('validIn'),
        hw0: p('hw0', 16),
      ),
    ),
    (
      'particle_fast_core',
      ParticleFastCore(
        clk: p('clk'),
        reset: p('reset'),
        imemRData: p('imemRData', 16),
        imemValid: p('imemValid'),
      ),
    ),
    (
      'particle_fast_top',
      ParticleFastTop(
        clk: p('clk'),
        reset: p('reset'),
        sramDiv: 4,
        l0Words: 64,
        depthWords: 1024,
        addrBits: 10,
        macro: ParticleSramMacro.forPlatform('ihp-sg13g2'),
      ),
    ),
    (
      'particle_fast_tile',
      ParticleFastTile(
        clk: p('clk'),
        reset: p('reset'),
        inNValid: p('inNValid'),
        inNFlit: p('inNFlit', 64),
        inSValid: p('inSValid'),
        inSFlit: p('inSFlit', 64),
        inEValid: p('inEValid'),
        inEFlit: p('inEFlit', 64),
        inWValid: p('inWValid'),
        inWFlit: p('inWFlit', 64),
        inLocalValid: p('inLocalValid'),
        inLocalFlit: p('inLocalFlit', 64),
        tileX: 2,
        tileY: 3,
        macro: ParticleSramMacro.forPlatform('ihp-sg13g2'),
      ),
    ),
    (
      'particle_fast_tile_nangate45',
      ParticleFastTile(
        clk: p('clk'),
        reset: p('reset'),
        inNValid: p('inNValid'),
        inNFlit: p('inNFlit', 64),
        inSValid: p('inSValid'),
        inSFlit: p('inSFlit', 64),
        inEValid: p('inEValid'),
        inEFlit: p('inEFlit', 64),
        inWValid: p('inWValid'),
        inWFlit: p('inWFlit', 64),
        inLocalValid: p('inLocalValid'),
        inLocalFlit: p('inLocalFlit', 64),
        tileX: 2,
        tileY: 3,
        macro: ParticleSramMacro.forPlatform('nangate45'),
      ),
    ),
  ];

  for (final (name, mod) in blocks) {
    await mod.build();
    final path = '$outDir/$name.sv';
    File(path).writeAsStringSync(mod.dumpSystemVerilog());
    stdout.writeln('==> wrote $path (${mod.definitionName})');
  }
}
