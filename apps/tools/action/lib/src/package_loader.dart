// ------------------------------------------------------------------------------
// Loading a program made of packages
// ------------------------------------------------------------------------------
//
// Used when the program's files start with `package main;`. Each imported
// package is a folder of files with the same `package` line; it is loaded
// once, before the files that import it, and an import cycle is an error.
// File imports (`import "x.act";`) still work: the file joins the package
// that imports it. The prelude (lib/string.act and lib/integer.act) is
// loaded first: its names are seen everywhere. See packages.dart for how names are rewritten.

import 'dart:io';

import 'ast.dart';
import 'errors.dart';
import 'interface.dart';
import 'lexer.dart';
import 'modules.dart';
import 'packages.dart';
import 'parser.dart';
import 'paths.dart' as p;
import 'scope_resolve.dart';
import 'tests.dart';

/// One file of a package being loaded: its tokens and its imports.
class _UnitFile {
  final String path;
  final List<Token> tokens;
  final Map<String, PackageInfo> imports = {};
  final Map<String, String> importLocs = {};
  final Set<String> used = {};
  _UnitFile(this.path, this.tokens);
}

class PackageLoader {
  final String? Function(String target, String fromFile) resolvePath;
  final bool Function(String path) isBuilt;
  final String Function(String path) read;
  final Map<String, String> aliases;
  final Map<String, String> enumTypes;
  final Set<String> predefined;

  /// The package whose tests are part of the build (`action test`).
  final TestBuild? tests;

  final List<AstNode> decls = [];
  final List<(String, String?)> warnings = [];
  final Map<String, PackageInfo> packages = {};
  final Map<String, Map<String, PackageInfo>> fileImports = {};
  final Map<String, PackageInfo> filePackages = {};

  /// The prefixes of the packages imported `dynamic` (libraries), and of
  /// those imported without it: a package is imported one way only.
  final Set<String> dynamicPackages = {};
  final Map<String, String> _staticImportLocs = {}, _dynamicImportLocs = {};

  /// The prefixes of the interfaces loaded by [loadReference].
  final Set<String> referencePackages = {};

  /// The C files (.c) in the folders of the imported packages that are part
  /// of this build (AT-718).
  final List<String> cFiles = [];

  /// Loads the interface of the package [importPath], not imported but
  /// checked against (the driver interface, PM-622). Call it after
  /// [loadPackage] or [loadProgram].
  PackageInfo loadReference(String importPath, String loc) {
    final info = _import(importPath, loc, isDynamic: true);
    referencePackages.add(info.prefix);
    return info;
  }

  final Map<String, PackageInfo> _byFolder = {};
  final List<String> _loading = [];
  final Set<String> _plainFiles = {};
  final Map<String, String> _seenFuncs = {};
  ModuleInfo? _module;
  BuildList? _buildList;
  /// The files of the prelude, loaded before everything else.
  final List<String> _preludePaths = [];
  static const preludeFiles = ['string.act', 'integer.act'];

  /// Finds and loads the prelude; [required] when the program needs it.
  void _loadPrelude(String from, {required bool required}) {
    for (final f in preludeFiles) {
      final path = resolvePath('lib/$f', from) ?? resolvePath(f, from);
      if (path == null) {
        if (!required) continue;
        throw CompileError("the prelude file lib/$f was not found: a program with packages needs it "
            '(add its folder with -I)');
      }
      _preludePaths.add(path);
      final before = decls.length;
      _loadPlain(path);
      for (final d in decls.sublist(before)) {
        if (d is FuncDeclNode) d.inPrelude = true;
      }
    }
  }
  late String _startDir;

  PackageLoader(
      {required this.resolvePath,
      required this.isBuilt,
      required this.read,
      required this.aliases,
      this.enumTypes = const {},
      required this.predefined,
      this.tests});

  List<Token> _tokens(String path) {
    final tokens = tokenize(read(path), fname: path);
    return tests?.change(path, tokens) ?? tokens;
  }

  /// Loads the program whose own files are [sources] (`package main;`).
  void loadProgram(List<String> sources) {
    _startDir = p.dirname(p.realPath(sources.first));
    _loadPrelude(sources.first, required: true);
    _loadUnit([for (final s in sources) p.realPath(s)], null, 'main', null, null);
  }

  /// Loads the files of one package's folder, [sources], on their own, as
  /// an editor checks them: as if a program imported the package.
  void loadPackage(List<String> given) {
    // A library's interface file is written from these, not one of them
    final sources = [for (final s in given) if (!s.endsWith(interfaceSuffix)) s];
    if (sources.isEmpty) {
      throw CompileError('${given.first}: an interface file is written by building the library; '
          "give the library's source files");
    }
    final folder = p.dirname(p.realPath(sources.first));
    _startDir = folder;
    _loadPrelude(sources.first, required: false);
    final module = _module = findModule(folder);
    if (module == null || !folder.startsWith('${module.root}/')) {
      throw CompileError("${sources.first}: checking package files needs the module's name: add "
          "\"module\": { \"name\": \"...\" } to the \"action\" section of the project's action.json");
    }
    final rel = folder.substring(module.root.length + 1);
    final importPath = '${module.name}/$rel';
    final prefix = packagePrefix(rel, importPath, '${sources.first}:1:0');
    _loading.add(folder);
    final info = _loadUnit([for (final s in sources) p.realPath(s)], prefix, null, importPath, folder);
    _loading.removeLast();
    _byFolder[folder] = info!;
  }

  /// Loads a file that belongs to no package (the prelude, and files it
  /// imports): its names are seen everywhere.
  void _loadPlain(String path) {
    if (!_plainFiles.add(path) || !isBuilt(path)) return;
    final ast = Parser(_tokens(path), aliases: aliases, enumTypes: enumTypes).parseProgram();
    for (final d in ast.decls) {
      if (d is ImportNode) {
        final res = resolvePath(d.path, path);
        if (res == null) {
          throw CompileError("Imported file '${d.path}' not found (referenced from $path)").at(d.loc);
        }
        _loadPlain(res);
      } else if (d is PackageNode) {
        throw CompileError('$path: the prelude cannot be a package file');
      } else {
        _add(d, path);
      }
    }
  }

  void _add(AstNode d, String path) {
    if (d is FuncDeclNode && d.body != null) {
      // Overloads (other parameter types) are other functions
      final key = '${d.name}(${writtenParamKey(d)})';
      final prev = _seenFuncs[key];
      if (prev != null) {
        throw CompileError("Redefinition of function '${sourceName(d.name)}' in $path (previously defined in $prev)")
            .at(d.loc);
      }
      _seenFuncs[key] = path;
    }
    decls.add(d);
  }

  /// The package imported as [importPath] from [loc] (loading it first).
  /// A dynamic import reads the library's interface (PM-621) when its
  /// folder has one; anything else reads the package's source files.
  PackageInfo _import(String importPath, String loc, {bool isDynamic = false}) {
    _module ??= findModule(_startDir);
    final module = _module;
    if (module == null) {
      throw CompileError("$loc: importing the package '$importPath' needs the module's name: add "
          "\"module\": { \"name\": \"...\" } to the \"action\" section of the project's action.json");
    }
    final String prefix;
    final String folder;
    final String root;
    if (importPath.startsWith('${module.name}/') || importPath == module.name) {
      final rel = importPath == module.name ? '' : importPath.substring(module.name.length + 1);
      prefix = packagePrefix(rel, importPath, loc);
      folder = p.join(module.root, rel);
      root = module.root;
    } else {
      // A package of another module: through the build list
      final BuildList list;
      try {
        list = _buildList ??= buildList(module.file);
      } on ModuleError catch (e) {
        throw CompileError('$loc: ${e.message}');
      }
      final dep = list.moduleOf(importPath);
      if (dep == null) {
        throw CompileError("$loc: no required module provides the package '$importPath'; add its "
            'module to "requires" in ${p.join(module.root, 'action.json')}, then '
            '${commandHint('--fetch')}');
      }
      final rel = importPath == dep.path ? '' : importPath.substring(dep.path.length + 1);
      packagePrefix(rel, importPath, loc);
      prefix = modulePrefix(dep.path, rel);
      folder = p.join(dep.dir, rel);
      root = dep.dir;
    }
    final known = _byFolder[folder];
    if (known != null) return known;
    if (_loading.contains(folder)) {
      final cycle = [..._loading.skipWhile((f) => f != folder), folder]
          .map((f) => f.startsWith('$root/') ? f.substring(root.length + 1) : f)
          .join(' -> ');
      throw CompileError('$loc: import cycle: $cycle');
    }
    final dir = Directory(folder);
    if (!dir.existsSync()) {
      throw CompileError("$loc: package '$importPath' not found (no folder $folder)");
    }
    // Not the ._ files that macOS makes on some drives
    final here = [
      for (final f in dir.listSync().whereType<File>())
        if (!p.basename(f.path).startsWith('._')) p.realPath(f.path)
    ]..sort();
    final all = [
      for (final f in here)
        if (f.endsWith('.act') && (!f.endsWith(testSuffix) || folder == tests?.folder)) f
    ];
    cFiles.addAll(here.where((f) => f.endsWith('.c') && isBuilt(f)));
    final interfaces = all.where((f) => f.endsWith(interfaceSuffix)).toList();
    final files = isDynamic && interfaces.isNotEmpty
        ? interfaces
        : all.where((f) => !f.endsWith(interfaceSuffix)).toList();
    final built = files.where(isBuilt).toList();
    if (built.isEmpty) {
      throw CompileError("$loc: package '$importPath' has no .act files for this build");
    }
    _loading.add(folder);
    final info = _loadUnit(built, prefix, null, importPath, folder);
    _loading.removeLast();
    _byFolder[folder] = info!;
    return info;
  }

  /// Loads one package: the program's own (no [prefix]; its files must say
  /// `package main;`) or an imported one, whose files must all give the
  /// same name. Returns the package's description (null for the program).
  PackageInfo? _loadUnit(
      List<String> ownFiles, String? prefix, String? mustBe, String? importPath, String? folder) {
    // Its files: the folder's (or the program's), then the files they
    // import with `import "x.act";`, which join the package
    final files = <_UnitFile>[];
    final seen = <String>{};
    String? name;
    void addFile(String path, bool own) {
      if (!seen.add(path)) return;
      if (!own && _preludePaths.contains(path)) return;
      if (!isBuilt(path)) return;
      final tokens = _tokens(path);
      final pkg = scanPackage(tokens);
      if (own) {
        if (pkg == null) {
          throw CompileError(mustBe == 'main'
              ? "$path: every file of the program must start with 'package main;' when one does"
              : "$path: every file in a package's folder must start with a 'package' line");
        }
        if (mustBe != null && pkg.$1 != mustBe) {
          throw CompileError("${pkg.$2}: the program's files must say 'package $mustBe;', not "
              "'package ${pkg.$1};'");
        }
        if (name != null && pkg.$1 != name) {
          throw CompileError("${pkg.$2}: '${p.basename(path)}' says 'package ${pkg.$1};', but the other "
              "files in its folder say 'package $name;'");
        }
        name ??= pkg.$1;
      } else if (pkg != null) {
        throw CompileError("${pkg.$2}: '${p.basename(path)}' is a file of package '${pkg.$1}'; "
            'import its folder as a package instead');
      }
      final unit = _UnitFile(path, tokens);
      files.add(unit);
      for (final (target, alias, loc, isDynamic) in scanImports(tokens)) {
        if (target.endsWith('.act')) {
          final res = resolvePath(target, path);
          if (res == null) {
            throw CompileError("$loc: Imported file '$target' not found (referenced from $path)");
          }
          addFile(res, false);
        } else {
          final info = _import(target, loc, isDynamic: isDynamic);
          final as = alias ?? info.name;
          if (unit.imports.containsKey(as)) {
            throw CompileError("$loc: '$as' already names another import of this file; "
                "use 'import \"$target\" as other;'");
          }
          if (builtinNames.contains(as) || predefined.contains(as)) {
            throw CompileError("$loc: the import name '$as' is a built-in name; "
                "use 'import \"$target\" as other;'");
          }
          unit.imports[as] = info;
          unit.importLocs[as] = loc;
          (isDynamic ? _dynamicImportLocs : _staticImportLocs)[info.prefix] ??= loc;
          if (isDynamic) dynamicPackages.add(info.prefix);
          final other = isDynamic ? _staticImportLocs[info.prefix] : _dynamicImportLocs[info.prefix];
          if (other != null) {
            throw CompileError("$loc: '$target' is imported ${isDynamic ? '' : 'without '}'dynamic' "
                "here, but ${isDynamic ? 'without it' : 'with it'} at $other: a package is a "
                'library everywhere in a program, or nowhere');
          }
        }
      }
    }

    for (final f in ownFiles) {
      addFile(f, true);
    }

    // Pass 1: the package's top-level names, its pub names and its plain ones
    final names = <String>{}, pubNames = <String>{}, plainNames = <String>{};
    final firstPass = <_UnitFile, List<AstNode>>{};
    for (final f in files) {
      final ast = Parser(rewritePackageTokens(f.tokens, imports: f.imports), aliases: aliases, enumTypes: enumTypes)
          .parseProgram();
      firstPass[f] = ast.decls;
      for (final d in ast.decls) {
        final declared = _declaredNames(d);
        names.addAll(declared);
        if (d.isPub) pubNames.addAll(declared);
        if (d is FuncDeclNode && (d.isAsm || d.isExtern)) plainNames.add(d.name);
      }
    }

    final info = prefix == null
        ? null
        : PackageInfo(name!, prefix, importPath!, folder!, names, pubNames, plainNames);
    if (info != null) {
      packageDisplayNames[prefix!] = name!;
      packageImportPaths[prefix] = importPath!;
      packages[prefix] = info;
    }

    for (final f in files) {
      for (final as in f.imports.keys) {
        if (names.contains(as)) {
          throw CompileError("${f.importLocs[as]}: the import name '$as' is also declared in this package; "
              "use 'import \"${f.imports[as]!.path}\" as other;'");
        }
      }
      // Pass 2: a package's own names get their internal names
      final List<AstNode> fileDecls = prefix == null
          ? firstPass[f]!
          : Parser(
                  rewritePackageTokens(f.tokens,
                      imports: f.imports,
                      prefix: prefix,
                      own: names,
                      plain: plainNames,
                      used: f.used.add),
                  aliases: aliases, enumTypes: enumTypes)
              .parseProgram()
              .decls;
      if (prefix == null) {
        // The program's own files: the imports were used in pass 1
        rewritePackageTokens(f.tokens, imports: f.imports, used: f.used.add);
      }
      for (final d in fileDecls) {
        if (d is ImportNode || d is PackageNode) continue;
        _checkDecl(d, prefix, name!);
        _add(d, f.path);
      }
      for (final as in f.imports.keys) {
        if (!f.used.contains(as)) {
          warnings.add(("import '${f.imports[as]!.path}' is not used", f.importLocs[as]));
        }
      }
      fileImports[f.path] = f.imports;
      if (info != null) filePackages[f.path] = info;
    }
    if (info != null) _checkPubSignatures(info);
    return info;
  }

  /// The top-level names declaration [d] declares (not methods).
  static Set<String> _declaredNames(AstNode d) {
    if (d is FuncDeclNode) return d.name.contains('.') ? const {} : {d.name};
    if (d is TypeDefNode) return {d.name};
    if (d is TypeAliasNode) return {d.name};
    if (d is TemplateNode) return {d.name};
    if (d is GenericNode) return {d.name};
    if (d is GenericUse) return {d.name};
    if (d is TemplateUse) return d.owner == null ? {d.name} : const {};
    if (d is FnTypeNode) return {d.name};
    if (d is VarDeclNode) return {d.name};
    if (d is EnumDeclNode) return {d.name, for (final m in d.members) m.$1};
    return const {};
  }

  /// Rules for a declaration of the package with [prefix] (null for the
  /// program's own).
  void _checkDecl(AstNode d, String? prefix, String pkgName) {
    if (d is TemplateUse && d.owner != null) {
      _checkOwner(d.owner!.val, d, prefix);
    }
    if (d is GenericMethodNode) _checkOwner(d.owner.val, d, prefix);
    if (d is! FuncDeclNode) return;
    if (prefix != null && d.name == '$prefix$packageMark' 'main') {
      throw CompileError("package '$pkgName' cannot declare 'main': it belongs to the program").at(d.loc);
    }
    // A method is declared in its type's own package
    if (d.params.isNotEmpty && d.params.first.name == 'this' && d.name.contains('.')) {
      _checkOwner(d.params.first.type.toString(), d, prefix);
    }
  }

  /// [d], a method or static function of [type], is in the type's package.
  void _checkOwner(String type, AstNode d, String? prefix) {
    final typePrefix = type.contains(packageMark) ? type.substring(0, type.lastIndexOf(packageMark)) : null;
    if (typePrefix == prefix) return;
    final owner = typePrefix == null ? 'the program' : "package '${packageDisplayNames[typePrefix]}'";
    throw CompileError("a method of '${sourceName(type)}' must be declared in $owner, "
            'where the type is declared')
        .at(d.loc);
  }

  /// A pub declaration of [info] cannot use a type of the package that is
  /// not pub: an importer could not name it.
  void _checkPubSignatures(PackageInfo info) {
    final mine = '${info.prefix}$packageMark';
    void check(Object? type, AstNode d, String what) {
      final names = type is List ? type.map((e) => e.toString()) : [type?.toString() ?? ''];
      for (var t in names) {
        t = t.replaceAll(RegExp(r'[\[\]]'), '').trim();
        if (!t.startsWith(mine)) continue;
        final base = t.substring(mine.length);
        if (!info.pubNames.contains(base)) {
          throw CompileError("pub $what uses '${sourceName(t)}', which is not pub; "
                  'make it pub too, or this declaration not pub')
              .at(d.loc);
        }
      }
    }

    for (final d in decls) {
      if (!d.isPub) continue;
      if (d is FuncDeclNode && d.name.startsWith(mine)) {
        final shown = sourceName(d.name);
        check(d.retType, d, "function '$shown'");
        for (final prm in d.params) {
          check(prm.type, d, "function '$shown'");
        }
      } else if (d is VarDeclNode && d.name.startsWith(mine)) {
        check(d.typeName, d, "'${sourceName(d.name)}'");
      } else if (d is TypeDefNode && d.name.startsWith(mine)) {
        for (final fd in d.fields) {
          check(fd.type, d, "${d.methods == null ? 'type' : 'interface'} '${sourceName(d.name)}'");
        }
        for (final m in d.methods ?? const <FuncDeclNode>[]) {
          final shown = "method '${sourceName(d.name)}.${m.name}'";
          check(m.retType, m, shown);
          for (final prm in m.params) {
            check(prm.type, m, shown);
          }
        }
      } else if (d is FnTypeNode && d.name.startsWith(mine)) {
        for (final pt in d.paramTypes) {
          check(pt, d, "function type '${sourceName(d.name)}'");
        }
        check(d.retType, d, "function type '${sourceName(d.name)}'");
      } else if (d is TemplateNode && d.name.startsWith(mine)) {
        final f = d.proto;
        check(f.retType, d, "template '${sourceName(d.name)}'");
        for (final prm in f.params) {
          if (!d.typeParams.any((t) => t.val == prm.type)) check(prm.type, d, "template '${sourceName(d.name)}'");
        }
      } else if (d is GenericNode && d.name.startsWith(mine)) {
        for (final fd in d.proto.fields) {
          if (fd.isPub && !d.typeParams.any((t) => t.val == fd.type)) check(fd.type, d, "generic type '${sourceName(d.name)}'");
        }
      } else if (d is GenericMethodNode && d.owner.val.startsWith(mine)) {
        final f = d.proto;
        final skip = {for (final t in d.typeParams) t.val};
        if (!skip.contains(f.retType)) check(f.retType, d, "'${sourceName(f.name)}'");
        for (final prm in f.params) {
          if (!skip.contains(prm.type)) check(prm.type, d, "'${sourceName(f.name)}'");
        }
      } else if (d is MadeNode && d.name.startsWith(mine)) {
        for (final (_, t) in d.bindings) {
          if (t != null) check(t.val, d, "${d is GenericUse ? 'type' : 'function'} '${sourceName(d.name)}'");
        }
      } else if (d is TypeAliasNode && d.name.startsWith(mine)) {
        check(d.target, d, "alias '${sourceName(d.name)}'");
      }
    }
  }
}
