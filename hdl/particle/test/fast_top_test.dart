// =============================================================================
// File: hdl/particle/test/fast_top_test.dart
// Description: End-to-end test for ParticleFastTop: runs a real looping
//              program through L0Icache2s (64-word, 4-banked) +
//              ParticleSramDivClock (sramDiv=4) + ParticleMulticycleSram +
//              ParticleSram1p, verifying L0 hits and ST32/LD32.
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/particle_fast_top.dart';
import 'package:particle_rohd/ghz/sram_1p.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

int _enc(int op, int rl, int rr) =>
    ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);

int _pack(int lo16, int hi16) => (lo16 & 0xFFFF) | ((hi16 & 0xFFFF) << 16);

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

void main() {
  test('ParticleFastTop runs loop via L0Icache2s + sramDiv=4 + ST32/LD32',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();

    // Halfword program starting at byte 0x100 (halfword 0x80, word 0x40).
    final halfs = <int>[
      _enc(ParticleOpcodes.ldImm4, 4, 7), // 0x80: R7 = 4
      _enc(ParticleOpcodes.ldImm4, 0, 6), // 0x81: R6 = 0
      _enc(ParticleOpcodes.add, 7, 6), // 0x82: R6 += R7
      _enc(ParticleOpcodes.subImm4, 1, 7), // 0x83: R7 -= 1
      _enc(ParticleOpcodes.bbraPR, 2, 7), // 0x84: if R7 > 0 goto 0x82
      _enc(ParticleOpcodes.ldi, 0, 1), // 0x85: R1 = 0x0040
      0x0040, // 0x86
      _enc(ParticleOpcodes.st32, 1, 6), // 0x87: dmem[0x40] = R6 (10)
      _enc(ParticleOpcodes.ld32, 1, 8), // 0x88: R8 = dmem[0x40] (10)
      _enc(ParticleOpcodes.haltOp, 0, 0), // 0x89: HALT
    ];
    final initWords = List<int>.filled(1024, 0);
    for (var i = 0; i < halfs.length; i += 2) {
      final lo = halfs[i];
      final hi = (i + 1 < halfs.length) ? halfs[i + 1] : 0;
      initWords[0x40 + (i ~/ 2)] = _pack(lo, hi);
    }

    final top = ParticleFastTop(
      clk: clk,
      reset: reset,
      sramDiv: 4,
      l0Words: 64,
      depthWords: 1024,
      addrBits: 10,
      initialWordsImem: initWords,
    );
    await top.build();
    Simulator.setMaxSimTime(200000);

    final regs = List<int>.filled(16, 0);
    var l0Hits = 0;

    Future<void> runTest() async {
      reset.put(1);
      await _step(clk);
      await _step(clk);
      reset.put(0);

      var cycles = 0;
      while (top.halted.value.toInt() == 0 && cycles < 1500) {
        await _step(clk);
        if (top.dbgL0Hit.value.toInt() == 1) l0Hits++;
        if (top.dbgWbEn.value.toInt() == 1) {
          final rd = top.dbgWbAddr.value.toInt();
          final val = top.dbgWbData.value.toInt();
          if (rd != 0) regs[rd] = val;
        }
        cycles++;
      }

      expect(top.halted.value.toInt(), equals(1),
          reason: 'ParticleFastTop did not halt in $cycles cycles');
      expect(regs[6], equals(10));
      expect(regs[8], equals(10));
      expect(l0Hits, greaterThan(0), reason: 'expected L0 hits during loop');
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
