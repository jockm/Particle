// =============================================================================
// File: hdl/particle/test/fast_tile_test.dart
// Description: Tests ParticleFastTile executing code while MeshRouterXY routes
//              NoC flits concurrently.
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/fast_tile.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

int _enc(int op, int rl, int rr) =>
    ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);

int _pack(int lo16, int hi16) => (lo16 & 0xFFFF) | ((hi16 & 0xFFFF) << 16);

BigInt _flit(int x, int y, int payload) =>
    (BigInt.from(x & 0xF) << 44) |
    (BigInt.from(y & 0xF) << 40) |
    BigInt.from(payload & 0xFFFFFFFF);

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

void main() {
  test('ParticleFastTile runs core program + concurrent XY NoC routing',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final inWV = Logic();
    final inWF = Logic(width: 64);

    final initWords = List<int>.filled(1024, 0);
    initWords[0x40] = _pack(
      _enc(ParticleOpcodes.ldImm4, 6, 1), // R1 = 6
      _enc(ParticleOpcodes.ldImm4, 7, 2), // R2 = 7
    );
    initWords[0x41] = _pack(
      _enc(ParticleOpcodes.mull, 1, 2), // R2 = 42
      _enc(ParticleOpcodes.haltOp, 0, 0),
    );

    final tile = ParticleFastTile(
      clk: clk,
      reset: reset,
      inNValid: Const(0),
      inNFlit: Const(0, width: 64),
      inSValid: Const(0),
      inSFlit: Const(0, width: 64),
      inEValid: Const(0),
      inEFlit: Const(0, width: 64),
      inWValid: inWV,
      inWFlit: inWF,
      inLocalValid: Const(0),
      inLocalFlit: Const(0, width: 64),
      tileX: 2,
      tileY: 3,
      initialWordsImem: initWords,
    );
    await tile.build();
    Simulator.setMaxSimTime(200000);

    final regs = List<int>.filled(16, 0);
    var sawTransit = false;

    Future<void> runTest() async {
      reset.put(1);
      inWV.put(0);
      inWF.put(0);
      await _step(clk);
      await _step(clk);
      reset.put(0);

      var cycles = 0;
      while (tile.halted.value.toInt() == 0 && cycles < 1000) {
        // Inject a transit flit destined for (9, 3) from W -> must exit E.
        if (cycles == 2) {
          inWV.put(1);
          inWF.put(_flit(9, 3, 0xBEEF));
        } else {
          inWV.put(0);
        }
        await _step(clk);
        if (tile.outEValid.value.toInt() == 1 &&
            (tile.outEFlit.value.toBigInt() & BigInt.from(0xFFFFFFFF)) ==
                BigInt.from(0xBEEF)) {
          sawTransit = true;
        }
        if (tile.dbgWbEn.value.toInt() == 1) {
          final rd = tile.dbgWbAddr.value.toInt();
          final val = tile.dbgWbData.value.toInt();
          if (rd != 0) regs[rd] = val;
        }
        cycles++;
      }

      expect(tile.halted.value.toInt(), equals(1));
      expect(regs[2], equals(42));
      expect(sawTransit, isTrue);
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
