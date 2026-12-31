// =============================================================================
// File: hdl/particle/test/deep_sram_div_test.dart
// Description: End-to-end differential ISA checks for ParticleDeepCore with
//              decoupled sramDiv=4, coherent 16-word L0 instruction buffer,
//              BTB-16, and return stack (Big Swing 1, road_to_ghz.md row 43).
// =============================================================================

import 'dart:io';

import 'package:test/test.dart';

import 'ghz_isa_diff_test.dart' show compareGhz;

void main() {
  final work = Directory.systemTemp.createTempSync('particle_deep_sdiv_');
  const tests = [
    '00_smoke.asm',
    '01_alu.asm',
    '04_mem_modes.asm',
    '05_branches.asm',
    '07_traps.asm',
    '09_fifo.asm',
    '20_pipeline.asm',
  ];
  for (final name in tests) {
    test('deep core sramDiv=4 BTB-16+RAS: $name', () async {
      final diffs = await compareGhz(
        File('test/isa/$name'),
        work,
        full: true,
        readCycles: 3,
        btbEntries: 16,
        sramCycles: 1,
        sramDiv: 4,
        deep: true,
      );
      expect(diffs, isEmpty, reason: diffs.join('\n'));
    });
  }
}
