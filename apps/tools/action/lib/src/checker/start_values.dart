part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Global strings with starting values (Road to Action Tools, 4.6)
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
// What calls them is the platform's: a program's startup code, a mini
// program's entry, `main` itself under LLVM, a library's dispatcher. A program
// has no end: the machine or the system takes its memory back.

/// The two functions. No declaration of a program can have these names.
const String _startFunc = 'program.start.code';
const String _endFunc = 'program.end.code';

/// Whether [name] is a function the compiler made for the starting values.
bool isStartCode(String? name) => name == _startFunc || name == _endFunc;

const String _noStartMessage = 'a global heap string with a starting value is made before '
    "'main' runs, and this program has no 'main'";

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
    if (start.isEmpty) return;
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
    // A mini program's entry, and `main` where no startup code of the
    // compiler's runs before it, call the start first
    for (final f in root.decls) {
      if (f is FuncDeclNode && f.name == startCodeCaller && f.body is BlockNode) {
        (f.body as BlockNode).stmts.insert(0, ExprStmtNode(CallNode(_startFunc, [])..loc = f.loc)..loc = f.loc);
      }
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
