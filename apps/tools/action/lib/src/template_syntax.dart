part of 'parser.dart';

// ------------------------------------------------------------------------------
// The syntax of templates (templates.dart)
// ------------------------------------------------------------------------------

extension TemplateSyntax on Parser {
  /// `[K, V] V lookup(K key, V other) { ... }`, from the `[`.
  TemplateNode _parseTemplate(bool isInline) {
    final open = consume('PUNCT', '[');
    final params = <Token>[];
    while (true) {
      final p = consume('IDENT');
      if (params.any((q) => q.val == p.val)) {
        throw CompileError("${p.loc}: type parameter '${baseName(p.val)}' is there twice");
      }
      params.add(p);
      if (peek().val != ',') break;
      consume();
    }
    consume('PUNCT', ']');
    final next = peek();
    if (const {'pub', 'static', 'inline'}.contains(next.val)) {
      throw CompileError("${next.loc}: '${next.val}' comes before the brackets: "
          "'${next.val} [${params.map((p) => baseName(p.val)).join(', ')}] ...'");
    }
    final head = TemplateHead.read(tokens, pos, named: true);
    if (tokens[head.end].val != '{') {
      throw CompileError("${tokens[head.end].loc}: template '${head.name.val}' needs a body");
    }
    // Read as a function too: that finds the end of the body, and what is
    // wrong with the syntax whether or not the template is used
    final decl = _parseTopLevel();
    if (decl is! FuncDeclNode || decl.body == null || decl.name.contains('.') && !decl.name.contains(packageMark)) {
      throw CompileError("${open.loc}: '[${baseName(params.first.val)}]' starts a template function, such as "
          "'[T] T max(T left, T right) { ... }'");
    }
    if (decl.isTask || decl.isProcess) {
      throw CompileError("${open.loc}: a ${decl.isTask ? 'task' : 'process'} can't be a template");
    }
    for (final p in params) {
      final used = [...head.ret, for (final q in head.params) ...q.$1].any((t) => t.val == p.val);
      if (!used) {
        throw CompileError("${p.loc}: type parameter '${baseName(p.val)}' is not in the result or the "
            "parameters of '${head.name.val}'");
      }
      for (final q in head.params) {
        if (q.$2!.val == p.val) {
          throw CompileError("${q.$2!.loc}: '${baseName(p.val)}' is a type parameter of the template");
        }
      }
    }
    decl
      ..isInline = isInline
      ..loc = head.name.loc;
    return TemplateNode(head.name.val, params, head, tokens.sublist(head.end, pos), isInline, decl);
  }

  /// `= [K = u16, V = u32] V lookup(K, V);`, after the [name] of the
  /// function to make, a function of type [owner] if there is one.
  TemplateUse _parseTemplateUse(Token? owner, Token name) {
    consume('OP', '=');
    consume('PUNCT', '[');
    final bindings = <(Token, Token?)>[];
    while (true) {
      final p = consume('IDENT');
      Token? type;
      if (peek().val == '=') {
        consume();
        type = consume();
        if (type.type != 'IDENT' && !_primitiveTypes.contains(type.val) && type.val != 'string') {
          throw CompileError("${type.loc}: expected a type for '${baseName(p.val)}', got '${type.val}'");
        }
        if (peek().val == '[') {
          throw CompileError("${peek().loc}: '${baseName(p.val)}' cannot be an array; it is a number, bool, "
              "string, an enum, a user-defined or a function type");
        }
      }
      bindings.add((p, type));
      if (peek().val != ',') break;
      consume();
    }
    consume('PUNCT', ']');
    final pattern = TemplateHead.read(tokens, pos, named: false);
    pos = pattern.end;
    consume('PUNCT', ';');
    return TemplateUse(owner, name.val, bindings, pattern)..loc = name.loc;
  }

  /// The declarations of the function that [use] makes, from its tokens.
  List<AstNode> parseProgramOf(TemplateUse use) {
    try {
      return parseProgram().decls;
    } on CompileError catch (e) {
      throw e.withMessage('${e.message}${use.note}');
    }
  }
}
