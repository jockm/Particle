// =============================================================================
// File: hdl/particleman/test/boot_copy_test.dart
// Description: The boot copy (ParticleManBootCopy, PM-618): at reset it
//              writes a program into two cores' slices on one port, while
//              they are held in reset; then each core runs it from DRAM,
//              through its caches, and its registers and memory must be
//              psim's (phase 10, step 3).
// =============================================================================

import 'dart:async';
import 'dart:io';

import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/fifo_subsystem.dart';
import 'package:particleman_rohd/particleman_boot_copy.dart';
import 'package:particleman_rohd/particleman_caches.dart';
import 'package:particleman_rohd/particleman_mcb_arbiter.dart';
import 'package:particleman_rohd/particleman_mcb_stage.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

import '../../particle/test/isa_diff_test.dart' show assemble, runPsim, h;
import 'mcb_port_model.dart';

const sliceBytes = 0x10000;
const imageBase = 0x100;
const cores = 2;

class _Top extends Module {
  final coreList = <ParticleCpuCore>[];
  late final ParticleManBootCopy copy;

  _Top(Logic clk, Logic reset, Logic cmdFull, Logic wrFull, Logic rdEmpty, Logic rdData, List<int> image,
      CpuConfig config, {bool stage = false, String? romFileStem})
      : super(name: 'boot_top') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdFull = addInput('cmdFull', cmdFull);
    wrFull = addInput('wrFull', wrFull);
    rdEmpty = addInput('rdEmpty', rdEmpty);
    rdData = addInput('rdData', rdData, width: 64);
    final readies = [for (var i = 0; i <= cores; i++) Logic(name: 'ready$i')];
    final rValids = [for (var i = 0; i < cores; i++) Logic(name: 'rValid$i')];
    final rData = Logic(name: 'rData', width: 32);
    copy = ParticleManBootCopy(
      clk: clk, reset: reset, cmdReady: readies[cores], image: image,
      sliceBases: [for (var i = 0; i < cores; i++) i * sliceBytes],
      romFileStem: romFileStem,
    );
    // The cores and their caches wait for the copy
    final held = (reset | ~copy.done).named('held');
    final clients = <McbClient>[];
    for (var i = 0; i < cores; i++) {
      final aData = Logic(name: 'aData$i', width: 16);
      final aNext = Logic(name: 'aNext$i', width: 16);
      final bData = Logic(name: 'bData$i', width: 32);
      final memWait = Logic(name: 'memWait$i');
      final popData = Logic(name: 'popData$i', width: 32);
      final status = Logic(name: 'status$i', width: 32);
      final core = ParticleCpuCore(
        clk: clk, reset: held,
        memPortARData: aData, memPortARDataNext: aNext, memPortBRData: bData,
        mboxStrobeIn: Const(0), mboxVectorIn: Const(0, width: 4),
        fifoPopData: popData, fifoStatus: status, memWait: memWait,
        config: config, name: 'core$i',
      );
      final cc = ParticleManCaches(
        clk: clk, reset: held,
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
        clk: clk, reset: held, chanSelect: core.fifoChanSelect,
        pushData: core.fifoPushData, pushEn: core.fifoPushEn, popEn: core.fifoPopEn,
        name: 'fifos$i',
      );
      popData <= fifos.popData;
      status <= fifos.statusWord;
      coreList.add(core);
      clients.add(McbClient(cc.memCmdValid, cc.memCmdWrite, cc.memCmdAddr, cc.memCmdData, cc.memCmdMask));
    }
    clients.add(McbClient(copy.cmdValid, copy.cmdWrite, copy.cmdAddr, copy.cmdData, copy.cmdMask));
    final aCmdFull = Logic(name: 'aCmdFull'), aWrFull = Logic(name: 'aWrFull');
    final aRdEmpty = Logic(name: 'aRdEmpty'), aRdData = Logic(name: 'aRdData', width: 64);
    final arb = ParticleManMcbArbiter(
      clk: clk, reset: reset, from: clients,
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
    for (var i = 0; i <= cores; i++) {
      readies[i] <= arb.cmdReady(i);
    }
    for (var i = 0; i < cores; i++) {
      rValids[i] <= arb.rValid(i);
    }
    rData <= arb.rData;
    for (final n in ['cmd_en', 'cmd_instr', 'cmd_bl', 'cmd_byte_addr', 'wr_en', 'wr_mask', 'wr_data', 'rd_en']) {
      addOutput(n, width: portSide.output(n).width) <= portSide.output(n);
    }
    addOutput('done') <= copy.done;
  }
}

void main() {
  final work = Directory.systemTemp.createTempSync('particleman_boot_');
  tearDown(() async {
    await Simulator.reset();
  });

  Future<void> copyAndRun({required bool stage, String? romFileStem}) async {
    const name = '../particle/test/isa/04_mem_modes.asm';
    const config = CpuConfig(enableWideFetch: true, enableMemWait: true, tcmSizeBytes: sliceBytes);
    final src = File(name);
    final text = src.readAsStringSync();
    final areas = [
      for (final m in RegExp(r';\s*check-memory:\s*(0x[0-9A-Fa-f]+)\s+(\d+)').allMatches(text))
        (int.parse(m.group(1)!.substring(2), radix: 16), int.parse(m.group(2)!)),
    ];
    final bin = assemble(src, work);
    final ref = runPsim('${work.path}/04_mem_modes.bin', 20000, areas, [
      '--mem-size', '$sliceBytes', '--clock-khz', '${config.systemClockHz ~/ 1000}',
      '--core-id', '0', '--wide-fetch',
    ]);

    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final port = McbPortModel(11, slow: stage);
    final top = _Top(clk, reset, port.cmdFull, port.wrFull, port.rdEmpty, port.rdData, bin, config, stage: stage, romFileStem: romFileStem);
    await top.build();
    // What a run before left in DRAM: the zero page not clear (a worker
    // stub would take a set startup marker for its program's exit)
    for (var i = 0; i < cores; i++) {
      for (var k = 0; k < imageBase; k++) {
        port.bytes[i * sliceBytes + k] = 0xA5;
      }
    }
    reset.inject(1);
    port.attach(clk, top);
    Simulator.setMaxSimTime(1 << 40);
    unawaited(Simulator.run());
    for (var i = 0; i < 3; i++) {
      await clk.nextPosedge;
    }
    reset.inject(0);

    // The copy first: nothing reads DRAM until it is done
    var copied = false;
    for (var cyc = 0; cyc < 50000 && !copied; cyc++) {
      await clk.nextPosedge;
      copied = top.output('done').value.toInt() == 1;
      if (!copied) expect(port.reads, 0, reason: 'a line read before the copy was done');
    }
    expect(copied, isTrue, reason: 'the copy never finished');
    // done rises as the arbiter takes the last write; the port does it
    // later, before any command a core gives (the port keeps order): so
    // until the port has done as many writes as the copy gave
    final copyWrites = cores * ((imageBase + bin.length + 3) ~/ 4);
    for (var i = 0; i < 50000 && port.writes < copyWrites; i++) {
      await clk.nextPosedge;
    }
    for (var i = 0; i < cores; i++) {
      for (var k = 0; k < imageBase; k++) {
        expect(port.bytes[i * sliceBytes + k] ?? 0, 0, reason: 'slice $i, byte ${h(k)}: the zero page not cleared');
      }
      for (var k = 0; k < bin.length; k++) {
        expect(port.bytes[i * sliceBytes + imageBase + k] ?? 0, bin[k],
            reason: 'slice $i, byte ${h(imageBase + k)}');
      }
    }

    // Then the cores, until each PC has stood still for a while
    final last = List.filled(cores, -1);
    final same = List.filled(cores, 0);
    for (var cyc = 0; cyc < 300000; cyc++) {
      await clk.nextPosedge;
      var all = true;
      for (var i = 0; i < cores; i++) {
        final pc = top.coreList[i].pcReg.value;
        final now = pc.isValid ? pc.toInt() : -1;
        same[i] = now == last[i] ? same[i] + 1 : 0;
        last[i] = now;
        if (same[i] < 300) all = false;
      }
      if (all) break;
    }
    final diffs = <String>[];
    for (var i = 0; i < cores; i++) {
      final rf = top.coreList[i].registerFile;
      if (top.coreList[i].pcReg.value.toInt() != ref.pc) {
        diffs.add('core $i PC: ${h(top.coreList[i].pcReg.value.toInt())}, psim ${h(ref.pc)}');
      }
      for (var r = 1; r < 16; r++) {
        if (rf.regValue(r) != ref.regs[r]) diffs.add('core $i R$r: hardware ${h(rf.regValue(r))}, psim ${h(ref.regs[r])}');
      }
      for (final (addr, len) in areas) {
        for (var k = 0; k < len; k++) {
          final hw = port.bytes[i * sliceBytes + addr + k] ?? 0;
          final ps = ref.memory[addr]![k];
          if (hw != ps) diffs.add('core $i mem[${h(addr + k)}]: hardware 0x${hw.toRadixString(16)}, psim 0x${ps.toRadixString(16)}');
        }
      }
    }
    expect(port.reads, greaterThan(0));
    expect(port.errors, isEmpty, reason: port.errors.take(5).join('\n'));
    expect(diffs, isEmpty, reason: diffs.join('\n'));
    await Simulator.endSimulation();
  }

  test('the copy fills both slices, then each core runs the program from DRAM',
      () => copyAndRun(stage: false), timeout: const Timeout(Duration(minutes: 10)));
  test('the same through the register stage (ParticleManMcbStage)',
      () => copyAndRun(stage: true), timeout: const Timeout(Duration(minutes: 10)));
  test('the same with the image in a block RAM (as core 0\'s)',
      () => copyAndRun(stage: true, romFileStem: 'core0_mem'), timeout: const Timeout(Duration(minutes: 10)));
}
