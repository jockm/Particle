// =============================================================================
// File: hdl/particle/test/fast_core_mem_test.dart
// Description: Tests LD32/ST32, LD16/ST16, and LD8/ST8 on ParticleFastCore.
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

class _FastMemTop extends Module {
  late final ParticleFastCore core;
  _FastMemTop(Logic clk, Logic reset, Logic imemRData, Logic imemValid,
      Logic dmemRData, Logic dmemValid)
      : super(name: 'fast_mem_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    imemRData = addInput('imemRData', imemRData, width: 16);
    imemValid = addInput('imemValid', imemValid);
    dmemRData = addInput('dmemRData', dmemRData, width: 32);
    dmemValid = addInput('dmemValid', dmemValid);
    core = ParticleFastCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      imemValid: imemValid,
      dmemRData: dmemRData,
      dmemValid: dmemValid,
    );
    addOutput('halted') <= core.halted;
    addOutput('imemAddr', width: 10) <= core.imemAddr;
    addOutput('imemRe') <= core.imemRe;
    addOutput('dmemAddr', width: 10) <= core.dmemAddr;
    addOutput('dmemRe') <= core.dmemRe;
    addOutput('dmemWe') <= core.dmemWe;
    addOutput('dmemWData', width: 32) <= core.dmemWData;
    addOutput('dmemWMask', width: 32) <= core.dmemWMask;
    addOutput('dbgWbEn') <= core.dbgWbEn;
    addOutput('dbgWbAddr', width: 4) <= core.dbgWbAddr;
    addOutput('dbgWbData', width: 32) <= core.dbgWbData;
  }
}

void main() {
  test('ParticleFastCore executes ST32/LD32, ST16/LD16, and ST8/LD8', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final imemRData = Logic(width: 16);
    final imemValid = Logic();
    final dmemRData = Logic(width: 32);
    final dmemValid = Logic();
    final top =
        _FastMemTop(clk, reset, imemRData, imemValid, dmemRData, dmemValid);
    await top.build();
    Simulator.setMaxSimTime(100000);

    // Program at byte 0x100 (halfword 0x80).
    final prog = <int, int>{
      0x80: _enc(ParticleOpcodes.ldi, 0, 1), // R1 = 0x0040 (base word 0x10)
      0x81: 0x0040,
      0x82: _enc(ParticleOpcodes.ldi, 0, 2), // R2 = 0x1234
      0x83: 0x1234,
      0x84: _enc(ParticleOpcodes.shiftLImm4, 8, 2), // R2 = 0x123400
      0x85: _enc(ParticleOpcodes.addImm4, 0x56, 2), // (ignored low nibble=6)
      0x86: _enc(ParticleOpcodes.st32, 1, 2), // mem[0x40] = R2
      0x87: _enc(ParticleOpcodes.ld32, 1, 3), // R3 = mem[0x40]
      0x88: _enc(ParticleOpcodes.ldi, 0, 4), // R4 = 0x0042 (halfword lane 1)
      0x89: 0x0042,
      0x8A: _enc(ParticleOpcodes.ldi, 0, 5), // R5 = 0xABCD
      0x8B: 0xABCD,
      0x8C: _enc(ParticleOpcodes.st16, 4, 5), // mem[0x42..0x43] = 0xABCD
      0x8D: _enc(ParticleOpcodes.ld16, 4, 6), // R6 = 0xABCD
      0x8E: _enc(ParticleOpcodes.ldi, 0, 7), // R7 = 0x0041 (byte lane 1)
      0x8F: 0x0041,
      0x90: _enc(ParticleOpcodes.ldImm4, 0xA, 8), // R8 = 0x0A
      0x91: _enc(ParticleOpcodes.st8, 7, 8), // mem[0x41] = 0x0A
      0x92: _enc(ParticleOpcodes.ld8, 7, 9), // R9 = 0x0A
      0x93: _enc(ParticleOpcodes.ld32, 1, 10), // R10 = merged word
      0x94: _enc(ParticleOpcodes.haltOp, 0, 0),
    };

    final dmem = List<int>.filled(1024, 0);
    final regs = List<int>.filled(16, 0);

    Future<void> runTest() async {
      reset.put(1);
      imemRData.put(0);
      imemValid.put(0);
      dmemRData.put(0);
      dmemValid.put(0);
      await _step(clk);
      reset.put(0);

      var cycles = 0;
      var pendingIRe = 0;
      var pendingIAddr = 0;
      var pendingDRe = 0;
      var pendingDAddr = 0;
      while (top.output('halted').value.toInt() == 0 && cycles < 600) {
        if (pendingIRe == 1) {
          imemRData.put(prog[pendingIAddr] ?? 0);
          imemValid.put(1);
        } else {
          imemValid.put(0);
        }
        if (pendingDRe == 1) {
          dmemRData.put(dmem[pendingDAddr]);
          dmemValid.put(1);
        } else {
          dmemValid.put(0);
        }
        pendingIRe = top.output('imemRe').value.toInt();
        pendingIAddr = top.output('imemAddr').value.toInt();
        pendingDRe = top.output('dmemRe').value.toInt();
        pendingDAddr = top.output('dmemAddr').value.toInt();
        final dWe = top.output('dmemWe').value.toInt();
        if (dWe == 1) {
          final w = top.output('dmemAddr').value.toInt();
          final d = top.output('dmemWData').value.toInt();
          final m = top.output('dmemWMask').value.toInt();
          dmem[w] = (dmem[w] & (~m & 0xFFFFFFFF)) | (d & m);
        }
        await _step(clk);
        if (top.output('dbgWbEn').value.toInt() == 1) {
          final rd = top.output('dbgWbAddr').value.toInt();
          final val = top.output('dbgWbData').value.toInt();
          if (rd != 0) regs[rd] = val;
        }
        cycles++;
      }

      expect(top.output('halted').value.toInt(), equals(1));
      expect(regs[3], equals(0x123406)); // 0x123400 + 6
      expect(regs[6], equals(0xABCD));
      expect(regs[9], equals(0x0A));
      expect(regs[10], equals(0xABCD0A06)); // merged word!
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
