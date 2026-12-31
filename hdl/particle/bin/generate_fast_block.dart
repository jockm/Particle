// =============================================================================
// File: hdl/particle/bin/generate_fast_block.dart
// Description: Emits standalone SystemVerilog for individual ParticleFastCore
//              building blocks so asic_depth.py --budget 1.0 can verify each
//              stage in isolation before core integration (decision 619).
// =============================================================================

import 'dart:io';

import 'package:particle_rohd/fast/ks_split32.dart';
import 'package:particle_rohd/fast/l0_icache_2s.dart';
import 'package:particle_rohd/fast/mul_split64.dart';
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
  ];

  for (final (name, mod) in blocks) {
    await mod.build();
    final path = '$outDir/$name.sv';
    File(path).writeAsStringSync(mod.dumpSystemVerilog());
    stdout.writeln('==> wrote $path (${mod.definitionName})');
  }
}
