part of '../compiler.dart';

// ------------------------------------------------------------------------------
// The start and the end of a program: global strings with starting values,
// and packages' init and teardown (Road to Action Tools, 4.6 and 4.7)
// ------------------------------------------------------------------------------
//
// A string buffer starts as any constant string: a literal, or the name of a
// `const string`, which [_nameConstStrings] replaces by its text.
//
// A heap string needs code: `string g[] = "text";` and
// `ref string g[N] = {"a", "b"};`. [_makeStartCode] turns their starting values
// into two functions, the same in both compilers:
//
//   the start  gives each its value. It runs once, before anything else of
//              the program: before `main`, or before the first call of a
//              dynamic library's function (AT-733);
//   the end    destroys what they hold. It is made for a dynamic library
//              only: a library can go while the program that loaded it runs
//              on, and what it put on the heap would stay (AT-734).
//
// Each package may also have a `void init()` and a `void teardown()`, which
// only these two call. The start calls every `init` after it has made the
// strings: a package's after those of the packages it imports, which is the
// order the packages are declared in here, so the program's own is the last.
// The end calls every `teardown` first, in the opposite order. A mini program
// has an end when a package has a `teardown`: it runs when `ModuleMain`
// returns (AT-737). It destroys no strings: the mini program does that itself.
//
// What calls them is the platform's: a program's startup code, a mini
// program's entry, `main` itself under LLVM, a library's dispatcher. A program
// has no end: the machine or the system takes its memory back.

/// The two functions. No declaration of a program can have these names.
const String _startFunc = 'program.start.code';
const String _endFunc = 'program.end.code';

/// A mini program's own `ModuleMain`, when the compiler's calls it and then
/// the end.
const String _bodyFunc = 'program.body.code';

/// The functions of a package that the start and the end call.
const String _initName = 'init', _teardownName = 'teardown';

/// Whether [name] is a function the compiler made for the starting values.
bool isStartCode(String? name) => name == _startFunc || name == _endFunc || name == _bodyFunc;

const String _noStartMessage = "a package's 'init' runs, and a global heap string with a starting value "
    "is made, before 'main', and this program has no 'main'";

extension _StartValues on Checker {
  /// Every `const string` named as the starting value of a global becomes
  /// its text, and a `const string K = NAME;` gets its size.
  void _nameConstStrings(ProgramNode root) {
    final byName = <String, VarDeclNode>{
      for (final d in root.decls)
        if (d is VarDeclNode && d.isReadOnly && cleanName(d.typeName) == 'string' && d.initExpr != null)
          d.name: d
    };
    if (byName.isEmpty) return;
    StringLitNode? textOf(AstNode? e, Set<String> seen) {
      if (e is StringLitNode) return e;
      if (e is! VarAccessNode) return null;
      final d = byName[e.name];
      if (d == null) return null;
      if (!seen.add(e.name)) {
        throw CompileError("string constant '${sourceName(e.name)}' is given its own value").at(d.loc ?? '');
      }
      return textOf(d.initExpr, seen);
    }

    AstNode named(AstNode e) {
      if (e is InitListNode) {
        for (var i = 0; i < e.elems.length; i++) {
          e.elems[i] = named(e.elems[i]);
        }
        return e;
      }
      if (e is RecordInitNode) {
        for (var i = 0; i < e.fields.length; i++) {
          e.fields[i] = (e.fields[i].$1, named(e.fields[i].$2));
        }
        return e;
      }
      final text = e is VarAccessNode ? textOf(e, {}) : null;
      return text == null ? e : (StringLitNode(text.val)..loc = e.loc);
    }

    for (final d in root.decls) {
      if (d is! VarDeclNode || d.isConst) continue;
      if (d.initExpr != null) d.initExpr = named(d.initExpr!);
      if (d.initList != null) d.initList = named(d.initList!);
    }
    for (final d in byName.values) {
      final init = d.initExpr;
      if (d.dimExprs.isNotEmpty) continue;
      if (init is! StringLitNode) {
        throw CompileError("string constant '${sourceName(d.name)}' is given a string literal or "
                "another string constant: const string ${sourceName(d.name)} = \"...\";")
            .at(init?.loc ?? d.loc ?? '');
      }
      d.dimExprs.add(IntLitNode(init.val.length + 1));
    }
  }

  /// Takes the starting values of the global heap strings out of their
  /// declarations and makes the functions that give them (above).
  void _makeStartCode(ProgramNode root) {
    final start = <AstNode>[];
    final end = <AstNode>[];

    void give(AstNode target, AstNode value, String what) {
      if (value is! StringLitNode) {
        throw CompileError("'$what': a global string starts as a string literal or a string constant")
            .at(value.loc ?? '');
      }
      start.add(ExprStmtNode(BinaryOpNode('=', target, value)..loc = value.loc)..loc = value.loc);
    }

    for (final d in root.decls) {
      if (d is! VarDeclNode || d.isConst || d.isReadOnly || cleanName(d.typeName) != 'string') continue;
      final shown = sourceName(d.name);
      try {
        VarAccessNode g() => VarAccessNode(d.name)..loc = d.loc;
        if (d.isPtr && !d.isRefArray && d.dimExprs.isEmpty && d.initExpr != null) {
          // `= 0` has an error of its own (_rejectZeroInit)
          final init = d.initExpr;
          if (init is IntLitNode && init.val == 0) continue;
          give(g(), d.initExpr!, shown);
          d.initExpr = null;
          end.add(_destroyIfThere(g()));
        } else if (d.isRefArray && !d.isPtr && d.initList != null) {
          _checkRefStrings(d);
          void walk(AstNode target, AstNode init, String what) {
            if (init is InitListNode) {
              for (var i = 0; i < init.elems.length; i++) {
                walk(ArrayAccessNode(target, IntLitNode(i))..loc = init.elems[i].loc, init.elems[i],
                    '$what[$i]');
              }
            } else {
              give(target, init, what);
            }
          }

          walk(g(), d.initList!, shown);
          d.initList = null;
          end.add(_destroyElements(d));
        }
      } on CompileError catch (e) {
        throw e.at(d.loc);
      }
    }
    final inits = _packageFuncs(root, _initName), teardowns = _packageFuncs(root, _teardownName);
    AstNode call(FuncDeclNode f) => ExprStmtNode(CallNode(f.name, [])..loc = f.loc)..loc = f.loc;
    start.addAll(inits.map(call));
    end.insertAll(0, teardowns.reversed.map(call));
    final moduleEnds = makesModule && teardowns.isNotEmpty;
    if (start.isEmpty && !(makesLibrary && end.isNotEmpty) && !moduleEnds) return;
    FuncDeclNode made(String name, List<AstNode> body) {
      final f = Parser(tokenize('void f() { }', fname: '<start code>')).parseProgram().decls.single
          as FuncDeclNode;
      f.name = name;
      (f.body as BlockNode).stmts.addAll(body);
      resolveBlockScopes(ProgramNode([f]), const {}, const {});
      return f;
    }

    _hasStartCode = true;
    root.decls.add(made(_startFunc, start));
    if (makesLibrary) root.decls.add(made(_endFunc, end));
    if (moduleEnds) {
      _callEnd(root);
      root.decls.add(made(_endFunc, [...teardowns.reversed.map(call)]));
    }
    // A mini program's entry, and `main` where no startup code of the
    // compiler's runs before it, call the start first
    for (final f in root.decls) {
      if (f is FuncDeclNode && f.name == startCodeCaller && f.body is BlockNode) {
        (f.body as BlockNode).stmts.insert(0, ExprStmtNode(CallNode(_startFunc, [])..loc = f.loc)..loc = f.loc);
      }
    }
  }

  /// The functions `void [name]()` of the program's packages, in the order of
  /// the packages. One with parameters or a result is an ordinary function
  /// (AT-735).
  List<FuncDeclNode> _packageFuncs(ProgramNode root, String name) {
    final found = <FuncDeclNode>[];
    for (final f in root.decls) {
      if (f is! FuncDeclNode || f.params.isNotEmpty || f.retPtr || f.retType != 'void') continue;
      if (_runName(f) != name) continue;
      if (f.body == null && !f.isAsm) continue;
      final where = f.loc ?? '';
      final when = name == _initName ? 'when its program or library starts' : 'when a library or a mini program ends';
      if (f.isPub) {
        throw CompileError("a package's '$name' is run for it, $when, and nothing calls it: "
                "it cannot be 'pub'")
            .at(where);
      }
      if (f.isAsm || f.isInline || f.isTask || f.trapExpr != null) {
        throw CompileError("a package's '$name' is an ordinary function: void $name() { ... }").at(where);
      }
      found.add(f);
    }
    _runForPackages.addAll(found);
    return found;
  }

  /// The name [f] is declared with, without its package's, and without what
  /// tells it from another version of it (an `init` with parameters).
  String _runName(FuncDeclNode f) => baseName(f.name.split(internalNameMark).first);

  /// `ModuleMain` calls the mini program's own, and then the end.
  void _callEnd(ProgramNode root) {
    for (final f in root.decls) {
      if (f is! FuncDeclNode || f.name != startCodeCaller || f.body == null) continue;
      final isVoid = f.retType == 'void';
      final text = isVoid
          ? 'void f() { body(); end(); }'
          : '${f.retType} f() { ${f.retType} r = body(); end(); return r; }';
      final caller = Parser(tokenize(text, fname: '<start code>')).parseProgram().decls.single as FuncDeclNode;
      rewriteTree(caller, (x) {
        if (x is CallNode) x.name = x.name == 'body' ? _bodyFunc : _endFunc;
        return x;
      });
      caller
        ..name = f.name
        ..loc = f.loc;
      resolveBlockScopes(ProgramNode([caller]), const {}, const {});
      f.name = _bodyFunc;
      root.decls.add(caller);
      return;
    }
  }

  /// Nothing but the start and the end calls a package's `init` or
  /// `teardown`; and a dynamic library's call no OS, nor another library,
  /// which the compiler can't see into (AT-736): in core 0 another task would
  /// run, and could call the library half set up, and the kernel itself
  /// calls drivers. Call it when calls name their functions.
  void _checkPackageFuncs(ProgramNode root, List<FuncDeclNode> funcs) {
    if (_runForPackages.isEmpty) return;
    final own = {for (final f in _runForPackages) f.name: f};
    for (final f in funcs) {
      if (f.body == null || isStartCode(f.name)) continue;
      final decls = <VarDeclNode>[];
      _collectLocalDecls(f.body, decls);
      final locals = {
        for (final p in f.params) p.name,
        for (final d in decls) d.name
      };
      rewriteTree(f.body!, (n) {
        final name = n is CallNode ? n.name : (n is VarAccessNode && !locals.contains(n.name) ? n.name : null);
        final called = own[name];
        if (called != null) {
          final base = _runName(called);
          throw CompileError("a package's 'void $base()' is run for it, once, "
                  "${base == _initName ? 'when its program or library starts' : 'when a library or a mini program ends'}, and cannot be called; "
                  'give a function you call another name')
              .at(n.loc ?? f.loc ?? '');
        }
        return n;
      }, intoLambdas: true);
    }
    if (!makesLibrary) return;
    final bodies = {for (final f in funcs) f.name: f};
    for (final f in _runForPackages) {
      final seen = <String>{f.name};
      final next = <(FuncDeclNode, List<String>)>[(f, [])];
      while (next.isNotEmpty) {
        final (g, path) = next.removeAt(0);
        rewriteTree(g.body!, (n) {
          final callee = n is CallNode ? _methodCallees[n] ?? n.name : (n is HeapFreeNode ? n.own : null);
          if (callee == null) return n;
          final called = bodies[callee];
          final shown = [...path, sourceName(callee)];
          final library = root.dynamicPackages.any((p) => callee.startsWith('$p$packageMark'));
          if (library || (called != null && called.isBuiltin && callee == builtinOsCall)) {
            // osCall itself says little: the function that makes it does
            final via = !library && path.isNotEmpty ? path : shown;
            throw CompileError("a library's '${_runName(f)}' cannot call "
                    "${library ? 'another dynamic library' : 'the OS'} (${via.join(' calls ')}): "
                    'another task could call the library while it waits')
                .at((path.isEmpty ? n.loc : _callLocs[path.first]) ?? f.loc ?? '');
          }
          if (path.isEmpty) _callLocs[sourceName(callee)] ??= n.loc;
          if (called?.body != null && seen.add(callee)) next.add((called!, shown));
          return n;
        }, intoLambdas: true);
      }
      _callLocs.clear();
    }
  }

  AstNode _destroyIfThere(AstNode g) =>
      IfNode(ExistsNode(g)..loc = g.loc, ExprStmtNode(HeapFreeNode(g)..loc = g.loc)..loc = g.loc)..loc = g.loc;

  /// Loops that destroy each element of [d] that has a value.
  AstNode _destroyElements(VarDeclNode d) {
    final n = d.dimExprs.length;
    final open = StringBuffer(), at = StringBuffer();
    for (var k = 0; k < n; k++) {
      open.write('for (u32 i$k : 0..${_evalConstExpr(d.dimExprs[k])}) { ');
      at.write('[i$k]');
    }
    final text = 'void f() { ${open}if (g$at.exists()) g$at.destroy(); ${'}' * n} }';
    final f = Parser(tokenize(text, fname: '<start code>')).parseProgram().decls.single as FuncDeclNode;
    rewriteTree(f, (x) => x is VarAccessNode && x.name == 'g' ? (VarAccessNode(d.name)..loc = d.loc) : x);
    return (f.body as BlockNode).stmts.single;
  }

  /// The braces of `ref string g[N] = {...}` match its dimensions.
  void _checkRefStrings(VarDeclNode d) {
    final dims = [for (final e in d.dimExprs) _evalConstExpr(e)];
    void walk(AstNode init, int k, String what) {
      if (k == dims.length) {
        if (init is InitListNode || init is RecordInitNode) {
          throw CompileError("'$what' is a string, so its value is a string, not a brace list")
              .at(init.loc ?? d.loc ?? '');
        }
        return;
      }
      if (init is! InitListNode) {
        throw CompileError("'$what' is an array, so its values are written in braces: {a, b, ...}")
            .at(init.loc ?? d.loc ?? '');
      }
      if (init.elems.length > dims[k]) {
        throw CompileError("'$what' has ${dims[k]} element${dims[k] == 1 ? '' : 's'}, "
                'but ${init.elems.length} values are given')
            .at(init.loc ?? d.loc ?? '');
      }
      for (var i = 0; i < init.elems.length; i++) {
        walk(init.elems[i], k + 1, '$what[$i]');
      }
    }

    walk(d.initList!, 0, sourceName(d.name));
  }
}
