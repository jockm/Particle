// ------------------------------------------------------------------------------
// The subcommands of `action` (AT-719; road_to_action_tools.md, 8.1)
// ------------------------------------------------------------------------------
//
//   action build | run | test | fetch | vendor | verify | asm | lint | sim
//          | lsp | version | help
//
// `action build` and `action run` do what pbuild and llbuild do, for the
// target that --target names. The compiler is this program; the assembler, the
// linter, the simulator and the language server are the programs beside it.
// Without a command, `action` compiles one program, as before (cli.dart).

import 'dart:convert';
import 'dart:io';

import 'cli.dart';
import 'driver.dart';
import 'errors.dart';
import 'interface.dart' show interfaceSuffix;
import 'modules.dart' show moduleCommand;
import 'packages.dart' show findModule;
import 'paths.dart' as p;
import 'test_report.dart';
import 'tests.dart';

const String actionVersion = '1.0.0';

const _commands = {
  'build': 'build a program: for Particle, or for this computer with --target llvm',
  'run': 'build a program, then run it: in psim, or on this computer',
  'test': "build and run the tests of a package",
  'fetch': 'fetch the module versions that action.json requires',
  'vendor': 'copy the module versions the build uses into vendor/',
  'verify': 'check the cache and vendor/ against action.sum',
  'asm': 'the assembler (pasm)',
  'lint': 'the assembly linter (pasm_lint)',
  'sim': 'the simulator and debugger (psim)',
  'lsp': 'the language server (action_lsp)',
  'version': 'show the version',
  'help': "show this, or a command's help: action help build",
};

/// The commands that are another program, and the make target that builds it.
const _programs = {
  'asm': ('pasm', 'pasm'),
  'lint': ('pasm_lint', 'pasm-lint'),
  'sim': ('psim', 'psim'),
  'lsp': ('action_lsp', 'action-lsp'),
};

String _overview() => '''usage: action <command> [arguments]
       action [options] file.act ...      compile to assembly only (action --help)

commands:
${[for (final e in _commands.entries) '  ${e.key.padRight(9)} ${e.value}'].join('\n')}''';

const _buildHelp = '''
usage: action build [options] [files or folder]
       action run [options] [files or folder] [-- program arguments]

Builds one program of Action (.act) files, with assembly (.asm) files for
Particle, or C sources, objects and libraries for this computer. A folder
stands for all its files, but for tests (_test.act) and those for the other
target; without files, it is the current folder. `run` runs the program too,
and exits with its status.

options:
  --target TARGET       particle, or llvm: this computer, through LLVM. Without
                        it, what the nearest action.json's "target" says, and
                        particle when that is both or nothing
  -o, --output FILE     the program (default: build/NAME.bin, or
                        build/llvm/NAME)
  -I, --include DIR     a folder that import searches (repeatable)
  -D, --define SYM      a constant, NAME or NAME=VALUE (repeatable)
  -O0                   no optimisations
  -fno-bounds-check     no checks of array bounds at run time
  -fno-reference-check  no checks of empty references at run time
  -v, --verbose         show each step
  -h, --help            show this

for Particle:
  --format FORMAT       bin (default) or hex
  --type KIND           what to make: bare (default), program, module, monitor,
                        library, driver or os (action --help)
  --stack-top ADDR      the first stack pointer (default 0x00010000)
  --process NAME        the image that spawn starts for process NAME
  --float soft|hard     f32 with the routines of lib/float32.asm (soft, the
                        default) or with the core's FPU; run: in a psim with one
  --symbols FILE        write the assembler's symbols to FILE
  --debug               a debug build: with debug information, NAME.dbg, and
                        without optimisations; run: in psim's debugger, p4db
  --base ADDR           run: psim --base
  --max-cycles N        run: psim --max-cycles, which stops the program
  --no-exit-on-reset    run: psim --no-exit-on-reset

for this computer (--target llvm):
  -O1, -O2, -O3, -Os    how much clang optimises (default -O0)
  -l LIB, -L DIR        link with a library; where to look for it (repeatable)
  -g0                   no debug information
  --emit-llvm           build: stop after the .ll file
  --debug               run: in LLDB (a program has debug information anyway)

A program with a network is one image for each core, NAME.core<N>.bin, and a
cluster file for psim, NAME.json.''';

const _testHelp = '''
usage: action test [options] [folders]

Runs the tests of a package: the functions 'void testName(testing.T t)' in its
files that end _test.act. Each folder is a package; FOLDER/... is every package
with tests in it and below it. Without a folder, it is the current one.

The exit status is the number of tests that failed (at most 100).

options:
  --target TARGET       particle (in psim), or llvm: this computer. Without it,
                        as for action build
  --update              write what t.golden compares with: testdata/NAME
  --exec "COMMAND"      run each test program with this command, which gets the
                        program's name as its last argument. It passes on what
                        the program writes
  --type KIND           program: tests for ParticleMan, which --exec runs
  -I, -D, -O0, -O1, -O2, -O3, -Os, -fno-bounds-check, -fno-reference-check,
  -l, -L, -g0, -v
                        as for action build
  --max-cycles N        stop a program in psim after N cycles (default
                        100000000)
  --stack-top ADDR      the first stack pointer (default 0x00100000: a program
                        in psim has 1 MB)
  -h, --help            show this

The programs are build/test/NAME.bin, build/test/program/NAME.bin and
build/test/llvm/NAME.''';

const _moduleHelp = {
  'fetch': 'usage: action fetch\n\nFinds the nearest action.json that names a module, in this folder or above it,\n'
      'fetches the module versions it requires into the cache (\$ACTION_CACHE, or\n'
      '~/.cache/action) with git, and records their checksums in action.sum.',
  'vendor': 'usage: action vendor\n\nCopies the module versions that the build uses into vendor/, so that it builds\n'
      'without the cache and the network.',
  'verify': 'usage: action verify\n\nChecks the cache and vendor/ against action.sum, without the network.',
  'version': 'usage: action version',
};

/// Whether `action` with [argv] is given a command, and not files to compile.
bool isCommand(List<String> argv) => argv.isNotEmpty && (_commands.containsKey(argv.first) || _isUnknown(argv.first));

/// A word that can only be meant as a command: no option, path or file.
bool _isUnknown(String word) => RegExp(r'^[a-z][a-z-]*$').hasMatch(word) && !FileSystemEntity.isFileSync(word);

/// Runs `action` with [argv], a command and its arguments; gives the exit
/// status.
Future<int> runCommand(List<String> argv) async {
  final name = argv.first, rest = argv.sublist(1);
  try {
    if (!_commands.containsKey(name)) {
      throw UsageError("there is no command '$name' (see action help)");
    }
    final program = _programs[name];
    if (program != null) return await _start(_tool(program.$1, program.$2), rest);
    if (name == 'help') return await _help(rest);
    if (name == 'build' || name == 'run') return await _Build(name == 'run', rest).go();
    if (name == 'test') return await _test(rest);
    if (rest.contains('-h') || rest.contains('--help')) return await _help([name]);
    if (rest.isNotEmpty) throw UsageError("'$name' takes no arguments, and was given '${rest.first}'");
    if (name == 'version') {
      stdout.writeln('action $actionVersion');
      return 0;
    }
    moduleCommand = toolName;
    return runModuleMode('--$name', toolName);
  } on UsageError catch (e) {
    stderr.writeln('action: error: ${e.message}');
    return 2;
  } on CompileError catch (e) {
    stderr.writeln('action: error: ${e.message}');
    return 1;
  } on FileSystemException catch (e) {
    stderr.writeln('action: error: ${e.message}: ${e.path}');
    return 1;
  } on _Failed catch (e) {
    if (e.message.isNotEmpty) stderr.writeln('action: error: ${e.message}');
    return e.status;
  }
}

Future<int> _help(List<String> of) async {
  if (of.isEmpty) {
    stdout.writeln(_overview());
    return 0;
  }
  final name = of.first;
  if (!_commands.containsKey(name)) throw UsageError("there is no command '$name' (see action help)");
  final program = _programs[name];
  if (program != null) return _start(_tool(program.$1, program.$2), ['--help']);
  stdout.writeln(switch (name) {
    'build' || 'run' => _buildHelp,
    'test' => _testHelp,
    'help' => _overview(),
    _ => _moduleHelp[name]!,
  });
  return 0;
}

/// Something went wrong that isn't the program's text: a tool that is missing,
/// or one that failed and has said why.
class _Failed implements Exception {
  final String message;
  final int status;
  _Failed(this.message, [this.status = 1]);
}

// ------------------------------------------------------------- the programs

final String _exe = Platform.isWindows ? '.exe' : '';

/// The folder of the tools: where this program is, or $ACTION_TOOLS.
String get _toolDir {
  final env = Platform.environment['ACTION_TOOLS'];
  return env != null && env.isNotEmpty ? env : p.dirname(p.realPath(Platform.resolvedExecutable));
}

/// The project's folder, when the tools are in its build/tools.
String get _root => p.dirname(p.dirname(_toolDir));

String _tool(String name, String target) {
  final path = p.join(_toolDir, '$name$_exe');
  if (!File(path).existsSync()) {
    throw _Failed("$name was not found, at '$path': build it with 'make $target'");
  }
  return path;
}

/// Starts [program] in this terminal and waits for it. Ctrl-C is for the
/// program: it decides what to do.
Future<int> _start(String program, List<String> args, {String? folder}) async {
  final signals = ProcessSignal.sigint.watch().listen((_) {});
  try {
    final run = await Process.start(program, args, workingDirectory: folder, mode: ProcessStartMode.inheritStdio);
    final status = await run.exitCode;
    // Ended by a signal: as a shell gives it
    return status < 0 ? 128 - status : status;
  } on ProcessException catch (e) {
    throw _Failed("can't run '$program': ${e.message}");
  } finally {
    await signals.cancel();
  }
}

// ---------------------------------------------------------- build and run

/// Whether [path] is part of a normal build of its folder: not a test, and not
/// a library's interface.
bool isProgramFile(String path) => !path.endsWith(testSuffix) && !path.endsWith(interfaceSuffix);

/// The one target that the nearest action.json above [path] names, if it does.
String? projectTarget(String path) {
  var dir = p.realPath(FileSystemEntity.isDirectorySync(path) ? path : p.dirname(path));
  while (true) {
    final file = File(p.join(dir, 'action.json'));
    if (file.existsSync()) {
      try {
        final target = ((jsonDecode(file.readAsStringSync()) as Map)['action'] as Map?)?['target'];
        final one = target is List && target.length == 1 ? target.first : target;
        return one == 'particle' || one == 'llvm' ? one as String : null;
      } on FormatException catch (e) {
        throw CompileError('${file.path}: ${e.message}');
      } on TypeError {
        return null;
      }
    }
    final up = p.dirname(dir);
    if (up == dir) return null;
    dir = up;
  }
}

final _networkLine = RegExp(r'^\s*network\s+[A-Za-z_][A-Za-z0-9_]*\s*\{', multiLine: true);

const _particleOnly = {
  '--format', '--type', '--stack-top', '--process', '--symbols', '--base', '--no-exit-on-reset',
  '--max-cycles', '--float',
};
const _llvmOnly = {'-O1', '-O2', '-O3', '-Os', '-l', '-L', '-g', '-g0', '--emit-llvm'};
/// Where the stack of a test program starts on Particle: 1 MB of memory.
const testStackTop = 0x100000;

const _testOnly = {'--update', '--exec'};
const _notForTest = {
  '-o', '--output', '--format', '--process', '--symbols', '--base', '--no-exit-on-reset', '--emit-llvm',
  '--debug',
};
const _runOnly = {'--base', '--max-cycles', '--no-exit-on-reset'};

class _Build {
  final bool run;

  /// For `action test`: the names are folders, which [_test] takes one at a
  /// time ([tests], and the program's text in [overlays]).
  final bool forTests;
  final folders = <String>[];
  TestBuild? tests;
  Map<String, String> overlays = const {};

  /// A second attempt, whose warnings have been shown.
  bool _again = false;

  /// The options given, as they are written in [_particleOnly] and the others.
  final given = <String>{};
  /// `action test --exec`: the command that runs a test program, whose name
  /// comes after it.
  List<String>? exec;

  String? target, output, format, type, process, symbols, base, maxCycles;
  int? stackTop;

  /// `--float=hard`: the core has an FPU, and psim's gets one.
  bool hardFloat = false;
  var optimise = '-O0';
  final includes = <String>[], defines = <String>[], link = <String>[], programArgs = <String>[];
  var bounds = true, references = true, debugInfo = true, verbose = false, help = false;
  final act = <String>[], asm = <String>[], objects = <String>[];
  late String stem;

  /// The folder that was given, which names the program.
  String? _folder;

  _Build(this.run, List<String> argv, {this.forTests = false}) {
    final names = _options(argv);
    if (help) return;
    if (names.isEmpty) names.add('.');
    target ??= projectTarget(names.first) ?? 'particle';
    for (final (option, wanted) in [
      for (final o in given) (o, _particleOnly.contains(o) ? 'particle' : _llvmOnly.contains(o) ? 'llvm' : target!)
    ]) {
      if (wanted != target) throw UsageError('$option is for --target $wanted');
    }
    final wrong = given.where(forTests ? _notForTest.contains : _testOnly.contains);
    if (wrong.isNotEmpty) throw UsageError("${wrong.first} is ${forTests ? 'not ' : ''}for 'action test'");
    if (forTests) {
      if (type != null && type != 'bare' && type != 'program') {
        throw UsageError("the tests of a package can't be a $type: --type is bare or program");
      }
      if (type == 'program' && exec == null) {
        throw UsageError('--type program needs --exec, the command that runs a program on ParticleMan');
      }
      if (programArgs.isNotEmpty) throw UsageError('tests take no arguments');
      folders.addAll(names);
      return;
    }
    if (!run) {
      final only = given.where(_runOnly.contains);
      if (only.isNotEmpty) throw UsageError("${only.first} is for 'action run'");
      if (programArgs.isNotEmpty) throw UsageError("arguments after '--' are for 'action run'");
    } else if (given.contains('--emit-llvm')) {
      throw UsageError("--emit-llvm is for 'action build'");
    }
    if (target == 'particle' && programArgs.isNotEmpty) {
      throw UsageError('a program in psim takes no arguments');
    }
    names.forEach(_input);
    if (act.isEmpty && (target == 'llvm' || asm.isEmpty)) {
      throw UsageError('there are no Action files (.act) to build in ${names.map((n) => "'$n'").join(', ')}');
    }
  }

  List<String> _options(List<String> argv) {
    final names = <String>[];
    var i = 0;
    while (i < argv.length) {
      var word = argv[i++];
      if (word == '--') {
        programArgs.addAll(argv.sublist(i));
        break;
      }
      if (!word.startsWith('-') || word == '-') {
        names.add(word);
        continue;
      }
      String? inline;
      if (word.startsWith('--')) {
        final eq = word.indexOf('=');
        if (eq > 0) (word, inline) = (word.substring(0, eq), word.substring(eq + 1));
      } else if (word.length > 2 && const {'-o', '-I', '-D', '-l', '-L'}.contains(word.substring(0, 2))) {
        (word, inline) = (word.substring(0, 2), word.substring(2));
      }
      String value() {
        if (inline != null) return inline;
        if (i == argv.length || argv[i].startsWith('-') && argv[i].length > 1) throw UsageError('$word needs a value');
        return argv[i++];
      }

      given.add(word);
      switch (word) {
        case '-h' || '--help':
          help = true;
        case '-v' || '--verbose':
          verbose = true;
        case '--target':
          target = value();
          if (target != 'particle' && target != 'llvm') {
            throw UsageError("--target is particle or llvm, not '$target'");
          }
        case '-o' || '--output':
          output = value();
        case '-I' || '--include' || '--include-dir':
          includes.add(value());
        case '-D' || '--define':
          defines.add(value());
        case '-O0' || '-O1' || '-O2' || '-O3' || '-Os':
          optimise = word;
        case '-fbounds-check' || '--bounds-check':
          bounds = true;
        case '-fno-bounds-check' || '--no-bounds-check':
          bounds = false;
        case '-freference-check' || '--reference-check':
          references = true;
        case '-fno-reference-check' || '--no-reference-check':
          references = false;
        case '--format':
          format = value();
          if (format != 'bin' && format != 'hex') throw UsageError("--format is bin or hex, not '$format'");
        case '--type' || '--stack-top' || '--process':
          // As the compiler reads them, and with its messages
          final a = parseArgs([word, value(), 'x.act']);
          type = a.type ?? type;
          stackTop = a.stackTop ?? stackTop;
          process = a.process ?? process;
        case '--float':
          hardFloat = parseArgs([word, value(), 'x.act']).hardFloat;
        case '--symbols':
          symbols = value();
        case '--base':
          base = value();
        case '--exec':
          exec = value().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
          if (exec!.isEmpty) throw UsageError('--exec needs a command');
        case '--max-cycles':
          maxCycles = value();
          if ((int.tryParse(maxCycles!) ?? 0) < 1) throw UsageError("--max-cycles is a number of cycles, not '$maxCycles'");
        case '-l' || '-L':
          link.add('$word${value()}');
        case '-g':
          debugInfo = true;
        case '-g0':
          debugInfo = false;
        case '--debug' || '--no-exit-on-reset' || '--emit-llvm' || '--update':
          break;
        default:
          throw UsageError("there is no option '$word' (see action help ${forTests ? 'test' : run ? 'run' : 'build'})");
      }
      if (inline != null && word.startsWith('--') && !_takesValue.contains(word)) {
        throw UsageError('$word takes no value');
      }
    }
    if (type != null && stackTop != null) parseArgs(['--type', type!, '--stack-top', '$stackTop', 'x.act']);
    return names;
  }

  static const _takesValue = {
    '--target', '--output', '--include', '--include-dir', '--define', '--format', '--type', '--stack-top',
    '--process', '--symbols', '--base', '--max-cycles', '--float',
  };

  void _input(String name) {
    if (FileSystemEntity.isDirectorySync(name)) {
      _folder ??= p.realPath(name);
      final files = [
        for (final f in Directory(name).listSync().whereType<File>())
          if (!p.basename(f.path).startsWith('._')) p.join(name, p.basename(f.path))
      ]..sort();
      act.addAll(files.where((f) => f.endsWith('.act') && isProgramFile(f)));
      if (target == 'particle') asm.addAll(files.where((f) => f.endsWith('.asm')));
      return;
    }
    final kinds = target == 'particle' ? const ['.asm'] : const ['.c', '.o', '.a', '.so', '.dylib', '.lib', '.obj'];
    final dot = p.basename(name).lastIndexOf('.');
    final kind = dot < 0 ? '' : p.basename(name).substring(dot);
    if (kind != '.act' && !kinds.contains(kind)) {
      throw UsageError("'$name' is not a folder, or a file for --target $target (.act, ${kinds.join(', ')})");
    }
    if (!File(name).existsSync()) throw _Failed("there is no file '$name'");
    (kind == '.act' ? act : kind == '.asm' ? asm : objects).add(name);
  }

  Future<int> go() async {
    if (help) {
      stdout.writeln(_buildHelp);
      return 0;
    }
    stem = p.withoutExtension(p.basename(_folder ?? [...act, ...asm].first));
    return target == 'llvm' ? _llvm() : _particle();
  }

  void _say(String what) {
    if (verbose) stdout.writeln('==> [action] $what');
  }

  /// The constants that say which compiler and operating system this is.
  /// They come after the user's -D, which can't change them.
  List<String> _targetDefines(String? os) {
    if (target == 'particle' && forParticleMan(type ?? outputTypes.first)) os = 'particleman';
    return [
        'COMPILER_TARGET_PARTICLE=${target == 'particle' ? 1 : 0}',
        'COMPILER_TARGET_LLVM=${target == 'llvm' ? 1 : 0}',
        'COMPILER_OS_NONE=${os == null ? 1 : 0}',
        for (final o in const ['particleman', 'macos', 'linux', 'windows'])
          'COMPILER_OS_${o.toUpperCase()}=${o == os ? 1 : 0}',
      ];
  }

  CompileOptions _compileOptions({int? core, String? os}) => CompileOptions(
      includeDirs: _allIncludes,
      defines: [...defines, ..._targetDefines(os)],
      boundsCheck: bounds,
      optimize: optimise != '-O0' || !given.contains('-O0') || target == 'llvm',
      debug: given.contains('--debug') && target == 'particle',
      referenceCheck: references,
      stackTop: stackTop ?? defaultStackTop,
      type: type ?? outputTypes.first,
      core: core,
      process: process,
      hardFloat: hardFloat,
      tests: tests,
      overlays: overlays);

  late final List<String> _allIncludes = [
    if (File(p.join(_root, 'lib', 'common.inc')).existsSync()) p.join(_root, 'lib'),
    ...includes,
  ];

  void _write(String path, String Function(List<CompileNote>) make) {
    final notes = <CompileNote>[];
    try {
      final text = make(notes);
      _folderOf(path);
      File(path).writeAsStringSync(text);
    } finally {
      if (!_again) printNotes(notes, toolName);
    }
  }

  void _folderOf(String path) {
    final folder = p.dirname(path);
    if (folder.isNotEmpty) Directory(folder).createSync(recursive: true);
  }

  /// Runs a tool of the build. What it says is shown when it fails, warns or
  /// informs.
  void _step(String what, String program, List<String> args) {
    _say(what);
    final r = Process.runSync(program, args);
    final said = '${r.stdout}${r.stderr}';
    if (r.exitCode != 0) {
      stderr.write(said);
      throw _Failed('', r.exitCode);
    }
    if (verbose || RegExp('warning|info:', caseSensitive: false).hasMatch(said)) stdout.write(said);
  }

  // Particle: compile, lint, assemble

  /// The project's folder too: the compiler writes `.include "lib/alloc.asm"`,
  /// and the program may be built from anywhere.
  List<String> get _includeArgs => [
        for (final i in [..._allIncludes, _root]) ...['-I', i]
      ];

  void _assemble(List<String> sources, String to) {
    final lint = _tool('pasm_lint', 'pasm-lint'), pasm = _tool('pasm', 'pasm');
    for (final s in sources) {
      _step('Linting: $s', lint, [s, ..._includeArgs]);
    }
    _folderOf(to);
    _step('Assembling: ${sources.join(' ')} -> $to', pasm, [
      ...sources,
      ..._includeArgs,
      ...['-o', to, '--format', format ?? 'bin'],
      if (given.contains('--debug')) ...['--debug-info', '${p.withoutExtension(to)}.dbg'],
      for (final d in defines) ...['-D', d],
      if (symbols != null) ...['--symbols', symbols!],
    ]);
  }

  Future<int> _particle() async {
    // Every tool that is needed must be there before anything runs
    _tool('pasm_lint', 'pasm-lint');
    _tool('pasm', 'pasm');
    if (run) _tool('psim', 'psim');
    final to = output ?? p.join('build', '$stem.${format ?? 'bin'}');
    if (act.any((f) => _networkLine.hasMatch(File(f).readAsStringSync()))) return _network(to);

    _particleImage(p.join('build', '$stem.asm'), to);
    if (!run) return 0;
    final args = [
      to,
      if (given.contains('--debug')) '--debug',
      if (base != null) ...['--base', base!],
      if (maxCycles != null) ...['--max-cycles', maxCycles!],
      if (given.contains('--no-exit-on-reset')) '--no-exit-on-reset',
      if (hardFloat) '--fpu32',
    ];
    _say('Running: psim ${args.join(' ')}');
    return _start(_tool('psim', 'psim'), args);
  }

  void _particleImage(String text, String to) {
    final sources = [...asm];
    if (act.isNotEmpty) {
      _say('Compiling: ${act.join(' ')} -> $text');
      _write(text, (notes) => compile(act, notes: notes, options: _compileOptions()));
      sources.insert(0, text);
    }
    _assemble(sources, to);
  }

  /// A network (CSP layer 4): an image for each core, and the cluster file.
  Future<int> _network(String to) async {
    if (asm.isNotEmpty) throw UsageError('a network is built from .act files only');
    final path = p.withoutExtension(to), cluster = '$path.json';
    _folderOf(cluster);
    final cores = writeNetworkCluster(act, cluster,
        options: CompileOptions(includeDirs: _allIncludes, hardFloat: hardFloat, defines: [...defines, ..._targetDefines(null)]));
    for (final core in cores) {
      final text = p.join('build', '$stem.core$core.asm');
      _say('Compiling: ${act.join(' ')}, core $core -> $text');
      _write(text, (notes) => compile(act, notes: notes, options: _compileOptions(core: core)));
      _assemble([text], '$path.core$core.${format ?? 'bin'}');
    }
    if (!run) return 0;
    final debug = [if (given.contains('--debug')) '--debug'];
    _say('Running: psim -C $cluster ${debug.join()}');
    return _start(_tool('psim', 'psim'), ['-C', p.basename(cluster), ...debug], folder: p.dirname(cluster).isEmpty ? null : p.dirname(cluster));
  }

  // This computer: compile to LLVM IR, then clang

  static const _minLlvm = 15;

  String _clang() {
    final clang = Platform.environment['CLANG'] ?? 'clang';
    final String said;
    try {
      said = '${Process.runSync(clang, ['--version']).stdout}';
    } on ProcessException {
      throw _Failed("clang was not found ('$clang'): install LLVM $_minLlvm or later, or set CLANG");
    }
    final major = int.tryParse(RegExp(r'clang version (\d+)').firstMatch(said)?[1] ?? '');
    if (major != null && major < _minLlvm) {
      throw _Failed('$clang is LLVM $major, and LLVM $_minLlvm or later is needed: set CLANG to another clang');
    }
    return clang;
  }

  void _llvmText(String text) {
    _say('Compiling: ${act.join(' ')} -> $text');
    _write(
        text,
        (notes) => compileLlvm(act,
            notes: notes, options: _compileOptions(os: Platform.operatingSystem), debugInfo: debugInfo));
  }

  /// The .ll file names no machine: clang compiles it for this computer.
  void _linkLlvm(String clang, String text, String to) => _step('Linking: $to', clang,
      ['-Wno-override-module', optimise, if (debugInfo) '-g', text, ...cFilesOf(File(text).readAsStringSync()), ...objects, ...link, '-o', to]);

  Future<int> _llvm() async {
    final only = given.contains('--emit-llvm'), debug = given.contains('--debug');
    if (debug && !debugInfo) throw UsageError("--debug can't be used with -g0");
    final clang = only ? '' : _clang();
    var to = output ?? p.join('build', 'llvm', stem);
    final text = only && to.endsWith('.ll') ? to : '$to.ll';
    if (Platform.isWindows && !p.basename(to).contains('.')) to = '$to.exe';
    _llvmText(text);
    if (only) return 0;
    _linkLlvm(clang, text, to);
    if (!run) return 0;
    final program = File(to).absolute.path;
    if (debug) {
      final script = p.join(_root, 'apps/tools/action/lldb/action_lldb.py');
      return _start(Platform.environment['LLDB'] ?? 'lldb',
          ['-o', 'command script import "$script"', '--', program, ...programArgs]);
    }
    _say('Running: $to ${programArgs.join(' ')}');
    return _start(program, programArgs);
  }
}

// ------------------------------------------------------------------- tests

Future<int> _test(List<String> argv) async {
  final build = _Build(true, argv, forTests: true);
  if (build.help) {
    stdout.writeln(_testHelp);
    return 0;
  }
  final folders = <String>{};
  for (final name in build.folders) {
    final all = name == '...' || name.endsWith('/...');
    final folder = !all ? name : name == '...' ? '.' : name.substring(0, name.length - 4);
    if (!Directory(folder).existsSync()) throw UsageError("there is no folder '$folder': action test takes folders");
    if (all) {
      folders.addAll(_foldersWithTests(folder));
    } else {
      folders.add(p.normalize(folder));
    }
  }
  if (folders.isEmpty) throw _Failed('there are no tests in ${build.folders.join(', ')}');

  var ok = 0, failed = 0, notRun = 0;
  for (final folder in folders) {
    if (folders.length > 1) stdout.writeln('$folder:');
    final report = await build._testFolder(folder);
    ok += report.ok;
    failed += report.failed;
    notRun += report.notRun;
  }
  final run = ok + failed;
  stdout.writeln('$run ${run == 1 ? 'test' : 'tests'}: $ok ok, $failed failed${notRun == 0 ? '' : ', $notRun not run'}');
  // A program that ends before its first test has failed too
  final status = failed == 0 && notRun > 0 ? 1 : failed;
  return status > 100 ? 100 : status;
}

/// [folder] and the folders below it that have test files.
List<String> _foldersWithTests(String folder) {
  final found = <String>[];
  void look(String at) {
    final here = Directory(at).listSync(followLinks: false);
    if (here.any((e) => e is File && _isTestFile(e.path))) found.add(p.normalize(at));
    for (final d in here.whereType<Directory>()) {
      final name = p.basename(d.path);
      if (name.startsWith('.') || const {'build', 'vendor', 'testdata'}.contains(name)) continue;
      look(p.join(at, name));
    }
  }

  look(folder);
  return found..sort();
}

bool _isTestFile(String path) => path.endsWith(testSuffix) && !p.basename(path).startsWith('._');

extension on _Build {
  /// Builds the tests of the package in [name], and runs them.
  Future<TestReport> _testFolder(String name) async {
    final folder = p.realPath(name);
    final files = [
      for (final f in Directory(folder).listSync().whereType<File>())
        if (!p.basename(f.path).startsWith('._')) p.join(folder, p.basename(f.path))
    ]..sort();
    if (!files.any(_isTestFile)) throw _Failed("there are no tests in '$name': no file ends $testSuffix");
    final module = findModule(folder);
    if (module == null || !folder.startsWith('${module.root}/')) {
      throw _Failed("'$name' is not a package's folder: an action.json above it must name the module "
          '("module": { "name": "..." })');
    }
    final importPath = '${module.name}/${folder.substring(module.root.length + 1)}';
    final main = p.join(folder, testMainFile);
    act
      ..clear()
      ..add(main);
    asm
      ..clear()
      ..addAll([if (target == 'particle') ...files.where((f) => f.endsWith('.asm'))]);

    // The tests are found by reading the package's files; then main can call them
    final found = TestBuild(folder);
    final options = _compileOptions().forTarget(target!, target == 'llvm' ? Platform.operatingSystem : null);
    for (final f in files.where(_isTestFile)) {
      if (builtFor(f, options)) found.read(f);
    }
    if (found.tests.isEmpty) throw _Failed("there are no tests for $target in '$name'");
    tests = found;
    overlays = {main: found.mainText(importPath)};

    // Tests with what they test are larger than most programs. A ParticleMan
    // program has all of its core's memory
    if (type != 'program') stackTop ??= testStackTop;

    final stem = p.basename(folder);
    String program;
    List<String> args;
    if (target == 'llvm') {
      final clang = _clang();
      program = p.absolute(p.join('build', 'test', 'llvm/$stem$_exe'));
      final text = p.join('build', 'test', 'llvm/$stem.ll');
      _asWritten(() => _llvmText(text));
      _linkLlvm(clang, text, program);
      args = const [];
    } else {
      program = _tool('psim', 'psim');
      final made = type == null || type == 'bare' ? stem : '$type/$stem';
      final image = p.join('build', 'test', '$made.bin');
      _asWritten(() => _particleImage(p.join('build', 'test', '$made.asm'), image));
      var memory = 0x20000;
      while (memory < (stackTop ?? 0)) {
        memory *= 2;
      }
      args = [image, '--mem-size', '$memory', '--max-cycles', maxCycles ?? '100000000', if (hardFloat) '--fpu32'];
    }
    if (exec case final command?) {
      args = [...command.skip(1), target == 'llvm' ? program : args.first];
      program = command.first;
    }
    final report = TestReport(found, stdout.write,
        update: given.contains('--update'), dropReturns: Platform.isWindows && target == 'llvm');
    report.end(await _listen(program, args, report.add));
    return report;
  }

  /// Compiles with [compile]. A mistake in a call of the tests' T is reported
  /// as the test has it, without the place that was added.
  void _asWritten(void Function() compile) {
    try {
      compile();
    } on CompileError {
      final placed = tests;
      tests = TestBuild(placed!.folder, withPlaces: false);
      _again = true;
      compile();
      rethrow;
    }
  }
}

/// Runs [program], and gives what it writes to [output].
Future<int> _listen(String program, List<String> args, void Function(List<int>) output) async {
  final signals = ProcessSignal.sigint.watch().listen((_) {});
  try {
    final run = await Process.start(program, args);
    await run.stdin.close();
    await Future.wait([run.stdout.forEach(output), run.stderr.forEach(output)]);
    final status = await run.exitCode;
    return status < 0 ? 128 - status : status;
  } on ProcessException catch (e) {
    throw _Failed("can't run '$program': ${e.message}");
  } finally {
    await signals.cancel();
  }
}
