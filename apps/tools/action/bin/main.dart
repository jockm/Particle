// =============================================================================
// action - Action Systems Language Compiler
// Target: Particle 32-bit RISC Architecture (16-bit Compact Instruction Set)
// =============================================================================
//
// `action <command>` builds, runs and more: see `action help`. Without a
// command, it compiles one or more Action (.act) source files to Particle
// assembly: see `action --help`.

import 'dart:io';

import 'package:action/action.dart';

Future<void> main(List<String> arguments) async {
  exitCode = isCommand(arguments) ? await runCommand(arguments) : runCli(arguments);
}
