// =============================================================================
// File: hdl/particleman/bin/generate_particleman_panog2.dart
// Description: ParticleMan on a board (phase 10): the system's
//              SystemVerilog, its memories' bank files, and the board's top
//              level and constraints (lib/particleman_board.dart, PM-699).
// =============================================================================
//
// Usage (run from hdl/particleman; `make particleman-pano` does this):
//   dart run bin/generate_particleman_panog2.dart --core0 <bin> --worker <bin>
//       --out <dir> [--board panog2c] [--phy-reset] [--clock-hz 25000000]
//       [--baud 1000000] [--workers 3] [--sim] [--debug-counters]
//
// --sim: for simulation (sim/tb_particleman.cpp), without the board's top
// level, so any clock can be given. --board: the board (PM-699; its file
// gives the pins, the clock and the PHY). --phy-reset: keep the PHY in reset,
// the system on the clock pin's 25 MHz (phase 10, step 1); without it the PHY
// leaves reset and a PLL makes the system's clock from its 125 MHz (step 2).
//
// --core0: core 0's image from 0x100 (StubOS, then the kernel at
// PmBootPoint: build/particleman/kernel/core0.bin); --worker: a worker's
// (build/particleman/worker_stub.bin). Writes, in <dir>: particleman_core.sv
// (ParticleManTop), particleman_board.v (the top level), particleman_board.ucf
// (its constraints) and the memories' bank files, which the Verilog loads by
// name ($readmemh), so they go beside it.

import 'dart:io';

import 'package:particleman_rohd/particleman_rohd.dart';
import 'package:rohd/rohd.dart';

Never usage(String message) {
  stderr.writeln('generate_particleman_panog2: $message');
  stderr.writeln('usage: dart run bin/generate_particleman_panog2.dart --core0 <bin> '
      '--worker <bin> --out <dir> [--board panog2c] [--phy-reset] [--clock-hz 25000000] [--baud 1000000] '
      '[--workers 3] [--sim] [--debug-counters]');
  exit(2);
}

Future<void> main(List<String> args) async {
  String? core0Path;
  String? workerPath;
  String? outDir;
  var clockHz = 25000000;
  var baud = 1000000;
  var workers = 3;
  var sim = false;
  var debugCounters = false;
  var boardName = ParticleManBoard.panoG2C.name;
  var phyReset = false;
  for (var i = 0; i < args.length; i++) {
    String next() => i + 1 < args.length ? args[++i] : usage('${args[i]} needs a value');
    int number() => int.tryParse(next()) ?? usage('${args[i - 1]} needs a number');
    switch (args[i]) {
      case '--core0':
        core0Path = next();
      case '--worker':
        workerPath = next();
      case '--out':
        outDir = next();
      case '--clock-hz':
        clockHz = number();
      case '--baud':
        baud = number();
      case '--workers':
        workers = number();
      case '--sim':
        sim = true;
      case '--debug-counters':
        debugCounters = true;
      case '--board':
        boardName = next();
      case '--phy-reset':
        phyReset = true;
      default:
        usage('unknown option: ${args[i]}');
    }
  }
  if (core0Path == null) usage('--core0 is required');
  if (workerPath == null) usage('--worker is required');
  if (outDir == null) usage('--out is required');
  final config = ParticleManConfig(workers: workers, clockHz: clockHz, consoleBaud: baud);
  try {
    config.validate();
  } on ArgumentError catch (e) {
    usage('${e.message}');
  }
  final core0 = File(core0Path).readAsBytesSync();
  final worker = File(workerPath).readAsBytesSync();
  if (core0.length + ParticleManTop.imageBase > config.core0Bytes) {
    usage('$core0Path (${core0.length} bytes) doesn\'t fit core 0\'s ${config.core0Bytes}');
  }
  final dir = Directory(outDir)..createSync(recursive: true);

  for (final e in ParticleManTop.memoryBankFiles(config, core0, worker).entries) {
    File('${dir.path}/${e.key}').writeAsStringSync(e.value);
  }
  final top = ParticleManTop(
    clk: Logic(name: 'clk'),
    resetN: Logic(name: 'reset_n'),
    ftdiRxPin: Logic(name: 'ftdi_rx_pin'),
    gpioRxPin: Logic(name: 'gpio_rx_pin'),
    config: config,
    core0Image: core0,
    workerImage: worker,
    memInitDir: '.',
    debugCounters: debugCounters,
  );
  await top.build();
  File('${dir.path}/particleman_core.sv').writeAsStringSync(top.dumpSystemVerilog());
  if (sim) {
    print('==> ParticleMan for simulation written to ${dir.path}: particleman_core.sv, '
        '${clockHz / 1e6} MHz, console at $baud baud (a bit every ${config.consoleBaudDivisor} cycles)');
    return;
  }
  final String verilog, ucf;
  final ParticleManBoard board;
  try {
    board = ParticleManBoard.byName(boardName);
    verilog = board.topVerilog(coreModule: top.definitionName, systemHz: clockHz, phyOut: !phyReset);
    ucf = board.ucf(phyOut: !phyReset);
  } on ArgumentError catch (e) {
    usage('${e.message}');
  }
  File('${dir.path}/particleman_board.v').writeAsStringSync(verilog);
  File('${dir.path}/particleman_board.ucf').writeAsStringSync(ucf);
  print('==> ParticleMan on the ${board.description} written to ${dir.path}: particleman_board.v '
      '(top level), particleman_board.ucf and particleman_core.sv, ${clockHz / 1e6} MHz, '
      'console at $baud baud');
  print('    the PHY ${phyReset ? 'held in reset, the system on the clock pin' : 'out of reset, the system from a PLL on its ${board.clockHzPhyOut ~/ 1000000} MHz'}');
  print('    core 0: ${core0.length} bytes in ${config.core0Bytes ~/ 1024} KiB; '
      '${config.workers} workers (cores ${config.workerCores.join(', ')}), '
      '${config.workerBytes ~/ 1024} KiB each');
}
