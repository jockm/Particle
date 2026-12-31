// =============================================================================
// File: hdl/particle/test/fast_core_smoke_test.dart
// Description: Smoke test running a real Particle program on ParticleFastCore.
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/particle_fast_core.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

int _enc(int op, int rl, int rr) =>
    ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);

int _enc8(int op, int imm8) => ((op & 0xFF) << 8) | (imm8 & 0xFF);

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

class _FastTop extends Module {
  late final ParticleFastCore core;
  _FastTop(Logic clk, Logic reset, Logic imemRData, Logic imemValid)
      : super(name: 'fast_top') {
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
    addOutput('pc', width: 32) <= core.pc;
    addOutput('halted') <= core.halted;
    addOutput('imemAddr', width: 10) <= core.imemAddr;
    addOutput('imemRe') <= core.imemRe;
    addOutput('dbgWbEn') <= core.dbgWbEn;
    addOutput('dbgWbAddr', width: 4) <= core.dbgWbAddr;
    addOutput('dbgWbData', width: 32) <= core.dbgWbData;
  }
}

void main() {
  test('ParticleFastCore executes imm, ALU, shift, and HALT accurately',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final imemRData = Logic(width: 16);
    final imemValid = Logic();
    final top = _FastTop(clk, reset, imemRData, imemValid);
    await top.build();
    Simulator.setMaxSimTime(50000);

    // Program starting at byte address 0x100 (halfword index 0x80).
    final prog = <int, int>{
      0x80: _enc(ParticleOpcodes.ldImm4, 5, 1), // R1 = 5
      0x81: _enc(ParticleOpcodes.ldImm4, 7, 2), // R2 = 7
      0x82: _enc(ParticleOpcodes.add, 1, 2), // R2 = 5 + 7 = 12
      0x83: _enc(ParticleOpcodes.shiftLImm4, 2, 2), // R2 = 12 << 2 = 48
      0x84: _enc(ParticleOpcodes.mullImm4, 3, 2), // R2 = 48 * 3 = 144
      0x85: _enc8(ParticleOpcodes.ldImm8, 0xAB), // R14 = 0xAB
      0x86: _enc(ParticleOpcodes.haltOp, 0, 0), // HALT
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
      while (top.output('halted').value.toInt() == 0 && cycles < 200) {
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

      expect(top.output('halted').value.toInt(), equals(1),
          reason: 'core did not halt in $cycles cycles');
      expect(regs[1], equals(5));
      expect(regs[2], equals(144));
      expect(regs[14], equals(0xAB));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
