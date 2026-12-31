// =============================================================================
// File: hdl/particle/test/fast_blocks2_test.dart
// Description: Unit tests for ShiftSplit32Pipe, RfFlat16, and MeshRouterXY.
// =============================================================================

import 'package:particle_rohd/fast/mesh_router.dart';
import 'package:particle_rohd/fast/rf_flat.dart';
import 'package:particle_rohd/fast/shift_split.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

class _ShiftTop extends Module {
  late final ShiftSplit32Pipe dut;
  _ShiftTop(Logic clk, Logic reset, Logic v, Logic d, Logic s, Logic op)
      : super(name: 'shift_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    v = addInput('v', v);
    d = addInput('d', d, width: 32);
    s = addInput('s', s, width: 5);
    op = addInput('op', op, width: 3);
    dut = ShiftSplit32Pipe(
        clk: clk, reset: reset, validIn: v, data: d, shamt: s, op: op);
    addOutput('validOut') <= dut.validOut;
    addOutput('result', width: 32) <= dut.result;
  }
}

class _RfTop extends Module {
  late final RfFlat16 dut;
  _RfTop(Logic clk, Logic reset, Logic rsA, Logic rsB, Logic we, Logic wa,
      Logic wd)
      : super(name: 'rf_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    rsA = addInput('rsA', rsA, width: 4);
    rsB = addInput('rsB', rsB, width: 4);
    we = addInput('we', we);
    wa = addInput('wa', wa, width: 4);
    wd = addInput('wd', wd, width: 32);
    dut = RfFlat16(
        clk: clk,
        reset: reset,
        rsA: rsA,
        rsB: rsB,
        wrEn: we,
        wrAddr: wa,
        wrData: wd);
    addOutput('rDataA', width: 32) <= dut.rDataA;
    addOutput('rDataB', width: 32) <= dut.rDataB;
  }
}

class _RouterTop extends Module {
  late final MeshRouterXY dut;
  _RouterTop(Logic clk, Logic reset, Logic lv, Logic lf, Logic nv, Logic nf,
      Logic ev, Logic ef)
      : super(name: 'router_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    lv = addInput('lv', lv);
    lf = addInput('lf', lf, width: 64);
    nv = addInput('nv', nv);
    nf = addInput('nf', nf, width: 64);
    ev = addInput('ev', ev);
    ef = addInput('ef', ef, width: 64);
    dut = MeshRouterXY(
      clk: clk,
      reset: reset,
      inLocalValid: lv,
      inLocalFlit: lf,
      inNValid: nv,
      inNFlit: nf,
      inSValid: Const(0),
      inSFlit: Const(0, width: 64),
      inEValid: ev,
      inEFlit: ef,
      inWValid: Const(0),
      inWFlit: Const(0, width: 64),
      tileX: 5,
      tileY: 6,
    );
    addOutput('outLocalValid') <= dut.outLocalValid;
    addOutput('outLocalFlit', width: 64) <= dut.outLocalFlit;
    addOutput('outNValid') <= dut.outNValid;
    addOutput('outSValid') <= dut.outSValid;
    addOutput('outEValid') <= dut.outEValid;
    addOutput('outWValid') <= dut.outWValid;
  }
}

void main() {
  test('ShiftSplit32Pipe computes SHL/SHR/SAR/ROR/ROL in 2 cycles', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final v = Logic();
    final d = Logic(width: 32);
    final s = Logic(width: 5);
    final op = Logic(width: 3);
    final top = _ShiftTop(clk, reset, v, d, s, op);
    await top.build();
    Simulator.setMaxSimTime(10000);

    Future<void> runTest() async {
      reset.put(1);
      v.put(0);
      d.put(0);
      s.put(0);
      op.put(0);
      await _step(clk);
      reset.put(0);

      final cases = <(int, int, int, int)>[
        (0, 0x12345678, 4, 0x23456780), // SHL
        (1, 0x80000010, 4, 0x08000001), // SHR
        (2, 0x80000010, 4, 0xF8000001), // SAR
        (3, 0x12345678, 8, 0x78123456), // ROR
        (4, 0x12345678, 8, 0x34567812), // ROL
      ];
      for (final (opv, dv, sv, exp) in cases) {
        v.put(1);
        op.put(opv);
        d.put(dv);
        s.put(sv);
        await _step(clk);
        v.put(0);
        await _step(clk);
        expect(top.output('validOut').value.toInt(), equals(1));
        expect(top.output('result').value.toInt(), equals(exp),
            reason: 'op=$opv data=0x${dv.toRadixString(16)} sh=$sv');
      }
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });

  test('RfFlat16 reads R0=0 and written GPRs via 2-stage one-hot path',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final rsA = Logic(width: 4);
    final rsB = Logic(width: 4);
    final we = Logic();
    final wa = Logic(width: 4);
    final wd = Logic(width: 32);
    final top = _RfTop(clk, reset, rsA, rsB, we, wa, wd);
    await top.build();
    Simulator.setMaxSimTime(10000);

    Future<void> runTest() async {
      reset.put(1);
      rsA.put(0);
      rsB.put(0);
      we.put(0);
      wa.put(0);
      wd.put(0);
      await _step(clk);
      reset.put(0);

      // Write R0 (ignored), R3, R14.
      we.put(1);
      wa.put(0);
      wd.put(0xFFFFFFFF);
      await _step(clk);
      wa.put(3);
      wd.put(0xCAFEBABE);
      await _step(clk);
      wa.put(14);
      wd.put(0x13579BDF);
      await _step(clk);
      we.put(0);

      rsA.put(3);
      rsB.put(14);
      await _step(clk);
      await _step(clk);
      expect(top.output('rDataA').value.toInt(), equals(0xCAFEBABE));
      expect(top.output('rDataB').value.toInt(), equals(0x13579BDF));

      rsA.put(0);
      rsB.put(0);
      await _step(clk);
      await _step(clk);
      expect(top.output('rDataA').value.toInt(), equals(0));
      expect(top.output('rDataB').value.toInt(), equals(0));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });

  test('MeshRouterXY routes X-first then Y then Local (turn-pruned)', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final lv = Logic();
    final lf = Logic(width: 64);
    final nv = Logic();
    final nf = Logic(width: 64);
    final ev = Logic();
    final ef = Logic(width: 64);
    final top = _RouterTop(clk, reset, lv, lf, nv, nf, ev, ef);
    await top.build();
    Simulator.setMaxSimTime(10000);

    BigInt mkFlit(int x, int y, int payload) =>
        (BigInt.from(x & 0xF) << 44) |
        (BigInt.from(y & 0xF) << 40) |
        BigInt.from(payload & 0xFFFFFFFF);

    Future<void> runTest() async {
      reset.put(1);
      lv.put(0);
      lf.put(0);
      nv.put(0);
      nf.put(0);
      ev.put(0);
      ef.put(0);
      await _step(clk);
      reset.put(0);

      // Local -> (7, 8): must route E (X-first), 2-cycle pipelined hop.
      lv.put(1);
      lf.put(mkFlit(7, 8, 0x1111));
      await _step(clk);
      lv.put(0);
      await _step(clk);
      expect(top.output('outEValid').value.toInt(), equals(1));
      expect(top.output('outSValid').value.toInt(), equals(0));

      // E -> (5, 6): arrives at Local.
      ev.put(1);
      ef.put(mkFlit(5, 6, 0x2222));
      await _step(clk);
      ev.put(0);
      await _step(clk);
      expect(top.output('outLocalValid').value.toInt(), equals(1));
      expect(top.output('outLocalFlit').value.toBigInt() & BigInt.from(0xFFFFFFFF),
          equals(BigInt.from(0x2222)));

      // N -> (5, 9): routes straight S.
      nv.put(1);
      nf.put(mkFlit(5, 9, 0x3333));
      await _step(clk);
      nv.put(0);
      await _step(clk);
      expect(top.output('outSValid').value.toInt(), equals(1));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
