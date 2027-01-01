// ------------------------------------------------------------------------------
// Compiler driver: source loading, imports and program assembly
// ------------------------------------------------------------------------------

import 'dart:io';

import 'ast.dart';
import 'build_directive.dart';
import 'particle/backend.dart';
import 'particle/particle.dart';
import 'compiler.dart';
import 'errors.dart';
import 'interface.dart';
import 'lexer.dart';
import 'networks.dart';
import 'package_loader.dart';
import 'packages.dart';
import 'parser.dart';
import 'paths.dart' as p;
import 'templates.dart';
import 'tests.dart';

/// Options controlling one compilation.
class CompileOptions {
  /// Directories searched by `import`, in order (from `-I`).
  final List<String> includeDirs;

  /// Raw `-D` arguments (`NAME` or `NAME=VALUE`). Each defines an integer
  /// `const`: `NAME` alone has the value 1.
  final List<String> defines;

  /// Emit runtime array bounds checks.
  final bool boundsCheck;

  /// The Particle back end's optimisations (Road to fast Action; on by
  /// default, OPT-1). `-O0` turns them off.
  final bool optimize;

  /// Emit runtime reference checks: a null reference the compiler cannot
  /// follow (one held in a global) traps when it is used, and so does a
  /// failed allocation.
  final bool referenceCheck;

  /// Source text to use instead of a file's contents on disk, keyed by the
  /// file's absolute path with symbolic links resolved. An editor passes
  /// its unsaved text this way.
  final Map<String, String> overlays;

  /// The compiler the program is built for, one of [buildTargets]: files
  /// whose `//act:build` line is false for it are left out.
  final String target;

  /// The operating system the program is built for, one of [buildOses];
  /// null for the usual one ([defaultOs]).
  final String? os;

  /// The stack pointer the Particle startup code sets (`--stack-top`). The
  /// LLVM compiler ignores it.
  final int stackTop;

  /// Check [sources] as the files of one package, as an editor does with a
  /// package's folder: their `package` line names the package, not `main`.
  final bool asPackage;

  /// What the Particle compiler makes (`--type`), one of [outputTypes]:
  /// `bare`, a program that owns the whole core (its vector table at
  /// 0x100); `program`, a ParticleMan program run by the worker stub;
  /// `module`, a position-independent ParticleMan mini program whose entry
  /// is `ModuleMain`; `monitor`, a module the kernel starts from boot.cfg
  /// and keeps running; or `library`, a position-independent ParticleMan
  /// dynamic library that exports its `pub` functions through a dispatcher;
  /// `driver`, a library checked against the driver interface; or `os`,
  /// PARTICLE.OS, which StubOS loads at PmBootPoint
  /// (Documentation/ParticleMan/contracts.md). The LLVM compiler ignores it.
  final String type;

  const CompileOptions(
      {this.includeDirs = const [],
      this.defines = const [],
      this.boundsCheck = true,
      this.optimize = true,
      this.referenceCheck = true,
      this.overlays = const {},
      this.target = 'particle',
      this.os,
      this.stackTop = defaultStackTop,
      this.asPackage = false,
      this.type = 'bare',
      this.core,
      this.cluster,
      this.process,
      this.hardFloat = false,
      this.debug = false,
      this.tests});

  /// Emit XTRA FPU32 instructions instead of lib/float32.asm calls.
  final bool hardFloat;

  /// `--debug`: with debug information (the debug build of AT-773), and
  /// without optimisations.
  final bool debug;

  /// The package whose tests the program runs (`action test`): its test files
  /// are part of the build.
  final TestBuild? tests;

  /// `--process NAME` (CSP layer 5): build the image `spawn` starts for
  /// process NAME: its ends on channels 2 and 3, and no main of the
  /// program's own.
  final String? process;

  /// `--core N`: for a program with a network (CSP layer 4), the core whose
  /// image to build.
  final int? core;

  /// The cluster a network must fit; null for the one action.json gives
  /// (or psim's).
  final ClusterSize? cluster;

  /// The operating system this build is for.
  String? get buildOs => os ?? (target == 'particle' && forParticleMan(type) ? 'particleman' : defaultOs(target));

  /// These options for [target] (and [os], or its usual one).
  CompileOptions forTarget(String target, [String? os]) => CompileOptions(
      includeDirs: includeDirs,
      defines: defines,
      boundsCheck: boundsCheck,
      optimize: optimize,
      referenceCheck: referenceCheck,
      overlays: overlays,
      target: target,
      os: os,
      stackTop: stackTop,
      asPackage: asPackage,
      type: type,
      core: core,
      cluster: cluster,
      process: process,
      hardFloat: hardFloat,
      debug: debug,
      tests: tests);
}

/// Whether what `--type` [type] makes runs on ParticleMan. A bare program and
/// the system itself (`os`) run without a system.
bool forParticleMan(String type) => type != 'bare' && type != 'os';

/// The stack pointer set at startup when `--stack-top` is not given.
const defaultStackTop = 0x00010000;

/// The values of `--type` (see [CompileOptions.type]), the default first.
const outputTypes = ['bare', 'program', 'module', 'monitor', 'library', 'driver', 'os'];

/// Whether `--type` [type] makes a library: a driver is one too.
bool isLibraryType(String type) => type == 'library' || type == 'driver';

/// The interface every driver is checked against (`--type driver`, PM-622).
const driverInterfaceImport = 'github.com/jockm/Particle/lib/particleman/device/driver';

/// `--type library`: the file that keeps a library's exports in index order,
/// beside its first source file, named after it (modules.md, 7.4).
String exportsPathOf(List<String> sources) => p.join(
    p.dirname(sources.first), '${p.withoutExtension(p.basename(sources.first))}.exports');

/// A library's `.exports` file: its version, then its exports in index
/// order, one name a line; `#` starts a comment line.
class ExportsFile {
  final (int, int) version;
  final List<String> names;
  const ExportsFile(this.version, this.names);

  static final _versionLine = RegExp(r'^version\s+(\d+)\.(\d+)$');
  /// A function's name; one version of an overloaded function has its
  /// parameter types after it, as `put(u32, u8[])` (see [exportedName]).
  static final _name = RegExp(r'^[A-Za-z_][\w.]*(\((%T%(, %T%)*)?\))?$'
      .replaceAll('%T%', r'(ref )?[A-Za-z_][\w.]*(\[\])*'));

  /// Reads [text], the file at [path].
  static ExportsFile parse(String text, String path) {
    (int, int)? version;
    final names = <String>[];
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final where = '$path:${i + 1}';
      final m = _versionLine.firstMatch(line);
      if (m != null) {
        if (version != null || names.isNotEmpty) {
          throw CompileError('$where: the version line comes once, before the exports');
        }
        final major = int.parse(m.group(1)!), minor = int.parse(m.group(2)!);
        if (major > 0xFFFF || minor > 0xFFFF) {
          throw CompileError('$where: a version number is at most 65535');
        }
        version = (major, minor);
        continue;
      }
      if (!_name.hasMatch(line)) {
        throw CompileError("$where: '$line' is not the name of a function");
      }
      if (names.contains(line)) {
        throw CompileError("$where: '$line' is listed twice");
      }
      names.add(line);
    }
    if (version == null) {
      throw CompileError('$path: there is no version line (such as "version 1.0")');
    }
    return ExportsFile(version, names);
  }

  /// The file's text, for library [library].
  String format(String library) => [
        "# The exports of library '$library', in index order. Kept by the Action",
        '# compiler (--type library), which adds each new pub function at the end.',
        '# An index never changes within a major version: to take an export out,',
        '# raise the major version here and take it out of the list (modules.md, 7.4).',
        'version ${version.$1}.${version.$2}',
        ...names,
        '',
      ].join('\n');
}

/// Loads [sources] (and everything they import) and returns the merged
/// program. Each file is read once, however many times it is imported.
ProgramNode loadProgram(List<String> sources, CompileOptions options) {
  // Aliases may be declared after their use, or in another file, so a
  // program that declares any is loaded a second time with them resolved
  final first = _loadOnce(sources, options, const {});
  _checkRepeatedConstants(first.decls);
  // An enum's name is an alias of its integer type (AT-714)
  final aliasDecls = [
    ...first.decls.whereType<TypeAliasNode>(),
    for (final d in first.decls)
      if (d is EnumDeclNode) TypeAliasNode(d.name, d.baseType, d.loc ?? '')
  ];
  if (aliasDecls.isEmpty) {
    makeFromTemplates(first, const {}, const {});
    return _addBuiltins(first, options);
  }
  final aliases = _resolveAliases(aliasDecls, first.decls);
  final enums = {for (final d in first.decls) if (d is EnumDeclNode) d.name};
  final targets = {for (final a in first.decls.whereType<TypeAliasNode>()) a.name: a.target};
  final enumTypes = <String, String>{};
  for (final name in aliases.keys) {
    String? t = name;
    while (t != null && !enums.contains(t)) {
      t = targets[t];
    }
    if (t != null) enumTypes[name] = t;
  }
  final program = _loadOnce(sources, options, aliases, enumTypes);
  makeFromTemplates(program, aliases, enumTypes);
  return _addBuiltins(program, options);
}

/// `hash()` and `compare()` of numbers, bools and enums (AT-751, AT-767), for
/// a program that asks for the hash of anything, or compares anything.
/// `string` has its own, in lib/string.act.
void _addHashes(ProgramNode program) {
  if (program.decls.any((d) => d is FuncDeclNode && d.name == hashName)) return;
  var used = false, compared = false;
  for (final f in program.decls.whereType<FuncDeclNode>()) {
    if (f.body == null) continue;
    rewriteTree(f.body!, (x) {
      if (x is CallNode && x.name == methodCallName('hash')) used = true;
      if (x is CallNode && x.name == methodCallName('compare')) compared = true;
      return x;
    }, intoLambdas: true);
  }
  if (!used && !compared) return;
  // Every bit of the number counts in the low bits of the result
  final decls = Parser(tokenize('''${!used ? '' : '''
u32 $hashName(u32 key) { u32 h = key * 0x9E3779B1; return h ^ (h >> 16); }
u32 $hashName64(u64 key) { u32 low = key & 0xFFFFFFFF; u32 high = key >> 32; return $hashName(low ^ $hashName(high)); }
'''}${!compared ? '' : [
    for (final t in ['u32', 's32', 'u64', 's64', 'f64'])
      's32 ${compareNameOf(t)}($t a, $t b) { if (a < b) return -1; if (a > b) return 1; return 0; }\n'
  ].join()}''', fname: '<built-in>')).parseProgram().decls;
  for (final d in decls.whereType<FuncDeclNode>()) {
    d.isLazy = true;
  }
  program.decls.addAll(decls);
}

/// A constant is declared once (AT-730): a `const`, or an enum's member. Two
/// enums may have a member of the same name (AT-729; checker/enums.dart). An
/// enum's name is a type's, so no function and no variable has it too.
void _checkRepeatedConstants(List<AstNode> decls) {
  final consts = <String, String?>{};
  final members = <String, (String, String?)>{};
  final enums = <String, String?>{};
  String at(String? loc) => loc == null ? '' : ' (at $loc)';
  for (final d in decls) {
    if (d is VarDeclNode && d.isConst) {
      if (consts.containsKey(d.name)) {
        throw CompileError("constant '${d.name}' is already declared${at(consts[d.name])}").at(d.loc);
      }
      consts[d.name] = d.loc;
    } else if (d is EnumDeclNode) {
      if (enums.containsKey(d.name)) {
        throw CompileError("enum '${d.name}' is already declared${at(enums[d.name])}").at(d.loc);
      }
      enums[d.name] = d.loc;
      final own = <String>{};
      for (var i = 0; i < d.members.length; i++) {
        final m = d.members[i].$1;
        if (!own.add(m)) {
          throw CompileError("enum '${d.name}' has two members named '$m'").at(d.memberLocs[i]);
        }
        members.putIfAbsent(m, () => (d.name, d.memberLocs[i]));
      }
    }
  }
  // A variable's name is its own: no other variable, function or constant has it
  final values = <String, AstNode>{};
  for (final d in decls) {
    if (d is! VarDeclNode && d is! FuncDeclNode) continue;
    final name = d.nodeName!;
    final other = values[name];
    if (other == null) {
      values[name] = d;
    } else if (d is! FuncDeclNode || other is! FuncDeclNode) {
      final what = other is FuncDeclNode
          ? 'a function'
          : (other as VarDeclNode).isConst
              ? 'a constant'
              : 'a global variable';
      throw CompileError("'$name' is already declared, as $what${at(other.loc)}").at(d.loc);
    }
  }
  for (final d in decls) {
    if (d is VarDeclNode && d.isConst && members.containsKey(d.name)) {
      final (e, loc) = members[d.name]!;
      throw CompileError("constant '${d.name}' is already declared, as a member of enum '$e'${at(loc)}")
          .at(d.loc);
    }
    if ((d is VarDeclNode || d is FuncDeclNode) && enums.containsKey(d.nodeName)) {
      throw CompileError("'${d.nodeName}' is already declared, as an enum${at(enums[d.nodeName])}; "
              "an enum's name is a type")
          .at(d.loc);
    }
  }
}

/// Adds the built-in `osCall` ([builtinOsCall]) for Particle, unless the
/// program declares a function of that name itself.
ProgramNode _addBuiltins(ProgramNode program, CompileOptions options) {
  _addHashes(program);
  if (options.target != 'particle') return program;
  if (program.decls.any((d) => d is FuncDeclNode && d.name == builtinOsCall)) return program;
  // A prototype, marked asm: no Action body, and generated in place
  final decl = Parser(tokenize('(u32, u32) $builtinOsCall(u32 call, u32 a2, u32 a3, u32 a4);',
              fname: '<built-in>'))
          .parseProgram()
          .decls
          .single as FuncDeclNode
    ..isAsm = true
    ..isBuiltin = true;
  program.decls.add(decl);
  // chan.create() and spawn (CSP layer 5): their OS calls, for a
  // program that uses them
  var creates = false;
  var spawns = false;
  for (final f in program.decls.whereType<FuncDeclNode>()) {
    if (f.body == null) continue;
    rewriteTree(f.body!, (x) {
      if (x is CallNode && x.name == chanCreateName) creates = true;
      if (x is CallNode && x.name == spawnCallName) spawns = true;
      return x;
    });
  }
  final names = program.decls.whereType<FuncDeclNode>().map((f) => f.name).toSet();
  if (creates && !names.contains(chanCreateName)) {
    program.decls.addAll(Parser(tokenize(_chanCreateSource, fname: '<built-in>')).parseProgram().decls);
  }
  if (spawns && !names.contains(spawnCallName)) {
    program.decls.addAll(Parser(tokenize(_spawnSource, fname: '<built-in>')).parseProgram().decls);
  }
  return program;
}

/// chan.create(): a channel number of the caller's from ParticleMan
/// (PmCallChannel, 0x30), both ends on it; 0 for both when it has none free.
/// `keep` is the end the caller keeps (1 out, 2 in, 0 not known; PM-708),
/// which the channel pass works out.
const _chanCreateSource = '''
(u32, u32) $chanCreateName(u32 keep) {
    (u32 k, u32 e) = $builtinOsCall(0x30, keep, 0, 0);
    if (e != 0) return (0, 0);
    return (k, k);
}
''';

/// spawn: ParticleMan starts the process's image on a free worker and joins
/// its ends (PmCallSpawn, 0x104: the process's name; R2 how, as the channel
/// pass packs it). True when it started.
const _spawnSource = '''
bool $spawnCallName(string name, u32 how) {
    (u32 r, u32 e) = $builtinOsCall(0x104, how, name, name.len);
    return e == 0;
}
''';

/// Resolves each alias to a type that is not an alias, checking that every
/// target exists and that there are no cycles or clashing names.
Map<String, String> _resolveAliases(
    List<TypeAliasNode> aliasDecls, List<AstNode> decls) {
  const builtin = {'u8', 's8', 'u16', 's16', 'u32', 's32', 'bool', 'string'};
  final declared = <String>{
    for (final d in decls)
      if (d is TypeDefNode || d is GenericUse || d is FnTypeNode) d.nodeName!
  };
  final raw = <String, TypeAliasNode>{};
  for (final a in aliasDecls) {
    if (builtin.contains(a.name) || declared.contains(a.name)) {
      throw CompileError("${a.loc}: type '${a.name}' is already defined");
    }
    if (raw.containsKey(a.name)) {
      throw CompileError("${a.loc}: type alias '${a.name}' is already defined");
    }
    raw[a.name] = a;
  }
  final resolved = <String, String>{};
  for (final a in aliasDecls) {
    final seen = <String>{a.name};
    var target = a.target;
    while (raw.containsKey(target)) {
      if (!seen.add(target)) {
        throw CompileError("${a.loc}: type alias '${a.name}' refers to itself");
      }
      target = raw[target]!.target;
    }
    if (!builtin.contains(target) && !declared.contains(target)) {
      throw CompileError("${a.loc}: type alias '${a.name}' names unknown type '$target'");
    }
    resolved[a.name] = target;
  }
  return resolved;
}

ProgramNode _loadOnce(
    List<String> sources, CompileOptions options, Map<String, String> aliases,
    [Map<String, String> enumTypes = const {}]) {
  final allDecls = <AstNode>[];
  final seenFuncs = <String, String>{};
  final seenTypes = <String, String>{};

  final importedFiles = <String>{};
  final searchDirs = List<String>.of(options.includeDirs);
  if (!searchDirs.contains('lib')) {
    searchDirs.add('lib');
  }
  if (!searchDirs.contains('.')) {
    searchDirs.add('.');
  }

  String? resolvePath(String target, String currentFile) {
    final candidates = [
      p.join(p.dirname(currentFile), target),
      target,
      p.absolute(target),
    ];
    for (final sdir in searchDirs) {
      candidates.add(p.join(sdir, target));
      candidates.add(p.join(Directory.current.path, sdir, target));
    }
    for (final cand in candidates) {
      if (File(cand).existsSync()) {
        return p.realPath(cand);
      }
    }
    return null;
  }

  String readSource(String realP) {
    try {
      return options.overlays[realP] ?? File(realP).readAsStringSync();
    } on FileSystemException {
      throw CompileError("[Errno 2] No such file or directory: '$realP'");
    }
  }

  bool isBuilt(String realP) =>
      readBuildDirective(readSource(realP), realP)?.matches(options.target, options.buildOs) ?? true;

  // A program whose files start with 'package main;' is made of packages
  final builtSources = <String>[];
  var hasPackageLine = false;
  for (final s in sources) {
    final realS = p.realPath(s);
    if (!File(realS).existsSync() && !options.overlays.containsKey(realS)) {
      throw CompileError("[Errno 2] No such file or directory: '$s'");
    }
    if (!isBuilt(realS)) continue;
    builtSources.add(realS);
    if (scanPackage(tokenize(readSource(realS), fname: realS)) != null) hasPackageLine = true;
  }
  if (hasPackageLine) {
    final loader = PackageLoader(
        resolvePath: resolvePath,
        isBuilt: isBuilt,
        read: readSource,
        aliases: aliases,
        enumTypes: enumTypes,
        predefined: parseDefines(options.defines).keys.toSet(),
        tests: options.tests);
    // A library made of a package's files is loaded as the package itself
    if (options.asPackage || isLibraryType(options.type)) {
      loader.loadPackage(builtSources);
      if (options.type == 'driver') {
        loader.loadReference(driverInterfaceImport, '${builtSources.first}:1:0');
      }
    } else {
      loader.loadProgram(builtSources);
    }
    final program = ProgramNode(loader.decls);
    program.loadWarnings.addAll(loader.warnings);
    program.packages.addAll(loader.packages);
    program.fileImports.addAll(loader.fileImports);
    program.filePackages.addAll(loader.filePackages);
    program.dynamicPackages.addAll(loader.dynamicPackages);
    program.referencePackages.addAll(loader.referencePackages);
    program.cFiles.addAll(loader.cFiles);
    return program;
  }

  /// Reads [filePath] and what it imports; false when its build directive
  /// leaves it out of this build.
  bool ingestFile(String filePath) {
    final realP = p.realPath(filePath);
    if (importedFiles.contains(realP)) {
      return true;
    }
    importedFiles.add(realP);

    final String content;
    try {
      content = options.overlays[realP] ?? File(realP).readAsStringSync();
    } on FileSystemException {
      throw CompileError("[Errno 2] No such file or directory: '$filePath'");
    }

    if (!(readBuildDirective(content, realP)?.matches(options.target, options.buildOs) ?? true)) {
      return false;
    }
    final fileTokens = tokenize(content, fname: realP);
    final parserInst = Parser(fileTokens, aliases: aliases, enumTypes: enumTypes);
    final parsedAst = parserInst.parseProgram();

    for (final decl in parsedAst.decls) {
      if (decl is PackageNode) {
        throw CompileError("'${p.basename(realP)}' is a file of package '${decl.name}': a program "
                "that uses packages starts each of its own files with 'package main;' and imports "
                "the package's folder")
            .at(decl.loc);
      }
      if (decl is ImportNode && !decl.isFile) {
        throw CompileError("'${decl.path}' is a package: a program that imports packages starts "
                "each of its own files with 'package main;'")
            .at(decl.loc);
      }
      if (decl is ImportNode) {
        final res = resolvePath(decl.path, realP);
        if (res == null) {
          throw CompileError(
                  "Imported file '${decl.path}' not found (referenced from $realP)")
              .at(decl.loc);
        }
        ingestFile(res);
      } else {
        if (decl is FuncDeclNode) {
          if (decl.body != null) {
            // Overloads (other parameter types) are other functions
            final key = '${decl.name}(${writtenParamKey(decl)})';
            if (seenFuncs.containsKey(key)) {
              final prevF = seenFuncs[key];
              throw CompileError(
                      "Redefinition of function '${decl.name}' in $realP (previously defined in $prevF)")
                  .at(decl.loc);
            }
            seenFuncs[key] = realP;
          }
        } else if (decl is TypeDefNode) {
          seenTypes[decl.name] = realP;
        }
        allDecls.add(decl);
      }
    }
    return true;
  }

  var built = 0;
  for (final srcPath in sources) {
    if (ingestFile(srcPath)) built++;
  }
  if (sources.isNotEmpty && built == 0) {
    final os = options.buildOs;
    throw CompileError(
        'no source files are built for ${options.target}${os == null || os == 'none' ? '' : ' on $os'}: '
        'the $buildDirectiveMark line of each one leaves it out');
  }
  return ProgramNode(allDecls);
}

/// Whether the file [path] is part of a build with [options].
bool builtFor(String path, CompileOptions options) =>
    readBuildDirective(File(path).readAsStringSync(), path)?.matches(options.target, options.buildOs) ?? true;

/// Parses `-D` arguments into integer constants. `NAME` alone is 1;
/// `NAME=VALUE` takes a decimal or `0x` hexadecimal integer.
Map<String, int> parseDefines(List<String> defines) {
  final defs = <String, int>{};
  for (final d in defines) {
    final eq = d.indexOf('=');
    final name = (eq < 0 ? d : d.substring(0, eq)).trim();
    if (!RegExp(r'^[a-zA-Z_]\w*$').hasMatch(name)) {
      throw CompileError("-D $d: '$name' is not a valid identifier");
    }
    if (name == 'true' || name == 'false') {
      throw CompileError("-D $d: '$name' is built in and cannot be redefined");
    }
    if (eq < 0) {
      defs[name] = 1;
      continue;
    }
    final value = d.substring(eq + 1).trim();
    try {
      defs[name] = parseIntAuto(value);
    } on CompileError {
      throw CompileError("-D $d: the value must be an integer");
    }
  }
  return defs;
}

/// The package of [program] whose folder is [folder], if any.
PackageInfo? _packageIn(ProgramNode program, String folder) {
  for (final info in program.packages.values) {
    if (p.realPath(info.folder) == folder) return info;
  }
  return null;
}

/// A library imported `dynamic`: its name, version and export indices, from
/// the `.exports` file in its folder, which building the library writes.
ImportedLibrary importedLibrary(PackageInfo info) {
  final path = p.join(info.folder, '${info.name}.exports');
  if (!File(path).existsSync()) {
    throw CompileError("library '${info.name}' (${info.path}) has no $path: build the library "
        'first (--type library), which writes it');
  }
  final file = ExportsFile.parse(File(path).readAsStringSync(), path);
  return ImportedLibrary(info.prefix, info.name, file.version,
      {for (var i = 0; i < file.names.length; i++) exportedName(file.names[i]): i});
}

/// Compiles [sources] to assembly text for [backend] (Particle by default).
///
/// Warnings and information are added to [notes] when it is given, also
/// when compilation then fails.
String compile(List<String> sources,
    {CompileOptions options = const CompileOptions(),
    Backend? backend,
    List<CompileNote>? notes}) {
  final predefined = parseDefines(options.defines);
  final mergedAst = loadProgram(sources, options.forTarget('particle'));
  // A library made of a package's files is named after the package
  final ownPackage = isLibraryType(options.type) && sources.isNotEmpty
      ? _packageIn(mergedAst, p.dirname(p.realPath(sources.first)))
      : null;
  // A library keeps its exports' indices in its .exports file
  if (options.type == 'driver' && ownPackage == null) {
    throw CompileError('--type driver: a driver is a package: start its files with a package line');
  }
  final exportsPath = !isLibraryType(options.type) || sources.isEmpty
      ? null
      : ownPackage != null
          ? p.join(ownPackage.folder, '${ownPackage.name}.exports')
          : exportsPathOf(sources);
  final exportsFile = exportsPath != null && File(exportsPath).existsSync()
      ? ExportsFile.parse(File(exportsPath).readAsStringSync(), exportsPath)
      : null;
  final imageName = ownPackage?.name ??
      (sources.isEmpty ? 'program' : p.withoutExtension(p.basename(sources.first)));
  final cg = CodeGen(
      boundsCheck: options.boundsCheck,
      referenceCheck: options.referenceCheck,
      backend: backend ?? ParticleAsmBackend(),
      predefinedConstants: predefined,
      stackTop: options.stackTop,
      type: options.type,
      imageName: imageName)
    ..optimize = options.optimize && !options.debug
    ..debug = options.debug
    ..hardFloat = options.hardFloat;
  if (exportsPath != null) {
    cg.previousExports = exportsFile?.names;
    cg.libraryVersion = exportsFile?.version ?? (1, 0);
    cg.exportSources = {for (final s in sources) p.realPath(s)};
    cg.libraryPrefix = ownPackage?.prefix;
  }
  if (options.type == 'driver') cg.driverReference = mergedAst.referencePackages.single;
  cg.networkCore = options.core;
  cg.processImage = options.process;
  cg.networkNeedsCore = true;
  cg.clusterSize = options.cluster ?? _clusterOf(sources);
  cg.dynamicLibraries = {
    for (final prefix in mergedAst.dynamicPackages) prefix: importedLibrary(mergedAst.packages[prefix]!)
  };
  notes?.addAll(loadNotes(mergedAst));
  try {
    final out = cg.generate(mergedAst);
    // A new export is added to the file (or the file is made)
    if (exportsPath != null &&
        (exportsFile == null || exportsFile.names.join('\n') != cg.listedExports.join('\n'))) {
      File(exportsPath)
          .writeAsStringSync(ExportsFile(cg.libraryVersion, cg.listedExports).format(imageName));
    }
    // A library made of a package writes its interface (PM-621); a driver
    // is reached only through the driver interface
    if (ownPackage != null && options.type == 'library') {
      final path = p.join(ownPackage.folder, '${ownPackage.name}$interfaceSuffix');
      final text = libraryInterface(ownPackage.name, cg.libraryVersion, [
        for (final s in sources)
          if (!s.endsWith(interfaceSuffix)) p.realPath(s)
      ]);
      final file = File(path);
      if (!file.existsSync() || file.readAsStringSync() != text) file.writeAsStringSync(text);
    }
    return out;
  } finally {
    notes?.addAll(cg.notes);
  }
}

/// Compiles [sources] to LLVM IR text for a 64-bit host (action_llvm).
String compileLlvm(List<String> sources,
    {CompileOptions options = const CompileOptions(),
    bool debugInfo = true,
    List<CompileNote>? notes}) {
  final predefined = parseDefines(options.defines);
  final llvmOptions = options.forTarget('llvm', options.os);
  final mergedAst = loadProgram(sources, llvmOptions);
  final net = mergedAst.decls.whereType<NetworkNode>().firstOrNull;
  if (net != null) {
    throw CompileError("${net.loc ?? ''}: network '${net.name}': networks are built for Particle "
        'only for now');
  }
  final gen = LlvmGen(
      os: llvmOptions.buildOs,
      boundsCheck: options.boundsCheck,
      referenceCheck: options.referenceCheck,
      debugInfo: debugInfo,
      isLibrary: options.type == 'library',
      predefinedConstants: predefined);
  notes?.addAll(loadNotes(mergedAst));
  try {
    final text = gen.generate(mergedAst);
    final ownPackage = options.type == 'library' && sources.isNotEmpty
        ? _packageIn(mergedAst, p.dirname(p.realPath(sources.first)))
        : null;
    if (ownPackage != null && options.type == 'library') {
      final path = p.join(ownPackage.folder, '${ownPackage.name}$interfaceSuffix');
      final iface = libraryInterface(ownPackage.name, const (1, 0), [
        for (final s in sources)
          if (!s.endsWith(interfaceSuffix)) p.realPath(s)
      ]);
      final file = File(path);
      if (!file.existsSync() || file.readAsStringSync() != iface) file.writeAsStringSync(iface);
    }
    if (mergedAst.cFiles.isEmpty) return text;
    // For the program that links it: the first line, then the C files
    final first = text.indexOf('\n') + 1;
    return '${text.substring(0, first)}${[for (final f in mergedAst.cFiles) '$_cFileMark$f\n'].join()}'
        '${text.substring(first)}';
  } finally {
    notes?.addAll(gen.notes);
  }
}

const _cFileMark = '; C file: ';

/// The C files of the packages of a program, from its LLVM text: they are
/// compiled and linked with it.
List<String> cFilesOf(String llvmText) => [
      for (final line in llvmText.split('\n').takeWhile((l) => l.startsWith(';')))
        if (line.startsWith(_cFileMark)) line.substring(_cFileMark.length)
    ];

/// The cluster a program's network must fit: the one in the action.json
/// nearest its first file, or psim's.
ClusterSize _clusterOf(List<String> sources) =>
    sources.isEmpty ? const ClusterSize() : clusterSizeFor(p.dirname(p.realPath(sources.first)));

/// `--cluster FILE`: checks the program's network and writes the psim
/// cluster file that joins its cores, their images named
/// `<FILE's name>.core<N>.bin` beside it. Gives the cores, in order.
List<int> writeNetworkCluster(List<String> sources, String clusterPath,
    {CompileOptions options = const CompileOptions()}) {
  final program = loadProgram(sources, options.forTarget('particle'));
  final plan = planNetwork(program, options.cluster ?? _clusterOf(sources));
  if (plan == null) throw CompileError('--cluster: the program has no network');
  final stem = p.withoutExtension(p.basename(clusterPath));
  File(clusterPath).writeAsStringSync(plan.clusterJson(stem, fpu: options.hardFloat));
  return [for (final c in plan.cores) c.core];
}

/// The warnings found while loading [program] (such as an unused import).
List<CompileNote> loadNotes(ProgramNode program) => [
      for (final (msg, loc) in program.loadWarnings)
        CompileNote(NoteSeverity.warning, loc == null ? msg : '$loc: $msg')
    ];
