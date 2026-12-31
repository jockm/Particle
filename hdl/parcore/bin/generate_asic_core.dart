// =============================================================================
// File: hdl/parcore/bin/generate_asic_core.dart
// Description: Writes one Particle core on its own, for the ASIC baseline
//              (make asic-baseline; road_to_ghz.md step A, row 28).
// =============================================================================
//
// dart run bin/generate_asic_core.dart --config <name> --out <dir>
//     [--clock-mhz <n>] [--platform <ORFS platform>] [--read-cycles 2|3]
//     [--btb <entries>] [--sram-cycles 1|2] [--ks-adders 0|1]
//
// Writes <dir>/particle_core.sv: ParticleCpuCore as the top module, every
// port a pin. Its memory ports are timed in the ORFS constraints
// (asic/particle_core/constraint.sdc) as a FakeRAM45 SRAM answering in one
// cycle, which is what today's core expects; the TCM itself, the network
// interface and the UART aren't part of it.
//
// --config ghz writes ParticleGhzTop instead (road_to_ghz.md step B): the
// GHz core (ParticleGhzCore, step B1's lean options) with its instruction and
// data memories, each one macro's worth of --platform's SRAM (572;
// ParticleSramMacro): nangate45 one fakeram45_1024x32 (4 KiB), ihp-sg13g2 two
// RM_IHPSG13_1P_1024x16 side by side (4 KiB), sky130hd one OpenRAM
// sky130_sram_2kbyte_1rw1r_32x512_8 (2 KiB), asap7 four fakeram7_2048x39, one
// per byte lane (8 KiB; 575a). The macros are black boxes ORFS
// takes from the platform (sky130hd's: make asic-sram-fetch). Only the
// network interface's signals are pins.
//
// --config chooses the core's CpuConfig:
//   single     the single-core design's (ParticleSingleCoreTop: every option
//              on, wide fetch): the full core
//   conductor, core0, core1, core2, core3
//              Parcore's (ParcoreConfig); core1 is the lean stage core that
//              sets Parcore's pace
//   ghz        ParticleGhzTop, with core1's options
//   ghzfull    ParticleGhzTop with every option (step B2: the multiplier,
//              divider, shadow bank, MBOX receive)
//   deep       ParticleGhzTop with every option and the deep core's
//              pipeline (CpuConfig.deepCore, step D, Documentation/deep_core.md)
// --clock-mhz only sets CPUINFO's CLOCK_KHZ (default 1000).
// --read-cycles 3 makes the GHz core's memory reads take three cycles
// (CpuConfig.memReadCycles, road_to_ghz.md row 36); the default is 2.
// --btb 16 gives the GHz core a 16-entry branch target buffer and return
// stacks (CpuConfig.btbEntries, step C, 582); the default is 0, none.
// --sram-cycles 2 (with --read-cycles 3) gives the SRAM two cycles for a
// read, each memory in two banks (CpuConfig.sramCycles, step D1, 585; on
// ihp-sg13g2 two RM_IHPSG13_1P_256x64 a memory); the default is 1.
// --ks-adders 1 makes the GHz core's adders Kogge-Stone modules synthesis
// maps alone (CpuConfig.ksAdders, 592c; the deep core's always are); the
// default is 0.
//
// This is in the parcore package because it needs ParcoreConfig as well as
// the core.

import 'dart:io';

import 'package:parcore_rohd/parcore_config.dart';
import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/ghz/particle_ghz_top.dart';
import 'package:particle_rohd/ghz/sram_1p.dart';
import 'package:rohd/rohd.dart';

Never usage(String message) {
  stderr.writeln('generate_asic_core: $message');
  stderr.writeln('usage: dart run bin/generate_asic_core.dart --config '
      'single|conductor|core0|core1|core2|core3|ghz|ghzfull|deep --out <dir> [--clock-mhz <n>] '
      '[--platform nangate45|ihp-sg13g2|sky130hd|asap7] [--read-cycles 2|3] [--btb <entries>] [--sram-cycles 1|2] [--sram-div 1|2|3|4] [--ks-adders 0|1]');
  exit(2);
}

/// The configurations by name. `single` is ParticleSingleCoreTop's default.
const configs = <String, CpuConfig>{
  'single': CpuConfig(systemClockHz: 35000000, enableWideFetch: true),
  'conductor': ParcoreConfig.conductorConfig,
  'core0': ParcoreConfig.core0If,
  'core1': ParcoreConfig.core1Id,
  'core2': ParcoreConfig.core2Ex,
  'core3': ParcoreConfig.core3Mem,
  // ParticleGhzTop: core 1's options (the memories' sizes come from
  // --platform)
  'ghz': CpuConfig(
    enableMultiplier: false,
    enableDivider: false,
    enableShadowBank: false,
    enableMboxReceive: false,
    enableLongBranches: false,
    imemBytes: 4096,
    tcmSizeBytes: 4096,
  ),
  // ParticleGhzTop with every option (step B2)
  'ghzfull': CpuConfig(imemBytes: 4096, tcmSizeBytes: 4096),
  // The deep core (step D, 587c-589)
  'deep': CpuConfig(imemBytes: 4096, tcmSizeBytes: 4096, deepCore: true),
};

Future<void> main(List<String> args) async {
  final opts = <String, String>{
    'clock-mhz': '1000',
    'platform': 'nangate45',
    'read-cycles': '2',
    'btb': '0',
    'sram-cycles': '1',
    'sram-div': '1',
    'ks-adders': '0',
  };
  for (var i = 0; i < args.length; i++) {
    final opt = args[i];
    if (!['--config', '--out', '--clock-mhz', '--platform', '--read-cycles', '--btb',
          '--sram-cycles', '--sram-div', '--ks-adders']
        .contains(opt)) {
      usage('unknown option: $opt');
    }
    if (i + 1 >= args.length) usage('$opt needs a value');
    opts[opt.substring(2)] = args[++i];
  }
  final name = opts['config'] ?? usage('--config is required');
  final out = opts['out'] ?? usage('--out is required');
  final base = configs[name] ?? usage('unknown configuration: $name');
  final mhz = int.tryParse(opts['clock-mhz']!);
  if (mhz == null || mhz <= 0) usage('--clock-mhz needs a positive whole number');
  final config = base.withClockHz(mhz * 1000000);
  final readCycles = int.tryParse(opts['read-cycles']!) ?? 0;
  if (readCycles != 2 && readCycles != 3) usage('--read-cycles is 2 or 3');
  final btbEntries = int.tryParse(opts['btb']!) ?? -1;
  if (btbEntries < 0 || (btbEntries & (btbEntries - 1)) != 0) {
    usage('--btb is 0 or a power of two');
  }
  final sramCycles = int.tryParse(opts['sram-cycles']!) ?? 0;
  if (sramCycles != 1 && sramCycles != 2) usage('--sram-cycles is 1 or 2');
  if (sramCycles == 2 && readCycles != 3) {
    usage('--sram-cycles 2 needs --read-cycles 3');
  }
  final sramDiv = int.tryParse(opts['sram-div']!) ?? 0;
  if (sramDiv < 1 || sramDiv > 4) usage('--sram-div is 1, 2, 3, or 4');

  final ksAdders = opts['ks-adders'];
  if (ksAdders != '0' && ksAdders != '1') usage('--ks-adders is 0 or 1');

  Logic pin(String n, [int width = 1]) => Logic(name: n, width: width);
  if (name == 'ghz' || name == 'ghzfull' || name == 'deep') {
    // The node's SRAM macros, each memory one macro's worth (572)
    final platform = opts['platform']!;
    final macro = ParticleSramMacro.forPlatform(platform) ??
        usage('no SRAM macros for platform $platform '
            '(${ParticleSramMacro.values.map((m) => m.platform).join(', ')})');
    final bytes = macro.depthWords * 4;
    final config = base
        .withClockHz(mhz * 1000000)
        .withImemBytes(bytes)
        .withTcmSizeBytes(bytes)
        .withMemReadCycles(readCycles)
        .withBtbEntries(btbEntries)
        .withSramCycles(sramCycles)
        .withSramDiv(sramDiv)
        .withKsAdders(ksAdders == '1');
    final top = ParticleGhzTop(
      clk: pin('clk'),
      reset: pin('reset'),
      mboxSendWait: pin('mboxSendWait'),
      fifoPopData: pin('fifoPopData', ParticleWidths.word),
      fifoStatus: pin('fifoStatus', ParticleWidths.word),
      fifoPushWait: pin('fifoPushWait'),
      mboxStrobeIn: pin('mboxStrobeIn'),
      mboxVectorIn: pin('mboxVectorIn', 4),
      mboxDataIn: pin('mboxDataIn', ParticleWidths.word),
      mboxSourceIn: pin('mboxSourceIn', 8),
      ioRData: pin('ioRData', ParticleWidths.word),
      config: config,
      macro: macro,
    );
    await top.build();
    Directory(out).createSync(recursive: true);
    final file = File('$out/particle_core.sv');
    file.writeAsStringSync(top.dumpSystemVerilog());
    stdout.writeln('==> $name core (${top.definitionName}): ${file.path}');
    return;
  }
  final core = ParticleCpuCore(
    clk: pin('clk'),
    reset: pin('reset'),
    memPortARData: pin('memPortARData', ParticleWidths.inst),
    memPortARDataNext: config.enableWideFetch
        ? pin('memPortARDataNext', ParticleWidths.inst)
        : null,
    memPortBRData: pin('memPortBRData', ParticleWidths.word),
    mboxStrobeIn: pin('mboxStrobeIn'),
    mboxVectorIn: pin('mboxVectorIn', ParticleWidths.trapVector),
    mboxDataIn: pin('mboxDataIn', ParticleWidths.word),
    mboxSourceIn: pin('mboxSourceIn', 8),
    mboxSendWait: pin('mboxSendWait'),
    fifoPopData: pin('fifoPopData', ParticleWidths.word),
    fifoStatus: pin('fifoStatus', ParticleWidths.word),
    fifoPushWait: pin('fifoPushWait'),
    config: config,
  );
  await core.build();
  Directory(out).createSync(recursive: true);
  final file = File('$out/particle_core.sv');
  file.writeAsStringSync(core.dumpSystemVerilog());
  stdout.writeln('==> $name core (${core.definitionName}): ${file.path}');
}
