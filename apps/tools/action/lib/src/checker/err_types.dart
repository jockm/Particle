part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Err and the kinds of errors (Road to Action Tools, 4.2; the guide's 3.17)
// ------------------------------------------------------------------------------
//
// An `Err` is a plain value of four words, and so is a value of each kind
// (`error ParseErr { ... }`): the kind, and 12 bytes for the kind's fields.
// The word for the kind is the address of a function the compiler makes for
// it, its descriptor, or 0 for no error:
//
//   u32 kind(u32 n, Err e, string out[])
//     n = 0  writes the error's text into `out`
//     n      whether the kind is, or embeds, the kind of the number n: 0, or
//            1 + the word its fields start at, and [_exactKind] for itself
//
// A kind's number is made from its full name (AT-740), so it is the same in a
// program and in the libraries it loads, which have descriptors of their own.
//
// [_makeErrors] runs first, on the program as written. It gives `Err` and each
// kind its layout, adds the functions below for what the program uses, and
// turns `K.make(...)`, `e.is(K)`, `e.as(K)` and `e.kind == K` into calls of
// them. What needs types (copying, passing and returning an error) is in
// err_rules.dart. A program without errors is left as it is.

const _errType = 'Err';
const _errKindField = '__kind', _errWordsField = '__words';
const _errKindFn = '__ErrKind';
const _errOut = '__err';
const _exactKind = 0x100;
const _errNone = '__errNone', _errCopy = '__errCopy', _errIs = '__errIs', _errAs = '__errAs';
const _errIsExactly = '__errIsExactly';

const _noErrorToTest = "'onerror' runs when the function returns a failed Err: it is only for a "
    'function whose last result is an Err';

/// The bytes an error has for its fields.
const _errBytes = 12;

const _errSource = '''
type $_errType { $_errKindFn $_errKindField; u32 $_errWordsField[3]; }
string __errNoText[1];
bool $_errType.failed() { return this.$_errKindField.exists(); }
bool $_errType.ok() { return !this.$_errKindField.exists(); }
void $_errType.message(string out[]) {
    if (this.$_errKindField.exists()) this.$_errKindField(0, this, out);
    else __errText(out, "no error");
}
u32 __errFind($_errType e, u32 number) {
    if (!e.$_errKindField.exists()) return 0;
    return e.$_errKindField(number, e, __errNoText);
}
bool $_errIs($_errType e, u32 number) { return __errFind(e, number) != 0; }
bool $_errIsExactly($_errType e, u32 number) { return __errFind(e, number) >= $_exactKind; }
$_errType $_errNone($_errType out) { out.$_errKindField = 0; return out; }
$_errType $_errCopy($_errType e, $_errType out) { out.copyFrom(e); return out; }
void $_errAs($_errType e, u32 number, $_errType out) {
    u32 at = __errFind(e, number) & 0xFF;
    if (at == 0) trap(15);
    for (u32 i : 0..3) {
        if (at + i <= 3) out.$_errWordsField[i] = e.$_errWordsField[at + i - 1];
        else out.$_errWordsField[i] = 0;
    }
}
void __errText(string out[], string text) {
    u32 n = 0;
    while (n + 1 < out.capacity && text[n] != 0) {
        out[n] = text[n];
        n = n + 1;
    }
    if (out.capacity > 0) out[n] = 0;
}
''';

/// The numbers of the kinds, for a message about two that are the same.
int _kindNumber(String fullName) {
  var h = 0x811C9DC5;
  for (final c in fullName.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  return h == 0 ? 1 : h;
}

/// A kind's full name: its package's import path and its name.
String _fullKindName(String name) {
  final i = name.lastIndexOf(packageMark);
  if (i < 0) return 'main.$name';
  final prefix = name.substring(0, i);
  return '${packageImportPaths[prefix] ?? prefix}.${baseName(name)}';
}

/// The kind that function [name] is the descriptor of, or null.
String? errorKindOf(String name) {
  const end = '${internalNameMark}kind';
  return name.startsWith(errorFuncMark) && name.endsWith(end)
      ? name.substring(errorFuncMark.length, name.length - end.length)
      : null;
}

extension _ErrTypes on Checker {
  /// The type of the fields of kind [k], without the word for the kind: what
  /// a kind that embeds it has inside it.
  String _fieldsOf(String k) => '$k${internalNameMark}fields';

  // The functions of a kind start with a mark of their own, not with its
  // package: one of a library is made again in each program that uses it
  String _descriptorOf(String k) => '$errorFuncMark$k${internalNameMark}kind';
  String _asFunc(String k) => '$errorFuncMark${methodFuncName(k, 'as')}';
  String _sayFunc(String k) => '$errorFuncMark$k${internalNameMark}say';

  void _makeErrors(ProgramNode root) {
    final kinds = {for (final d in root.decls) if (d is TypeDefNode && d.isError) d.name: d};
    final types = root.decls.whereType<TypeDefNode>().where((t) => t.name == _errType).firstOrNull;
    if (types != null) {
      if (kinds.isEmpty) return;
      throw CompileError("'$_errType' is the type of an error: a type of the program can't have its name")
          .at(types.loc);
    }
    if (kinds.isEmpty && !_mentionsErr(root)) {
      _rejectLabels(root, const {});
      for (final d in root.decls) {
        rewriteTree(d, (n) {
          if (n is BlockNode && (n.defer?.onError ?? false)) throw CompileError(_noErrorToTest).at(n.loc);
          return n;
        }, intoLambdas: true);
      }
      return;
    }
    _errKinds.addAll({_errType, ...kinds.keys});
    _declareErrParts(root);
    final numbers = <int, String>{};
    for (final k in kinds.values) {
      final n = _kindNumber(_fullKindName(k.name));
      final other = numbers[n];
      if (other != null) {
        throw CompileError("the errors '${sourceName(k.name)}' and '${sourceName(other)}' have the same "
                'number, which is made from the name: give one of them another name')
            .at(k.loc);
      }
      numbers[n] = k.name;
      _checkErrorFields(k, kinds);
    }
    final maker = _ErrMaker(this, kinds, {for (final e in numbers.entries) e.value: e.key});
    for (final d in List.of(root.decls)) {
      if (d is! FuncDeclNode || !d.inErrors) {
        if (d is TypeDefNode && d.isError) continue;
        _rewriteErrors(d, maker);
      }
    }
    _rejectLabels(root, _errKinds);
    for (final k in kinds.values) {
      maker.layOut(k, root);
    }
    root.decls.addAll(maker.made);
  }

  /// Whether the program names `Err` anywhere.
  bool _mentionsErr(ProgramNode root) {
    bool is_(Object? t) => t is List ? t.any((x) => is_((x as TupleElemType).$1)) : t == _errType;
    var found = false;
    for (final d in root.decls) {
      if (d is FuncDeclNode) found |= is_(d.retType) || d.params.any((p) => is_(p.type));
      if (d is FnTypeNode) found |= is_(d.retType) || d.paramTypes.any(is_);
      if (d is TypeDefNode) found |= d.fields.any((f) => is_(f.type));
      if (found) return true;
      rewriteTree(d, (n) {
        if (n is VarDeclNode) found |= is_(n.typeName);
        if (n is VarAccessNode) found |= n.name == _errType;
        if (n is LambdaNode) found |= is_(n.retType) || n.params.any((p) => is_(p.type));
        if (n is TupleAssignNode) found |= n.targets.any((t) => is_(t.typeName));
        if (n is HeapArrayAllocNode) found |= is_(n.typeName);
        return n;
      }, intoLambdas: true);
    }
    return found;
  }

  /// `x.make(name: value)` on something that is not a kind of error.
  void _rejectLabels(ProgramNode root, Set<String> kinds) {
    for (final d in root.decls) {
      rewriteTree(d, (n) {
        if (n is CallNode && callLabels[n] != null) {
          throw CompileError("named values (field: value) are given only to T.create(...), and to make(...) "
                  'of a kind of error')
              .at(n.loc);
        }
        return n;
      }, intoLambdas: true);
    }
  }

  void _declareErrParts(ProgramNode root) {
    root.decls.add(FnTypeNode(_errKindFn, ['u32', _errType, 'string[]'], 'u32'));
    final decls = Parser(tokenize(_errSource, fname: '<errors>')).parseProgram().decls;
    for (final d in decls) {
      if (d is FuncDeclNode) {
        d
          ..inPrelude = true
          ..inErrors = true;
      }
    }
    root.decls.addAll(decls);
  }

  void _checkErrorFields(TypeDefNode k, Map<String, TypeDefNode> kinds) {
    final shown = sourceName(k.name);
    const sizes = {'u8', 's8', 'bool', 'u16', 's16', 'u32', 's32', 'f32'};
    for (final f in k.fields) {
      Never fail(String text) => throw CompileError("error '$shown': $text").at(f.loc ?? k.loc);
      if (f.isEmbedded) {
        if (!kinds.containsKey(f.type)) {
          fail("'${sourceName(f.type)}' is not a kind of error, so it can't be embedded in one");
        }
        continue;
      }
      if (f.name == 'kind') fail("a field can't be named 'kind': e.kind is the error's kind");
      if (f.isPtr || f.isRefArray || f.isArrayRef || f.dimExprs.isNotEmpty || !sizes.contains(f.type)) {
        fail("field '${f.name}' can't be in an error, whose fields are numbers of up to 32 bits, "
            'bools and enums; keep the text or the array elsewhere, and its index in the error');
      }
    }
  }

  void _rewriteErrors(AstNode d, _ErrMaker maker) {
    String? kindNamed(AstNode n) => n is VarAccessNode && maker.kinds.containsKey(n.name) ? n.name : null;
    AstNode call(String f, List<AstNode> args, AstNode at) => CallNode(f, args)..loc = at.loc;
    rewriteTree(d, (n) {
      try {
        if (n is MemberAccessNode && n.expr is VarAccessNode && (n.expr as VarAccessNode).name == _errType) {
          if (n.member != 'none') {
            throw CompileError("'$_errType' has no '${n.member}'; $_errType.none is no error, and an error is "
                'made with its kind, as in ParseErr.make(line: 3)');
          }
          return call(_errNone, [], n);
        }
        if (n is BinaryOpNode && (n.op == '==' || n.op == '!=')) {
          for (final (e, k) in [(n.left, n.right), (n.right, n.left)]) {
            final kind = kindNamed(k);
            if (kind == null || e is! MemberAccessNode || e.member != 'kind') continue;
            final same = call(_errIsExactly, [e.expr, maker.numberOf(kind)], n);
            return n.op == '==' ? same : (UnaryOpNode('!', same)..loc = n.loc);
          }
        }
        if (n is! CallNode || !isMethodCall(n.name)) return n;
        final m = methodOfCall(n.name);
        final on = kindNamed(n.args.first);
        if (on != null && m == 'make') return maker.make(on, n);
        if (n.args.length == 2 && (m == 'is' || m == 'as')) {
          final kind = kindNamed(n.args[1]);
          if (kind == null) return n;
          return m == 'is'
              ? call(_errIs, [n.args[0], maker.numberOf(kind)], n)
              : call(_asFunc(kind), [n.args[0]], n);
        }
        return n;
      } on CompileError catch (e) {
        throw e.at(n.loc);
      }
    }, intoLambdas: true);
  }
}

/// Makes the types and the functions of the kinds of errors.
class _ErrMaker {
  final Checker c;
  final Map<String, TypeDefNode> kinds;
  final Map<String, int> numbers;
  final List<AstNode> made = [];
  final Map<String, String> _makes = {};
  _ErrMaker(this.c, this.kinds, this.numbers);

  AstNode numberOf(String kind) => IntLitNode(numbers[kind]!);

  /// Each field of [kind], with those of the kinds it embeds.
  Map<String, FieldDecl> _fields(String kind, [Set<String>? seen]) {
    seen ??= {};
    if (!seen.add(kind)) return {};
    final out = <String, FieldDecl>{};
    for (final f in kinds[kind]!.fields) {
      if (!f.isEmbedded) out[f.name] = f;
    }
    for (final f in kinds[kind]!.fields) {
      if (f.isEmbedded) _fields(f.type, seen).forEach((n, x) => out.putIfAbsent(n, () => x));
    }
    return out;
  }

  /// `K.make(a: x, b: y)`: a call of a function that has those parameters, in
  /// the order written, and leaves the other fields 0.
  AstNode make(String kind, CallNode at) {
    final names = callLabels[at] ?? const <String>[];
    callLabels[at] = null;
    final shown = sourceName(kind);
    if (at.args.length - 1 != names.length) {
      throw CompileError("$shown.make(...) gives the fields their values by name, as in $shown.make(line: 3)");
    }
    final fields = _fields(kind);
    for (var i = 0; i < names.length; i++) {
      if (names.indexOf(names[i]) != i) throw CompileError("$shown.make(...) gives '${names[i]}' twice");
      if (!fields.containsKey(names[i])) throw CompileError("error '$shown' has no field '${names[i]}'");
    }
    final name = _makes.putIfAbsent('$kind(${names.join(',')})', () {
      final f = '$errorFuncMark${methodFuncName(kind, 'make')}$internalNameMark${_makes.length + 1}';
      final given = names.map((n) => '${fields[n]!.type} $n$_p, ').join();
      final rest = fields.keys.where((n) => !names.contains(n));
      made.add(_func('K NAME(${given}K out) { out.$_errKindField = D; '
          '${names.map((n) => 'out.$n = $n$_p;').join()} ${rest.map((n) => 'out.$n = 0;').join()} '
          'return out; }', kind, f));
      return f;
    });
    return CallNode(name, at.args.sublist(1))..loc = at.loc;
  }

  static const _p = '__given';

  /// Parses the [source] of a function NAME, which is to be [name], for
  /// [kind], K in it; D is its descriptor. [other] has the meaning of other
  /// such names: the names meant can't be written in a program.
  FuncDeclNode _func(String source, String kind, String name, [Map<String, String> other = const {}]) {
    final names = {'K': kind, 'D': c._descriptorOf(kind), ...other};
    final tokens = [
      for (final t in tokenize(source, fname: '<errors>'))
        names.containsKey(t.val) && t.type == 'IDENT'
            ? Token('IDENT', names[t.val]!, t.lineno, t.col, t.fname)
            : t
    ];
    final f = Parser(tokens).parseProgram().decls.single as FuncDeclNode;
    return f
      ..name = name
      ..inPrelude = true
      ..inErrors = true
      ..loc = kinds[kind]!.loc;
  }

  /// The size of the fields of [kind], and where each kind it embeds, at any
  /// depth, has its fields (in words).
  final Map<String, (int, List<(String, int)>)> _sizes = {};
  (int, List<(String, int)>) _size(String kind, [List<String> via = const []]) {
    final known = _sizes[kind];
    if (known != null) return known;
    if (via.contains(kind)) {
      throw CompileError("error '${sourceName(kind)}' embeds itself").at(kinds[kind]!.loc);
    }
    int up(int v, int a) => (v + a - 1) ~/ a * a;
    var at = 0;
    final inside = <(String, int)>[];
    for (final f in kinds[kind]!.fields) {
      if (f.isEmbedded) {
        final (size, more) = _size(f.type, [...via, kind]);
        at = up(at, 4);
        inside.add((f.type, at ~/ 4));
        inside.addAll([for (final (k, w) in more) (k, at ~/ 4 + w)]);
        at += size;
      } else {
        final size = const {'u8': 1, 's8': 1, 'bool': 1, 'u16': 2, 's16': 2}[f.type] ?? 4;
        at = up(at, size) + size;
      }
    }
    if (at > _errBytes) {
      throw CompileError("error '${sourceName(kind)}': its fields take $at bytes, and an error has "
              '$_errBytes for them')
          .at(kinds[kind]!.loc);
    }
    return _sizes[kind] = (up(at, 4), inside);
  }

  /// Gives [k] its two types, and makes its descriptor, `as` and text.
  void layOut(TypeDefNode k, ProgramNode root) {
    final name = k.name;
    for (final f in k.fields) {
      f.isPub = true;
    }
    final (_, inside) = _size(name);
    // What another kind embeds: the fields alone, whole words
    root.decls.add(TypeDefNode(c._fieldsOf(name), [
      for (final f in k.fields)
        if (f.isEmbedded)
          FieldDecl(c._fieldsOf(f.type), false, c._fieldsOf(f.type), [], true)..loc = f.loc
        else
          f
    ])
      ..isError = true
      ..isPub = k.isPub
      ..loc = k.loc);
    k.errorFields = [...k.fields];
    k.fields
      ..clear()
      ..addAll([
        FieldDecl(_errKindFn, false, _errKindField, [], false)..isPub = true,
        FieldDecl(c._fieldsOf(name), false, c._fieldsOf(name), [], true)..isPub = true,
      ]);

    made.add(_func('K NAME($_errType e, K out) { $_errAs(e, ${numbers[name]}, out); '
        'out.$_errKindField = D; return out; }', name, c._asFunc(name)));

    // The text: the kind's own method, its TEXT, or those of a kind it embeds
    String? sayer;
    for (final x in [name, for (final (e, _) in inside) e]) {
      if (_hasMessage(root, x) || kinds[x]!.errorText != null) {
        sayer = x;
        break;
      }
    }
    if (sayer != null && sayer != name) {
      made.add(_func('void NAME(K e, string out[]) { X other; A(e, other); S(other, out); }', name,
          c._sayFunc(name), {'X': sayer, 'A': c._asFunc(sayer), 'S': c._sayFunc(sayer)}));
    } else if (sayer == name && _hasMessage(root, name)) {
      made.add(_func('void NAME(K e, string out[]) { e.message(out); }', name, c._sayFunc(name)));
    } else {
      final f = _func('void NAME(K e, string out[]) { __errText(out, "?"); }', name, c._sayFunc(name));
      final text = kinds[name]!.errorText ?? StringLitNode(sourceName(name));
      ((f.body!.stmts.single as ExprStmtNode).expr as CallNode).args[1] = text;
      made.add(f);
    }
    made.add(_func('u32 NAME(u32 n, $_errType e, string out[]) {'
        'if (n == 0) { S(e, out); return 0; }'
        'if (n == ${numbers[name]}) return ${_exactKind + 1};'
        '${[for (final (x, w) in inside) 'if (n == ${numbers[x]}) return ${w + 1};'].join()}'
        'return 0; }', name, c._descriptorOf(name), {'S': c._sayFunc(name)}));
  }

  bool _hasMessage(ProgramNode root, String kind) {
    final f = root.decls
        .whereType<FuncDeclNode>()
        .where((f) => f.name == methodFuncName(kind, 'message') && !f.isStatic)
        // A library's own is called only when it is one of its exports
        .where((f) => f.isPub || !root.dynamicPackages.any((p) => f.name.startsWith('$p$packageMark')))
        .firstOrNull;
    if (f == null) return false;
    final ok = f.params.length == 2 && f.params[1].isOpenArr && f.params[1].type == 'string' &&
        f.params[1].openRank == 1 && f.retType == 'void';
    if (!ok) {
      throw CompileError("the text of an error is written by 'void ${sourceName(kind)}.message(string out[])'")
          .at(f.loc);
    }
    return true;
  }
}
