// =============================================================================
// File: hdl/particle/test/fast_core_ctrl_test.dart
// Description: Tests JMP, RJUMP, SEXT8, SEXT16, REV32, and BSET/BCLR/BINV/BGET.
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

class _FastCtrlTop extends Module {
  late final ParticleFastCore core;
  _FastCtrlTop(Logic clk, Logic reset, Logic imemRData, Logic imemValid)
      : super(name: 'fast_ctrl_top') {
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
  test('ParticleFastCore executes JMP, RJUMP, SEXT, REV32, and bit ops',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final imemRData = Logic(width: 16);
    final imemValid = Logic();
    final top = _FastCtrlTop(clk, reset, imemRData, imemValid);
    await top.build();
    Simulator.setMaxSimTime(100000);

    // Halfword program starting at byte 0x100 (halfword 0x80).
    final prog = <int, int>{
      0x80: _enc(ParticleOpcodes.ldi, 0, 1), // R1 = 0x000E halfwords (+0x1C bytes from 0x104 -> 0x120)
      0x81: 0x000E,
      0x82: _enc(ParticleOpcodes.rjump, 14, 1), // R14 = 0x106, PC = 0x104 + 0x1C = 0x120 (0x90)
      0x83: _enc(ParticleOpcodes.ldImm4, 9, 9), // skipped!
      // Subroutine at byte 0x120 (halfword 0x90)
      0x90: _enc(ParticleOpcodes.ldi, 0, 2), // R2 = 0x0080
      0x91: 0x0080,
      0x92: _enc(ParticleOpcodes.sext8, 0, 2), // R2 = 0xFFFFFF80
      0x93: _enc(ParticleOpcodes.ldi, 0, 3), // R3 = 0x8001
      0x94: 0x8001,
      0x95: _enc(ParticleOpcodes.sext16, 0, 3), // R3 = 0xFFFF8001
      0x96: _enc(ParticleOpcodes.ldi, 0, 4), // R4 = 0x1234
      0x97: 0x1234,
      0x98: _enc(ParticleOpcodes.rev32, 0, 4), // R4 = 0x34120000
      0x99: _enc(ParticleOpcodes.ldImm4, 0, 5), // R5 = 0
      0x9A: _enc(ParticleOpcodes.bsetImm4, 3, 5), // R5 = 0x8
      0x9B: _enc(ParticleOpcodes.binvImm4, 0, 5), // R5 = 0x9
      0x9C: _enc(ParticleOpcodes.bclrImm4, 3, 5), // R5 = 0x1
      0x9D: _enc(ParticleOpcodes.bgetImm4, 0, 5), // R5 = 1
      0x9E: _enc(ParticleOpcodes.jmp, 0, 14), // return to 0x106 (0x83) -> wait, use 0x13E
      0x9F: _enc(ParticleOpcodes.haltOp, 0, 0),
    };
    // Make R14 return jump to HALT at 0x140 (halfword 0xA0) via JMP
    prog[0x82] = _enc(ParticleOpcodes.rjump, 14, 1); // R14 = 0x106 (0x83)
    prog[0x83] = _enc(ParticleOpcodes.haltOp, 0, 0); // target of JMP R14!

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
      while (top.output('halted').value.toInt() == 0 && cycles < 600) {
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
      expect(regs[14], equals(0x106));
      expect(regs[2], equals(0xFFFFFF80));
      expect(regs[3], equals(0xFFFF8001));
      expect(regs[4], equals(0x34120000));
      expect(regs[5], equals(1));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
