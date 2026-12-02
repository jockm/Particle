// =============================================================================
// File: hdl/parcore/bin/generate_asic_core.dart
// Description: Writes one Particle core on its own, for the ASIC baseline
//              (make asic-baseline; road_to_ghz.md step A, row 28).
// =============================================================================
//
// dart run bin/generate_asic_core.dart --config <name> --out <dir>
//     [--clock-mhz <n>]
//
// Writes <dir>/particle_core.sv: ParticleCpuCore as the top module, every
// port a pin. Its memory ports are timed in the ORFS constraints
// (asic/particle_core/constraint.sdc) as a FakeRAM45 SRAM answering in one
// cycle, which is what today's core expects; the TCM itself, the network
// interface and the UART aren't part of it.
//
// --config ghz writes ParticleGhzTop instead (road_to_ghz.md step B): the
// GHz core (ParticleGhzCore, step B1's lean options) with its instruction and
// data memories, each a fakeram45_1024x32 macro (4 KiB, a black box ORFS
// takes from the platform); only the network interface's signals are pins.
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
// --clock-mhz only sets CPUINFO's CLOCK_KHZ (default 1000).
//
// This is in the parcore package because it needs ParcoreConfig as well as
// the core.

import 'dart:io';

import 'package:parcore_rohd/parcore_config.dart';
import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/cpu_config.dart';
import 'package:particle_rohd/cpu_core.dart';
import 'package:particle_rohd/ghz/particle_ghz_top.dart';
import 'package:rohd/rohd.dart';

Never usage(String message) {
  stderr.writeln('generate_asic_core: $message');
  stderr.writeln('usage: dart run bin/generate_asic_core.dart --config '
      'single|conductor|core0|core1|core2|core3|ghz|ghzfull --out <dir> [--clock-mhz <n>]');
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
  // ParticleGhzTop: core 1's options, both memories one 4 KiB macro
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
};

Future<void> main(List<String> args) async {
  final opts = <String, String>{'clock-mhz': '1000'};
  for (var i = 0; i < args.length; i++) {
    final opt = args[i];
    if (!['--config', '--out', '--clock-mhz'].contains(opt)) {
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

  Logic pin(String n, [int width = 1]) => Logic(name: n, width: width);
  if (name == 'ghz' || name == 'ghzfull') {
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
      macroName: 'fakeram45_1024x32',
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
