// =============================================================================
// File: hdl/particle/test/fast_d1_test.dart
// Description: Unit tests for D1Decode (ParticleFastCore registered D1 stage).
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/d1_decode.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

class _D1Top extends Module {
  late final D1Decode dut;
  _D1Top(Logic clk, Logic reset, Logic v, Logic hw0) : super(name: 'd1_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    v = addInput('v', v);
    hw0 = addInput('hw0', hw0, width: 16);
    dut = D1Decode(clk: clk, reset: reset, validIn: v, hw0: hw0);
    addOutput('validOut') <= dut.validOut;
    addOutput('opClass', width: 4) <= dut.opClass;
    addOutput('isTwoWord') <= dut.isTwoWord;
    addOutput('isWrite') <= dut.isWrite;
    addOutput('isBranch') <= dut.isBranch;
    addOutput('isMem') <= dut.isMem;
    addOutput('memSize', width: 2) <= dut.memSize;
    addOutput('rsA', width: 4) <= dut.rsA;
    addOutput('rsB', width: 4) <= dut.rsB;
    addOutput('rd', width: 4) <= dut.rd;
  }
}

int _enc(int op, int rl, int rr) => ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);

void main() {
  test('D1Decode classifies Particle opcodes and 2-word forms in 1 cycle',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final v = Logic();
    final hw0 = Logic(width: 16);
    final top = _D1Top(clk, reset, v, hw0);
    await top.build();
    Simulator.setMaxSimTime(10000);

    Future<void> runTest() async {
      reset.put(1);
      v.put(0);
      hw0.put(0);
      await _step(clk);
      reset.put(0);

      final cases = <(int, int, int, int, int, int, int)>[
        // (hw0, expClass, exp2W, expWr, expBr, expMem, expSz)
        (_enc(ParticleOpcodes.add, 3, 5), FastOpClass.aluAdd, 0, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.mull, 2, 4), FastOpClass.aluMul, 0, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.div, 6, 7), FastOpClass.aluDiv, 0, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.shiftL, 1, 2), FastOpClass.aluShift, 0, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.ld32, 4, 8), FastOpClass.memLd, 0, 1, 0, 1, 2),
        (_enc(ParticleOpcodes.st16, 4, 8), FastOpClass.memSt, 0, 0, 0, 1, 1),
        (_enc(ParticleOpcodes.ld8, 4, 8), FastOpClass.memLd, 0, 1, 0, 1, 0),
        (_enc(ParticleOpcodes.fbraZR, 1, 2), FastOpClass.branch, 0, 0, 1, 0, 0),
        (_enc(ParticleOpcodes.braDisp16, 0, 0), FastOpClass.branch, 1, 0, 1, 0, 0),
        (_enc(ParticleOpcodes.ldi, 0, 9), FastOpClass.imm, 1, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.lea, 0, 3), FastOpClass.imm, 1, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.bextrImm, 2, 3), FastOpClass.aluBit, 1, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.slt, 2, 3), FastOpClass.cmp, 0, 1, 0, 0, 0),
        (_enc(ParticleOpcodes.jmp, 0, 5), FastOpClass.jump, 0, 0, 0, 0, 0),
        (_enc(ParticleOpcodes.fifoR, 0, 2), FastOpClass.fifo, 0, 0, 0, 0, 0),
        (_enc(ParticleOpcodes.haltOp, 0, 0), FastOpClass.sys, 0, 0, 0, 0, 0),
      ];

      for (final (inst, cls, tw, wr, br, mem, sz) in cases) {
        v.put(1);
        hw0.put(inst);
        await _step(clk);
        expect(top.output('validOut').value.toInt(), equals(1));
        expect(top.output('opClass').value.toInt(), equals(cls),
            reason: 'inst=0x${inst.toRadixString(16)}');
        expect(top.output('isTwoWord').value.toInt(), equals(tw));
        expect(top.output('isWrite').value.toInt(), equals(wr));
        expect(top.output('isBranch').value.toInt(), equals(br));
        expect(top.output('isMem').value.toInt(), equals(mem));
        if (mem == 1) {
          expect(top.output('memSize').value.toInt(), equals(sz));
        }
      }

      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
