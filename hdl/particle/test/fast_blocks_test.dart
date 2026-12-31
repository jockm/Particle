// =============================================================================
// File: hdl/particle/test/fast_blocks_test.dart
// Description: Unit tests for ParticleFastCore stage building blocks
//              (KsSplit32Pipe, MulSplit64, L0Icache2s).
// =============================================================================

import 'package:particle_rohd/fast/ks_split32.dart';
import 'package:particle_rohd/fast/l0_icache_2s.dart';
import 'package:particle_rohd/fast/mul_split64.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

Future<void> _step(Logic clk) async {
  await clk.nextPosedge;
  await Simulator.postTick.first;
}

class _KsTop extends Module {
  late final KsSplit32Pipe dut;
  _KsTop(Logic clk, Logic reset, Logic a, Logic b, Logic cin)
      : super(name: 'ks_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    a = addInput('a', a, width: 32);
    b = addInput('b', b, width: 32);
    cin = addInput('cin', cin);
    dut = KsSplit32Pipe(clk: clk, reset: reset, a: a, b: b, cin: cin);
    addOutput('sum', width: 32) <= dut.sum;
    addOutput('carry') <= dut.carry;
    addOutput('zero') <= dut.zero;
    addOutput('neg') <= dut.neg;
  }
}

class _MulTop extends Module {
  late final MulSplit64 dut;
  _MulTop(Logic clk, Logic reset, Logic start, Logic a, Logic b, Logic wantHi)
      : super(name: 'mul_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    start = addInput('start', start);
    a = addInput('a', a, width: 33);
    b = addInput('b', b, width: 33);
    wantHi = addInput('wantHi', wantHi);
    dut = MulSplit64(
        clk: clk, reset: reset, start: start, a33: a, b33: b, wantHigh: wantHi);
    addOutput('done') <= dut.done;
    addOutput('product', width: 32) <= dut.product;
    addOutput('product64', width: 64) <= dut.product64;
  }
}

class _L0Top extends Module {
  late final L0Icache2s dut;
  _L0Top(Logic clk, Logic reset, Logic rv, Logic rw, Logic ra, Logic rwd,
      Logic rwm, Logic fv, Logic fa, Logic fd)
      : super(name: 'l0_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    rv = addInput('rv', rv);
    rw = addInput('rw', rw);
    ra = addInput('ra', ra, width: 10);
    rwd = addInput('rwd', rwd, width: 32);
    rwm = addInput('rwm', rwm, width: 32);
    fv = addInput('fv', fv);
    fa = addInput('fa', fa, width: 10);
    fd = addInput('fd', fd, width: 32);
    dut = L0Icache2s(
      clk: clk,
      reset: reset,
      reqValid: rv,
      reqWe: rw,
      reqAddr: ra,
      reqWData: rwd,
      reqWMask: rwm,
      refillValid: fv,
      refillAddr: fa,
      refillData: fd,
      addrBits: 10,
      words: 64,
    );
    addOutput('hitValid') <= dut.hitValid;
    addOutput('hitData', width: 32) <= dut.hitData;
    addOutput('missValid') <= dut.missValid;
    addOutput('missAddr', width: 10) <= dut.missAddr;
  }
}

void main() {
  test('KsSplit32Pipe computes sum, carry, zero, neg in 2 cycles', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final a = Logic(width: 32);
    final b = Logic(width: 32);
    final cin = Logic();
    final top = _KsTop(clk, reset, a, b, cin);
    await top.build();
    Simulator.setMaxSimTime(10000);

    Future<void> runTest() async {
      reset.put(1);
      a.put(0);
      b.put(0);
      cin.put(0);
      await _step(clk);
      reset.put(0);

      final cases = <(int, int, int)>[
        (0, 0, 0),
        (0x0000FFFF, 1, 0),
        (0xFFFFFFFF, 1, 0),
        (0x7FFFFFFF, 1, 0),
        (0x12345678, 0x87654321, 1),
        (0xFFFFFFFF, 0xFFFFFFFF, 1),
      ];

      for (final (av, bv, cv) in cases) {
        a.put(av);
        b.put(bv);
        cin.put(cv);
        await _step(clk);
        await _step(clk);
        final full = av + bv + cv;
        final sum = full & 0xFFFFFFFF;
        final carry = (full >> 32) & 1;
        expect(top.output('sum').value.toInt(), equals(sum),
            reason: '$av + $bv + $cv');
        expect(top.output('carry').value.toInt(), equals(carry));
        expect(top.output('zero').value.toInt(), equals(sum == 0 ? 1 : 0));
        expect(top.output('neg').value.toInt(), equals((sum >> 31) & 1));
      }

      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });

  test('MulSplit64 computes signed/unsigned 33x33->64 products', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final start = Logic();
    final a = Logic(width: 33);
    final b = Logic(width: 33);
    final wantHi = Logic();
    final top = _MulTop(clk, reset, start, a, b, wantHi);
    await top.build();
    Simulator.setMaxSimTime(10000);

    Future<void> runTest() async {
      reset.put(1);
      start.put(0);
      a.put(0);
      b.put(0);
      wantHi.put(0);
      await _step(clk);
      reset.put(0);

      int to33s(int v) => v & 0x1FFFFFFFF;
      final cases = <(int, int, bool)>[
        (0, 12345, false),
        (7, 9, false),
        (0x12345678, 0x9ABCDEF, true),
        (-12345, 6789, false),
        (-12345, -6789, true),
        (-1, 1, true),
      ];

      for (final (av, bv, hi) in cases) {
        start.put(1);
        a.put(to33s(av));
        b.put(to33s(bv));
        wantHi.put(hi ? 1 : 0);
        await _step(clk);
        start.put(0);
        var sawDone = false;
        for (var i = 0; i < 12; i++) {
          await _step(clk);
          if (top.output('done').value.toInt() == 1) {
            sawDone = true;
            break;
          }
        }
        expect(sawDone, isTrue, reason: 'done never asserted for $av * $bv');
        final full = (BigInt.from(av) * BigInt.from(bv)).toUnsigned(64);
        final exp32 = (hi ? (full >> 32) : full).toUnsigned(32).toInt();
        expect(top.output('product64').value.toBigInt(), equals(full),
            reason: '$av * $bv');
        expect(top.output('product').value.toInt(), equals(exp32),
            reason: '$av * $bv hi=$hi');
      }

      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });

  test('L0Icache2s handles miss, refill, hit, alias, and write-invalidate',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final rv = Logic();
    final rw = Logic();
    final ra = Logic(width: 10);
    final rwd = Logic(width: 32);
    final rwm = Logic(width: 32);
    final fv = Logic();
    final fa = Logic(width: 10);
    final fd = Logic(width: 32);
    final top = _L0Top(clk, reset, rv, rw, ra, rwd, rwm, fv, fa, fd);
    await top.build();
    Simulator.setMaxSimTime(10000);

    Future<void> runTest() async {
      reset.put(1);
      rv.put(0);
      rw.put(0);
      ra.put(0);
      rwd.put(0);
      rwm.put(0);
      fv.put(0);
      fa.put(0);
      fd.put(0);
      await _step(clk);
      reset.put(0);

      // 1. Cold read to addr 5 -> miss in 3 cycles (S0 -> S1a -> S1b).
      rv.put(1);
      rw.put(0);
      ra.put(5);
      await _step(clk);
      rv.put(0);
      await _step(clk);
      await _step(clk);
      expect(top.output('missValid').value.toInt(), equals(1));
      expect(top.output('hitValid').value.toInt(), equals(0));
      expect(top.output('missAddr').value.toInt(), equals(5));

      // 2. Refill addr 5 with 0xDEADBEEF (+1 cycle for rfBankOhQ register).
      fv.put(1);
      fa.put(5);
      fd.put(0xDEADBEEF);
      await _step(clk);
      fv.put(0);
      await _step(clk);

      // 3. Read addr 5 -> hit in 3 cycles.
      rv.put(1);
      rw.put(0);
      ra.put(5);
      await _step(clk);
      rv.put(0);
      await _step(clk);
      await _step(clk);
      expect(top.output('hitValid').value.toInt(), equals(1));
      expect(top.output('missValid').value.toInt(), equals(0));
      expect(top.output('hitData').value.toInt(), equals(0xDEADBEEF));

      // 4. Aliasing read to addr 69 (5 + 64) -> miss.
      rv.put(1);
      ra.put(69);
      await _step(clk);
      rv.put(0);
      await _step(clk);
      await _step(clk);
      expect(top.output('missValid').value.toInt(), equals(1));
      expect(top.output('hitValid').value.toInt(), equals(0));

      // 5. Write to addr 5 -> invalidates line.
      rv.put(1);
      rw.put(1);
      ra.put(5);
      await _step(clk);
      rv.put(0);
      rw.put(0);
      await _step(clk);
      await _step(clk);
      expect(top.output('missValid').value.toInt(), equals(1));

      // 6. Read addr 5 again -> miss (coherent invalidation worked).
      rv.put(1);
      rw.put(0);
      ra.put(5);
      await _step(clk);
      rv.put(0);
      await _step(clk);
      await _step(clk);
      expect(top.output('missValid').value.toInt(), equals(1));
      expect(top.output('hitValid').value.toInt(), equals(0));

      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
