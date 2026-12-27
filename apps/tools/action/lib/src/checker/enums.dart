part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Enums that name a type (Road to Action Tools, 4.3; AT-714, AT-729, AT-730)
// ------------------------------------------------------------------------------
//
// `enum Mode { IDLE, RUNNING }` declares the constants IDLE and RUNNING, and
// Mode as a type alias of u32 (`enum Mode : u8`: of u8), which the parser has
// put in place already (driver.dart, _resolveAliases). What is left:
//
//   * `Mode.IDLE` becomes the constant itself. A name that is a member of two
//     enums has a constant for each, `Mode.IDLE` by name, and can't be used on
//     its own ([_lowerEnums]).
//   * `Mode.name(v)` becomes a row of a constant table of strings, found by a
//     function that gives v's row, or the last one, "", for a value that is
//     no member. Both are made for the enums that use it ([_makeEnumNames]).
//   * A member of an enum with a type of its own fits it.
//   * A `switch` on a value declared as a Mode that has no default gets a
//     warning when members are missing ([_checkEnumSwitch]). The declarations
//     carry the enum's name for that (`enumName`), since the type is an alias.

/// The function that gives a value's row in an enum's table of names, and the
/// table. No declaration of a program can have these names.
String _enumRowName(String e) => '$e.name.row';
String _enumTableName(String e) => '$e.name.table';

/// Whether [name] is one of the two: a declaration the compiler made.
bool isEnumTable(String? name) =>
    name != null && (name.endsWith('.name.table') || name.endsWith('.name.row'));

extension _Enums on Checker {
  /// `Mode.IDLE`, `Mode.name(v)`, and the members of the same name in
  /// different enums. Runs once every local has a name of its own.
  void _lowerEnums(ProgramNode root) {
    final enums = <String, EnumDeclNode>{
      for (final d in root.decls)
        if (d is EnumDeclNode) d.name: d
    };
    if (enums.isEmpty) return;
    final owners = <String, List<String>>{};
    for (final e in enums.values) {
      for (final (m, _) in e.members) {
        (owners[m] ??= []).add(e.name);
      }
    }
    // Each enum's members, by the name written after `Mode.`
    final members = <String, Map<String, String>>{
      for (final e in enums.values)
        e.name: {
          for (final (m, _) in e.members)
            baseName(m): owners[m]!.length > 1 ? typeConstName(e.name, baseName(m)) : m
        }
    };

    AstNode rewrite(AstNode n, EnumDeclNode? inside, Set<String> hidden) {
      if (n is VarAccessNode && n is! LambdaNode) {
        final of = owners[n.name];
        if (of == null || of.length < 2 || hidden.contains(n.name)) return n;
        final m = baseName(n.name);
        if (inside != null && of.contains(inside.name)) {
          return VarAccessNode(members[inside.name]![m]!)..loc = n.loc;
        }
        final ways = [for (final e in of) '$e.$m'];
        throw CompileError("'$m' is a member of ${of.length == 2 ? 'both ' : ''}"
                "${_andList([for (final e in of) "'$e'"])}: write ${ways.join(' or ')}")
            .at(n.loc ?? '');
      }
      if (n is MemberAccessNode && n.expr is VarAccessNode) {
        final e = (n.expr as VarAccessNode).name;
        final of = members[e];
        if (of == null || hidden.contains(e)) return n;
        final m = of[n.member];
        if (m == null) {
          throw CompileError("enum '$e' has no member '${n.member}'").at(n.loc ?? n.expr.loc ?? '');
        }
        return VarAccessNode(m)..loc = n.loc ?? n.expr.loc;
      }
      if (n is CallNode && isMethodCall(n.name) && n.args.isNotEmpty && n.args[0] is VarAccessNode) {
        final e = (n.args[0] as VarAccessNode).name;
        if (!members.containsKey(e) || hidden.contains(e)) return n;
        if (methodOfCall(n.name) != 'name') {
          throw CompileError("enum '$e' has no '${methodOfCall(n.name)}(...)': it has its members, "
                  "such as '${baseName(e)}.${members[e]!.keys.firstOrNull ?? 'A'}', and '${baseName(e)}.name(v)'")
              .at(n.loc ?? '');
        }
        if (n.args.length != 2) {
          throw CompileError("'${baseName(e)}.name(v)' takes the value whose name it gives").at(n.loc ?? '');
        }
        _namedEnums.add(e);
        final row = CallNode(_enumRowName(e), [n.args[1]])..loc = n.loc;
        return ArrayAccessNode(VarAccessNode(_enumTableName(e))..loc = n.loc, row)..loc = n.loc;
      }
      return n;
    }

    for (var i = 0; i < root.decls.length; i++) {
      final d = root.decls[i];
      // A parameter keeps its name when it hides a global one, and so does
      // a local constant (scope_resolve.dart)
      final hidden = d is FuncDeclNode ? _declaredEnums(d).keys.toSet() : const <String>{};
      root.decls[i] = rewriteTree(d, (n) => rewrite(n, d is EnumDeclNode ? d : null, hidden));
    }
    for (final e in enums.values) {
      for (var i = 0; i < e.members.length; i++) {
        final (m, value) = e.members[i];
        e.members[i] = (members[e.name]![baseName(m)]!, value);
      }
    }
  }

  /// The table of names and the row function of each enum whose `name(v)` is
  /// used. The constants are registered by now, so the members have values.
  void _makeEnumNames(ProgramNode root) {
    if (_namedEnums.isEmpty) return;
    for (final e in root.decls.whereType<EnumDeclNode>().toList()) {
      if (!_namedEnums.contains(e.name)) continue;
      // Of members with the same value, the first one's name
      final names = <int, String>{};
      for (final (m, _) in e.members) {
        names.putIfAbsent(_constValue(m)! & 0xFFFFFFFF, () => baseName(m).split('.').last);
      }
      final signed = e.baseType.startsWith('s');
      final keys = names.keys.toList()
        ..sort((a, b) => signed ? a.toSigned(32).compareTo(b.toSigned(32)) : a.compareTo(b));
      final rows = <String>[];
      final text = StringBuffer('u32 row(${e.baseType} v) {\n    u32 i = u32(v);\n');
      final span = keys.isEmpty ? 0 : ((keys.last - keys.first) & 0xFFFFFFFF) + 1;
      if (span <= 2 * keys.length + 8) {
        // Close together: the row is the value's distance from the lowest
        for (var k = 0; k < span; k++) {
          rows.add(names[(keys.first + k) & 0xFFFFFFFF] ?? '');
        }
        if (keys.isNotEmpty && keys.first != 0) text.writeln('    i = i - ${keys.first};');
        text.writeln('    if (i >= $span) return $span;\n    return i;');
      } else {
        text.writeln('    switch (i) {');
        for (final k in keys) {
          text.writeln('    case $k: return ${rows.length};');
          rows.add(names[k]!);
        }
        text.writeln('    }\n    return ${rows.length};');
      }
      text.writeln('}');
      rows.add('');
      final width = rows.fold(0, (w, r) => math.max(w, r.length)) + 1;
      text.writeln('const string table[${rows.length}][$width] = {${rows.map((r) => '"$r"').join(', ')}};');
      final made = Parser(tokenize(text.toString(), fname: '<names of ${sourceName(e.name)}>'))
          .parseProgram()
          .decls;
      (made[0] as FuncDeclNode).name = _enumRowName(e.name);
      (made[1] as VarDeclNode).name = _enumTableName(e.name);
      root.decls.addAll(made);
      resolveBlockScopes(ProgramNode([made[0]]), const {}, const {});
    }
  }

  /// The members of `enum Mode : u8` fit in a u8
  void _checkEnumTypes(ProgramNode root) {
    for (final e in root.decls.whereType<EnumDeclNode>()) {
      if (!e.hasBaseType) continue;
      for (var i = 0; i < e.members.length; i++) {
        final m = e.members[i].$1;
        final v = _constExactValues[m]?.value ?? BigInt.from(_constValue(m) ?? 0);
        if (_fitsType(v, e.baseType)) continue;
        throw CompileError("enum '${e.name}' : ${e.baseType}: '${baseName(m)}' is $v, "
                'which does not fit in ${e.baseType}')
            .at(e.memberLocs[i] ?? e.loc ?? '');
      }
    }
  }

  // ------------------------------------------------- a switch's missing cases

  /// The enum that the value [e] is declared as: a variable, a parameter, a
  /// field, an element, a function's result or a conversion `Mode(x)`. Null
  /// for any other value, such as `m + 1`.
  String? _enumOf(AstNode e) {
    if (e is ConvertNode) return e.enumName;
    if (e is ArrayAccessNode) return _enumOf(e.base);
    if (e is LambdaNode) return null;
    if (e is VarAccessNode) {
      final f = _inlineExpanding.isEmpty ? currentFuncName : _inlineExpanding.last;
      final vars = _enumVars[f] ??= {
        for (final d in _funcDecls)
          if (d.name == f) ..._declaredEnums(d)
      };
      if (vars.containsKey(e.name)) return vars[e.name];
      for (final d in _dataDecls) {
        if (d.name == e.name) return d.enumName;
      }
      return null;
    }
    if (e is MemberAccessNode) {
      final (t, _) = _getExprType(e.expr);
      return _fieldEnum(cleanName(t), e.member, {});
    }
    if (e is CallNode) {
      for (final f in _funcDecls) {
        if (f.name == e.name) return f.retPtr ? null : f.retEnum;
      }
    }
    return null;
  }

  String? _fieldEnum(String type, String field, Set<String> seen) {
    final t = _typeDefs[type];
    if (t == null || !seen.add(type)) return null;
    for (final f in t.fields) {
      if (!f.isEmbedded && f.name == field) return f.enumName;
    }
    for (final f in t.fields) {
      final inner = f.isEmbedded ? _fieldEnum(f.type, field, seen) : null;
      if (inner != null) return inner;
    }
    return null;
  }

  /// The parameters and locals of [f], each with its enum
  Map<String, String?> _declaredEnums(FuncDeclNode f) {
    final out = <String, String?>{for (final p in f.params) p.name: p.enumName};
    if (f.body == null) return out;
    rewriteTree(f.body!, (n) {
      if (n is VarDeclNode) out[n.name] = n.enumName;
      if (n is ForRangeNode) out[n.varName] = n.enumName;
      if (n is TupleAssignNode) {
        for (final t in n.targets) {
          if (t.typeName != null && t.name != null) out[t.name!] = t.enumName;
        }
      }
      return n;
    });
    return out;
  }

  /// Warns when [sw], on a value declared as an enum, has no default and
  /// doesn't have every member.
  void _checkEnumSwitch(SwitchNode sw) {
    final name = _enumOf(sw.expr);
    if (name == null || !_enumSwitches.add(sw)) return;
    final e = _enumDecls[name];
    if (e == null) return;
    var hasDefault = false;
    final have = <int>{};
    void walk(AstNode? n) {
      if (n is DefaultLabelNode) {
        hasDefault = true;
      } else if (n is CaseLabelNode) {
        final v = _tryConst(n.expr);
        if (v != null) have.add(_bits32(v.value));
      } else if (n is BlockNode) {
        n.stmts.forEach(walk);
      } else if (n is IfNode) {
        walk(n.thenBody);
        walk(n.elseBody);
      } else if (n is WhileNode) {
        walk(n.body);
      } else if (n is ForRangeNode) {
        walk(n.body);
      }
    }

    walk(sw.body);
    if (hasDefault) return;
    final missing = <String>[];
    for (final (m, _) in e.members) {
      if (have.add(_bits32(BigInt.from(_constValue(m)!)))) missing.add(sourceName(m));
    }
    if (missing.isEmpty) return;
    const most = 4;
    final shown = missing.length <= most + 1
        ? _andList(missing)
        : '${missing.take(most).join(', ')} and ${missing.length - most} more';
    note(NoteSeverity.warning,
        "this switch on '${sourceName(name)}' has no case for $shown, and no default", sw);
  }

  static String _andList(List<String> xs) =>
      xs.length < 2 ? xs.join() : '${xs.sublist(0, xs.length - 1).join(', ')} and ${xs.last}';
}
