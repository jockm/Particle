// ------------------------------------------------------------------------------
// Parser
// ------------------------------------------------------------------------------
//
// Recursive-descent parser, ported from act16c.py. The grammar, the order in
// which alternatives are tried and the error messages follow the Python
// implementation, except where the language changed:
//
//  * Action has no pointers. `T*` types, unary `*` and `&`, and `->` are
//    syntax errors. Records and arrays are always passed by reference.
//  * Array dimensions, `@` addresses and coroutine step numbers may be any
//    constant expression (a `const`, an enum member, ...), not only a literal.

import 'dart:convert' show utf8;

import 'ast.dart';
import 'errors.dart';
import 'lexer.dart';
import 'scope_resolve.dart' show baseName, packageMark;
import 'templates.dart';

part 'defers.dart';
part 'template_syntax.dart';

const _primitiveTypes = ['u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'f32', 'f64', 'bool'];

/// The built-in types that can receive `.createArray(n)` directly.
const _arrayElemTypes = _primitiveTypes;

/// The types a value can be converted to with `T(x)`.
const _convertTypes = {'u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'bool', 'f32', 'f64'};

class Parser {
  final List<Token> tokens;
  int pos = 0;
  final Set<String> knownTypes = {};

  /// Type aliases (`type Name = Target;`), each resolved to a type that
  /// is not an alias. Uses of an alias name as a type are replaced by the
  /// target. Filled in by the driver after a first pass over the program.
  final Map<String, String> aliases;

  /// The aliases that name an enum, each with the enum's name (AT-714).
  final Map<String, String> enumTypes;

  /// Not 0: the number of the function made from a template that the tokens
  /// are, which keeps the names made in it apart.
  final int serial;

  Parser(this.tokens, {this.aliases = const {}, this.enumTypes = const {}, this.serial = 0});

  /// The enum the last type parsed names, or null: what a declaration
  /// remembers of an alias (`enumName` in ast.dart).
  String? _lastEnum;

  /// The blocks, loops and switches around what is parsed (defers.dart).
  final List<_Frame> _frames = [];

  /// [name] with any alias resolved.
  String _resolveAlias(String name) => aliases[name] ?? name;

  /// Action has no pointers: a `*` after a type name is a syntax error.
  void _rejectPointerType(String tName) {
    if (peek().val == '*') {
      final t = peek();
      throw CompileError(
          "${t.loc}: pointer type '${tName.trim()}*' is not supported; Action has no pointers (user-defined types and arrays are passed by reference)");
    }
  }

  /// Parses a constant expression in a position where an assignment cannot
  /// follow (array dimensions, `@` addresses, step numbers).
  AstNode _parseConstExpr() => parseLogicalOr();

  Token peek() => tokens[pos < tokens.length ? pos : tokens.length - 1];

  /// The token [offset] positions ahead of the current one.
  Token ahead(int offset) {
    final i = pos + offset;
    return tokens[i < tokens.length ? i : tokens.length - 1];
  }

  Token consume([String? expectedType, String? expectedVal]) {
    final t = peek();
    if (expectedType != null && t.type != expectedType) {
      throw CompileError(
          "${t.loc}: Expected $expectedType, got ${t.type} ('${t.val}')");
    }
    if (expectedVal != null && t.val != expectedVal) {
      throw CompileError("${t.loc}: Expected '$expectedVal', got '${t.val}'");
    }
    pos++;
    return t;
  }

  Token? match(String val) {
    if (peek().val == val) {
      return consume();
    }
    return null;
  }

  ProgramNode parseProgram() {
    final decls = <AstNode>[];
    while (peek().type != 'EOF') {
      final tok = peek();
      if (decls.isNotEmpty && tok.val == 'package' && tok.type == 'KEYWORD') {
        throw CompileError("${tok.loc}: 'package' must come first in the file");
      }
      final d = parseTopLevel();
      _noChanLeft();
      for (final text in interpolated) {
        if (_placed.contains(text)) continue;
        throw CompileError("${text.loc}: a \$\"...\" can't be used here: write it, as in to.put(\$\"...\"), or make a text of "
            'it, as in string s[] = \$"..."; or string s[64] = \$"...";');
      }
      interpolated.clear();
      decls.add(d);
      // The globals a select keeps its round robin in
      decls.addAll(_pendingGlobals);
      _pendingGlobals.clear();
      // A type's constants are top-level constants named Type.NAME
      if (d is TypeDefNode) decls.addAll(d.consts);
    }
    return ProgramNode(decls);
  }

  /// The channel type of the last type parsed, until a declaration takes it
  /// (CSP layer 1): `@T` and `T@` parse as u32 (the channel number) with this
  /// set. A channel type left untaken is one in a place that can't hold a
  /// channel end.
  ChanType? _lastChan;
  String? _lastChanLoc;

  ChanType? _takeChan() {
    final c = _lastChan;
    _lastChan = null;
    return c;
  }

  void _noChanLeft() {
    if (_lastChan != null) {
      final where = _lastChanLoc;
      _lastChan = null;
      throw CompileError("$where: a channel end can be a variable or a parameter, "
          "not a field, an array, a return value or a loop variable (CSP layer 1)");
    }
  }

  /// The syntax before AT-725 (`in chan<T>`, `out chan<T>`, `chan<T>`): what
  /// to write now
  void _rejectOldChan() {
    final t = peek();
    if ((t.val == 'in' || t.val == 'out') && ahead(1).val == 'chan' && ahead(2).val == '<') {
      throw CompileError("${t.loc}: a channel end is written '@T name' (it receives) or "
          "'T@ name' (it sends), such as '${t.val == 'in' ? '@u32 jobs' : 'u32@ jobs'}'");
    }
    if (t.type == 'IDENT' && t.val == 'chan' && ahead(1).val == '<') {
      throw CompileError("${t.loc}: 'chan' takes no '< >': the message type comes from the "
          "declaration, as in '(u32@ a, @u32 b) = chan.create();' or '@u32 c = chan.input(1);', "
          "and a network's channels are 'chan u32 a, b;'");
    }
  }

  /// True where a type that starts a declaration begins: `u32 x`, `Job j`,
  /// `@u32 c`, `@Job c`, `Job@ c`. Not at `@c`, which receives.
  bool _atTypedName() {
    var i = 0;
    if (peek().val == '@') i = 1;
    final t = ahead(i);
    if ([..._primitiveTypes, 'string', 'type'].contains(t.val)) return true;
    if (t.type != 'IDENT') return false;
    return ahead(i + 1).type == 'IDENT' || (i == 0 && ahead(1).val == '@');
  }

  /// Reading the text of a template, which is not compiled as it is.
  bool _inTemplate = false;

  /// A type: `T`, or a channel end's (AT-725), `@T` (it receives) or `T@`
  /// (it sends)
  String parseType() {
    _noChanLeft();
    _rejectOldChan();
    final t = peek();
    final isIn = t.val == '@';
    if (isIn) consume();
    final elem = _parsePlainType();
    if (peek().val == '@') {
      final at = consume('PUNCT', '@');
      if (isIn) {
        throw CompileError("${at.loc}: a channel end receives ('@$elem') or sends ('$elem@'), not both");
      }
    } else if (!isIn) {
      return elem;
    }
    _lastChan = ChanType(isIn, elem);
    _lastChanLoc = t.loc;
    return 'u32';
  }

  String _parsePlainType() {
    final t = peek();
    _lastEnum = enumTypes[t.val == 'type' ? ahead(1).val : t.val];
    if (t.val == 'type') {
      consume();
      final sName = consume('IDENT').val;
      return _resolveAlias(sName);
    } else if ([..._primitiveTypes, 'string', 'void'].contains(t.val)) {
      return consume().val;
    } else if (t.type == 'IDENT') {
      return _resolveAlias(consume().val);
    }
    // In a template, `fn(T, T) -> bool` can be a parameter's type (AT-767);
    // the function made from it gets a type with a name (templates.dart)
    if (t.val == 'fn') {
      if (!_inTemplate) {
        throw CompileError("${t.loc}: a function type has a name here: declare it with "
            "'type Name = fn(...) -> ...;', and write the name");
      }
      consume();
      consume('PUNCT', '(');
      while (peek().val != ')') {
        parseType();
        if (peek().val != ',') break;
        consume();
      }
      consume('PUNCT', ')');
      if (peek().val == '->') {
        consume('OP_ARROW', '->');
        parseType();
      }
      return 'u32';
    }
    throw CompileError("${t.loc}: Expected type specifier, got '${t.val}'");
  }

  ImportNode parseImport() {
    consume('KEYWORD', 'import');
    final tok = consume('STRING');
    final rawPath = tok.val.substring(1, tok.val.length - 1);
    String? alias;
    String? aliasLoc;
    if (peek().type == 'IDENT' && peek().val == 'as') {
      consume();
      aliasLoc = peek().loc;
      alias = consume('IDENT').val;
      if (rawPath.endsWith('.act')) {
        throw CompileError("$aliasLoc: 'as' is for packages; a file import ('$rawPath') has no name");
      }
    }
    var isDynamic = false;
    if (peek().type == 'IDENT' && peek().val == 'dynamic') {
      final dynamicTok = consume();
      if (rawPath.endsWith('.act')) {
        throw CompileError("${dynamicTok.loc}: 'dynamic' is for packages: a library is a package, "
            "and '$rawPath' is a file");
      }
      isDynamic = true;
    }
    if (peek().val == ';') {
      consume('PUNCT', ';');
    }
    return ImportNode(rawPath, alias, aliasLoc, isDynamic);
  }

  /// `package name;`
  PackageNode parsePackage() {
    consume('KEYWORD', 'package');
    final nameTok = peek();
    final name = consume('IDENT').val;
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(name)) {
      throw CompileError(
          "${nameTok.loc}: package name '$name' must be letters and digits, starting with a letter");
    }
    consume('PUNCT', ';');
    return PackageNode(name);
  }

  EnumDeclNode parseEnum() {
    consume('KEYWORD', 'enum');
    final name = consume('IDENT').val;
    // enum Mode : u8 { ... }: the integer type Mode is an alias of
    String? baseType;
    if (peek().val == ':') {
      consume('PUNCT', ':');
      final typeTok = peek();
      baseType = _parsePlainType();
      if (!const ['u8', 's8', 'u16', 's16', 'u32', 's32'].contains(baseType)) {
        throw CompileError("${typeTok.loc}: an enum's type is u8, s8, u16, s16, u32 or s32, not '$baseType'");
      }
    }
    consume('PUNCT', '{');
    final members = <(String, AstNode?)>[];
    final memberLocs = <String?>[];
    while (peek().val != '}' && peek().type != 'EOF') {
      memberLocs.add(peek().loc);
      final mName = consume('IDENT').val;
      if (peek().val == '=') {
        consume('OP', '=');
        final expr = parseExpr();
        members.add((mName, expr));
      } else {
        members.add((mName, null));
      }
      if (peek().val == ',') {
        consume('PUNCT', ',');
      }
    }
    consume('PUNCT', '}');
    if (peek().val == ';') {
      consume('PUNCT', ';');
    }
    return EnumDeclNode(name, members)
      ..memberLocs.addAll(memberLocs)
      ..baseType = baseType ?? 'u32'
      ..hasBaseType = baseType != null;
  }

  VerifyNode parseVerify() {
    final tok = consume('KEYWORD', 'verify');
    consume('PUNCT', '(');
    final cond = parseExpr();
    consume('PUNCT', ',');
    final msgTok = consume('STRING');
    final msg = _stripChars(msgTok.val, '"\'');
    consume('PUNCT', ')');
    consume('PUNCT', ';');
    return VerifyNode(cond, msg, tok);
  }

  /// `trap(N) name() { ... }`: a function run when trap N is taken. It
  /// has no return value, takes no arguments (the empty `()` is required)
  /// and must have a body.
  FuncDeclNode _parseTrapHandler() {
    consume(); // trap
    consume('PUNCT', '(');
    final trapExpr = _parseConstExpr();
    consume('PUNCT', ')');
    final nameTok = peek();
    if (nameTok.type != 'IDENT') {
      throw CompileError(
          "${nameTok.loc}: expected the handler's name after 'trap(N)', got '${nameTok.val}'");
    }
    consume();
    final name = nameTok.val;
    if (peek().val != '(') {
      throw CompileError(
          "${peek().loc}: a trap handler is written 'trap(N) $name() { ... }'");
    }
    consume('PUNCT', '(');
    if (peek().val != ')') {
      throw CompileError("${peek().loc}: trap handler '$name' cannot take arguments");
    }
    consume('PUNCT', ')');
    if (peek().val != '{') {
      throw CompileError("${peek().loc}: trap handler '$name' needs a body");
    }
    final body = parseBlock();
    return FuncDeclNode('void', false, name, [], body, trapExpr: trapExpr);
  }

  /// `mbox(N) name(u32 value, u32 source) { ... }`: a function run when
  /// another core's `MBOX` on vector N comes. The two parameters are the
  /// value sent and the core that sent it.
  FuncDeclNode _parseMboxHandler() {
    consume(); // mbox
    consume('PUNCT', '(');
    final vector = _parseConstExpr();
    consume('PUNCT', ')');
    final nameTok = peek();
    if (nameTok.type != 'IDENT') {
      throw CompileError(
          "${nameTok.loc}: expected the handler's name after 'mbox(N)', got '${nameTok.val}'");
    }
    consume();
    final name = nameTok.val;
    final how = "an mbox handler is written 'mbox(N) $name(u32 value, u32 source) { ... }'";
    if (peek().val != '(') throw CompileError('${peek().loc}: $how');
    consume('PUNCT', '(');
    final params = <Param>[];
    while (peek().val != ')') {
      params.add(_parseParam());
      if (peek().val != ',') break;
      consume();
    }
    consume('PUNCT', ')');
    if (params.length != 2 ||
        params.any((p) => p.type != 'u32' || p.isPtr || p.isOpenArr || p.isRefArray)) {
      throw CompileError('${nameTok.loc}: $how');
    }
    if (peek().val != '{') {
      throw CompileError("${peek().loc}: mbox handler '$name' needs a body");
    }
    return FuncDeclNode('void', false, name, params, parseBlock(), trapExpr: vector)..isMbox = true;
  }

  AstNode parseTopLevel() {
    final start = peek();
    try {
      final node = _parseTopLevel();
      node.loc ??= start.loc;
      return node;
    } on CompileError catch (e) {
      throw e.at(start.loc);
    }
  }

  /// One field of a type's body.
  void _parseField(List<FieldDecl> fields) {
    // ref T name;  -- a reference to a T stored elsewhere
    if (peek().val == 'ref') {
      final refTok = consume();
      final rType = parseType();
      _rejectPointerType(rType);
      final rName = consume('IDENT').val;
      if (peek().val == '[') {
        // ref T name[N]: a fixed array of references; ref T name[]:
        // a reference to a heap array of references
        final dims = <AstNode>[];
        var heap = false;
        while (peek().val == '[') {
          consume('PUNCT', '[');
          if (peek().val == ']') {
            consume('PUNCT', ']');
            if (dims.isNotEmpty || peek().val == '[') {
              throw CompileError(
                  "${refTok.loc}: field '$rName': a heap array of references is written 'ref $rType $rName[]', with no other dimensions");
            }
            heap = true;
            break;
          }
          dims.add(_parseConstExpr());
          consume('PUNCT', ']');
        }
        if (peek().val == ';') {
          consume('PUNCT', ';');
        }
        fields.add(FieldDecl(rType, heap, rName, dims, false, isArrayRef: heap)
          ..loc = refTok.loc
          ..isRefArray = true);
        return;
      }
      if (peek().val == ';') {
        consume('PUNCT', ';');
      }
      fields.add(FieldDecl(rType, true, rName, const [], false)..loc = refTok.loc);
      return;
    }
    final fTok = peek();
    final fType = parseType();
    final fEnum = _lastEnum;
    if (peek().val == ';') {
      consume('PUNCT', ';');
      if (['u8', 's8', 'u16', 's16', 'u32', 's32', 'bool', 'void']
          .contains(fType)) {
        throw CompileError(
            "Cannot anonymously embed primitive scalar type '$fType'");
      }
      fields.add(FieldDecl(fType, false, fType, const [], true)..loc = fTok.loc);
      return;
    }
    _rejectPointerType(fType);
    final fName = consume('IDENT').val;
    final fDims = <AstNode>[];
    var arrayRef = false;
    while (peek().val == '[') {
      consume('PUNCT', '[');
      if (peek().val == ']') {
        // T name[]: a reference to a heap array
        consume('PUNCT', ']');
        if (fDims.isNotEmpty || peek().val == '[') {
          throw CompileError(
              "${fTok.loc}: field '$fName': a heap array reference is written '$fType $fName[]', with no other dimensions");
        }
        arrayRef = true;
        break;
      }
      fDims.add(_parseConstExpr());
      consume('PUNCT', ']');
    }
    if (peek().val == ';') {
      consume('PUNCT', ';');
    }
    fields.add(FieldDecl(fType, arrayRef, fName, fDims, false, isArrayRef: arrayRef)
      ..enumName = fEnum
      ..loc = fTok.loc);
  }

  AstNode _parseTopLevel() {
    if (peek().val == 'package' && peek().type == 'KEYWORD') {
      return parsePackage();
    }
    // pub Declaration  -- visible outside its package
    if (peek().val == 'pub' && peek().type == 'KEYWORD') {
      final pubTok = consume();
      final decl = parseTopLevel();
      if (decl is ImportNode || decl is PackageNode || decl is VerifyNode) {
        throw CompileError("${pubTok.loc}: 'pub' must be followed by a declaration");
      }
      if (decl is FuncDeclNode && decl.trapExpr != null) {
        throw CompileError(
            "${pubTok.loc}: ${decl.handlerKind} cannot be 'pub': it runs only as a trap");
      }
      if (decl is FuncDeclNode && decl.name == 'main') {
        throw CompileError("${pubTok.loc}: 'main' cannot be 'pub'");
      }
      decl.isPub = true;
      return decl;
    }
    // static T Type.name(params) { ... }  -- a function of a type, no 'this'
    if (peek().val == 'static' && peek().type == 'KEYWORD') {
      final staticTok = consume();
      final decl = parseTopLevel();
      if (decl is! FuncDeclNode ||
          decl.params.isEmpty ||
          decl.params.first.name != 'this' ||
          decl.trapExpr != null ||
          decl.isTask ||
          decl.isAsm ||
          decl.isExtern) {
        if (decl is TemplateUse && decl.owner != null) return decl..isStatic = true;
        if (decl is GenericMethodNode) {
          final proto = decl.proto;
          if (proto.params.firstOrNull?.name == 'this') proto.params.removeAt(0);
          proto.isStatic = true;
          return decl..isStatic = true;
        }
        throw CompileError("${staticTok.loc}: 'static' is for a function of a type, written "
            "'static T Type.name(params)', and called as 'Type.name(args)'");
      }
      decl.params.removeAt(0);
      decl.isStatic = true;
      return decl;
    }
    // asm ReturnType name(params);  -- a routine written in assembly. The
    // return type may be a tuple, "asm (u32, u32) name(...)"; "asm (" and a
    // string is an asm statement instead.
    if (peek().val == 'asm' && (ahead(1).val != '(' || ahead(2).type != 'STRING')) {
      final asmTok = consume();
      final decl = parseTopLevel();
      if (decl is! FuncDeclNode ||
          decl.body != null ||
          decl.isInline ||
          decl.trapExpr != null) {
        throw CompileError(
            "${asmTok.loc}: 'asm' must be followed by a function prototype, such as 'asm u32 name(u32 a);'");
      }
      decl.isAsm = true;
      return decl;
    }
    // fast Type name;  -- a global placed in the zero page (Particle)
    if (peek().val == 'fast') {
      final fastTok = consume();
      final decl = parseTopLevel();
      if (decl is! VarDeclNode) {
        throw CompileError(
            "${fastTok.loc}: 'fast' must be followed by a global variable, such as 'fast u32 ticks;'");
      }
      decl.isFast = true;
      return decl;
    }
    // extern ReturnType name(params);  -- a C function (LLVM compiler only)
    if (peek().val == 'extern') {
      final externTok = consume();
      final decl = parseTopLevel();
      if (decl is! FuncDeclNode ||
          decl.body != null ||
          decl.isInline ||
          decl.trapExpr != null ||
          decl.isTask) {
        throw CompileError(
            "${externTok.loc}: 'extern' must be followed by a function prototype, such as 'extern s32 puts(string s);'");
      }
      decl.isExtern = true;
      return decl;
    }
    if (peek().val == 'import') {
      return parseImport();
    }
    if (peek().val == 'ref') {
      // ref T[] name(...), ref T[] Type.name(...): a function that returns a heap array of references
      if (ahead(2).val == '[' && ahead(3).val == ']' &&
          (ahead(5).val == '(' || ahead(5).val == '.' && ahead(7).val == '(')) {
        consume('KEYWORD', 'ref');
        final f = _parseTopLevel();
        if (f is! FuncDeclNode) throw CompileError("${peek().loc}: expected a function");
        return f..retRefArray = true;
      }
      return _parseRefArrayDecl(consume());
    }
    if (peek().val == 'enum') {
      return parseEnum();
    }
    if (peek().val == 'verify') {
      return parseVerify();
    }
    var isVolatile = false;
    if (peek().val == 'volatile') {
      consume('KEYWORD', 'volatile');
      isVolatile = true;
    }
    var isInline = false;
    if (peek().val == 'inline') {
      consume();
      isInline = true;
    }

    // [T] T max(T left, T right) { ... }: a template function
    if (peek().val == '[') {
      if (isVolatile) throw CompileError("${peek().loc}: a template cannot be volatile");
      return _parseTemplate(isInline);
    }
    // Port.get = [Self, K = u16] ...: a method made from a template
    if (ahead(1).val == '.' && ahead(3).val == '=' && ahead(4).val == '[') {
      final owner = consume();
      consume();
      final name = consume('IDENT');
      return _parseTemplateUse(owner, name);
    }

    // process name(ends, constants) { ... } (CSP layer 4): a function
    // returning nothing, placed on a core by a network
    if (peek().val == 'process' && peek().type == 'IDENT' && ahead(1).type == 'IDENT' &&
        ahead(2).val == '(') {
      final procTok = peek();
      if (isInline || isVolatile) {
        throw CompileError(
            "${procTok.loc}: a process cannot be ${isInline ? 'inline' : 'volatile'}");
      }
      tokens[pos] = Token('KEYWORD', 'void', procTok.lineno, procTok.col, procTok.fname);
      final decl = parseTopLevel();
      if (decl is! FuncDeclNode || decl.body == null) {
        throw CompileError("${procTok.loc}: process '${ahead(0).val}' needs a body");
      }
      decl.isProcess = true;
      return decl;
    }

    // network name { chan T a, b; core N: proc(a, b); } (CSP layer 4)
    if (peek().val == 'network' && peek().type == 'IDENT' && ahead(1).type == 'IDENT' &&
        ahead(2).val == '{') {
      if (isInline || isVolatile) {
        throw CompileError("${peek().loc}: a network cannot be ${isInline ? 'inline' : 'volatile'}");
      }
      return _parseNetwork();
    }

    // task name(State t, ...) { ... }: a coroutine. It is parsed as a
    // function returning its u16 status.
    if (peek().val == 'task' && ahead(1).type == 'IDENT' && ahead(2).val == '(') {
      final taskTok = peek();
      if (isInline || isVolatile) {
        throw CompileError(
            "${taskTok.loc}: a task cannot be ${isInline ? 'inline' : 'volatile'}");
      }
      tokens[pos] = Token('KEYWORD', 'u16', taskTok.lineno, taskTok.col, taskTok.fname);
      final decl = parseTopLevel();
      if (decl is! FuncDeclNode || decl.body == null) {
        throw CompileError("${taskTok.loc}: task '${ahead(0).val}' needs a body");
      }
      if (decl.params.isEmpty) {
        throw CompileError(
            "${taskTok.loc}: task '${decl.name}' needs its state as the first parameter, as in 'task ${decl.name}(pt t)'");
      }
      decl.isTask = true;
      return decl;
    }

    // trap(N) name() { ... }: a trap handler
    if (peek().val == 'trap' && ahead(1).val == '(') {
      if (isInline || isVolatile) {
        throw CompileError(
            "${peek().loc}: a trap handler cannot be ${isInline ? 'inline' : 'volatile'}");
      }
      return _parseTrapHandler();
    }

    // mbox(N) name(u32 value, u32 source) { ... }: a handler for an MBOX
    if (peek().type == 'IDENT' && peek().val == 'mbox' && ahead(1).val == '(') {
      if (isInline || isVolatile) {
        throw CompileError(
            "${peek().loc}: an mbox handler cannot be ${isInline ? 'inline' : 'volatile'}");
      }
      return _parseMboxHandler();
    }

    // type Name { ... }; or type Name = fn(...) -> RetType;
    if (peek().val == 'struct') {
      final t = peek();
      throw CompileError(
          "${t.loc}: 'struct' is deprecated; use 'type ${ahead(1).val} { ... }' instead");
    }

    // interface Name { u32 area(); Loc loc; Other; }
    if (peek().val == 'interface' && peek().type == 'IDENT' && ahead(1).type == 'IDENT' && ahead(2).val == '{') {
      return _parseInterface();
    }

    if (peek().val == 'type' &&
        ahead(1).type == 'IDENT' &&
        ['{', '='].contains(ahead(2).val)) {
      final typeTok = consume();
      if (ahead(1).val == '=' && ahead(2).val == '[') return _parseTemplateUse(null, consume());
      final tName = consume('IDENT').val;
      if (peek().val == '=' && ahead(1).val != 'fn') {
        // type Name = Target;  -- an alias
        consume();
        final target = parseType();
        if (peek().val == '[' || peek().val == '*') {
          throw CompileError(
              "${peek().loc}: '$tName' cannot alias an array; aliases name a scalar, string, user-defined or function type");
        }
        if (peek().val == ';') {
          consume('PUNCT', ';');
        }
        knownTypes.add(tName);
        return TypeAliasNode(tName, target, typeTok.loc);
      }
      if (peek().val == '=') {
        consume();
        consume('KEYWORD', 'fn');
        consume('PUNCT', '(');
        final fnParams = <String>[];
        if (peek().val != ')') {
          while (true) {
            fnParams.add(parseType());
            if (peek().val == ',') {
              consume();
            } else {
              break;
            }
          }
        }
        consume('PUNCT', ')');
        var retT = 'void';
        if (peek().val == '->') {
          consume('OP_ARROW', '->');
          retT = parseType();
        }
        if (peek().val == ';') {
          consume('PUNCT', ';');
        }
        return FnTypeNode(tName, fnParams, retT);
      } else if (peek().val == '{') {
        consume('PUNCT', '{');
        final fields = <FieldDecl>[];
        final consts = <VarDeclNode>[];
        while (peek().val != '}' && peek().type != 'EOF') {
          // pub: a field or constant visible outside the type's package
          Token? pubTok;
          if (peek().val == 'pub' && peek().type == 'KEYWORD') pubTok = consume();
          // const T NAME = value;  -- a constant of the type (Name.NAME)
          if (peek().val == 'const') {
            consume();
            final cType = parseType();
            final cName = consume('IDENT');
            if (peek().val == '[') {
              throw CompileError("${cName.loc}: a constant of a type holds one value; "
                  "declare a table outside the type");
            }
            consume('OP', '=');
            final value = parseExpr();
            if (peek().val == ';') consume('PUNCT', ';');
            consts.add(VarDeclNode(cType, false, typeConstName(tName, cName.val), value, true)
              ..loc = cName.loc
              ..isPub = pubTok != null);
            continue;
          }
          final before = fields.length;
          _parseField(fields);
          if (pubTok != null) {
            for (final f in fields.sublist(before)) {
              f.isPub = true;
            }
          }
        }
        consume('PUNCT', '}');
        if (peek().val == ';') {
          consume('PUNCT', ';');
        }
        knownTypes.add(tName);
        return TypeDefNode(tName, fields)..consts.addAll(consts);
      }
    }

    // error Name { ... } or error Name;: a kind of error
    if (_atErrorDecl()) return _parseError();

    var isConst = false;
    if (peek().val == 'const') {
      consume();
      isConst = true;
    }

    Object tName;
    var isPtr = false;
    if (peek().val == '(') {
      consume('PUNCT', '(');
      final tupleRetTypes = <TupleElemType>[];
      while (true) {
        final retElemT = parseType();
        _rejectPointerType(retElemT);
        // T[]: a heap array (or string) the function hands to its caller
        var elemArray = false;
        if (peek().val == '[' && ahead(1).val == ']') {
          consume('PUNCT', '[');
          consume('PUNCT', ']');
          elemArray = true;
        }
        tupleRetTypes.add((retElemT, elemArray));
        if (peek().val == ',') {
          consume();
        } else {
          break;
        }
      }
      consume('PUNCT', ')');
      tName = tupleRetTypes;
      isPtr = false;
    } else {
      final t = parseType();
      tName = t;
      isPtr = false;
      _rejectPointerType(t);
      // T[] name(...): returns a heap array (or heap string)
      if (peek().val == '[' && ahead(1).val == ']') {
        final at = consume('PUNCT', '[');
        consume('PUNCT', ']');
        if (ahead(1).val != '(' && ahead(1).val != '.') {
          throw CompileError("${at.loc}: a heap array variable is written 'T name[]', with the "
              "brackets after the name; 'T[]' before a name is the result of a function");
        }
        isPtr = true;
      }
    }

    // string.name(...): a method (or static function) of the built-in string
    var name = peek().val == 'string' && ahead(1).val == '.' ? consume().val : consume('IDENT').val;

    String? boundStruct;
    // Oberon-style type-bound procedure: void Point.move(...)
    if (peek().val == '.') {
      consume('PUNCT', '.');
      final methodName = consume('IDENT').val;
      final boundType = _resolveAlias(name);
      boundStruct = boundType;
      name = methodFuncName(boundType, methodName);
    }

    if (peek().val == '(') {
      consume('PUNCT', '(');
      final params = <Param>[];
      final retEnum = tName is String ? _lastEnum : null;
      Token? variadic;
      if (boundStruct != null) {
        // Automatically prepend receiver 'this' by reference. A string's
        // is an open string, so a method knows its capacity.
        params.add(Param(boundStruct, false, 'this', boundStruct == 'string'));
      }
      if (peek().val != ')') {
        while (true) {
          if (peek().val == 'void' &&
              params.length == (boundStruct != null ? 1 : 0)) {
            consume();
            break;
          }
          if (peek().val == '...') {
            // A C variadic function: 'extern' checks this, and it must be last
            final dots = consume();
            if (peek().val != ')') {
              throw CompileError("${dots.loc}: '...' must be the last parameter");
            }
            variadic = dots;
            break;
          }
          params.add(_parseParam());
          if (peek().val == ',') {
            consume();
          } else {
            break;
          }
        }
      }
      consume('PUNCT', ')');
      if (peek().val == '@') {
        throw CompileError(
            "${peek().loc}: a trap handler is written 'trap(N) $name() { ... }'");
      }
      if (peek().val == ';') {
        consume('PUNCT', ';');
        return FuncDeclNode(tName, isPtr, name, params, null,
            isInline: isInline)
          ..retEnum = retEnum
          ..isVariadic = variadic != null;
      }
      if (variadic != null) {
        throw CompileError(
            "${variadic.loc}: only a C function declared 'extern' can take '...'");
      }
      final body = parseBlock();
      return FuncDeclNode(tName, isPtr, name, params, body, isInline: isInline)..retEnum = retEnum;
    } else {
      return _finishVarDecl(tName, isPtr, name, isConst, isVolatile);
    }
  }

  bool _atErrorDecl() =>
      peek().val == 'error' && peek().type == 'IDENT' && ahead(1).type == 'IDENT' &&
      const {'{', ';'}.contains(ahead(2).val);

  /// `error Name { fields; const string TEXT = "..."; }` (AT-711). It is a
  /// type of its own kind: err_types.dart gives it its layout.
  TypeDefNode _parseError() {
    final at = consume();
    final name = consume('IDENT').val;
    final fields = <FieldDecl>[];
    final node = TypeDefNode(name, fields)
      ..isError = true
      ..loc = at.loc;
    knownTypes.add(name);
    if (peek().val == ';') {
      consume();
      return node;
    }
    consume('PUNCT', '{');
    while (peek().val != '}' && peek().type != 'EOF') {
      if (peek().val == 'const') {
        final c = consume();
        final type = parseType();
        final cName = consume('IDENT').val;
        if (type != 'string' || cName != 'TEXT') {
          throw CompileError("${c.loc}: the only constant of an error is its text: const string TEXT = \"...\";");
        }
        consume('OP', '=');
        node.errorText = parseExpr();
        consume('PUNCT', ';');
        continue;
      }
      if (peek().val == 'pub') {
        throw CompileError("${peek().loc}: the fields of an error are seen wherever the error is; leave out 'pub'");
      }
      _parseField(fields);
    }
    consume('PUNCT', '}');
    if (peek().val == ';') consume();
    return node;
  }

  /// One parameter: `[ref] Type name[[]...]`.
  Param _parseParam() {
    Token? refTok;
    if (peek().val == 'ref') refTok = consume();
    final pType = parseType();
    final pChan = _takeChan();
    final pEnum = pChan == null ? _lastEnum : null;
    var pPtr = false;
    _rejectPointerType(pType);
    final pTok = peek();
    final pName = consume('IDENT').val;
    var isOpenArr = false;
    var openRank = 0;
    while (peek().val == '[') {
      final br = consume('PUNCT', '[');
      if (peek().val != ']') {
        throw CompileError("${br.loc}: an array parameter is open: '$pName[]' takes an "
            "array of any length, and '$pName[][]' one of two dimensions");
      }
      consume('PUNCT', ']');
      isOpenArr = true;
      pPtr = true;
      openRank++;
    }
    if (openRank > 3) {
      throw CompileError("${pTok.loc}: an open array parameter has at most 3 dimensions");
    }
    if (refTok != null && openRank > 1) {
      throw CompileError("${pTok.loc}: an array of references has one dimension: "
          "'ref $pType $pName[]'");
    }
    if (refTok != null && !isOpenArr) {
      throw CompileError(
          "${refTok.loc}: a parameter of a user-defined type is already passed by reference; 'ref' is for an array of references, such as 'ref $pType $pName[]'");
    }
    if (pChan != null && (isOpenArr || refTok != null)) {
      throw CompileError("${pTok.loc}: a channel end parameter is one end, not an array of them");
    }
    return Param(pType, pPtr, pName, isOpenArr)
      ..enumName = pEnum
      ..chanType = pChan
      ..loc = pTok.loc
      ..isRefArray = refTok != null
      ..openRank = openRank == 0 ? 1 : openRank;
  }

  /// Parses the rest of a variable declaration after its type and name:
  /// array dimensions (`[N]`, or `[]` for an array reference), an optional
  /// `@ address`, an optional initializer and the closing `;`.
  VarDeclNode _finishVarDecl(
      Object tName, bool isPtr, String name, bool isConst, bool isVolatile) {
    final chan = _takeChan();
    final enumName = chan == null ? _lastEnum : null;
    final declTok = peek();
    final dimExprs = <AstNode>[];
    AstNode? boundAddrExpr;
    while (peek().val == '[') {
      consume('PUNCT', '[');
      if (peek().val == ']') {
        consume('PUNCT', ']');
        isPtr = true;
        break;
      }
      dimExprs.add(_parseConstExpr());
      consume('PUNCT', ']');
    }
    if (peek().val == '@') {
      consume('PUNCT', '@');
      boundAddrExpr = _parseConstExpr();
    }
    AstNode? initExpr;
    AstNode? initList;
    if (match('=') != null) {
      if (peek().val == '{') {
        initList = _parseInitializer();
      } else {
        initExpr = parseExpr();
      }
    }
    consume('PUNCT', ';');
    if (boundAddrExpr != null) {
      isVolatile = true;
    }
    if (initList != null && isPtr) {
      throw CompileError("${initList.loc}: '$name' is a reference to a heap array; a brace "
          'initializer gives values to an array or record stored in place, so give a heap '
          'array its elements after createArray()');
    }
    // const string NAME = "text": a read-only string, sized to fit
    var isStringConst = false;
    if (isConst && dimExprs.isEmpty && !isPtr && tName == 'string') {
      if (initExpr is! StringLitNode && initExpr is! VarAccessNode) {
        throw CompileError("${peek().loc}: string constant '$name' is given a string literal or "
            'another string constant: const string $name = "...";');
      }
      // Another constant's size is known once the program is read
      // (start_values.dart)
      if (initExpr is StringLitNode) dimExprs.add(IntLitNode(initExpr.val.length + 1));
      isStringConst = true;
    }
    // const T name[N] = {...}: a read-only table, not a compile-time value
    final isTable = isConst && (dimExprs.isNotEmpty || isStringConst);
    if (chan != null && (isConst || isPtr || dimExprs.isNotEmpty || boundAddrExpr != null || initList != null)) {
      throw CompileError("${declTok.loc}: '$name' is one channel end: not a constant, an array or "
          "at a fixed address");
    }
    final node = VarDeclNode(tName, isPtr, name, initExpr, isConst && !isTable, isVolatile);
    node.chanType = chan;
    node.enumName = enumName;
    node.dimExprs = dimExprs;
    node.boundAddrExpr = boundAddrExpr;
    node.initList = initList;
    node.isReadOnly = isTable;
    return node;
  }

  /// A brace initializer: `{v, v, ...}` (elements, each a value or another
  /// brace list) or `{field: v, ...}` (a record). A trailing comma is allowed.
  AstNode _parseInitializer() {
    if (peek().val != '{') return parseExpr();
    final open = consume('PUNCT', '{');
    if (peek().type == 'IDENT' && ahead(1).val == ':') {
      final fields = <(String, AstNode)>[];
      final locs = <String?>[];
      while (peek().val != '}') {
        final nameTok = consume('IDENT');
        consume('PUNCT', ':');
        fields.add((nameTok.val, _parseInitializer()));
        locs.add(nameTok.loc);
        if (peek().val != ',') break;
        consume('PUNCT', ',');
      }
      consume('PUNCT', '}');
      return RecordInitNode(fields, locs)..loc = open.loc;
    }
    final elems = <AstNode>[];
    while (peek().val != '}') {
      elems.add(_parseInitializer());
      if (peek().val != ',') break;
      consume('PUNCT', ',');
    }
    consume('PUNCT', '}');
    return InitListNode(elems)..loc = open.loc;
  }

  /// The assignments that give a local declared with a brace initializer
  /// its values, one per element or field, after its declaration.
  List<AstNode> _expandInitializer(VarDeclNode d) {
    final out = <AstNode>[];
    void walk(AstNode target, AstNode init) {
      if (init is InitListNode) {
        for (var i = 0; i < init.elems.length; i++) {
          walk(ArrayAccessNode(target, IntLitNode(i))..loc = init.elems[i].loc ?? init.loc,
              init.elems[i]);
        }
      } else if (init is RecordInitNode) {
        for (var i = 0; i < init.fields.length; i++) {
          final (f, v) = init.fields[i];
          walk(MemberAccessNode(target, f)..loc = init.fieldLocs[i] ?? init.loc, v);
        }
      } else {
        out.add(ExprStmtNode(BinaryOpNode('=', target, init)..loc = init.loc ?? d.loc)
          ..loc = init.loc ?? d.loc);
      }
    }

    walk(VarAccessNode(d.name)..loc = d.loc, d.initList!);
    d.expanded = true;
    return out;
  }

  /// `ref T name[N];`, a local or global array of references, after the
  /// `ref`.
  VarDeclNode _parseRefArrayDecl(Token refTok) {
    final tName = parseType();
    _rejectPointerType(tName);
    final name = consume('IDENT').val;
    final d = _finishVarDecl(tName, false, name, false, false);
    if (d.dimExprs.isEmpty && d.isPtr) {
      // ref T name[]: a reference to a heap array of references
      if (d.boundAddrExpr != null) {
        throw CompileError("${refTok.loc}: an array of references cannot be at a fixed address");
      }
      return d..isRefArray = true;
    }
    // ref string g[N] = {"a", "b"}: each value is copied into a heap string
    final heapStrings = tName == 'string' && d.dimExprs.isNotEmpty;
    if (d.initList != null && !heapStrings) {
      throw CompileError("${refTok.loc}: '$name' holds references; a brace initializer gives "
          'values to an array or record stored in place');
    }
    if (d.dimExprs.isEmpty) {
      // ref T name;: a reference that starts empty
      if (d.boundAddrExpr != null) {
        throw CompileError("${refTok.loc}: a reference cannot be at a fixed address");
      }
      return d..isRefDecl = true;
    }
    if (d.boundAddrExpr != null) {
      throw CompileError("${refTok.loc}: an array of references cannot be at a fixed address");
    }
    if (d.initExpr != null) {
      throw CompileError(
          "${refTok.loc}: an array of references cannot have an initializer; its references start null");
    }
    return d..isRefArray = true;
  }

  // ---------------------------------------------------------------------------
  // select (CSP layer 2): wait until one of several channel operations can go
  // ahead, do it, and run its body. It becomes ordinary statements here:
  //
  //   {
  //     bool g0 = guard0;             // each guard, evaluated once
  //     u32 pick = 0;
  //     while (pick == 0) {           // polls; no user code inside
  //       for each case k from `next` round the cases:
  //         if (case k's guard && its end.ready()) pick = k + 1;
  //       with default: if (pick == 0) pick = n + 1;
  //     }
  //     next = pick (round robin: the case after the chosen one goes first)
  //     switch (pick) {               // break leaves, as in a switch
  //       case k + 1: T v; v = @end; body   (or end @= value; body)
  //       case n + 1: the default's body
  //     }
  //   }
  //
  // `next` is a global of the select's own. continue directly in a select's
  // body would fall into the next case, so it is refused.
  // ---------------------------------------------------------------------------

  late int _selects = serial * 10000;
  final List<VarDeclNode> _pendingGlobals = [];

  AstNode _parseSelect() {
    final selTok = consume('IDENT', 'select');
    consume('PUNCT', '{');
    // Unique across the files of a package: where the select is
    final id = _selects++;
    final where = selTok.loc.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
    final p = '__sel${id}_${where.hashCode.toUnsigned(32).toRadixString(16)}_';
    final cases = <({String chan, String op, AstNode? arg, String? declType, String? declName,
        AstNode? guard, AstNode body, String loc})>[];
    AstNode? defaultBody;
    while (peek().val != '}') {
      final t = peek();
      if (t.val == 'default') {
        consume();
        consume('PUNCT', ':');
        if (defaultBody != null) throw CompileError("${t.loc}: a select has one default");
        defaultBody = _selectBody();
        _noSelectContinue(defaultBody);
        continue;
      }
      if (t.val != 'case') {
        throw CompileError("${t.loc}: a select holds cases ('case x = @c:', "
            "'case c @= v:') and a default");
      }
      consume();
      final at = peek();
      final Token chanTok;
      var op = 'recv';
      AstNode? arg;
      String? declType;
      String? declName;
      if (_atTypedName()) {
        // case T x = @c:
        declType = parseType();
        _noChanLeft();
        declName = consume('IDENT').val;
        chanTok = _selectRecv(at);
      } else if (at.val == '@') {
        // case @c: takes a message and drops it
        chanTok = _selectRecv(at, assigned: false);
      } else {
        // case c @= v:  or  case x = @c:
        if (at.type == 'IDENT' && ahead(1).val == '.' &&
            const ['recv', 'send'].contains(ahead(2).val) && ahead(3).val == '(') {
          final c = at.val;
          throw CompileError(ahead(2).val == 'send'
              ? "${at.loc}: a select case sends with '@=': 'case $c @= v:'"
              : "${at.loc}: a select case receives with '@': 'case x = @$c:' or 'case u32 x = @$c:'");
        }
        final left = parseLogicalOr();
        if (peek().val == '@=') {
          if (at.type != 'IDENT' || left is! VarAccessNode) {
            throw CompileError("${at.loc}: '@=' sends on a channel end, a variable");
          }
          consume();
          chanTok = at;
          op = 'send';
          arg = parseExpr();
        } else {
          arg = left;
          chanTok = _selectRecv(at);
        }
      }
      AstNode? guard;
      if (peek().val == 'if') {
        consume();
        consume('PUNCT', '(');
        guard = parseExpr();
        consume('PUNCT', ')');
      }
      consume('PUNCT', ':');
      final body = _selectBody();
      _noSelectContinue(body);
      cases.add((chan: chanTok.val, op: op, arg: arg, declType: declType,
          declName: declName, guard: guard, body: body, loc: chanTok.loc));
    }
    consume('PUNCT', '}');
    if (cases.isEmpty) throw CompileError("${selTok.loc}: a select needs at least one case");

    AstNode v(String name) => VarAccessNode(name)..loc = selTok.loc;
    AstNode n(int x) => IntLitNode(x);
    AstNode set(String name, AstNode e) => ExprStmtNode(BinaryOpNode('=', v(name), e));
    final count = cases.length;
    final next = '${p}next';
    _pendingGlobals.add(VarDeclNode('u32', false, next, IntLitNode(0))..loc = selTok.loc);
    final stmts = <AstNode>[];
    for (var k = 0; k < count; k++) {
      final g = cases[k].guard;
      if (g != null) stmts.add(VarDeclNode('bool', false, '${p}g$k', g)..loc = selTok.loc);
    }
    stmts.add(VarDeclNode('u32', false, '${p}pick', IntLitNode(0))..loc = selTok.loc);
    // The poll: each case from `next`, round the cases
    final inner = <AstNode>[
      VarDeclNode('u32', false, '${p}i', BinaryOpNode('+', v(next), v('${p}k')))..loc = selTok.loc,
      IfNode(BinaryOpNode('>=', v('${p}i'), n(count)),
          set('${p}i', BinaryOpNode('-', v('${p}i'), n(count)))),
    ];
    for (var k = 0; k < count; k++) {
      final c = cases[k];
      AstNode cond = BinaryOpNode('==', v('${p}i'), n(k));
      if (c.guard != null) cond = BinaryOpNode('&&', cond, v('${p}g$k'));
      final ready = CallNode(methodCallName('ready'), [v(c.chan)])..loc = c.loc;
      inner.add(IfNode(cond, IfNode(ready, set('${p}pick', n(k + 1)))));
    }
    inner.add(set('${p}k', BinaryOpNode('+', v('${p}k'), n(1))));
    final poll = <AstNode>[
      VarDeclNode('u32', false, '${p}k', IntLitNode(0))..loc = selTok.loc,
      WhileNode(
          BinaryOpNode('&&', BinaryOpNode('<', v('${p}k'), n(count)),
              BinaryOpNode('==', v('${p}pick'), n(0))),
          BlockNode(inner)),
      if (defaultBody != null)
        IfNode(BinaryOpNode('==', v('${p}pick'), n(0)), set('${p}pick', n(count + 1))),
    ];
    stmts.add(WhileNode(BinaryOpNode('==', v('${p}pick'), n(0)), BlockNode(poll)));
    // Round robin: the case after the one chosen goes first next time
    stmts.add(IfNode(BinaryOpNode('<=', v('${p}pick'), n(count)), BlockNode([
      set(next, v('${p}pick')),
      IfNode(BinaryOpNode('>=', v(next), n(count)), set(next, n(0))),
    ])));
    // The chosen case: its operation, then its body
    final sw = <AstNode>[];
    for (var k = 0; k < count; k++) {
      final c = cases[k];
      sw.add(CaseLabelNode(IntLitNode(k + 1))..loc = c.loc);
      if (c.op == 'send') {
        sw.add(ExprStmtNode(CallNode(methodCallName(chanSendOp), [v(c.chan), c.arg!])..loc = c.loc));
      } else {
        AstNode? target = c.arg;
        if (c.declName != null) {
          sw.add(VarDeclNode(c.declType!, false, c.declName!)..loc = c.loc);
          target = v(c.declName!);
        }
        final got = CallNode(methodCallName(chanRecvOp), [v(c.chan)])..loc = c.loc;
        sw.add(ExprStmtNode(target == null ? got : (BinaryOpNode('=', target, got)..loc = c.loc)));
      }
      sw.add(c.body);
    }
    if (defaultBody != null) {
      sw.add(CaseLabelNode(IntLitNode(count + 1))..loc = selTok.loc);
      sw.add(defaultBody);
    }
    stmts.add(SwitchNode(v('${p}pick'), BlockNode(sw))..loc = selTok.loc);
    return BlockNode(stmts)..loc = selTok.loc;
  }

  /// A select case's `= @c` (or `@c` on its own): c
  Token _selectRecv(Token at, {bool assigned = true}) {
    if ((assigned && peek().val != '=') || (!assigned && peek().val != '@') ||
        (assigned && ahead(1).val != '@')) {
      throw CompileError("${at.loc}: a select case receives or sends: 'case x = @c:', "
          "'case u32 x = @c:' or 'case c @= v:'");
    }
    if (assigned) consume();
    consume('PUNCT', '@');
    return consume('IDENT');
  }

  NetworkNode _parseNetwork() {
    final netTok = consume('IDENT', 'network');
    final name = consume('IDENT').val;
    consume('PUNCT', '{');
    final chans = <({String name, String elem, String loc})>[];
    final places = <({AstNode core, String process, List<AstNode> args, String loc})>[];
    while (peek().val != '}') {
      final t = peek();
      if (t.val == 'chan' && t.type == 'IDENT') {
        _rejectOldChan();
        consume();
        final elem = parseType();
        _noChanLeft();
        while (true) {
          final n = consume('IDENT');
          chans.add((name: n.val, elem: elem, loc: n.loc));
          if (peek().val != ',') break;
          consume('PUNCT', ',');
        }
        consume('PUNCT', ';');
      } else if (t.val == 'core' && t.type == 'IDENT') {
        consume();
        final core = parseExpr();
        consume('PUNCT', ':');
        final proc = consume('IDENT');
        consume('PUNCT', '(');
        final args = <AstNode>[];
        while (peek().val != ')') {
          args.add(parseExpr());
          if (peek().val != ',') break;
          consume('PUNCT', ',');
        }
        consume('PUNCT', ')');
        consume('PUNCT', ';');
        places.add((core: core, process: proc.val, args: args, loc: t.loc));
      } else {
        throw CompileError("${t.loc}: a network holds its channels ('chan u32 a, b;') and its "
            "cores ('core 1: worker(a, b);')");
      }
    }
    consume('PUNCT', '}');
    return NetworkNode(name, chans, places)..loc = netTok.loc;
  }

  /// A select case's statements: up to the next case, default or the end
  BlockNode _selectBody() {
    final at = peek();
    return _in(_FrameKind.switchBody, () => _in(_FrameKind.block, () {
          final stmts = <AstNode>[];
          while (peek().val != 'case' && peek().val != 'default' && peek().val != '}') {
            stmts.add(_atDefer ? _parseDefer() : parseStatement());
          }
          stmts.addAll(_endCopies(peek().loc));
          return BlockNode(stmts)..loc = at.loc;
        }));
  }

  /// continue directly in a select's body (not in a loop inside it)
  void _noSelectContinue(AstNode n) {
    if (n is ContinueNode) {
      throw CompileError("${n.loc ?? ''}: continue directly in a select's case would fall into "
          'the next case; a select case ends by itself (break leaves the select early)');
    }
    if (n is BlockNode) {
      for (final s in n.stmts) {
        _noSelectContinue(s);
      }
    } else if (n is IfNode) {
      _noSelectContinue(n.thenBody);
      if (n.elseBody != null) _noSelectContinue(n.elseBody!);
    }
  }

  TypeDefNode _parseInterface() {
    final at = consume();
    final name = consume('IDENT').val;
    consume('PUNCT', '{');
    final fields = <FieldDecl>[];
    final methods = <FuncDeclNode>[];
    while (peek().val != '}' && peek().type != 'EOF') {
      final first = peek();
      if (const {'pub', 'static', 'inline', 'const', 'asm', 'task'}.contains(first.val)) {
        throw CompileError(first.val == 'pub'
            ? "${first.loc}: leave out 'pub': whoever can use an interface can use all of it"
            : "${first.loc}: '${first.val}' can't be in an interface, which has methods and fields");
      }
      // A method ends with `);`, or with a body that it can't have
      var end = pos;
      while (tokens[end].val != ';' && tokens[end].val != '{' && tokens[end].type != 'EOF') {
        end++;
      }
      if (tokens[end - 1].val != ')') {
        _parseField(fields);
        continue;
      }
      var open = end - 1, depth = 0;
      for (; open > pos; open--) {
        if (tokens[open].val == ')') depth++;
        if (tokens[open].val == '(' && --depth == 0) break;
      }
      final named = tokens[open - 1];
      if (tokens[end].val == '{') {
        throw CompileError("${named.loc}: a method of an interface has no body here; each type has its own");
      }
      if (tokens[open - 2].val == '.') {
        throw CompileError("${named.loc}: a method of an interface is written without a type: '${named.val}(...)'");
      }
      final m = _parseTopLevel();
      if (m is! FuncDeclNode) throw CompileError("${first.loc}: expected a method, such as 'u32 area();'");
      methods.add(m..loc = named.loc);
    }
    consume('PUNCT', '}');
    if (peek().val == ';') consume('PUNCT', ';');
    knownTypes.add(name);
    return TypeDefNode(name, fields)
      ..methods = methods
      ..loc = at.loc;
  }

  BlockNode parseBlock() {
    consume('PUNCT', '{');
    final cases = _frames.isNotEmpty && _frames.last.kind == _FrameKind.switchBody;
    return _in(cases ? _FrameKind.cases : _FrameKind.block, () {
      final stmts = <AstNode>[];
      while (peek().val != '}' && peek().type != 'EOF') {
        if (_atDefer) {
          stmts.add(_parseDefer());
          continue;
        }
        // A case ends where the next one starts
        if (cases && (peek().val == 'case' || peek().val == 'default')) stmts.addAll(_endCopies(peek().loc));
        final st = parseStatement();
        // case 3: case 4: both go on with what comes after (AT-763)
        bool isLabel(AstNode? s) => s is CaseLabelNode || s is DefaultLabelNode;
        if (cases && isLabel(st) && isLabel(stmts.lastOrNull)) {
          stmts.add(ContinueNode()
            ..implied = true
            ..loc = st.loc);
        }
        stmts.add(st);
        if (st is CaseLabelNode && st.named != null) stmts.add(st.named!);
        if (st is VarDeclNode && st.initList != null && !st.isReadOnly) {
          stmts.addAll(_expandInitializer(st));
        }
        if (st is VarDeclNode && st.initExpr is InterpNode) _makeText(stmts, st);
      }
      final close = peek();
      stmts.addAll(_endCopies(close.loc));
      consume('PUNCT', '}');
      return BlockNode(stmts)..endLoc = close.loc;
    });
  }

  AstNode parseStatement() {
    final start = peek();
    try {
      final node = _parseStatement();
      node.loc ??= start.loc;
      return node;
    } on CompileError catch (e) {
      throw e.at(start.loc);
    }
  }

  AstNode _parseStatement() {
    var tok = peek();
    if (tok.val == 'verify') {
      return parseVerify();
    }
    if (tok.val == 'fast' && tok.type == 'KEYWORD') {
      throw CompileError(
          "${tok.loc}: 'fast' applies only to global variables, declared outside functions");
    }
    if ((tok.val == 'pub' || tok.val == 'package') && tok.type == 'KEYWORD') {
      throw CompileError(
          "${tok.loc}: '${tok.val}' can be used only outside functions");
    }
    if (_atDefer) {
      throw CompileError(_inDeferred
          ? "${tok.loc}: deferred code cannot contain another '${tok.val}'"
          : "${tok.loc}: '${tok.val}' runs its statement when the { } block that holds it is left; "
              'write it in the block, not as the only statement of an if, else or loop');
    }
    if (tok.val == ';') {
      consume('PUNCT', ';');
      return BlockNode([]);
    }
    if (tok.val == '{') {
      return parseBlock();
    }
    if (tok.val == 'if') {
      consume();
      consume('PUNCT', '(');
      final cond = parseExpr();
      consume('PUNCT', ')');
      final thenBody = parseStatement();
      AstNode? elseBody;
      if (peek().val == 'else') {
        consume();
        elseBody = parseStatement();
      }
      return IfNode(cond, thenBody, elseBody);
    }
    if (tok.val == 'case') {
      consume('KEYWORD', 'case');
      // case Square s: in a switch on a kind (AT-716)
      if (peek().type == 'IDENT' && ahead(1).type == 'IDENT' && ahead(2).val == ':') {
        final type = consume('IDENT');
        final name = consume('IDENT');
        consume('PUNCT', ':');
        return CaseLabelNode(VarAccessNode(type.val)..loc = type.loc)
          ..named = (VarDeclNode(_resolveAlias(type.val), false, name.val)..loc = name.loc);
      }
      final caseExpr = parseExpr();
      consume('PUNCT', ':');
      return CaseLabelNode(caseExpr);
    }

    if (tok.val == 'default') {
      consume('KEYWORD', 'default');
      consume('PUNCT', ':');
      return DefaultLabelNode();
    }

    if (tok.val == 'select' && tok.type == 'IDENT' && ahead(1).val == '{') {
      return _parseSelect();
    }

    // spawn worker(a, b); on its own: a statement, not a declaration
    if (tok.val == 'spawn' && tok.type == 'IDENT' && ahead(1).type == 'IDENT' &&
        ahead(2).val == '(') {
      final e = parseExpr();
      consume('PUNCT', ';');
      return ExprStmtNode(e)..loc = tok.loc;
    }

    if (tok.val == 'switch') {
      consume();
      consume('PUNCT', '(');
      final expr = parseExpr();
      consume('PUNCT', ')');
      final body = _in(_FrameKind.switchBody, parseStatement);
      return SwitchNode(expr, body);
    }

    if (tok.val == 'for') {
      consume('KEYWORD', 'for');
      consume('PUNCT', '(');
      VarDeclNode parseVar() {
        final type = parseType();
        final varEnum = _lastEnum;
        final name = consume('IDENT');
        return VarDeclNode(type, type == 'string', name.val)
          ..enumName = varEnum
          ..nested = true
          ..loc = name.loc;
      }

      var item = parseVar();
      VarDeclNode? key;
      if (peek().val == ',') {
        consume();
        key = item;
        item = parseVar();
      }
      consume('PUNCT', ':');
      final startLoc = peek().loc;
      final startExpr = parseExpr();
      if (key != null || peek().val != '..') {
        // for (T x : a), for (K k, V v : table): a loop over a container
        if (peek().val == '..') {
          throw CompileError("${key!.loc}: a loop over a range has one variable");
        }
        consume('PUNCT', ')');
        startExpr.loc ??= startLoc;
        final body = _in(_FrameKind.loop, parseStatement);
        return ForEachNode(key, item, startExpr, body);
      }
      final varType = item.typeName as String;
      final varEnum = item.enumName;
      final varName = item.name;
      consume('OP_RANGE', '..');
      final endExpr = parseExpr();
      // a..b: step, or a..b: -step to count down (AT-749): the sign written
      // here is the direction
      AstNode? step;
      Token? minus;
      if (peek().val == ':') {
        consume();
        minus = match('-');
        final at = peek();
        step = minus == null ? parseLogicalOr() : parsePostfix();
        step.loc ??= at.loc;
        if (minus != null && peek().val != ')') {
          throw CompileError("${minus.loc}: after the '-' of a step comes one value; put brackets around "
              "more than that, as in '-(a + b)'");
        }
      }
      consume('PUNCT', ')');
      final body = _in(_FrameKind.loop, parseStatement);
      return ForRangeNode(varType, varName, startExpr, endExpr, body)
        ..enumName = varEnum
        ..stepExpr = step
        ..isDown = minus != null;
    }

    if (tok.val == 'while') {
      consume();
      consume('PUNCT', '(');
      final cond = parseExpr();
      consume('PUNCT', ')');
      final body = _in(_FrameKind.loop, parseStatement);
      return WhileNode(cond, body);
    }

    if (tok.val == 'asm') {
      consume();
      consume('PUNCT', '(');
      final asmTok = consume('STRING');
      consume('PUNCT', ')');
      consume('PUNCT', ';');
      final rawText =
          decodeEscapes(asmTok.val.substring(1, asmTok.val.length - 1));
      return AsmNode(rawText);
    }

    if (tok.val == 'break') {
      consume();
      consume('PUNCT', ';');
      return _leaving(BreakNode(), tok, 'break');
    }

    if (tok.val == 'continue') {
      consume();
      consume('PUNCT', ';');
      return _leaving(ContinueNode(), tok, 'continue');
    }

    if (tok.val == 'return') {
      consume();
      if (peek().val == '(') {
        // Check if this is a tuple return (e1, e2, ...) vs parenthesized single expression
        final savedPos = pos;
        consume('PUNCT', '(');
        var parenDepth = 1;
        var hasCommaAtDepth1 = false;
        var curPos = pos;
        while (curPos < tokens.length && parenDepth > 0) {
          final tVal = tokens[curPos].val;
          if (tVal == '(') {
            parenDepth++;
          } else if (tVal == ')') {
            parenDepth--;
          } else if (tVal == ',' && parenDepth == 1) {
            hasCommaAtDepth1 = true;
          }
          curPos++;
        }
        pos = savedPos;

        if (hasCommaAtDepth1) {
          consume('PUNCT', '(');
          final retExprs = <AstNode>[];
          while (true) {
            retExprs.add(parseExpr());
            if (peek().val == ',') {
              consume();
            } else {
              break;
            }
          }
          consume('PUNCT', ')');
          consume('PUNCT', ';');
          return _leaving(TupleReturnNode(retExprs), tok, 'return');
        }
      }

      AstNode? expr;
      if (peek().val != ';') {
        expr = parseExpr();
      }
      consume('PUNCT', ';');
      return _leaving(ReturnNode(expr), tok, 'return');
    }

    // _ = f();: called for what it does, its results dropped on purpose
    if (tok.val == '_' && ahead(1).val == '=') {
      consume();
      consume('OP', '=');
      final e = parseExpr();
      consume('PUNCT', ';');
      if (e is! CallNode) {
        throw CompileError("${tok.loc}: '_ = ...' drops the results of a call; there is no call here");
      }
      return ExprStmtNode(e)
        ..drops = true
        ..loc = tok.loc;
    }

    // Destructuring assignment / tuple declaration: (u32 a, _) = fn(); or (a, b) = fn();
    if (tok.val == '(') {
      final savedPos = pos;
      consume('PUNCT', '(');
      var parenDepth = 1;
      var hasCommaOrWildcard = false;
      var curPos = pos;
      while (curPos < tokens.length && parenDepth > 0) {
        final tVal = tokens[curPos].val;
        if (tVal == '(') {
          parenDepth++;
        } else if (tVal == ')') {
          parenDepth--;
        } else if ((tVal == ',' || tVal == '_') && parenDepth == 1) {
          hasCommaOrWildcard = true;
        }
        curPos++;
      }
      pos = savedPos;

      if (hasCommaOrWildcard) {
        consume('PUNCT', '(');
        final targets = <TupleTarget>[];
        while (true) {
          if (peek().val == '_') {
            consume();
            targets.add(TupleTarget(isWildcard: true));
          } else {
            // Could be: 'type name', 'type* name', or simply existing variable 'name'
            final pTok = peek();
            var isDecl = false;
            if ([..._primitiveTypes, 'string'].contains(pTok.val) ||
                knownTypes.contains(pTok.val)) {
              isDecl = true;
            } else if (_atTypedName()) {
              isDecl = true;
            }

            if (isDecl) {
              final tN = parseType();
              _rejectPointerType(tN);
              final tChan = _takeChan();
              final tEnum = tChan == null ? _lastEnum : null;
              final vN = consume('IDENT').val;
              // T name[]: a heap array (or string) from the tuple
              var isArr = false;
              if (peek().val == '[' && ahead(1).val == ']') {
                consume('PUNCT', '[');
                consume('PUNCT', ']');
                isArr = true;
              }
              targets.add(TupleTarget(
                  name: vN, typeName: tN, isPtr: isArr, isWildcard: false, chanType: tChan)
                ..enumName = tEnum);
            } else {
              final vN = consume('IDENT').val;
              targets.add(TupleTarget(name: vN, isWildcard: false));
            }
          }

          if (peek().val == ',') {
            consume();
          } else {
            break;
          }
        }
        consume('PUNCT', ')');
        consume('OP', '=');
        final rhsExpr = parseExpr();
        consume('PUNCT', ';');
        return TupleAssignNode(targets, rhsExpr);
      }
    }

    // Local Variable / Array Declaration
    var isVolatile = false;
    if (tok.val == 'volatile') {
      consume('KEYWORD', 'volatile');
      isVolatile = true;
      tok = peek();
    }

    var isConst = false;
    if (tok.val == 'const') {
      consume();
      isConst = true;
      tok = peek();
    }

    if (tok.val == 'ref' && !isConst && !isVolatile) {
      return _parseRefArrayDecl(consume());
    }
    if (_atTypedName()) {
      final tName = parseType();
      _rejectPointerType(tName);
      final name = consume('IDENT').val;
      return _finishVarDecl(tName, false, name, isConst, isVolatile);
    }

    if (tok.val == '-' && _isDoubled()) {
      throw CompileError("${tok.loc}: '--' goes after its variable, as in 'x--;'");
    }
    _stmtStart = pos;
    final expr = parseExpr();
    if (peek().val == '@=') {
      // c @= x; sends x on c
      final sendTok = consume();
      final node = CallNode(methodCallName(chanSendOp), [expr, parseExpr()])..loc = sendTok.loc;
      consume('PUNCT', ';');
      return ExprStmtNode(node);
    }
    final stepTok = peek();
    if (_atStep()) {
      // x++; is x += 1;
      consume();
      consume();
      consume('PUNCT', ';');
      return ExprStmtNode(_at(stepTok,
          CompoundAssignNode('${stepTok.val}=', expr, _at(stepTok, IntLitNode(1)), isStep: true)));
    }
    consume('PUNCT', ';');
    return ExprStmtNode(expr);
  }

  /// Where the expression statement being read starts: only there can `++`
  /// or `--` follow a variable.
  int _stmtStart = -1;

  /// True at two `+` or two `-` with nothing between them. They are two
  /// tokens, not one, as `a--b` is `a - (-b)`.
  bool _isDoubled() {
    final a = peek();
    final b = ahead(1);
    return a.type == 'OP' &&
        (a.val == '+' || a.val == '-') &&
        b.val == a.val &&
        b.lineno == a.lineno &&
        b.col == a.col + 1;
  }

  /// True at a `++` or `--` that comes after its variable: no value follows
  /// a `--`, or it is a subtraction of a negative value.
  bool _atStep() {
    if (!_isDoubled()) return false;
    if (peek().val == '+') return true;
    final next = ahead(2);
    return !(const ['IDENT', 'KEYWORD', 'INT', 'HEX', 'BIN', 'FLOAT', 'STRING', 'CHAR'].contains(next.type) ||
        const ['(', '-', '~', '!'].contains(next.val));
  }

  AstNode parseExpr() => parseAssignment();

  /// Gives [node] the location of [tok] (unless it has one) and returns it.
  T _at<T extends AstNode>(Token tok, T node) {
    node.loc ??= tok.loc;
    return node;
  }

  AstNode parseAssignment() {
    final start = pos;
    final node = parseLogicalOr();
    final tok = peek();
    if (tok.val == '@=' && start != _stmtStart) {
      throw CompileError("${tok.loc}: 'c @= x;' is a statement of its own, "
          "and can't be used inside another one");
    }
    if (tok.val == '=') {
      consume();
      final rhs = parseAssignment();
      return _at(tok, BinaryOpNode('=', node, rhs));
    } else if (tok.type == 'COMPOUND_ASSIGN' ||
        ['+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>=']
            .contains(tok.val)) {
      final op = consume().val;
      final rhs = parseAssignment();
      return _at(tok, CompoundAssignNode(op, node, rhs));
    }
    return node;
  }

  AstNode parseLogicalOr() {
    var node = parseLogicalAnd();
    while (peek().val == '||') {
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseLogicalAnd()));
    }
    return node;
  }

  AstNode parseLogicalAnd() {
    var node = parseRelational();
    while (peek().val == '&&') {
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseRelational()));
    }
    return node;
  }

  AstNode parseRelational() {
    var node = parseBitwise();
    while (['==', '!=', '<', '<=', '>', '>='].contains(peek().val)) {
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseBitwise()));
    }
    return node;
  }

  AstNode parseBitwise() {
    var node = parseShift();
    while (['&', '|', '^'].contains(peek().val)) {
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseShift()));
    }
    return node;
  }

  AstNode parseShift() {
    var node = parseAdditive();
    while (['<<', '>>'].contains(peek().val)) {
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseAdditive()));
    }
    return node;
  }

  AstNode parseAdditive() {
    final start = pos;
    var node = parseMultiplicative();
    while (['+', '-'].contains(peek().val)) {
      if (_atStep()) {
        final op = peek().val * 2;
        // At the end of a line, only the ';' is missing
        final ends = ahead(2).val == ';' || ahead(2).lineno != peek().lineno;
        if (start != _stmtStart || !ends) {
          throw CompileError("${peek().loc}: 'x$op;' is a statement of its own, "
              "and can't be used inside another one");
        }
        if (node is! VarAccessNode && node is! ArrayAccessNode && node is! MemberAccessNode) {
          throw CompileError("${peek().loc}: '$op' is only for a variable, a field or an element");
        }
        return node;
      }
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseMultiplicative()));
    }
    return node;
  }

  AstNode parseMultiplicative() {
    var node = parseUnary();
    while (['*', '/', '%'].contains(peek().val)) {
      final opTok = consume();
      node = _at(opTok, BinaryOpNode(opTok.val, node, parseUnary()));
    }
    return node;
  }

  AstNode parseUnary() {
    final t = peek();
    if (t.val == '*' || t.val == '&') {
      final what = t.val == '*' ? 'pointer dereference' : 'address-of';
      throw CompileError(
          "${t.loc}: $what '${t.val}' is not supported; Action has no pointers (user-defined types and arrays are passed by reference)");
    }
    if (t.val == '+' && _isDoubled()) {
      throw CompileError("${t.loc}: '++' goes after its variable, as in 'x++;'");
    }
    if (t.val == '@') {
      // @c: the next message of c
      consume();
      return CallNode(methodCallName(chanRecvOp), [parsePostfix()])..loc = t.loc;
    }
    if (['-', '~', '!'].contains(t.val)) {
      final op = consume().val;
      return _at(t, UnaryOpNode(op, parseUnary()));
    }
    return parsePostfix();
  }

  AstNode parseArrayAccess(AstNode baseNode) {
    consume('PUNCT', '[');
    final idx = parseExpr();
    consume('PUNCT', ']');
    return ArrayAccessNode(baseNode, idx);
  }

  AstNode parsePostfix() {
    var node = parsePrimary();
    while (true) {
      if (peek().val == '->') {
        final t = peek();
        throw CompileError(
            "${t.loc}: '->' is not supported; Action has no pointers, use '.'");
      }
      final postTok = peek();
      if (peek().val == '.') {
        consume();
        final member = consume('IDENT').val;
        if (peek().val == '(') {
          final openTok = consume('PUNCT', '(');
          final args = <AstNode>[];
          // T.create(field: value, ...): named values
          final named = <(String, AstNode)>[];
          final namedLocs = <String?>[];
          if (peek().val != ')') {
            while (true) {
              if (peek().type == 'IDENT' && ahead(1).val == ':') {
                final nameTok = consume('IDENT');
                consume('PUNCT', ':');
                named.add((nameTok.val, _parseInitializer()));
                namedLocs.add(nameTok.loc);
              } else {
                if (named.isNotEmpty) {
                  throw CompileError('${peek().loc}: after a named value, every value is named');
                }
                args.add(parseExpr());
              }
              if (peek().val == ',') {
                consume();
              } else {
                break;
              }
            }
          }
          consume('PUNCT', ')');
          if (named.isNotEmpty && member != 'create' && member != 'make') {
            throw CompileError("${openTok.loc}: named values (field: value) are given only to "
                "T.create(...), not to '$member'");
          }
          if (named.isNotEmpty && member == 'make') {
            node = CallNode(methodCallName(member), [node, for (final (_, v) in named) v])..loc = openTok.loc;
            callLabels[node] = [for (final (n, _) in named) n];
            continue;
          }

          // Intercept dynamic allocation pseudo-constructors
          // Receiver node is a VarAccessNode naming a type, or identifier 'string'
          final rcvName = node is VarAccessNode ? _resolveAlias(node.name) : null;

          if (member == 'create') {
            if (rcvName == 'string') {
              if (args.length != 1) {
                throw CompileError(
                    'string.create(capacity) requires exactly 1 argument (capacity)');
              }
              node = HeapStringAllocNode(args[0]);
            } else if (rcvName != null) {
              if (args.isNotEmpty) {
                throw CompileError("${openTok.loc}: $rcvName.create() gives fields their values by "
                    'name, as in $rcvName.create(x: 1, y: 2); it takes no other arguments');
              }
              final values = <AstNode>[];
              final paths = <List<Object>>[];
              void flatten(List<Object> path, AstNode v) {
                if (v is RecordInitNode) {
                  for (final (f, fv) in v.fields) {
                    flatten([...path, f], fv);
                  }
                } else if (v is InitListNode) {
                  for (var i = 0; i < v.elems.length; i++) {
                    flatten([...path, i], v.elems[i]);
                  }
                } else {
                  values.add(v);
                  paths.add(path);
                }
              }

              for (final (f, v) in named) {
                flatten([f], v);
              }
              node = HeapAllocNode(rcvName, values, paths)..loc = openTok.loc;
            } else {
              node = CallNode(methodCallName(member), [node, ...args]);
            }
          } else if (member == 'createArray') {
            if (rcvName == null) {
              throw CompileError(
                  'createArray(N) must be called on a type identifier (e.g. Type.createArray(N))');
            }
            if (args.length != 1) {
              throw CompileError(
                  'createArray(N) requires exactly 1 argument (element count)');
            }
            node = HeapArrayAllocNode(rcvName, args[0]);
          } else if (member == 'destroy' || member == 'destroyArray') {
            if (args.isNotEmpty) {
              throw CompileError('$member() takes no arguments');
            }
            node = HeapFreeNode(node);
          } else if (member == 'resize') {
            if (args.length != 1) {
              throw CompileError(
                  'resize(N) requires exactly 1 argument (new element count)');
            }
            node = HeapArrayResizeNode(node, args[0]);
          } else if (member == 'exists') {
            if (args.isNotEmpty) {
              throw CompileError('exists() takes no arguments');
            }
            node = ExistsNode(node);
          } else if (member == 'copyFrom') {
            if (args.length != 1) {
              throw CompileError('copyFrom(source) takes exactly 1 argument, the value to copy');
            }
            node = CallNode(copyFromName, [node, args[0]])..loc = openTok.loc;
          } else if (member == 'sameAs') {
            if (args.length != 1) {
              throw CompileError('sameAs(other) takes exactly 1 argument, the other reference');
            }
            node = BinaryOpNode('==', node, args[0])..identity = true;
          } else if (member == 'unset') {
            if (args.isNotEmpty) {
              throw CompileError('unset() takes no arguments');
            }
            node = BinaryOpNode('=', node, IntLitNode(0))..isUnset = true;
          } else {
            final text = args.length == 1 ? args.single : null;
            node = text is InterpNode && (member == 'put' || member == 'line')
                ? _written(text, node, line: member == 'line')
                : CallNode(methodCallName(member), [node, ...args]);
          }
        } else {
          node = MemberAccessNode(node, member);
        }
      } else if (peek().val == '[') {
        consume('PUNCT', '[');
        if (peek().val == '..') {
          consume('OP_RANGE', '..');
          AstNode? endExpr;
          if (peek().val != ']') {
            endExpr = parseExpr();
          }
          consume('PUNCT', ']');
          node = SliceNode(node, null, endExpr);
        } else {
          final startExpr = parseExpr();
          if (peek().val == '..') {
            consume('OP_RANGE', '..');
            AstNode? endExpr;
            if (peek().val != ']') {
              endExpr = parseExpr();
            }
            consume('PUNCT', ']');
            node = SliceNode(node, startExpr, endExpr);
          } else {
            consume('PUNCT', ']');
            node = ArrayAccessNode(node, startExpr);
          }
        }
      } else if (peek().val == '(' && (node is ArrayAccessNode || node is CallNode)) {
        // t[i](x), f()(x): a call through a function value
        consume('PUNCT', '(');
        final args = <AstNode>[];
        if (peek().val != ')') {
          while (true) {
            args.add(parseExpr());
            if (peek().val != ',') break;
            consume();
          }
        }
        consume('PUNCT', ')');
        node = CallNode(callValueName, [node, ...args])..loc = postTok.loc;
      } else {
        break;
      }
      node.loc ??= postTok.loc;
    }
    return node;
  }

  // --------------------------------------------------- $"..." (AT-785)

  /// The tokens that [tokenize] makes of `$"..."`, as the calls that write it.
  AstNode _parseInterpolated() {
    final start = consume('INTERP');
    final calls = <(String, List<AstNode>, String)>[];
    while (peek().type != 'INTERP_END') {
      final t = consume();
      if (t.type == 'INTERP_TEXT') {
        final text = String.fromCharCodes(utf8.encode(t.val));
        calls.add(('put', [StringLitNode(decodeEscapes(text))..loc = t.loc], t.loc));
        continue;
      }
      final v = parseExpr();
      if (peek().type != 'INTERP_FORMAT') {
        throw CompileError("${peek().loc}: '${peek().val}' isn't part of the value in '{ }'");
      }
      final f = consume();
      try {
        final (method, more) = _formatOf(f.val.trim());
        calls.add((method, [v, for (final n in more) IntLitNode(n)..loc = f.loc], t.loc));
      } on CompileError catch (e) {
        throw e.at(f.loc);
      }
    }
    consume('INTERP_END');
    if (calls.isEmpty) calls.add(('put', [StringLitNode('')..loc = start.loc], start.loc));
    if (start.val.isEmpty || start.val == r'$') {
      throw CompileError('${start.loc}: a \$"..." is written by the fmt package: '
          'import ".../lib/std/fmt" in this file');
    }
    interpolated.add(InterpNode(start.val, calls)..loc = start.loc);
    return interpolated.last;
  }

  /// The `$"..."` of the file, and those that a place for them was found for.
  final List<InterpNode> interpolated = [];
  final Set<InterpNode> _placed = Set.identity();

  /// The method of the chain, and its arguments, for the format after a colon.
  (String, List<int>) _formatOf(String format) {
    if (format.isEmpty) return ('put', const []);
    if (format == 'c') return ('putByte', const []);
    final hex = RegExp(r'^([xX])(\d*)$').firstMatch(format);
    if (hex != null) return (hex[1] == 'x' ? 'hexLower' : 'hex', [int.parse(hex[2]!.isEmpty ? '0' : hex[2]!)]);
    final m = RegExp(r'^([<>]?)(0?)([1-9]\d*)?(?:\.(\d+))?$').firstMatch(format);
    final width = m?[3] == null ? null : int.parse(m![3]!);
    final places = m?[4] == null ? null : int.parse(m![4]!);
    final side = m?[1] ?? '', zeros = m?[2] == '0';
    final bad = m == null ||
        width == null && (places == null || side.isNotEmpty || zeros) ||
        side.isNotEmpty && zeros ||
        side == '<' && places != null;
    if (bad || (width ?? 0) > 255 || (places ?? 0) > 255) {
      throw CompileError("'$format' isn't a format: use 8 (the width), <8 or >8 (at the left or the right), 08 (zeros "
          'in front), x8 or X8 (hexadecimal), .2 or 8.2 or 08.2 (decimals), or c (a character)');
    }
    if (zeros) return ('zeros', [width!, if (places != null) places]);
    if (places != null) return ('fixed', [places, if (width != null) width]);
    return (side == '<' ? 'left' : side == '>' ? 'right' : 'put', [width!]);
  }

  /// The chain that writes [text] to [to].
  AstNode _written(InterpNode text, AstNode to, {bool line = false}) {
    _placed.add(text);
    AstNode node = CallNode('${text.fmt}to', [to])..loc = text.loc;
    for (final (method, args, loc) in text.calls) {
      node = CallNode(methodCallName(method), [node, ...args])..loc = loc;
    }
    if (!line) return node;
    return CallNode(methodCallName('put'), [node, StringLitNode('\n')..loc = text.loc])..loc = text.loc;
  }

  static int _textSerial = 0;

  /// `string s[] = $"...";` and `string s[16] = $"...";`: the statements
  /// before [d], the last of [stmts], that make its text, and one after it.
  void _makeText(List<AstNode> stmts, VarDeclNode d) {
    final text = d.initExpr as InterpNode;
    if (d.typeName != 'string' || !d.isPtr && d.dimExprs.length != 1 || d.isRefArray) return;
    _placed.add(text);
    final name = '__text${++_textSerial}';
    AstNode made() => VarAccessNode(name)..loc = text.loc;
    stmts.removeLast();
    stmts
      ..add(VarDeclNode('${text.fmt}Text', false, name)..loc = text.loc)
      ..add(ExprStmtNode(CallNode(methodCallName('start'), [made()])..loc = text.loc)..loc = text.loc)
      ..add(ExprStmtNode(_written(text, made()))..loc = text.loc);
    if (d.isPtr) {
      d.initExpr = CallNode(methodCallName('take'), [made()])..loc = text.loc;
      stmts.add(d);
    } else {
      d.initExpr = MemberAccessNode(made(), 'text')..loc = text.loc;
      stmts
        ..add(d)
        ..add(ExprStmtNode(HeapFreeNode(made())..loc = text.loc)..loc = text.loc);
    }
  }

  AstNode parsePrimary() {
    final start = peek();
    try {
      final node = _parsePrimary();
      node.loc ??= start.loc;
      return node;
    } on CompileError catch (e) {
      throw e.at(start.loc);
    }
  }

  AstNode _parsePrimary() {
    final tok = peek();
    // chan.input(n), chan.output(n): an end of the channel numbered n (CSP
    // layer 1), and chan.create() (layer 5): a channel, both its ends, its
    // number from the OS. The message type comes from the declaration they
    // are given to (AT-727); the channel pass fills it in.
    _rejectOldChan();
    if (tok.val == 'chan' && tok.type == 'IDENT' && ahead(1).val == '.' &&
        const ['create', 'input', 'output'].contains(ahead(2).val) && ahead(3).val == '(') {
      consume();
      consume('PUNCT', '.');
      final which = consume('IDENT').val;
      consume('PUNCT', '(');
      if (which == 'create') {
        consume('PUNCT', ')');
        final node = CallNode(chanCreateName, [])..loc = tok.loc;
        chanOps[node] = const ChanOp('create', ChanType(false, ''));
        return node;
      }
      final n = parseExpr();
      consume('PUNCT', ')');
      final node = CallNode(chanCallName('make'), [n])..loc = tok.loc;
      chanOps[node] = ChanOp('make', ChanType(which == 'input', ''));
      return node;
    }
    // spawn worker(a, b) (CSP layer 5): starts a process on a free worker
    if (tok.val == 'spawn' && tok.type == 'IDENT' && ahead(1).type == 'IDENT' &&
        ahead(2).val == '(') {
      consume();
      final name = consume('IDENT');
      consume('PUNCT', '(');
      final args = <AstNode>[];
      while (peek().val != ')') {
        args.add(parseExpr());
        if (peek().val != ',') break;
        consume('PUNCT', ',');
      }
      consume('PUNCT', ')');
      final node = CallNode(spawnCallName, [StringLitNode(name.val)..loc = name.loc, ...args])
        ..loc = tok.loc;
      spawnOf[node] = name.val;
      return node;
    }
    if (tok.val == 'sizeof') {
      consume('KEYWORD', 'sizeof');
      consume('PUNCT', '(');
      final argTok = peek();
      if ([..._primitiveTypes, 'void', 'string'].contains(argTok.val)) {
        final tArg = consume().val;
        _rejectPointerType(tArg);
        consume('PUNCT', ')');
        final sz = ['u8', 's8', 'bool', 'string'].contains(tArg)
            ? 1
            : (['u16', 's16'].contains(tArg)
                ? 2
                : (['u64', 's64', 'f64'].contains(tArg) ? 8 : 4));
        return IntLitNode(sz);
      } else if (argTok.type == 'IDENT' &&
          ahead(1).val == '*' &&
          ahead(2).val == ')') {
        final tArg = consume('IDENT').val;
        _rejectPointerType(tArg);
        throw StateError('unreachable');
      } else if (argTok.type == 'IDENT' && ahead(1).val == ')') {
        final tArg = consume('IDENT').val;
        consume('PUNCT', ')');
        if (aliases.containsKey(tArg)) {
          final target = aliases[tArg]!;
          if (const ['u8', 's8', 'bool', 'string'].contains(target)) return IntLitNode(1);
          if (const ['u16', 's16'].contains(target)) return IntLitNode(2);
          if (const ['u32', 's32'].contains(target)) return IntLitNode(4);
          return SizeofNode(target);
        }
        return SizeofNode(tArg);
      } else {
        final expr = parseExpr();
        consume('PUNCT', ')');
        return SizeofNode(expr);
      }
    }
    if (tok.type == 'FLOAT') {
      consume();
      final v = double.tryParse(tok.val.replaceAll('_', ''));
      if (v == null || v.isInfinite) {
        throw CompileError("${tok.loc}: invalid number '${tok.val}'");
      }
      return FloatLitNode(v, tok.val);
    }
    if (tok.type == 'INT' || tok.type == 'HEX' || tok.type == 'BIN') {
      consume();
      try {
        return IntLitNode.of(parseBigAuto(tok.val));
      } on CompileError catch (e) {
        throw e.at(tok.loc);
      }
    }
    if (tok.type == 'CHAR') {
      consume();
      final raw = decodeEscapes(tok.val.substring(1, tok.val.length - 1));
      final val = raw.isNotEmpty ? raw.codeUnitAt(0) : 0;
      return IntLitNode(val);
    }
    if (tok.val == 'true' || tok.val == 'false') {
      consume();
      return IntLitNode(tok.val == 'true' ? 1 : 0)..isBool = true;
    }
    if (tok.type == 'INTERP') return _parseInterpolated();
    if (tok.type == 'STRING') {
      consume();
      // A string is bytes: one character each here, UTF-8 for what isn't ASCII
      final text = String.fromCharCodes(utf8.encode(tok.val.substring(1, tok.val.length - 1)));
      return StringLitNode(decodeEscapes(text));
    }
    // fn [name](params) [-> Ret] { body }: a lambda
    if (tok.val == 'fn' &&
        pos + 1 < tokens.length &&
        (ahead(1).val == '(' || (ahead(1).type == 'IDENT' && ahead(2).val == '('))) {
      consume();
      final nameTok = peek().type == 'IDENT' ? consume() : null;
      consume('PUNCT', '(');
      final params = <Param>[];
      if (peek().val == 'void' && ahead(1).val == ')') consume();
      while (peek().val != ')') {
        params.add(_parseParam());
        if (peek().val != ',') break;
        consume();
      }
      consume('PUNCT', ')');
      Object retT = 'void';
      if (peek().val == '->') {
        consume('OP_ARROW', '->');
        final t = parseType();
        _rejectPointerType(t);
        retT = t;
      }
      if (peek().val != '{') {
        throw CompileError("${peek().loc}: a lambda's body is a block: "
            "fn${nameTok != null ? ' ${nameTok.val}' : ''}(...) -> T { ... }");
      }
      final body = _in(_FrameKind.function, parseBlock);
      return LambdaNode(nameTok?.val, params, retT, body)..loc = tok.loc;
    }
    // T(x): a conversion to a scalar type (or an alias of one)
    if (pos + 1 < tokens.length &&
        ahead(1).val == '(' &&
        ((tok.type == 'KEYWORD' && _convertTypes.contains(tok.val)) ||
            (tok.type == 'IDENT' &&
                aliases.containsKey(tok.val) &&
                _convertTypes.contains(_resolveAlias(tok.val))))) {
      consume();
      consume('PUNCT', '(');
      final e = parseExpr();
      if (peek().val == ',') {
        throw CompileError("${tok.loc}: a conversion '${tok.val}(...)' takes exactly one value");
      }
      consume('PUNCT', ')');
      return ConvertNode(_resolveAlias(tok.val), e)
        ..enumName = enumTypes[tok.val]
        ..loc = tok.loc;
    }
    if (tok.type == 'IDENT' ||
        ([..._arrayElemTypes, 'string'].contains(tok.val) &&
            pos + 1 < tokens.length &&
            ahead(1).val == '.')) {
      final name = consume().val;
      if (peek().val == '(') {
        consume('PUNCT', '(');
        final args = <AstNode>[];
        if (peek().val != ')') {
          while (true) {
            args.add(parseExpr());
            if (peek().val == ',') {
              consume();
            } else {
              break;
            }
          }
        }
        consume('PUNCT', ')');
        if (name == 'trap' && args.length == 1 && args[0] is IntLitNode) {
          final n = (args[0] as IntLitNode).val;
          if (n < 0 || n > 15) {
            throw CompileError('${tok.loc}: trap number $n is out of range (0-15)');
          }
          return TrapNode(n);
        }
        // fmt.put(to, $"...")
        final text = args.length == 2 ? args[1] : null;
        if (text is InterpNode && name == '${text.fmt}put') return _written(text, args[0]);
        return CallNode(name, args);
      }
      return VarAccessNode(name);
    }
    if (tok.val == '(') {
      consume('PUNCT', '(');
      final node = parseExpr();
      if (peek().val == ',') {
        throw CompileError(
            '${tok.loc}: Bare tuple expression not permitted in scalar expression context');
      }
      consume('PUNCT', ')');
      return node;
    }
    if (tok.type == 'INTERP_FORMAT') throw CompileError("${tok.loc}: the value in '{ }' isn't complete");
    throw CompileError("${tok.loc}: Unexpected token '${tok.val}'");
  }
}

/// Python `str.strip(chars)`.
String _stripChars(String s, String chars) {
  var start = 0;
  var end = s.length;
  while (start < end && chars.contains(s[start])) {
    start++;
  }
  while (end > start && chars.contains(s[end - 1])) {
    end--;
  }
  return s.substring(start, end);
}
