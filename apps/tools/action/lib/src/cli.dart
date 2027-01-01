// ------------------------------------------------------------------------------
// Command-line interface
// ------------------------------------------------------------------------------
//
// A small hand-written option parser that accepts the same options as the
// Python compiler's argparse interface:
//
//   action [-h] [-o OUTPUT] [-D DEFINE] [-I INCLUDE_DIR]
//          [-fbounds-check] [-fno-bounds-check]
//          [-freference-check] [-fno-reference-check] [--stack-top ADDR]
//          [--type KIND] sources [sources ...]
//   action --fetch | --vendor | --verify
//
// The subcommands (action build, action run, ...) are in commands.dart.
//
// action_llvm takes the same options except --stack-top and --type, and
// -g / -g0 for debug information.

import 'dart:io';

import 'driver.dart';
import 'errors.dart';
import 'modules.dart';
import 'paths.dart' as p;

const String toolName = 'action';
const String llvmToolName = 'action_llvm';

const String usageLine =
    'usage: $toolName [-h] [-o OUTPUT] [-D DEFINE] [-I INCLUDE_DIR] [-fbounds-check]\n'
    '              [-fno-bounds-check] [-freference-check] [-fno-reference-check]\n'
    '              [--stack-top ADDR] [--type KIND] [--core N] [--cluster FILE]\n'
    '              [--process NAME] [--float soft|hard] [--debug]\n'
    '              sources [sources ...]\n'
    '       $toolName --fetch | --vendor | --verify\n'
    '       $toolName <command> [arguments]   (see $toolName help)';

const String helpText = '''$usageLine

Action Systems Language Compiler for Particle

positional arguments:
  sources               Input Action source file(s) (.act)

options:
  -h, --help            show this help message and exit
  -o, --output OUTPUT   Output assembly file (.asm)
  -D, --define DEFINE   Predefine symbol (KEY[=VALUE])
  -I, --include-dir INCLUDE_DIR
                        Add include search directory
  -fbounds-check        Enable runtime array bounds checking (default)
  -fno-bounds-check     Disable runtime array bounds checking
  -O0                   No optimisations (Road to fast Action; they are on by default)
  -freference-check     Enable runtime null reference checking (default)
  -fno-reference-check  Disable runtime null reference checking
  --stack-top ADDR      Initial stack pointer, set at startup (default 0x00010000);
                        a multiple of 4
  --type KIND           What to make: bare (default), a program that owns the
                        core, its vector table at 0x100; program, a
                        ParticleMan program for the worker stub, at 0x1000
                        with an image header and no vector table; module,
                        a ParticleMan mini program that loads anywhere, its
                        entry ModuleMain; monitor, a module that the kernel
                        starts from boot.cfg; library, a ParticleMan library
                        that loads anywhere, exporting its pub functions and
                        keeping their order in <first source>.exports; or
                        driver, a library checked against the driver
                        interface (lib/particleman/device/driver); or os,
                        PARTICLE.OS for StubOS, at 0x2000 with an image
                        header and no vector table
  --float soft|hard     f32 with the routines of lib/float32.asm (soft, the
                        default), or with the core's FPU (hard)
  --debug               Debug information (.debug lines, for pasm --debug-info),
                        and no optimisations
  --core N              For a program with a network: build core N's image,
                        its process and its channel ends
  --cluster FILE        For a program with a network: write the psim cluster
                        file that joins its cores (their images named
                        <FILE's name>.core<N>.bin beside it), print the
                        cores it uses, and build nothing
  --process NAME        Build the image spawn starts for process NAME (with
                        --type program: <program>.<NAME>.prg)'''
    '\n\nmodules (in the folder of action.json or below it; see action.json "requires"):\n  --fetch               Fetch the required module versions with git into the\n                        cache (\$ACTION_CACHE, or ~/.cache/action) and record\n                        their checksums in action.sum\n  --vendor              Copy the module versions the build uses into vendor/\n  --verify              Check the cache and vendor/ against action.sum';

const String llvmUsageLine =
    'usage: $llvmToolName [-h] [-o OUTPUT] [-D DEFINE] [-I INCLUDE_DIR] [-g] [-g0]\n'
    '              [-fbounds-check] [-fno-bounds-check] [-freference-check]\n'
    '              [-fno-reference-check] sources [sources ...]\n'
    '       $llvmToolName --fetch | --vendor | --verify';

const String llvmHelpText = '''$llvmUsageLine

Action Systems Language Compiler for LLVM: writes LLVM IR (.ll) for a 64-bit
host. Use llbuild to compile and link it.

positional arguments:
  sources               Input Action source file(s) (.act)

options:
  -h, --help            show this help message and exit
  -o, --output OUTPUT   Output LLVM IR file (.ll)
  -D, --define DEFINE   Predefine symbol (KEY[=VALUE])
  -I, --include-dir INCLUDE_DIR
                        Add include search directory
  -g                    Emit debug information (default)
  -g0                   Emit no debug information
  -fbounds-check        Enable runtime array bounds checking (default)
  -fno-bounds-check     Disable runtime array bounds checking
  -O0                   No optimisations (Road to fast Action; they are on by default)
  -freference-check     Enable runtime null reference checking (default)
  -fno-reference-check  Disable runtime null reference checking'''
    '\n\nmodules (in the folder of action.json or below it; see action.json "requires"):\n  --fetch               Fetch the required module versions with git into the\n                        cache (\$ACTION_CACHE, or ~/.cache/action) and record\n                        their checksums in action.sum\n  --vendor              Copy the module versions the build uses into vendor/\n  --verify              Check the cache and vendor/ against action.sum';

/// argparse-style option names used in error messages.
const _displayName = {
  'output': '-o/--output',
  'define': '-D/--define',
  'include': '-I/--include-dir',
  'stack': '--stack-top',
  'type': '--type',
  'core': '--core',
  'cluster': '--cluster',
  'process': '--process',
  'float': '--float',
};

/// Parsed command-line arguments.
class CliArgs {
  final List<String> sources = [];
  String? output;
  final List<String> defines = [];
  final List<String> includeDirs = [];
  bool boundsCheck = true;

  /// Road to fast Action: `-O0` turns the optimisations off (OPT-1: they
  /// are on by default), to compare or to find a fault.
  bool optimize = true;
  bool referenceCheck = true;
  bool debugInfo = true;
  bool help = false;

  /// --stack-top, when given
  int? stackTop;

  /// --type, when given (one of [outputTypes])
  String? type;

  /// --core and --cluster, when given (a network's core; its cluster file)
  int? core;
  String? cluster;

  /// --process, when given (the process whose image to build)
  String? process;

  /// --float=soft|hard (default: soft)
  bool hardFloat = false;

  /// --debug: debug information, and no optimisations
  bool debug = false;

  /// `--fetch`, `--vendor` or `--verify`, when given: work on the modules
  /// instead of compiling
  String? moduleMode;
}

/// Raised for invalid command-line usage (argparse exits with status 2).
class UsageError implements Exception {
  final String message;
  UsageError(this.message);
}

/// Parses [argv]. Options may be given as `-o FILE`, `-oFILE`,
/// `--output FILE` or `--output=FILE`; `--` ends option parsing.
CliArgs parseArgs(List<String> argv, {bool llvm = false}) {
  final a = CliArgs();
  var i = 0;
  var optionsDone = false;

  String takeValue(String opt, String? inline) {
    if (inline != null) return inline;
    if (i + 1 >= argv.length || (argv[i + 1].startsWith('-') && argv[i + 1] != '-')) {
      throw UsageError('argument $opt: expected one argument');
    }
    i++;
    return argv[i];
  }

  final valueOpts = {
    if (!llvm) '--stack-top': 'stack',
    '--type': 'type',
    if (!llvm) '--core': 'core',
    if (!llvm) '--cluster': 'cluster',
    if (!llvm) '--process': 'process',
    if (!llvm) '--float': 'float',
    '-o': 'output',
    '--output': 'output',
    '-D': 'define',
    '--define': 'define',
    '-I': 'include',
    '--include-dir': 'include',
  };

  void store(String kind, String value) {
    switch (kind) {
      case 'output':
        a.output = value;
      case 'define':
        a.defines.add(value);
      case 'include':
        a.includeDirs.add(value);
      case 'stack':
        final v = value.toLowerCase().startsWith('0x')
            ? int.tryParse(value.substring(2), radix: 16)
            : int.tryParse(value);
        if (v == null || v <= 0 || v > 0xFFFFFFFF || v % 4 != 0) {
          throw UsageError("argument --stack-top: '$value' is not an address that is a "
              'multiple of 4 (such as 0x00010000)');
        }
        a.stackTop = v;
      case 'core':
        final v = int.tryParse(value);
        if (v == null || v < 0 || v > 255) {
          throw UsageError("argument --core: '$value' is not a core number (0 to 255)");
        }
        a.core = v;
      case 'cluster':
        a.cluster = value;
      case 'process':
        a.process = value;
      case 'float':
        if (value != 'soft' && value != 'hard') {
          throw UsageError("argument --float: invalid choice: '$value' (choose from 'soft', 'hard')");
        }
        a.hardFloat = value == 'hard';
      case 'type':
        if (!outputTypes.contains(value)) {
          throw UsageError("argument --type: invalid choice: '$value' "
              "(choose from ${outputTypes.map((k) => "'$k'").join(', ')})");
        }
        a.type = value;
    }
  }

  final unknown = <String>[];
  while (i < argv.length) {
    final arg = argv[i];
    if (optionsDone || !arg.startsWith('-') || arg == '-') {
      a.sources.add(arg);
    } else if (arg == '--') {
      optionsDone = true;
    } else if (arg == '-h' || arg == '--help') {
      a.help = true;
    } else if (arg == '--fetch' || arg == '--vendor' || arg == '--verify') {
      if (a.moduleMode != null && a.moduleMode != arg) {
        throw UsageError('argument $arg: not allowed with argument ${a.moduleMode}');
      }
      a.moduleMode = arg;
    } else if (arg == '-fbounds-check') {
      a.boundsCheck = true;
    } else if (arg == '-fno-bounds-check') {
      a.boundsCheck = false;
    } else if (arg == '-O0') {
      a.optimize = false;
    } else if (arg == '-O' || arg == '-O1') {
      a.optimize = true;
    } else if (!llvm && arg == '--debug') {
      a.debug = true;
    } else if (arg == '-freference-check') {
      a.referenceCheck = true;
    } else if (arg == '-fno-reference-check') {
      a.referenceCheck = false;
    } else if (llvm && arg == '-g') {
      a.debugInfo = true;
    } else if (llvm && arg == '-g0') {
      a.debugInfo = false;
    } else if (arg.startsWith('--')) {
      final eq = arg.indexOf('=');
      final name = eq < 0 ? arg : arg.substring(0, eq);
      final inline = eq < 0 ? null : arg.substring(eq + 1);
      final kind = valueOpts[name];
      if (kind == null) {
        unknown.add(arg);
      } else {
        store(kind, takeValue(_displayName[kind]!, inline));
      }
    } else {
      final short = arg.substring(0, 2);
      final kind = valueOpts[short];
      if (kind == null) {
        unknown.add(arg);
      } else {
        final inline = arg.length > 2 ? arg.substring(2) : null;
        store(kind, takeValue(_displayName[kind]!, inline));
      }
    }
    i++;
  }
  if (a.help) return a;
  if (a.moduleMode != null) {
    if (a.sources.isNotEmpty) {
      throw UsageError('argument ${a.moduleMode}: takes no source files');
    }
    if (unknown.isNotEmpty) {
      throw UsageError('unrecognized arguments: ${unknown.join(' ')}');
    }
    return a;
  }
  if (a.sources.isEmpty) {
    throw UsageError('the following arguments are required: sources');
  }
  if (llvm && a.type != null && a.type != 'library') {
    throw UsageError('argument --type: action_llvm supports only --type library');
  }
  if (a.type != null && a.type != 'bare' && a.stackTop != null) {
    throw UsageError('argument --stack-top: not allowed with --type ${a.type} '
        '(${switch (a.type) {
          'program' => 'the worker stub sets the stack pointer',
          'os' => 'it sets the stack pointer to the top of memory',
          _ => 'its host sets the stack pointer'
        }})');
  }
  if (a.cluster != null && a.core != null) {
    throw UsageError('argument --cluster: not allowed with argument --core');
  }
  if (unknown.isNotEmpty) {
    throw UsageError('unrecognized arguments: ${unknown.join(' ')}');
  }
  return a;
}

/// Runs the compiler with [argv] and returns the process exit code. With
/// [llvm], it is action_llvm and writes LLVM IR.
int runCli(List<String> argv, {bool llvm = false}) {
  final tool = llvm ? llvmToolName : toolName;
  final CliArgs args;
  try {
    args = parseArgs(argv, llvm: llvm);
  } on UsageError catch (e) {
    stderr.writeln(llvm ? llvmUsageLine : usageLine);
    stderr.writeln('$tool: error: ${e.message}');
    return 2;
  }
  if (args.help) {
    stdout.writeln(llvm ? llvmHelpText : helpText);
    return 0;
  }
  moduleCommand = tool;
  if (args.moduleMode != null) return runModuleMode(args.moduleMode!, tool);

  if (args.cluster != null) {
    try {
      final dir = p.dirname(args.cluster!);
      if (dir.isNotEmpty) Directory(dir).createSync(recursive: true);
      final cores = writeNetworkCluster(args.sources, args.cluster!,
          options: CompileOptions(includeDirs: args.includeDirs, defines: args.defines));
      stdout.writeln(cores.join(' '));
      return 0;
    } on CompileError catch (e) {
      stderr.writeln('$tool: error: ${e.message}');
      return 1;
    }
  }

  var output = args.output;
  if (output == null || output.isEmpty) {
    final base = p.withoutExtension(p.basename(args.sources[0]));
    output = llvm ? p.join('build', 'llvm', '$base.ll') : p.join('build', '$base.asm');
  }

  final outDir = p.dirname(output);
  if (outDir.isNotEmpty) {
    Directory(outDir).createSync(recursive: true);
  }

  final notes = <CompileNote>[];
  final options = CompileOptions(
      includeDirs: args.includeDirs,
      defines: args.defines,
      boundsCheck: args.boundsCheck,
      optimize: args.optimize,
      referenceCheck: args.referenceCheck,
      stackTop: args.stackTop ?? defaultStackTop,
      type: args.type ?? outputTypes.first,
      core: args.core,
      process: args.process,
      hardFloat: args.hardFloat,
      debug: args.debug);
  try {
    final code = llvm
        ? compileLlvm(args.sources, notes: notes, options: options, debugInfo: args.debugInfo)
        : compile(args.sources, notes: notes, options: options);
    File(output).writeAsStringSync(code);
  } on CompileError catch (e) {
    printNotes(notes, tool);
    stderr.writeln('$tool: error: ${e.message}');
    return 1;
  }
  printNotes(notes, tool);
  return 0;
}

/// Warnings and information go to stderr; they do not change the exit
/// status.
void printNotes(List<CompileNote> notes, String tool) {
  for (final n in notes) {
    stderr.writeln(n.format(tool));
  }
}

/// `--fetch`, `--vendor` or `--verify`, for the module whose action.json
/// is in the current folder or one above it.
int runModuleMode(String mode, String tool) {
  try {
    final main = findModuleFile(Directory.current.path);
    if (main == null) {
      stderr.writeln('$tool: error: no action.json naming a module was found in this folder or '
          'above it; add "module": { "name": "..." } to the "action" section of action.json');
      return 1;
    }
    switch (mode) {
      case '--fetch':
        fetchModules(main).forEach(stdout.writeln);
      case '--vendor':
        vendorModules(main).forEach(stdout.writeln);
      default:
        final (lines, ok) = verifyModules(main);
        lines.forEach(stdout.writeln);
        if (!ok) {
          stderr.writeln('$tool: error: some modules do not match action.sum');
          return 1;
        }
    }
    return 0;
  } on CompileError catch (e) {
    stderr.writeln('$tool: error: ${e.message}');
    return 1;
  }
}
