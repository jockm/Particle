// =============================================================================
// File: hdl/particle/test/multicycle_sram_test.dart
// Description: Unit tests for ParticleSramDivClock and ParticleMulticycleSram
//              (sramDiv = 2, 3, 4 + coherent 16-word flop L0 buffer).
// =============================================================================

import 'package:particle_rohd/ghz/multicycle_sram.dart';
import 'package:particle_rohd/ghz/sram_1p.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

class _TestTop extends Module {
  late final ParticleSramDivClock divClk;
  late final ParticleMulticycleSram wrap;
  late final ParticleSram1p sram;

  Logic get rData => output('r_data');
  Logic get done => output('done');
  Logic get stall => output('stall');

  _TestTop({
    required Logic clk,
    required Logic reset,
    required Logic ce,
    required Logic we,
    required Logic addr,
    required Logic wData,
    required Logic wMask,
    required int div,
    required bool enableL0,
    required List<int> initialWords,
  }) : super(definitionName: 'McSramTestTop_d${div}_${enableL0 ? 'l0' : 'no'}') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    ce = addInput('ce', ce);
    we = addInput('we', we);
    addr = addInput('addr', addr, width: 8);
    wData = addInput('wData', wData, width: 32);
    wMask = addInput('wMask', wMask, width: 32);
    final macroRd = Logic(name: 'macroRd', width: 32);

    divClk = ParticleSramDivClock(clk: clk, reset: reset, div: div);
    wrap = ParticleMulticycleSram(
      clk: clk,
      reset: reset,
      sramCapture: divClk.sramCapture,
      ce: ce,
      we: we,
      addr: addr,
      wData: wData,
      wMask: wMask,
      macroRData: macroRd,
      addrBits: 8,
      div: div,
      enableL0: enableL0,
      l0Words: 16,
    );
    sram = ParticleSram1p(
      clk: divClk.sramClk,
      ce: wrap.sramCe,
      we: wrap.sramWe,
      addr: wrap.sramAddr,
      wData: wrap.sramWData,
      wMask: wrap.sramWMask,
      depthWords: 256,
      initialWords: initialWords,
    );
    macroRd <= sram.rdOut;

    addOutput('r_data', width: 32) <= wrap.rData;
    addOutput('done') <= wrap.done;
    addOutput('stall') <= wrap.stall;
  }
}

void main() {
  for (final div in [2, 3, 4]) {
    test('ParticleMulticycleSram sramDiv=$div read/write/byte-mask', () async {
      await Simulator.reset();
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final ce = Logic(name: 'ce');
      final we = Logic(name: 'we');
      final addr = Logic(name: 'addr', width: 8);
      final wData = Logic(name: 'wData', width: 32);
      final wMask = Logic(name: 'wMask', width: 32);

      final top = _TestTop(
        clk: clk,
        reset: reset,
        ce: ce,
        we: we,
        addr: addr,
        wData: wData,
        wMask: wMask,
        div: div,
        enableL0: false,
        initialWords: [for (var i = 0; i < 256; i++) 0xA0000000 + i],
      );
      await top.build();

      Future<void> tick() async {
        await clk.nextPosedge;
        await Simulator.postTick.first;
      }

      Simulator.setMaxSimTime(10000);
      Future<void> runTest() async {
        reset.put(1);
        ce.put(0);
        we.put(0);
        addr.put(0);
        wData.put(0);
        wMask.put(0);
        await tick();
        await tick();
        reset.put(0);

        Future<int> doRead(int a) async {
          ce.put(1);
          we.put(0);
          addr.put(a);
          await tick();
          ce.put(0);
          var cycles = 1;
          while (top.done.value.toInt() == 0) {
            await tick();
            cycles++;
            if (cycles > 30) fail('read timed out (div=$div)');
          }
          return top.rData.value.toInt();
        }

        Future<void> doWrite(int a, int d, int mask) async {
          ce.put(1);
          we.put(1);
          addr.put(a);
          wData.put(d);
          wMask.put(mask);
          await tick();
          ce.put(0);
          we.put(0);
          var cycles = 1;
          while (top.done.value.toInt() == 0) {
            await tick();
            cycles++;
            if (cycles > 30) fail('write timed out (div=$div)');
          }
        }

        expect(await doRead(5), equals(0xA0000005));
        expect(await doRead(42), equals(0xA000002A));
        await doWrite(5, 0x12345678, 0xFFFFFFFF);
        expect(await doRead(5), equals(0x12345678));
        await doWrite(5, 0x00FF0000, 0x00FF0000);
        expect(await doRead(5), equals(0x12FF5678));
        await Simulator.endSimulation();
      }

      final done = runTest();
      await Simulator.run();
      await done;
    });
  }

  test('ParticleMulticycleSram L0 hit (1 cycle) and write invalidation',
      () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final ce = Logic(name: 'ce');
    final we = Logic(name: 'we');
    final addr = Logic(name: 'addr', width: 8);
    final wData = Logic(name: 'wData', width: 32);
    final wMask = Logic(name: 'wMask', width: 32);

    final top = _TestTop(
      clk: clk,
      reset: reset,
      ce: ce,
      we: we,
      addr: addr,
      wData: wData,
      wMask: wMask,
      div: 4,
      enableL0: true,
      initialWords: [for (var i = 0; i < 256; i++) 0xC0DE0000 + i],
    );
    await top.build();

    Future<void> tick() async {
      await clk.nextPosedge;
      await Simulator.postTick.first;
    }

    Simulator.setMaxSimTime(10000);
    Future<void> runTest() async {
      reset.put(1);
      ce.put(0);
      we.put(0);
      addr.put(0);
      wData.put(0);
      wMask.put(0);
      await tick();
      await tick();
      reset.put(0);

      Future<(int, int)> doRead(int a) async {
        ce.put(1);
        we.put(0);
        addr.put(a);
        await tick();
        ce.put(0);
        var cycles = 1;
        while (top.done.value.toInt() == 0) {
          await tick();
          cycles++;
          if (cycles > 30) fail('read timed out');
        }
        return (top.rData.value.toInt(), cycles);
      }

      Future<void> doWrite(int a, int d) async {
        ce.put(1);
        we.put(1);
        addr.put(a);
        wData.put(d);
        wMask.put(0xFFFFFFFF);
        await tick();
        ce.put(0);
        we.put(0);
        var cycles = 1;
        while (top.done.value.toInt() == 0) {
          await tick();
          cycles++;
          if (cycles > 30) fail('write timed out');
        }
      }

      // First read misses -> > 1 cycle.
      final (v1, c1) = await doRead(7);
      expect(v1, equals(0xC0DE0007));
      expect(c1, greaterThan(1));

      // Second read hits L0 -> 1 cycle!
      final (v2, c2) = await doRead(7);
      expect(v2, equals(0xC0DE0007));
      expect(c2, equals(1));

      // Write to same word invalidates L0.
      await doWrite(7, 0xCAFEBABE);
      final (v3, c3) = await doRead(7);
      expect(v3, equals(0xCAFEBABE));
      expect(c3, greaterThan(1));

      // Subsequent read hits updated word in 1 cycle!
      final (v4, c4) = await doRead(7);
      expect(v4, equals(0xCAFEBABE));
      expect(c4, equals(1));

      // Aliasing tag (7 + 16 = 23) misses and replaces slot 7.
      final (v5, c5) = await doRead(23);
      expect(v5, equals(0xC0DE0017));
      expect(c5, greaterThan(1));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
