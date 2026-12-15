// =============================================================================
// File: hdl/particleman/bin/sim_particleman.dart
// Description: Runs a ParticleMan system in ROHD's simulator, printing what
//              its console sends.
// =============================================================================
//
// Usage (run from hdl/particleman; `make particleman-hdl-sim` does this):
//   dart run bin/sim_particleman.dart --core0 <bin> --worker <bin>
//       [--cycles 2000000] [--until TEXT] [--input TEXT] [--input-after TEXT]
//       [--clock-hz 10000] [--baud 1000] [--workers 3]
//
// The clock and baud rate are low by default so StubOS's countdown (about 2
// s of CPUINFO CLOCK_KHZ cycles) is short; the console sends at baud, a
// bit every clock-hz / baud cycles. --input types TEXT into the console
// (\n for Enter) once --input-after's text has come, or at once. It stops
// after --cycles, or when --until's text has come, and fails (exit 1) if
// --until's text didn't come.

import 'dart:async';
import 'dart:io';

import 'package:particleman_rohd/particleman_rohd.dart';
import 'package:rohd/rohd.dart';

Never usage(String message) {
  stderr.writeln('sim_particleman: $message');
  exit(2);
}

Future<void> main(List<String> args) async {
  String? core0Path;
  String? workerPath;
  var cycles = 2000000;
  String? until;
  String? input;
  String? inputAfter;
  var clockHz = 10000;
  var baud = 1000;
  var workers = 3;
  for (var i = 0; i < args.length; i++) {
    String next() => i + 1 < args.length ? args[++i] : usage('${args[i]} needs a value');
    int number() => int.tryParse(next()) ?? usage('${args[i - 1]} needs a number');
    switch (args[i]) {
      case '--core0':
        core0Path = next();
      case '--worker':
        workerPath = next();
      case '--cycles':
        cycles = number();
      case '--until':
        until = next();
      case '--input':
        input = next().replaceAll(r'\n', '\r');
      case '--input-after':
        inputAfter = next();
      case '--clock-hz':
        clockHz = number();
      case '--baud':
        baud = number();
      case '--workers':
        workers = number();
      default:
        usage('unknown option: ${args[i]}');
    }
  }
  if (core0Path == null || workerPath == null) usage('--core0 and --worker are required');
  final config = ParticleManConfig(workers: workers, clockHz: clockHz, consoleBaud: baud);

  final clk = SimpleClockGenerator(2).clk;
  final resetN = Logic(name: 'reset_n');
  final rxPin = Logic(name: 'rx_pin');
  final top = ParticleManTop(
    clk: clk,
    resetN: resetN,
    ftdiRxPin: rxPin,
    gpioRxPin: Const(1),
    config: config,
    core0Image: File(core0Path).readAsBytesSync(),
    workerImage: File(workerPath).readAsBytesSync(),
  );
  await top.build();

  final text = StringBuffer();
  var done = false;
  var cycle = 0;
  final divisor = config.consoleBaudDivisor;
  // The bits to type, a cycle each: start, 8 data bits (low first), stop
  final typing = <int>[];
  var typed = input == null;
  void type(String s) {
    for (final c in s.codeUnits) {
      typing.addAll([for (var k = 0; k < divisor; k++) 0]);
      for (var b = 0; b < 8; b++) {
        typing.addAll([for (var k = 0; k < divisor; k++) (c >> b) & 1]);
      }
      typing.addAll([for (var k = 0; k < divisor * 2; k++) 1]);
    }
  }

  if (input != null && inputAfter == null) {
    type(input);
    typed = true;
  }
  clk.posedge.listen((_) {
    cycle++;
    if (cycle == 4) resetN.inject(1);
    rxPin.inject(typing.isEmpty ? 1 : typing.removeAt(0));
    if (top.console.sentValid.value.toBool()) {
      final c = top.console.sent.value.toInt();
      final ch = String.fromCharCode(c);
      stdout.write(ch);
      text.write(ch);
      final s = text.toString();
      if (!typed && s.contains(inputAfter!)) {
        type(input!);
        typed = true;
      }
      if (until != null && s.contains(until)) {
        done = true;
        Simulator.endSimulation();
      }
    }
  });
  resetN.inject(0);
  rxPin.inject(1);
  Simulator.setMaxSimTime(cycles * 2);
  final watch = Stopwatch()..start();
  await Simulator.run();
  stdout.writeln('\n[sim] $cycle cycles in ${watch.elapsed.inSeconds} s'
      '${until == null ? '' : done ? ', "$until" came' : ', "$until" didn\'t come'}');
  exit(until != null && !done ? 1 : 0);
}
