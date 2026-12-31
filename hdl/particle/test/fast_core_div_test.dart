// =============================================================================
// File: hdl/particle/test/fast_core_div_test.dart
// Description: Tests DIV, MOD, SDIV, SMOD (+ .I4) on ParticleFastCore.
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/particle_fast_core.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

int _enc(int op, int rl, int rr) =>
    ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

class _FastDivTop extends Module {
  late final ParticleFastCore core;
  _FastDivTop(Logic clk, Logic reset, Logic imemRData, Logic imemValid)
      : super(name: 'fast_div_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    imemRData = addInput('imemRData', imemRData, width: 16);
    imemValid = addInput('imemValid', imemValid);
    core = ParticleFastCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      imemValid: imemValid,
    );
    addOutput('halted') <= core.halted;
    addOutput('imemAddr', width: 10) <= core.imemAddr;
    addOutput('imemRe') <= core.imemRe;
    addOutput('dbgWbEn') <= core.dbgWbEn;
    addOutput('dbgWbAddr', width: 4) <= core.dbgWbAddr;
    addOutput('dbgWbData', width: 32) <= core.dbgWbData;
  }
}

void main() {
  test('ParticleFastCore executes DIV, MOD, SDIV, SMOD (+ .I4)', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final imemRData = Logic(width: 16);
    final imemValid = Logic();
    final top = _FastDivTop(clk, reset, imemRData, imemValid);
    await top.build();
    Simulator.setMaxSimTime(100000);

    final prog = <int, int>{
      0x80: _enc(ParticleOpcodes.ldi, 0, 1), // R1 = 100
      0x81: 100,
      0x82: _enc(ParticleOpcodes.ldImm4, 7, 2), // R2 = 7
      0x83: _enc(ParticleOpcodes.ld, 1, 3), // R3 = 100
      0x84: _enc(ParticleOpcodes.div, 2, 3), // R3 = 100 / 7 = 14
      0x85: _enc(ParticleOpcodes.ld, 1, 4), // R4 = 100
      0x86: _enc(ParticleOpcodes.mod, 2, 4), // R4 = 100 % 7 = 2
      0x87: _enc(ParticleOpcodes.ldis, 0, 5), // R5 = -100
      0x88: (-100) & 0xFFFF,
      0x89: _enc(ParticleOpcodes.sdivImm4, 7, 5), // R5 = -100 /s 7 = -14
      0x8A: _enc(ParticleOpcodes.ldis, 0, 6), // R6 = -100
      0x8B: (-100) & 0xFFFF,
      0x8C: _enc(ParticleOpcodes.smodImm4, 7, 6), // R6 = -100 %s 7 = -2
      0x8D: _enc(ParticleOpcodes.haltOp, 0, 0),
    };

    final regs = List<int>.filled(16, 0);

    Future<void> runTest() async {
      reset.put(1);
      imemRData.put(0);
      imemValid.put(0);
      await _step(clk);
      reset.put(0);

      var cycles = 0;
      var pendingRe = 0;
      var pendingAddr = 0;
      while (top.output('halted').value.toInt() == 0 && cycles < 1000) {
        if (pendingRe == 1) {
          imemRData.put(prog[pendingAddr] ?? 0);
          imemValid.put(1);
        } else {
          imemValid.put(0);
        }
        pendingRe = top.output('imemRe').value.toInt();
        pendingAddr = top.output('imemAddr').value.toInt();
        await _step(clk);
        if (top.output('dbgWbEn').value.toInt() == 1) {
          final rd = top.output('dbgWbAddr').value.toInt();
          final val = top.output('dbgWbData').value.toInt();
          if (rd != 0) regs[rd] = val;
        }
        cycles++;
      }

      expect(top.output('halted').value.toInt(), equals(1));
      expect(regs[3], equals(14));
      expect(regs[4], equals(2));
      expect(regs[5], equals((-14) & 0xFFFFFFFF));
      expect(regs[6], equals((-2) & 0xFFFFFFFF));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
