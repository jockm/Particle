// =============================================================================
// File: hdl/particle/lib/ghz/particle_ghz_top.dart
// Architecture: Particle 32-bit RISC
// Description: ParticleGhzCore with its two memories: what the GHz ASIC run
//              places and routes (make asic-baseline ASIC_CORE=ghz).
// =============================================================================
//
// The instruction memory (config.imemBytes) and the data memory
// (config.tcmSizeBytes) are ParticleSram1p: with [macro] (a node's SRAM
// macros: fakeram45_1024x32 on Nangate45, and so on; ParticleSramMacro)
// each is that node's macros, black boxes the ORFS run takes from the
// platform's (or the fetched) LEF and Liberty files, and both sizes must
// then be one macro's worth (572); without, behavioural memories. The
// network interface's signals (FIFO and MBOX) and the I/O port are pins.

import 'package:rohd/rohd.dart';

import '../cpu_config.dart';
import 'multicycle_sram.dart';
import 'particle_ghz_core.dart';
import 'sram_1p.dart';

class ParticleGhzTop extends Module {
  final CpuConfig config;
  late final ParticleGhzCore core;
  late final ParticleSram1p imem;
  late final ParticleSram1p dmem;

  ParticleGhzTop({
    required Logic clk,
    required Logic reset,
    required Logic mboxSendWait,
    required Logic fifoPopData,
    required Logic fifoStatus,
    required Logic fifoPushWait,
    Logic? mboxStrobeIn,
    Logic? mboxVectorIn,
    Logic? mboxDataIn,
    Logic? mboxSourceIn,
    Logic? ioRData,
    required this.config,
    ParticleSramMacro? macro,
    super.name = 'particle_ghz_top',
  }) : super(definitionName: 'ParticleGhzTop') {
    if (macro != null &&
        (config.imemBytes != macro.depthWords * 4 ||
            config.tcmSizeBytes != macro.depthWords * 4)) {
      throw ArgumentError('On ${macro.platform} both memories are '
          '${macro.depthWords * 4} bytes: imemBytes ${config.imemBytes}, '
          'tcmSizeBytes ${config.tcmSizeBytes}');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    mboxSendWait = addInput('mboxSendWait', mboxSendWait);
    fifoPopData = addInput('fifoPopData', fifoPopData, width: 32);
    fifoStatus = addInput('fifoStatus', fifoStatus, width: 32);
    fifoPushWait = addInput('fifoPushWait', fifoPushWait);
    Logic? pin(String n, Logic? l, int w) =>
        l == null ? null : addInput(n, l, width: w);
    final mStrobe = pin('mboxStrobeIn', mboxStrobeIn, 1);
    final mVector = pin('mboxVectorIn', mboxVectorIn, 4);
    final mData = pin('mboxDataIn', mboxDataIn, 32);
    final mSource = pin('mboxSourceIn', mboxSourceIn, 8);
    final io = pin('ioRData', ioRData, 32);

    final imemRData = Logic(name: 'imemRData', width: 32);
    final dmemRData = Logic(name: 'dmemRData', width: 32);
    final useSramDiv = config.sramDiv >= 2;
    final imemStall = useSramDiv ? Logic(name: 'imemStall') : null;
    final dmemStall = useSramDiv ? Logic(name: 'dmemStall') : null;
    core = ParticleGhzCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      dmemRData: dmemRData,
      mboxSendWait: mboxSendWait,
      fifoPopData: fifoPopData,
      fifoStatus: fifoStatus,
      fifoPushWait: fifoPushWait,
      mboxStrobeIn: mStrobe,
      mboxVectorIn: mVector,
      mboxDataIn: mData,
      mboxSourceIn: mSource,
      ioRData: io,
      imemStall: imemStall,
      dmemStall: dmemStall,
      config: config,
    );
    if (useSramDiv) {
      final divClk = ParticleSramDivClock(
        clk: clk,
        reset: reset,
        div: config.sramDiv,
      );
      final imemMacroRd = Logic(name: 'imemMacroRd', width: 32);
      final dmemMacroRd = Logic(name: 'dmemMacroRd', width: 32);
      final imemMc = ParticleMulticycleSram(
        clk: clk,
        reset: reset,
        sramCapture: divClk.sramCapture,
        ce: core.imemCe,
        we: core.imemWe,
        addr: core.imemAddr,
        wData: core.imemWData,
        wMask: core.imemWMask,
        macroRData: imemMacroRd,
        addrBits: core.imemAddrBits,
        div: config.sramDiv,
        enableL0: true,
        l0Words: 16,
        name: 'imem_mc',
      );
      final dmemMc = ParticleMulticycleSram(
        clk: clk,
        reset: reset,
        sramCapture: divClk.sramCapture,
        ce: core.dmemCe,
        we: core.dmemWe,
        addr: core.dmemAddr,
        wData: core.dmemWData,
        wMask: core.dmemWMask,
        macroRData: dmemMacroRd,
        addrBits: core.dmemAddrBits,
        div: config.sramDiv,
        enableL0: false,
        name: 'dmem_mc',
      );
      imem = ParticleSram1p(
        clk: divClk.sramClk,
        ce: imemMc.sramCe,
        we: imemMc.sramWe,
        addr: imemMc.sramAddr,
        wData: imemMc.sramWData,
        wMask: imemMc.sramWMask,
        depthWords: config.imemBytes ~/ 4,
        banked: false,
        macro: macro,
        name: 'imem',
      );
      dmem = ParticleSram1p(
        clk: divClk.sramClk,
        ce: dmemMc.sramCe,
        we: dmemMc.sramWe,
        addr: dmemMc.sramAddr,
        wData: dmemMc.sramWData,
        wMask: dmemMc.sramWMask,
        depthWords: config.tcmSizeBytes ~/ 4,
        banked: false,
        macro: macro,
        name: 'dmem',
      );
      imemMacroRd <= imem.rdOut;
      dmemMacroRd <= dmem.rdOut;
      imemRData <= imemMc.rData;
      dmemRData <= dmemMc.rData;
      imemStall! <= imemMc.stall;
      dmemStall! <= dmemMc.stall;
    } else {
      imem = ParticleSram1p(
        clk: clk,
        ce: core.imemCe,
        we: core.imemWe,
        addr: core.imemAddr,
        wData: core.imemWData,
        wMask: core.imemWMask,
        depthWords: config.imemBytes ~/ 4,
        banked: config.sramCycles == 2,
        macro: macro,
        name: 'imem',
      );
      dmem = ParticleSram1p(
        clk: clk,
        ce: core.dmemCe,
        we: core.dmemWe,
        addr: core.dmemAddr,
        wData: core.dmemWData,
        wMask: core.dmemWMask,
        depthWords: config.tcmSizeBytes ~/ 4,
        banked: config.sramCycles == 2,
        macro: macro,
        name: 'dmem',
      );
      imemRData <= imem.rdOut;
      dmemRData <= dmem.rdOut;
    }

    for (final (n, w) in [
      ('mboxStrobeOut', 1), ('mboxVectorOut', 4), ('mboxDataOut', 32),
      ('mboxTargetOut', 8), ('mboxTargetValid', 1), ('mboxReady', 1),
      ('fifoChanSelect', 2), ('fifoPushData', 32), ('fifoPushEn', 1),
      ('fifoPopEn', 1), ('waiting', 1), ('halted', 1), ('blocked', 1),
      ('pc', 32),
      ('ioAddr', 32), ('ioWData', 32), ('ioWMask', 32), ('ioWe', 1),
      ('ioRe', 1),
    ]) {
      addOutput(n, width: w) <= core.output(n);
    }
  }
}
