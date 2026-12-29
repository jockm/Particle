// ------------------------------------------------------------------------------
// Template functions (road_to_generics.md, section 4; the guide's 3.18)
// ------------------------------------------------------------------------------
//
//   [T] T max(T left, T right) { ... }              a template: no code of its own
//   type maxByte = [T = u8] T max(T, T);            a function made from it
//   static Port.lookup = [K = u16] u32 lookup(K);   a static function of Port
//   Port.get = [Self, K = u16] u32 get(Self, K);    a method of Port
//
// The parser keeps a template as its tokens (after packages.dart has given
// the package's names their internal ones). Once the whole program is read,
// [makeTemplateFunctions] writes each alias's function as tokens, with the
// types in place of the type parameters, and parses that: the rest of the
// compiler sees an ordinary function. Its places in the source are those of
// the template, so an error in it also says which alias it was made for
// ([TemplateUse.note]).

import 'ast.dart';
import 'errors.dart';
import 'lexer.dart';
import 'parser.dart';
import 'scope_resolve.dart';

/// The end of a type written from [i] in [t]: `T`, `ref T`, `@T`, `T@`,
/// `T[]`, or a tuple `(T, bool)`.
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

  /// Each parameter's type (with its `[]`s), and its name; no name in an
  /// alias's pattern.
  final List<(List<Token>, Token?)> params;

  /// The position after the `)`.
  final int end;
  TemplateHead(this.ret, this.name, this.params, this.end);

  /// Reads the head at [i] of [t]; [named]: its parameters have names.
  static TemplateHead read(List<Token> t, int i, {required bool named}) {
    CompileError bad(int at, String what) => CompileError('${t[at].loc}: $what');
    if (t[i].type == 'EOF') throw bad(i, 'expected a function');
    var j = _typeEnd(t, i);
    final ret = t.sublist(i, j);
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
    return TemplateHead(ret, name, params, j + 1);
  }

  /// `T max(T, T)`, as an alias writes it. The type parameters [typeParams]
  /// are the same whatever package names them.
  String shape(List<String> typeParams) {
    String text(List<Token> tokens) => [
          for (final t in tokens)
            typeParams.contains(baseName(t.val)) ? baseName(t.val) : (t.val == 'ref' || t.val == ',' ? '${t.val} ' : t.val)
        ].join();
    return '${text(ret)} ${name.val}(${[for (final p in params) text(p.$1)].join(', ')})';
  }
}

/// Makes the function of every alias in [program] from its template, in the
/// alias's place, and takes the templates out. [aliases] and [enumTypes] are
/// the program's (see [Parser]).
void makeTemplateFunctions(ProgramNode program, Map<String, String> aliases, Map<String, String> enumTypes) {
  for (final t in program.decls.whereType<TemplateNode>()) {
    final other = program.templates[t.name];
    if (other != null) {
      throw CompileError("template '${t.name}' is already declared (at ${other.loc})").at(t.loc);
    }
    program.templates[t.name] = t;
  }
  final uses = program.decls.whereType<TemplateUse>().toList();
  if (program.templates.isEmpty && uses.isEmpty) return;
  for (final d in program.decls) {
    final t = d is TemplateNode ? null : program.templates[d.nodeName];
    if (t != null) {
      throw CompileError("'${d.nodeName}' is already declared, as a template (at ${t.loc})").at(d.loc);
    }
  }
  // What is a type here: what an alias may name (AT-748)
  final types = <String>{
    'u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'f32', 'f64', 'bool', 'string',
    ...aliases.keys,
    for (final d in program.decls)
      if (d is TypeDefNode || d is FnTypeNode || d is EnumDeclNode) d.nodeName!
  };
  final seen = <String, String?>{
    for (final d in program.decls)
      if (d is FuncDeclNode && d.body != null) '${d.name}(${writtenParamKey(d)})': d.loc
  };
  var serial = 0;
  final out = <AstNode>[];
  for (final d in program.decls) {
    if (d is TemplateNode) continue;
    if (d is! TemplateUse) {
      out.add(d);
      continue;
    }
    program.templateUses.add(d);
    final made = Parser(_functionOf(d, program.templates, types, aliases),
            aliases: aliases, enumTypes: enumTypes, serial: ++serial)
        .parseProgramOf(d);
    for (final f in made) {
      if (f is FuncDeclNode) {
        final key = '${f.name}(${writtenParamKey(f)})';
        if (seen.containsKey(key)) {
          throw CompileError("'${d.name}' is already declared, with the same parameters (at ${seen[key]})")
              .at(d.loc);
        }
        seen[key] = d.loc;
        // A library's is in the library: here it is only called
        final mark = d.name.lastIndexOf(packageMark);
        if (!f.isInline && mark > 0 && program.dynamicPackages.contains(d.name.substring(0, mark))) f.body = null;
        f
          ..isPub = d.isPub
          ..templateUse = d;
        d.function = f;
      }
      out.add(f);
    }
  }
  program.decls
    ..clear()
    ..addAll(out);
}

/// The tokens of the function that [use] makes.
List<Token> _functionOf(
    TemplateUse use, Map<String, TemplateNode> templates, Set<String> types, Map<String, String> aliases) {
  final name = use.pattern.name;
  final t = templates[name.val];
  if (t == null) {
    throw CompileError("${name.loc}: there is no template '${name.val}'");
  }
  final typeParams = [for (final p in t.typeParams) baseName(p.val)];
  // The types: named, each once
  final types_ = <String, Token>{};
  final owner = use.owner;
  for (final (param, type) in use.bindings) {
    final p = baseName(param.val);
    if (!typeParams.contains(p)) {
      throw CompileError("${param.loc}: template '${t.name}' has no type parameter '$p'; it has ${typeParams.join(', ')}");
    }
    if (types_.containsKey(p)) throw CompileError("${param.loc}: '$p' is given twice");
    if (type == null) {
      if (p != 'Self' || owner == null || use.isStatic) {
        throw CompileError("${param.loc}: '$p' needs a type, as in '$p = u32'"
            "${p == 'Self' ? "; only a method's 'Self' is known without one" : ''}");
      }
      types_[p] = owner;
      continue;
    }
    if (!types.contains(type.val)) throw CompileError("${type.loc}: '${type.val}' is not a type");
    types_[p] = type;
  }
  final missing = [for (final p in typeParams) if (!types_.containsKey(p)) p];
  if (missing.isNotEmpty) {
    throw CompileError("${use.loc}: '${missing.first}' of template '${t.name}' has no type; "
        "write '${missing.first} = ...' in the brackets");
  }
  final wanted = t.head.shape(typeParams), given = use.pattern.shape(typeParams);
  if (wanted != given) {
    throw CompileError("${name.loc}: the template is '$wanted', not '$given'");
  }
  use.types.addAll({for (final p in typeParams) p: types_[p]!.val});

  // A method's first parameter is its type, and is `this`
  final isMethod = owner != null && !use.isStatic;
  String? self;
  if (isMethod) {
    final first = t.head.params.firstOrNull;
    final type = first == null || first.$1.length != 1 ? null : first.$1.first.val;
    final given = type == null ? null : types_[baseName(type)]?.val ?? type;
    String real(String n) => aliases[n] ?? n;
    if (given == null || real(given) != real(owner.val)) {
      throw CompileError("${use.loc}: the first parameter of a method of '${owner.val}' is a '${owner.val}'; "
          "'$wanted' ${first == null ? 'has no parameters' : "has a '${given ?? first.$1.map((x) => x.val).join()}' there"}"
          " (write 'static' for a function without 'this')");
    }
    self = first!.$2!.val;
  }

  final out = <Token>[];
  Token at(Token place, String val, [String type = 'PUNCT']) =>
      Token(type, val, place.lineno, place.col, place.fname);
  void add(Iterable<Token> tokens) {
    for (final k in tokens) {
      final afterDot = out.isNotEmpty && out.last.val == '.';
      final type = afterDot || k.type != 'IDENT' || !typeParams.contains(baseName(k.val)) ? null : types_[baseName(k.val)];
      out.add(type != null
          ? at(k, type.val, type.type)
          : self != null && !afterDot && k.type == 'IDENT' && k.val == self
              ? at(k, 'this', 'IDENT')
              : at(k, k.val, k.type));
    }
  }

  final h = t.head;
  if (use.isStatic) out.add(at(h.ret.first, 'static', 'KEYWORD'));
  if (t.isInline) out.add(at(h.ret.first, 'inline', 'KEYWORD'));
  add(h.ret);
  if (owner != null) out.addAll([at(h.name, owner.val, owner.type), at(h.name, '.')]);
  out.add(at(h.name, use.shortName, 'IDENT'));
  out.add(at(h.name, '('));
  var first = true;
  for (final (type, pName) in isMethod ? h.params.skip(1) : h.params) {
    if (!first) out.add(at(pName!, ','));
    first = false;
    // T name[]: the brackets follow the name
    final dims = type.indexWhere((k) => k.val == '[');
    add(dims < 0 ? type : type.sublist(0, dims));
    add([pName!]);
    if (dims >= 0) add(type.sublist(dims));
  }
  out.add(at(h.name, ')'));
  add(t.body);
  out.add(at(t.body.last, '', 'EOF'));
  return out;
}

/// [e], when it is in the text of a template, with the alias it was found
/// for: [f] is the function being checked, if that is known.
CompileError withTemplateNote(CompileError e, ProgramNode program, FuncDeclNode? f) {
  if (program.templateUses.isEmpty || e.message.contains(_noteStart)) return e;
  final m = RegExp(r'^(.+?):(\d+):(\d+): ').firstMatch(e.message);
  if (m == null) return e;
  final line = int.parse(m[2]!);
  bool holds(TemplateUse u) {
    final t = program.templates[u.pattern.name.val];
    if (t == null) return false;
    final from = t.head.ret.first, to = t.body.last;
    return from.fname == m[1] && from.lineno <= line && line <= to.lineno;
  }

  final use = f?.templateUse;
  if (use != null && holds(use)) return e.withMessage('${e.message}${use.note}');
  final uses = program.templateUses.where(holds).toList();
  return uses.length == 1 ? e.withMessage('${e.message}${uses.single.note}') : e;
}

const _noteStart = " (in '";
