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

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particleman_rohd/particleman_caches.dart';
import 'package:particleman_rohd/particleman_mcb_arbiter.dart';
import 'package:particleman_rohd/particleman_mcb_stage.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

import '../../particle/test/isa_diff_test.dart' show assemble, runPsim, h;
import 'mcb_port_model.dart';

const sliceBytes = 0x10000;
const imageBase = 0x100;

class _Top extends Module {
  final cores = <ParticleCpuCore>[];
  final caches = <ParticleManCaches>[];
  late final ParticleManMcbArbiter arb;

  _Top(Logic clk, Logic reset, Logic cmdFull, Logic wrFull, Logic rdEmpty,
      Logic rdData, int n, CpuConfig config, {bool stage = false})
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
    // With the stage, the arbiter sees the stage's flags and buffer
    final aCmdFull = Logic(name: 'aCmdFull'), aWrFull = Logic(name: 'aWrFull');
    final aRdEmpty = Logic(name: 'aRdEmpty'), aRdData = Logic(name: 'aRdData', width: 64);
    arb = ParticleManMcbArbiter(
      clk: clk, reset: reset,
      from: [
        for (final cc in caches)
          McbClient(cc.memCmdValid, cc.memCmdWrite, cc.memCmdAddr, cc.memCmdData, cc.memCmdMask)
      ],
      cmdFull: stage ? aCmdFull : cmdFull, wrFull: stage ? aWrFull : wrFull,
      rdEmpty: stage ? aRdEmpty : rdEmpty, rdData: stage ? aRdData : rdData,
    );
    Module portSide = arb;
    if (stage) {
      final st = ParticleManMcbStage(
        clk: clk, reset: reset,
        aCmdEn: arb.cmdEn, aCmdInstr: arb.cmdInstr, aCmdBl: arb.cmdBl, aCmdByteAddr: arb.cmdByteAddr,
        aWrEn: arb.wrEn, aWrMask: arb.wrMask, aWrData: arb.wrData, aRdEn: arb.rdEn,
        cmdFull: cmdFull, wrFull: wrFull, rdEmpty: rdEmpty, rdData: rdData,
      );
      aCmdFull <= st.aCmdFull;
      aWrFull <= st.aWrFull;
      aRdEmpty <= st.aRdEmpty;
      aRdData <= st.aRdData;
      portSide = st;
    }
    for (var i = 0; i < n; i++) {
      readies[i] <= arb.cmdReady(i);
      rValids[i] <= arb.rValid(i);
    }
    rData <= arb.rData;
    for (final n in ['cmd_en', 'cmd_instr', 'cmd_bl', 'cmd_byte_addr', 'wr_en', 'wr_mask', 'wr_data', 'rd_en']) {
      addOutput(n, width: portSide.output(n).width) <= portSide.output(n);
    }
  }
}

void main() {
  final work = Directory.systemTemp.createTempSync('particleman_mcb_');
  tearDown(() async {
    await Simulator.reset();
  });

  Future<void> fourCores({required bool stage}) async {
    final names = [
      '../particle/test/isa/01_alu.asm',
      '../particle/test/isa/04_mem_modes.asm',
      '../particle/test/isa/20_pipeline.asm',
      'test/cache_programs/conflicts.asm',
    ];
    const config = CpuConfig(enableWideFetch: true, enableMemWait: true, tcmSizeBytes: sliceBytes);
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final port = McbPortModel(7, slow: stage);
    final top = _Top(clk, reset, port.cmdFull, port.wrFull, port.rdEmpty, port.rdData, names.length, config, stage: stage);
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
    expect(port.errors, isEmpty, reason: port.errors.take(5).join('\n'));
    expect(diffs, isEmpty, reason: diffs.join('\n'));
    await Simulator.endSimulation();
  }

  test('four cores share a port, each running its own program',
      () => fourCores(stage: false), timeout: const Timeout(Duration(minutes: 10)));
  test('the same through the register stage (ParticleManMcbStage)',
      () => fourCores(stage: true), timeout: const Timeout(Duration(minutes: 10)));
}
