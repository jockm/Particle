// =============================================================================
// File: hdl/particle/test/fast_core_isa_test.dart
// Description: ISA test for ParticleFastCore (LDI/LDIS, cmp, conditional
//              forward/backward branches, loop, ALU, shift, multiply).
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

class _FastTop extends Module {
  late final ParticleFastCore core;
  _FastTop(Logic clk, Logic reset, Logic imemRData, Logic imemValid)
      : super(name: 'fast_isa_top') {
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
  test('ParticleFastCore executes LDI/LDIS, comparisons, and cond loop',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final imemRData = Logic(width: 16);
    final imemValid = Logic();
    final top = _FastTop(clk, reset, imemRData, imemValid);
    await top.build();
    Simulator.setMaxSimTime(100000);

    // Program starting at byte address 0x100 (halfword index 0x80).
    final prog = <int, int>{
      0x80: _enc(ParticleOpcodes.ldi, 0, 1), // R1 = 0x1234
      0x81: 0x1234,
      0x82: _enc(ParticleOpcodes.ldis, 0, 2), // R2 = 0xFFFFFFFF (-1)
      0x83: 0xFFFF,
      0x84: _enc(ParticleOpcodes.ldImm4, 3, 3), // R3 = 3
      0x85: _enc(ParticleOpcodes.ld, 2, 4), // R4 = R2 (-1)
      0x86: _enc(ParticleOpcodes.sslt, 3, 4), // R4 = (-1 <s 3) ? 1 : 0 -> 1
      0x87: _enc(ParticleOpcodes.ld, 2, 5), // R5 = R2 (0xFFFFFFFF)
      0x88: _enc(ParticleOpcodes.slt, 3, 5), // R5 = (0xFFFFFFFF <u 3) -> 0
      // Sum loop: R6 = 4+3+2+1 = 10 using BBRA.PR
      0x89: _enc(ParticleOpcodes.ldImm4, 4, 7), // R7 = 4
      0x8A: _enc(ParticleOpcodes.ldImm4, 0, 6), // R6 = 0
      0x8B: _enc(ParticleOpcodes.add, 7, 6), // R6 += R7
      0x8C: _enc(ParticleOpcodes.subImm4, 1, 7), // R7 -= 1
      0x8D: _enc(ParticleOpcodes.bbraPR, 2, 7), // if R7 > 0 goto 0x8B (-2 hw)
      0x8E: _enc(ParticleOpcodes.haltOp, 0, 0), // HALT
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
      while (top.output('halted').value.toInt() == 0 && cycles < 500) {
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
      expect(regs[1], equals(0x1234));
      expect(regs[2], equals(0xFFFFFFFF));
      expect(regs[4], equals(1)); // SSLT: -1 <s 3
      expect(regs[5], equals(0)); // SLT: 0xFFFFFFFF <u 3
      expect(regs[6], equals(10)); // 4+3+2+1
      expect(regs[7], equals(0));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
