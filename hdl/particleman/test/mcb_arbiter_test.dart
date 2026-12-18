// =============================================================================
// File: hdl/particleman/test/mcb_arbiter_test.dart
// Description: Four cores, each behind its own caches, share one memory
//              controller port through ParticleManMcbArbiter (phase 10,
//              step 3), each running a different program in its own slice;
//              each core's registers and memory must be psim's.
// =============================================================================
//
// The port is a model of MIG's native port (64 bits): a command queue, a
// write queue and a read queue (first-word fall-through), the commands done
// in order after random delays, its full and empty flags as they come. It is
// driven at the falling edge, for the next rising one.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particleman_rohd/particleman_caches.dart';
import 'package:particleman_rohd/particleman_mcb_arbiter.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

import '../../particle/test/isa_diff_test.dart' show assemble, runPsim, h;

const sliceBytes = 0x10000;
const imageBase = 0x100;

class _Top extends Module {
  final cores = <ParticleCpuCore>[];
  final caches = <ParticleManCaches>[];
  late final ParticleManMcbArbiter arb;

  _Top(Logic clk, Logic reset, Logic cmdFull, Logic wrFull, Logic rdEmpty,
      Logic rdData, int n, CpuConfig config)
      : super(name: 'mcb_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdFull = addInput('cmdFull', cmdFull);
    wrFull = addInput('wrFull', wrFull);
    rdEmpty = addInput('rdEmpty', rdEmpty);
    rdData = addInput('rdData', rdData, width: 64);
    final readies = [for (var i = 0; i < n; i++) Logic(name: 'ready$i')];
    final rValids = [for (var i = 0; i < n; i++) Logic(name: 'rValid$i')];
    final rData = Logic(name: 'rData', width: 32);
    for (var i = 0; i < n; i++) {
      final aData = Logic(name: 'aData$i', width: 16);
      final aNext = Logic(name: 'aNext$i', width: 16);
      final bData = Logic(name: 'bData$i', width: 32);
      final memWait = Logic(name: 'memWait$i');
      final popData = Logic(name: 'popData$i', width: 32);
      final status = Logic(name: 'status$i', width: 32);
      final core = ParticleCpuCore(
        clk: clk, reset: reset,
        memPortARData: aData, memPortARDataNext: aNext, memPortBRData: bData,
        mboxStrobeIn: Const(0), mboxVectorIn: Const(0, width: 4),
        fifoPopData: popData, fifoStatus: status, memWait: memWait,
        config: config, name: 'core$i',
      );
      final cc = ParticleManCaches(
        clk: clk, reset: reset,
        aAddr: core.memPortAAddr, bAddr: core.memPortBAddr,
        bWData: core.memPortBWData, bBEn: core.memPortBBEn,
        bWEn: core.memPortBWEn, bREn: core.memPortBREn,
        memCmdReady: readies[i], memRValid: rValids[i], memRData: rData,
        sliceBase: i * sliceBytes, sliceBytes: sliceBytes, name: 'caches$i',
      );
      aData <= cc.aData;
      aNext <= cc.aDataNext;
      bData <= cc.bData;
      memWait <= cc.memWait;
      final fifos = ParticleFifoSubsystem(
        clk: clk, reset: reset, chanSelect: core.fifoChanSelect,
        pushData: core.fifoPushData, pushEn: core.fifoPushEn, popEn: core.fifoPopEn,
        name: 'fifos$i',
      );
      popData <= fifos.popData;
      status <= fifos.statusWord;
      cores.add(core);
      caches.add(cc);
    }
    arb = ParticleManMcbArbiter(
      clk: clk, reset: reset,
      from: [
        for (final cc in caches)
          McbClient(cc.memCmdValid, cc.memCmdWrite, cc.memCmdAddr, cc.memCmdData, cc.memCmdMask)
      ],
      cmdFull: cmdFull, wrFull: wrFull, rdEmpty: rdEmpty, rdData: rdData,
    );
    for (var i = 0; i < n; i++) {
      readies[i] <= arb.cmdReady(i);
      rValids[i] <= arb.rValid(i);
    }
    rData <= arb.rData;
    for (final n in ['cmd_en', 'cmd_instr', 'cmd_bl', 'cmd_byte_addr', 'wr_en', 'wr_mask', 'wr_data', 'rd_en']) {
      addOutput(n, width: arb.output(n).width) <= arb.output(n);
    }
  }
}

/// MIG's native port, modelled
class _Port {
  final Map<int, int> bytes = {};
  final Random rng;
  final cmdFull = Logic(name: 'cmdFull');
  final wrFull = Logic(name: 'wrFull');
  final rdEmpty = Logic(name: 'rdEmpty');
  final rdData = Logic(name: 'rdData', width: 64);
  final _cmds = <(int, int, int)>[]; // instr, bl, addr
  final _wr = <(BigInt, int)>[];
  final _rd = <BigInt>[];
  int _delay = 0;
  (int, int, int, int)? _taken; // cmd_en, wr_en, rd_en as seen, applied next
  BigInt? _wrWord;
  int _wrMask = 0;
  (int, int, int)? _cmd;
  int reads = 0, writes = 0;
  _Port(int seed) : rng = Random(seed);

  BigInt word64(int a) {
    var v = BigInt.zero;
    for (var i = 7; i >= 0; i--) {
      v = (v << 8) | BigInt.from(bytes[a + i] ?? 0);
    }
    return v;
  }

  void attach(Logic clk, _Top top) {
    cmdFull.inject(0);
    wrFull.inject(0);
    rdEmpty.inject(1);
    rdData.inject(0);
    clk.negedge.listen((_) {
      // What the last rising edge took
      final t = _taken;
      if (t != null) {
        if (t.$1 == 1) _cmds.add(_cmd!);
        if (t.$2 == 1) _wr.add((_wrWord!, _wrMask));
        if (t.$3 == 1) _rd.removeAt(0);
      }
      // The controller: the next command, after a delay
      if (_delay > 0) {
        _delay--;
      } else if (_cmds.isNotEmpty) {
        final (instr, bl, a) = _cmds.first;
        if (instr == 0) {
          if (_wr.length >= bl + 1) {
            _cmds.removeAt(0);
            for (var k = 0; k <= bl; k++) {
              final (w, m) = _wr.removeAt(0);
              for (var b = 0; b < 8; b++) {
                if ((m >> b) & 1 == 0) bytes[a + 8 * k + b] = ((w >> (8 * b)) & BigInt.from(0xFF)).toInt();
              }
            }
            writes++;
            _delay = rng.nextInt(4);
          }
        } else if (_rd.length + bl + 1 <= 32) {
          _cmds.removeAt(0);
          for (var k = 0; k <= bl; k++) {
            _rd.add(word64(a + 8 * k));
          }
          reads++;
          _delay = rng.nextInt(12);
        }
      }
      // The flags and the read queue's head, for the next edge: put, so the
      // arbiter's outputs follow at once (inject would apply them later in
      // this step, after they are read below)
      cmdFull.put(_cmds.length >= 4 || rng.nextInt(8) == 0 ? 1 : 0);
      wrFull.put(_wr.length >= 64 || rng.nextInt(8) == 0 ? 1 : 0);
      rdEmpty.put(_rd.isEmpty || rng.nextInt(6) == 0 ? 1 : 0);
      rdData.put(_rd.isEmpty ? BigInt.zero : _rd.first);
      // What the next edge takes (the arbiter's outputs, now settled)
      int v(String n) => top.output(n).value.toInt();
      _taken = (v('cmd_en'), v('wr_en'), v('rd_en'), 0);
      _cmd = (v('cmd_instr'), v('cmd_bl'), v('cmd_byte_addr'));
      _wrWord = top.output('wr_data').value.toBigInt();
      _wrMask = v('wr_mask');
    });
  }
}

void main() {
  final work = Directory.systemTemp.createTempSync('particleman_mcb_');
  tearDown(() async {
    await Simulator.reset();
  });

  test('four cores share a port, each running its own program', () async {
    final names = [
      '../particle/test/isa/01_alu.asm',
      '../particle/test/isa/04_mem_modes.asm',
      '../particle/test/isa/20_pipeline.asm',
      'test/cache_programs/conflicts.asm',
    ];
    const config = CpuConfig(enableWideFetch: true, enableMemWait: true, tcmSizeBytes: sliceBytes);
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final port = _Port(7);
    final top = _Top(clk, reset, port.cmdFull, port.wrFull, port.rdEmpty, port.rdData, names.length, config);
    final areas = <List<(int, int)>>[];
    final refs = [];
    for (var i = 0; i < names.length; i++) {
      final src = File(names[i]);
      final text = src.readAsStringSync();
      final a = [
        for (final m in RegExp(r';\s*check-memory:\s*(0x[0-9A-Fa-f]+)\s+(\d+)').allMatches(text))
          (int.parse(m.group(1)!.substring(2), radix: 16), int.parse(m.group(2)!)),
      ];
      areas.add(a);
      final bin = assemble(src, work);
      for (var k = 0; k < bin.length; k++) {
        port.bytes[i * sliceBytes + imageBase + k] = bin[k];
      }
      final name = src.uri.pathSegments.last.replaceAll('.asm', '');
      refs.add(runPsim('${work.path}/$name.bin', 20000, a, [
        '--mem-size', '$sliceBytes', '--clock-khz', '${config.systemClockHz ~/ 1000}',
        '--core-id', '0', '--wide-fetch',
      ]));
    }
    await top.build();
    reset.inject(1);
    port.attach(clk, top);
    Simulator.setMaxSimTime(1 << 40);
    unawaited(Simulator.run());
    for (var i = 0; i < 3; i++) {
      await clk.nextPosedge;
    }
    reset.inject(0);
    // Until every core's PC has stood still for a while
    final last = List.filled(names.length, -1);
    final same = List.filled(names.length, 0);
    for (var cyc = 0; cyc < 300000; cyc++) {
      await clk.nextPosedge;
      var all = true;
      for (var i = 0; i < names.length; i++) {
        final pc = top.cores[i].pcReg.value;
        final now = pc.isValid ? pc.toInt() : -1;
        same[i] = now == last[i] ? same[i] + 1 : 0;
        last[i] = now;
        if (same[i] < 300) all = false;
      }
      if (all) break;
    }
    final diffs = <String>[];
    for (var i = 0; i < names.length; i++) {
      final rf = top.cores[i].registerFile;
      final ref = refs[i];
      final tag = names[i].split('/').last;
      if (top.cores[i].pcReg.value.toInt() != ref.pc) diffs.add('$tag PC: ${h(top.cores[i].pcReg.value.toInt())}, psim ${h(ref.pc)}');
      for (var r = 1; r < 16; r++) {
        if (rf.regValue(r) != ref.regs[r]) diffs.add('$tag R$r: hardware ${h(rf.regValue(r))}, psim ${h(ref.regs[r])}');
      }
      for (final (addr, len) in areas[i]) {
        for (var k = 0; k < len; k++) {
          final hw = port.bytes[i * sliceBytes + addr + k] ?? 0;
          final ps = ref.memory[addr]![k];
          if (hw != ps) diffs.add('$tag mem[${h(addr + k)}]: hardware 0x${hw.toRadixString(16)}, psim 0x${ps.toRadixString(16)}');
        }
      }
    }
    expect(port.reads, greaterThan(0));
    expect(diffs, isEmpty, reason: diffs.join('\n'));
    await Simulator.endSimulation();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
