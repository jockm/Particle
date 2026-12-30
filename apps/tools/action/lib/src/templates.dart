// ------------------------------------------------------------------------------
// Templates and generic types (Archived/road_to_generics.md, section 4;
// road_to_action_tools.md, 4.4; the guide's 3.18 and 3.19)
// ------------------------------------------------------------------------------
//
//   [T] T max(T left, T right) { ... }              a template: no code of its own
//   type maxByte = [T = u8] T max(T, T);            a function made from it
//   static Port.lookup = [K = u16] u32 lookup(K);   a static function of Port
//   Port.get = [Self, K = u16] u32 get(Self, K);    a method of Port
//
//   [K, V] type Map { ... }                         a generic type
//   [K, V] V Map.get(K key) { ... }                 a method of it
//   type Symbols = [K = string, V = u32] Map;       a type made from it
//
// The parser keeps a template as its tokens (after packages.dart has given
// the package's names their internal ones). Once the whole program is read,
// [makeFromTemplates] writes each alias's function, or its type and methods,
// as tokens, with the types in place of the type parameters, and parses that:
// the rest of the compiler sees ordinary functions and types. Their places in
// the source are those of the template, so an error there also says which
// alias it was made for ([MadeNode.note]).
//
// A type's name in place of `T` is nearly all of it ([_Types.write]):
//
//   * `ref T` is `T` when T is a number, bool, an enum or a function type
//     (AT-752): there is nothing to refer to.
//   * A string has two forms in Action, one stored in place and one that is
//     referred to, and generic code means the second. So with T = string,
//     `T s;` is `string s[];`, and a result `T` is `string[]`.
//
// The methods of a made type are lazy: the checker keeps those that something
// uses (names.dart, AT-753).

import 'ast.dart';
import 'errors.dart';
import 'lexer.dart';
import 'parser.dart';
import 'scope_resolve.dart';

/// The end of a type written from [i] in [t]: `T`, `ref T`, `@T`, `T@`,
/// `T[]`, a tuple `(T, bool)`, or a function type `fn(T, T) -> bool`.
int _typeEnd(List<Token> t, int i) {
  if (t[i].val == '(') {
    var depth = 0;
    do {
      if (t[i].val == '(') depth++;
      if (t[i].val == ')') depth--;
      i++;
    } while (depth > 0);
    return i;
  }
  if (t[i].val == 'fn' && t[i + 1].val == '(') {
    var depth = 0;
    i++;
    do {
      if (t[i].type == 'EOF') return i;
      if (t[i].val == '(') depth++;
      if (t[i].val == ')') depth--;
      i++;
    } while (depth > 0);
    return t[i].val == '->' ? _typeEnd(t, i + 1) : i;
  }
  if (t[i].val == 'ref') i++;
  if (t[i].val == '@') i++;
  i++;
  if (t[i].val == '@') i++;
  while (t[i].val == '[' && t[i + 1].val == ']') {
    i += 2;
  }
  return i;
}

/// A function's head, from its tokens: `ret name(params)`.
class TemplateHead {
  final List<Token> ret;
  final Token name;

  /// The type before a method's name: `Map` in `V Map.get(K key)`.
  final Token? owner;

  /// Each parameter's type (with its `[]`s), and its name; no name in an
  /// alias's pattern.
  final List<(List<Token>, Token?)> params;

  /// The position after the `)`.
  final int end;
  TemplateHead(this.ret, this.owner, this.name, this.params, this.end);

  /// Reads the head at [i] of [t]; [named]: its parameters have names.
  static TemplateHead read(List<Token> t, int i, {required bool named}) {
    CompileError bad(int at, String what) => CompileError('${t[at].loc}: $what');
    if (t[i].type == 'EOF') throw bad(i, 'expected a function');
    var j = _typeEnd(t, i);
    final ret = t.sublist(i, j);
    Token? owner;
    if (named && t[j].type == 'IDENT' && t[j + 1].val == '.') {
      owner = t[j];
      j += 2;
    }
    final name = t[j];
    if (name.type != 'IDENT' || t[j + 1].val != '(') {
      throw bad(i, 'a template is a function, such as "[T] T max(T left, T right) { ... }"');
    }
    j += 2;
    final params = <(List<Token>, Token?)>[];
    while (t[j].val != ')') {
      final from = j;
      if (t[j].type == 'EOF') throw bad(j, "expected ')'");
      j = _typeEnd(t, j);
      final type = t.sublist(from, j);
      Token? pName;
      if (named) {
        pName = t[j];
        if (pName.type != 'IDENT') throw bad(j, "expected a parameter's name, got '${pName.val}'");
        j++;
        while (t[j].val == '[' && t[j + 1].val == ']') {
          type.addAll([t[j], t[j + 1]]);
          j += 2;
        }
      } else if (t[j].type == 'IDENT') {
        throw bad(j, "an alias of a template gives the types of the parameters, without their names: "
            "leave out '${t[j].val}'");
      }
      params.add((type, pName));
      if (t[j].val != ',') break;
      j++;
    }
    if (t[j].val != ')') throw bad(j, "expected ')', got '${t[j].val}'");
    return TemplateHead(ret, owner, name, params, j + 1);
  }

  /// `T max(T, T)`, as an alias writes it. The type parameters [typeParams]
  /// are the same whatever package names them.
  String shape(List<String> typeParams) {
    String text(List<Token> tokens) => [
          for (final t in tokens)
            typeParams.contains(baseName(t.val))
                ? baseName(t.val)
                : (t.val == 'ref' || t.val == ',' ? '${t.val} ' : t.val == '->' ? ' -> ' : t.val)
        ].join();
    return '${text(ret)} ${name.val}(${[for (final p in params) text(p.$1)].join(', ')})';
  }
}

/// Makes what every alias in [program] asks of a template or a generic type,
/// in the alias's place, and takes the templates out. [aliases] and
/// [enumTypes] are the program's (see [Parser]).
void makeFromTemplates(ProgramNode program, Map<String, String> aliases, Map<String, String> enumTypes) {
  _Maker(program, aliases, enumTypes).run();
}

class _Maker {
  final ProgramNode program;
  final Map<String, String> aliases;
  final Map<String, String> enumTypes;
  _Maker(this.program, this.aliases, this.enumTypes);

  /// What is a type here: what an alias may name (AT-748), and of those, the
  /// ones that `ref` can go before.
  late final Set<String> types;
  late final Set<String> records;
  late final Map<String, String?> seen;
  int _serial = 0;

  void run() {
    final methods = <GenericMethodNode>[];
    for (final d in program.decls) {
      if (d is TemplateNode) {
        _once(d.name, d.loc);
        program.templates[d.name] = d;
      } else if (d is GenericNode) {
        _once(d.name, d.loc);
        program.generics[d.name] = d;
      } else if (d is GenericMethodNode) {
        methods.add(d);
      }
    }
    methods.forEach(_addMethod);
    if (program.templates.isEmpty && program.generics.isEmpty && !program.decls.any((d) => d is MadeNode)) return;
    for (final d in program.decls) {
      if (d is TemplateNode || d is GenericNode) continue;
      final other = program.templates[d.nodeName] ?? program.generics[d.nodeName];
      if (other != null) {
        throw CompileError("'${d.nodeName}' is already declared, as a ${_kindOf(other)} (at ${other.loc})")
            .at(d.loc);
      }
    }
    final named = <String, String?>{
      for (final d in program.decls)
        if (d is TypeDefNode || d is EnumDeclNode || d is FnTypeNode || d is VarDeclNode) d.nodeName!: d.loc
    };
    for (final d in program.decls.whereType<GenericUse>()) {
      if (named.containsKey(d.name) || aliases.containsKey(d.name)) {
        throw CompileError("'${d.name}' is already declared${named[d.name] == null ? '' : ' (at ${named[d.name]})'}").at(d.loc);
      }
      named[d.name] = d.loc;
    }
    records = {
      for (final d in program.decls)
        if (d is TypeDefNode || d is GenericUse) d.nodeName!
    };
    types = {
      'u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'f32', 'f64', 'bool', 'string',
      ...aliases.keys,
      ...records,
      for (final d in program.decls)
        if (d is FnTypeNode || d is EnumDeclNode) d.nodeName!
    };
    seen = {
      for (final d in program.decls)
        if (d is FuncDeclNode && d.body != null) '${d.name}(${writtenParamKey(d)})': d.loc
    };
    final out = <AstNode>[];
    for (final d in program.decls) {
      if (d is TemplateNode || d is GenericNode || d is GenericMethodNode) continue;
      if (d is TemplateUse) {
        out.addAll(_function(d));
      } else if (d is GenericUse) {
        out.addAll(_type(d));
      } else {
        out.add(d);
      }
    }
    program.decls
      ..clear()
      ..addAll(out);
  }

  static String _kindOf(AstNode n) => n is TemplateNode ? 'template' : 'generic type';

  void _once(String name, String? loc) {
    final other = program.templates[name] ?? program.generics[name];
    if (other != null) {
      throw CompileError("'$name' is already declared, as a ${_kindOf(other)} (at ${other.loc})").at(loc);
    }
  }

  void _addMethod(GenericMethodNode m) {
    final shown = '${m.owner.val}.${m.head.name.val}';
    final g = program.generics[m.owner.val];
    if (g == null) {
      throw CompileError("${m.owner.loc}: '${m.owner.val}' is not a generic type, so '$shown' has no type "
          "parameters; for a function of a type made from a template, write "
          "'$shown = [...] ...;'");
    }
    final want = [for (final p in g.typeParams) baseName(p.val)], have = [for (final p in m.typeParams) baseName(p.val)];
    if (want.join(',') != have.join(',')) {
      throw CompileError("${m.typeParams.first.loc}: '${g.name}' has the type parameters [${want.join(', ')}]; "
          "write the same ones for '$shown', not [${have.join(', ')}]");
    }
    g.methods.add(m);
  }

  List<AstNode> _parse(MadeNode use, List<Token> tokens) =>
      Parser(tokens, aliases: aliases, enumTypes: enumTypes, serial: ++_serial).parseProgramOf(use);

  /// The types that [use] gives to [params], those of [what].
  _Types _bind(MadeNode use, List<Token> params, String what, {Token? self}) {
    final typeParams = [for (final p in params) baseName(p.val)];
    final given = <String, Token>{};
    for (final (param, type) in use.bindings) {
      final p = baseName(param.val);
      if (!typeParams.contains(p)) {
        throw CompileError("${param.loc}: $what has no type parameter '$p'; it has ${typeParams.join(', ')}");
      }
      if (given.containsKey(p)) throw CompileError("${param.loc}: '$p' is given twice");
      if (type == null) {
        if (p != 'Self' || self == null) {
          throw CompileError("${param.loc}: '$p' needs a type, as in '$p = u32'"
              "${p == 'Self' ? "; only a method's 'Self' is known without one" : ''}");
        }
        given[p] = self;
        continue;
      }
      if (program.generics.containsKey(type.val)) {
        throw CompileError("${type.loc}: '${type.val}' is a generic type; give the types to it first, "
            "with 'type ... = [...] ${type.val};'");
      }
      if (!types.contains(type.val)) throw CompileError("${type.loc}: '${type.val}' is not a type");
      given[p] = type;
    }
    for (final p in typeParams) {
      if (!given.containsKey(p)) {
        throw CompileError("${use.loc}: '$p' of $what has no type; write '$p = ...' in the brackets");
      }
      use.types[p] = given[p]!.val;
    }
    return _Types({for (final p in typeParams) p: given[p]!}, _formOf);
  }

  _Form _formOf(String type) {
    final t = aliases[type] ?? type;
    return t == 'string' ? _Form.string : records.contains(t) ? _Form.record : _Form.value;
  }

  void _add(FuncDeclNode f, MadeNode use) {
    final key = '${f.name}(${writtenParamKey(f)})';
    if (seen.containsKey(key)) {
      final name = use is TemplateUse ? use.name : f.name;
      throw CompileError("'$name' is already declared, with the same parameters (at ${seen[key]})").at(use.loc);
    }
    seen[key] = use.loc;
    f.madeFor = use;
    use.functions.add(f);
  }

  /// The type that [use] makes, and its methods.
  List<AstNode> _type(GenericUse use) {
    final g = program.generics[use.origin.val];
    if (g == null) {
      throw CompileError(program.templates.containsKey(use.origin.val)
          ? "${use.origin.loc}: '${use.origin.val}' is a template function; after the brackets come its result, "
              'its name and the types of its parameters'
          : "${use.origin.loc}: there is no generic type '${use.origin.val}'");
    }
    program.madeNodes.add(use);
    final types = _bind(use, g.typeParams, "generic type '${g.name}'")..rename = (g.name, use.name);
    Token at(Token place, String val, [String type = 'PUNCT']) =>
        Token(type, val, place.lineno, place.col, place.fname);
    use.spans.add((g.body.first.fname, g.body.first.lineno, g.body.last.lineno));
    final first = g.body.first;
    final def = _parse(use, [
      at(first, 'type', 'KEYWORD'),
      at(first, use.name, 'IDENT'),
      ...types.write(g.body),
      at(g.body.last, ';'),
      at(g.body.last, '', 'EOF'),
    ]);
    for (final d in def) {
      if (d is TypeDefNode) {
        d
          ..isPub = use.isPub
          ..madeFor = use;
      }
    }
    final out = [...def];
    for (final m in g.methods) {
      use.spans.add((m.head.ret.first.fname, m.head.ret.first.lineno, m.body.last.lineno));
      for (final f in _parse(use, _headAndBody(m.head, m.body, types,
          isStatic: m.isStatic, isInline: m.isInline, owner: at(m.owner, use.name, 'IDENT'), name: m.head.name.val))) {
        if (f is FuncDeclNode) {
          _add(f, use);
          f
            ..isPub = m.isPub
            ..isLazy = true;
        }
        out.add(f);
      }
    }
    return out;
  }

  /// The function that [use] makes.
  List<AstNode> _function(TemplateUse use) {
    final name = use.pattern.name;
    final t = program.templates[name.val];
    if (t == null) {
      throw CompileError("${name.loc}: there is no template '${name.val}'");
    }
    program.madeNodes.add(use);
    final typeParams = [for (final p in t.typeParams) baseName(p.val)];
    final owner = use.owner;
    final isMethod = owner != null && !use.isStatic;
    final types = _bind(use, t.typeParams, "template '${t.name}'", self: isMethod ? owner : null);
    final wanted = t.head.shape(typeParams), given = use.pattern.shape(typeParams);
    if (wanted != given) {
      throw CompileError("${name.loc}: the template is '$wanted', not '$given'");
    }

    // A method's first parameter is its type, and is `this`
    if (isMethod) {
      final first = t.head.params.firstOrNull;
      final type = first == null || first.$1.length != 1 ? null : first.$1.first.val;
      final given = type == null ? null : types.of[baseName(type)]?.val ?? type;
      String real(String n) => aliases[n] ?? n;
      if (given == null || real(given) != real(owner.val)) {
        throw CompileError("${use.loc}: the first parameter of a method of '${owner.val}' is a '${owner.val}'; "
            "'$wanted' ${first == null ? 'has no parameters' : "has a '${given ?? first.$1.map((x) => x.val).join()}' there"}"
            " (write 'static' for a function without 'this')");
      }
      types.self = first!.$2!.val;
    }
    use.spans.add((t.head.ret.first.fname, t.head.ret.first.lineno, t.body.last.lineno));

    final made = _parse(use, _headAndBody(t.head, t.body, types,
        isStatic: use.isStatic, isInline: t.isInline, owner: owner, name: use.shortName, skipFirst: isMethod));
    for (final f in made) {
      if (f is! FuncDeclNode) continue;
      _add(f, use);
      f.isPub = use.isPub;
      // A library's is in the library: here it is only called
      final mark = use.name.lastIndexOf(packageMark);
      if (!f.isInline && mark > 0 && program.dynamicPackages.contains(use.name.substring(0, mark))) f.body = null;
    }
    return made;
  }

  /// The tokens of a function: [h] and [body], with [types].
  List<Token> _headAndBody(TemplateHead h, List<Token> body, _Types types,
      {required bool isStatic, required bool isInline, Token? owner, required String name, bool skipFirst = false}) {
    final out = <Token>[];
    Token at(Token place, String val, [String type = 'PUNCT']) =>
        Token(type, val, place.lineno, place.col, place.fname);
    // fn(T, T) -> bool before: a function type of its own, declared first
    String fnName(Token param) => '${owner?.val ?? ''}.$name.${param.val}${_serial}';
    for (final (type, pName) in h.params) {
      if (type.first.val != 'fn') continue;
      final arrow = type.indexWhere((k) => k.val == '->');
      out.addAll([
        at(pName!, 'type', 'KEYWORD'),
        at(pName, fnName(pName), 'IDENT'),
        at(pName, '=', 'OP'),
        ...types.write(arrow < 0 ? type : type.sublist(0, arrow), _Place.param),
        if (arrow >= 0) ...types.write(type.sublist(arrow), _Place.param),
        at(pName, ';'),
      ]);
    }
    if (isStatic) out.add(at(h.ret.first, 'static', 'KEYWORD'));
    if (isInline) out.add(at(h.ret.first, 'inline', 'KEYWORD'));
    out.addAll(types.write(h.ret, _Place.result));
    if (owner != null) out.addAll([at(h.name, owner.val, owner.type), at(h.name, '.')]);
    out.add(at(h.name, name, 'IDENT'));
    out.add(at(h.name, '('));
    var first = true;
    for (final (type, pName) in skipFirst ? h.params.skip(1) : h.params) {
      if (!first) out.add(at(pName!, ','));
      first = false;
      // T name[]: the brackets follow the name
      final dims = type.indexWhere((k) => k.val == '[');
      if (type.first.val == 'fn') {
        out.addAll([at(pName!, fnName(pName), 'IDENT'), at(pName, pName.val, pName.type)]);
        continue;
      }
      out.addAll(types.write([
        ...dims < 0 ? type : type.sublist(0, dims),
        pName!,
        if (dims >= 0) ...type.sublist(dims),
      ], _Place.param));
    }
    out.add(at(h.name, ')'));
    out.addAll(types.write(body));
    out.add(at(body.last, '', 'EOF'));
    return out;
  }
}

/// How values of a type are kept: a number and the like in place, a string,
/// or a value of a user-defined type, by reference.
enum _Form { value, string, record }

enum _Place { code, param, result }

/// The types given to type parameters, and what else changes in the text.
class _Types {
  final Map<String, Token> of;
  final _Form Function(String type) formOf;

  /// The generic type's name, and the one of the type made from it.
  (String, String)? rename;

  /// The parameter that is `this`.
  String? self;
  _Types(this.of, this.formOf);

  static Token _at(Token place, String val, [String type = 'PUNCT']) =>
      Token(type, val, place.lineno, place.col, place.fname);

  /// [src] with the types in place of their parameters.
  List<Token> write(List<Token> src, [_Place place = _Place.code]) {
    final out = <Token>[];
    String? valAt(int i) => i >= 0 && i < src.length ? src[i].val : null;
    Token? typeAt(int i) {
      if (i < 0 || i >= src.length || src[i].type != 'IDENT' || valAt(i - 1) == '.') return null;
      return of[baseName(src[i].val)];
    }

    // After `T name` these brackets make it a string that is referred to
    final brackets = <int>{};
    for (var i = 0; i < src.length; i++) {
      final k = src[i];
      if (brackets.contains(i)) out.addAll([_at(k, '['), _at(k, ']')]);
      if (k.val == 'ref' && k.type == 'KEYWORD') {
        final t = typeAt(i + 1);
        final form = t == null ? null : formOf(t.val);
        final isArray = valAt(i + 2) == '[' || valAt(i + 3) == '[';
        if (form == _Form.value || form == _Form.string && !isArray) continue;
      }
      final type = typeAt(i);
      if (type == null) {
        if (k.type == 'IDENT' && valAt(i - 1) != '.') {
          if (k.val == rename?.$1) {
            out.add(_at(k, rename!.$2, 'IDENT'));
            continue;
          }
          if (k.val == self) {
            out.add(_at(k, 'this', 'IDENT'));
            continue;
          }
        }
        out.add(_at(k, k.val, k.type));
        continue;
      }
      out.add(_at(k, type.val, type.type));
      if (formOf(type.val) != _Form.string) continue;
      final named = i + 1 < src.length && src[i + 1].type == 'IDENT';
      final after = valAt(named ? i + 2 : i + 1);
      if (after == '[' && valAt(i - 1) != 'ref' && (named || place == _Place.result)) {
        final p = baseName(k.val);
        final n = named ? ' ${src[i + 1].val}' : '';
        throw CompileError("${k.loc}: '$p$n[]' with $p = string is one string, not an array of them; "
            "write 'ref $p$n[]', which is right for every type");
      }
      if (place == _Place.result) {
        if (after != '[') out.addAll([_at(k, '['), _at(k, ']')]);
      } else if (place == _Place.code && named) {
        if (after == ';' || after == '=' || (after == ',' || after == ')') && _isTarget(src, i + 2)) {
          brackets.add(i + 2);
        }
      }
    }
    return out;
  }

  /// Whether [i], after a name, is in the targets of `(T a, bool ok) = f();`,
  /// and not in a lambda's parameters.
  static bool _isTarget(List<Token> src, int i) {
    var depth = 0;
    for (; i < src.length; i++) {
      if (src[i].val == '(') depth++;
      if (src[i].val == ')' && --depth < 0) return i + 1 < src.length && src[i + 1].val == '=';
    }
    return false;
  }
}

/// [e], when it is in the text of a template or a generic type, with the
/// alias it was found for: [f] is the function being checked, if that is known.
CompileError withTemplateNote(CompileError e, ProgramNode program, FuncDeclNode? f) {
  if (program.madeNodes.isEmpty || e.message.contains(_noteStart)) return e;
  final m = RegExp(r'^(.+?):(\d+):(\d+): ').firstMatch(e.message);
  if (m == null) return e;
  final line = int.parse(m[2]!);
  bool holds(MadeNode u) => u.spans.any((s) => s.$1 == m[1] && s.$2 <= line && line <= s.$3);

  final use = f?.madeFor;
  if (use != null && holds(use)) return e.withMessage('${e.message}${use.note}');
  final uses = program.madeNodes.where(holds).toList();
  return uses.length == 1 ? e.withMessage('${e.message}${uses.single.note}') : e;
}

const _noteStart = " (in '";
