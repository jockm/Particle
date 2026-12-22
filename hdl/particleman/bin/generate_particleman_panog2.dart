// =============================================================================
// File: hdl/particleman/bin/generate_particleman_panog2.dart
// Description: ParticleMan on a board (phase 10): the system's
//              SystemVerilog, its memories' bank files, and the board's top
//              level and constraints (lib/particleman_board.dart, PM-699).
// =============================================================================
//
// Usage (run from hdl/particleman; `make particleman-pano` does this):
//   dart run bin/generate_particleman_panog2.dart --core0 <bin> --worker <bin>
//       --out <dir> [--io <bin>] [--board panog2c] [--phy-reset]
//       [--clock-hz 25000000] [--baud 1000000] [--workers 3] [--sim]
//       [--debug-counters] [--dram]
//
// --io: the I/O core's image (build/particleman/io_net.bin): the system then
// has the I/O core, the MAC and the MDIO port (step 2), and the board's top
// level the PHY's MII and MDIO lines.
//
// A board with an SPI flash gets core 0's SPI flash port (PM-698), and its
// top level the flash's lines; not with --sim, nor with --debug-counters,
// which take the same channel (core 0's channel 3).
//
// --dram: the memories of core 0 and the workers are DDR2 slices of 8 MB,
// behind their caches (phase 10, step 3; PM-617, PM-618, PM-710), each
// one's image copied into it at reset (core 0's from a block RAM loaded from
// its bank files); the board's top level has MIG's controllers (make
// particleman-mig's user design, which the build adds), and its constraints
// are followed by MIG's (make adds them too). With --sim, a model of each
// controller's port is in the design instead.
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
      '--worker <bin> --out <dir> [--io <bin>] [--board panog2c] [--phy-reset] [--clock-hz 25000000] [--baud 1000000] '
      '[--workers 3] [--sim] [--debug-counters] [--dram]');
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
  var dram = false;
  String? ioPath;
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
      case '--io':
        ioPath = next();
      case '--dram':
        dram = true;
      default:
        usage('unknown option: ${args[i]}');
    }
  }
  if (core0Path == null) usage('--core0 is required');
  if (workerPath == null) usage('--worker is required');
  if (outDir == null) usage('--out is required');
  final config = ParticleManConfig(
      workers: workers,
      clockHz: clockHz,
      consoleBaud: baud,
      ioCore: ioPath != null,
      dram: dram,
      core0Bytes: dram ? ParticleManConfig.dramWorkerBytes : const ParticleManConfig().core0Bytes,
      workerBytes: dram ? ParticleManConfig.dramWorkerBytes : const ParticleManConfig().workerBytes);
  if (dram && phyReset) usage('--dram needs the PHY out of reset (no --phy-reset)');
  try {
    config.validate();
  } on ArgumentError catch (e) {
    usage('${e.message}');
  }
  final core0 = File(core0Path).readAsBytesSync();
  final worker = File(workerPath).readAsBytesSync();
  final io = ioPath == null ? <int>[] : File(ioPath).readAsBytesSync();
  if (io.length + ParticleManTop.imageBase > ParticleManConfig.ioBytes) {
    usage('$ioPath (${io.length} bytes) doesn\'t fit the I/O core\'s ${ParticleManConfig.ioBytes}');
  }
  if (ioPath != null && phyReset) usage('--io needs the PHY out of reset (no --phy-reset)');
  if (core0.length + ParticleManTop.imageBase > config.core0Bytes) {
    usage('$core0Path (${core0.length} bytes) doesn\'t fit core 0\'s ${config.core0Bytes}');
  }
  ParticleManBoard? board;
  if (!sim) {
    try {
      board = ParticleManBoard.byName(boardName);
    } on ArgumentError catch (e) {
      usage('${e.message}');
    }
  }
  final flash = board?.flash != null && !debugCounters;
  final dir = Directory(outDir)..createSync(recursive: true);

  for (final e in ParticleManTop.memoryBankFiles(config, core0, worker, io).entries) {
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
    ioImage: io,
    miiTxClk: config.ioCore ? Logic(name: 'mii_tx_clk') : null,
    miiRxClk: config.ioCore ? Logic(name: 'mii_rx_clk') : null,
    miiRxDv: config.ioCore ? Logic(name: 'mii_rx_dv') : null,
    miiRxEr: config.ioCore ? Logic(name: 'mii_rx_er') : null,
    miiRxd: config.ioCore ? Logic(name: 'mii_rxd', width: 4) : null,
    mdioIn: config.ioCore ? Logic(name: 'mdio_in') : null,
    flashMiso: flash ? Logic(name: 'flash_miso') : null,
    memInitDir: '.',
    debugCounters: debugCounters,
    mcbModel: sim,
  );
  await top.build();
  File('${dir.path}/particleman_core.sv').writeAsStringSync(top.dumpSystemVerilog());
  if (sim) {
    print('==> ParticleMan for simulation written to ${dir.path}: particleman_core.sv, '
        '${clockHz / 1e6} MHz, console at $baud baud (a bit every ${config.consoleBaudDivisor} cycles)');
    return;
  }
  final String verilog, ucf;
  board!;
  try {
    verilog = board.topVerilog(
        coreModule: top.definitionName,
        systemHz: clockHz,
        phyOut: !phyReset,
        ethernet: config.ioCore,
        flash: flash,
        dramControllers: dram ? config.dramCoresByController.keys.toList() : const []);
    ucf = board.ucf(phyOut: !phyReset, ethernet: config.ioCore, flash: flash, dram: dram, systemHz: clockHz);
  } on ArgumentError catch (e) {
    usage('${e.message}');
  }
  File('${dir.path}/particleman_board.v').writeAsStringSync(verilog);
  File('${dir.path}/particleman_board.ucf').writeAsStringSync(ucf);
  print('==> ParticleMan on the ${board.description} written to ${dir.path}: particleman_board.v '
      '(top level), particleman_board.ucf and particleman_core.sv, ${clockHz / 1e6} MHz, '
      'console at $baud baud');
  print('    the PHY ${phyReset ? 'held in reset, the system on the clock pin' : 'out of reset, the system from a PLL on its ${board.clockHzPhyOut ~/ 1000000} MHz'}');
  if (config.ioCore) {
    print('    the I/O core (core 1): ${io.length} bytes in ${ParticleManConfig.ioBytes ~/ 1024} KiB, the MAC (MII) and MDIO');
  }
  if (flash) {
    print('    core 0\'s SPI flash port (channel 3), for the factory MAC address');
  } else if (board.flash != null) {
    print('    no SPI flash port: the bring-up counters take its channel');
  }
  print('    core 0: ${core0.length} bytes in ${config.core0Bytes ~/ 1024} KiB; '
      '${config.workers} workers (cores ${config.workerCores.join(', ')}), '
      '${config.workerBytes ~/ 1024} KiB each${dram ? ' of DDR2, behind their caches' : ''}');
  if (dram) {
    for (final e in config.dramCoresByController.entries) {
      print('    DDR2 controller ${e.key}, port 0: cores ${e.value.join(', ')} '
          '(slices at ${e.value.map((w) => '0x${config.dramSliceBase(w).toRadixString(16)}').join(', ')}), '
          'each one\'s image copied in at reset');
    }
  }
}
