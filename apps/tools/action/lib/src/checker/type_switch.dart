part of '../compiler.dart';

// The type of a value behind an interface, and the kind of an error (AT-716,
// AT-761, AT-762; road_to_action_tools.md, 4.7; the guide's 3.22)
// ------------------------------------------------------------------------------
//
//   switch (e.kind) { case Literal: ... case Binary b: ... default: ... }
//   e.kind == Binary        e.as(Binary)
//
// Each becomes something that the rest of the compiler has, when the names of
// a function are resolved. The kind of a value of an interface is a number,
// made from its type's full name, in the first word of its table: so the
// switch is one on that number. An error says of a kind whether it is that
// kind, and so its switch is on the place of the first case that it is. The
// name in a case is a local of the case: for an interface it refers to the
// value, as the item of a loop does, and for an error it is a copy.

/// `__ifaceKind~Shape(s)`: the number of the type of s.
/// `__ifaceAs~N~Shape~Square(s)`: s, whose type has the number N, or TRAP 15.
/// The lowering of interfaces gives both the table of s too.
const _kindIn = '__ifaceKind~', _asIn = '__ifaceAs~';

/// What [e] takes its value from: x, in `x.as(Square)`.
AstNode _asSource(AstNode e) => e is CallNode && e.name.startsWith(_asIn) ? e.args.first : e;

extension _TypeSwitch on Checker {
  bool get _hasKinds => _interfaces.isNotEmpty || _errKinds.isNotEmpty;

  /// The type of [e] when it has a kind: an interface or an error; else null.
  String? _kindedType(AstNode e) {
    if (!_hasKinds || e is VarAccessNode && !_isVariableInScope(e.name)) return null;
    try {
      final (t, isPtr) = _getExprType(e);
      if (t is List || isPtr && _errKinds.contains(cleanName(t))) return null;
      final type = cleanName(t);
      if (_errKinds.contains(type)) return type;
      return _isInterface(type) && _kindOf(e) != _Kind.array ? type : null;
    } on CompileError {
      return null;
    }
  }

  /// x, when [e] is `x.kind` and x has a kind.
  AstNode? _kindOwner(AstNode e) =>
      e is MemberAccessNode && e.member == 'kind' && _kindedType(e.expr) != null ? e.expr : null;

  AstNode _kindCall(AstNode x, String type) {
    final name = '$_kindIn$type';
    funcSignatures[name] ??= FuncSig('u32', false, [ParamSig(type, false, false)]);
    return CallNode(name, [x])..loc = x.loc;
  }

  /// The type that the name [n] is for: its own, or that of an alias.
  String _typeByName(String n) => cleanName(_aliasTargets[n] ?? n);

  int _typeNumber(String type) => _kindNumber(_fullKindName(type));

  /// The type that [e] names, for a value of [of]: one that fits the
  /// interface, or a kind of error.
  String _typeNamed(AstNode e, String of, String how) {
    if (e is! VarAccessNode) throw CompileError(how).at(e.loc);
    final isErr = _errKinds.contains(of);
    final name = !_isVariableInScope(e.name) ? _typeByName(e.name) : null;
    if (isErr) {
      if (name == null || name == _errType || !_errKinds.contains(name)) {
        throw CompileError("'${sourceName(e.name)}' is not a kind of error: $how").at(e.loc);
      }
      return name;
    }
    if (name == null || !structs.containsKey(name)) {
      throw CompileError("'${sourceName(e.name)}' is not a type: $how").at(e.loc);
    }
    if (_isInterface(name)) {
      throw CompileError("'${sourceName(name)}' is an interface, and the kind of a value is its own type").at(e.loc);
    }
    if (!_fits(name, of)) {
      try {
        _tableFor(name, of, '', (_) {});
      } on CompileError catch (x) {
        throw CompileError("${x.message}, so a '${sourceName(of)}' is never one").at(e.loc);
      }
    }
    return name;
  }

  /// `x.kind == T`, `x.as(T)` and a switch on `x.kind`, or null for any other
  /// node. The names inside [n] are resolved.
  AstNode? _resolveKind(AstNode n) {
    if (n is SwitchNode) return _kindSwitch(n);
    if (!_hasKinds) return null;
    if (n is BinaryOpNode && (n.op == '==' || n.op == '!=')) {
      for (final (e, k) in [(n.left, n.right), (n.right, n.left)]) {
        final x = _kindOwner(e);
        if (x == null) continue;
        final of = _kindedType(x)!;
        if (_errKinds.contains(of)) return null;           // Made a call by _makeErrors
        final type = _typeNamed(k, of, "a kind is compared with a type, as in 'x.kind == Square'");
        return BinaryOpNode(n.op, _kindCall(x, of), IntLitNode(_typeNumber(type))..loc = k.loc)..loc = n.loc;
      }
    }
    // x.as(T) and x.is(T)
    if (n is CallNode && isMethodCall(n.name) && n.args.length == 2) {
      final m = methodOfCall(n.name);
      final x = n.args[0], t = n.args[1];
      if (m != 'as' && m != 'is' || t is! VarAccessNode || _isVariableInScope(t.name)) return null;
      final of = _kindedType(x);
      if (of == null || _errKinds.contains(of)) return null;
      final type = _typeNamed(t, of, "as(...) takes the type, as in 'x.as(Square)'");
      if (m == 'is') {
        throw CompileError("a value of an interface has one type: use '.kind == ${sourceName(type)}'").at(n.loc);
      }
      final name = '$_asIn${_typeNumber(type)}~$of~$type';
      funcSignatures[name] ??= FuncSig(type, false, [ParamSig(of, false, false)]);
      return CallNode(name, [x])..loc = n.loc;
    }
    return null;
  }

  /// After the names of a function are resolved, no other use of a kind is left.
  void _checkKindsUsed(AstNode body) {
    if (!_hasKinds) return;
    rewriteTree(body, (n) {
      final x = _kindOwner(n);
      if (x != null && _isInterface(_kindedType(x))) {
        throw CompileError("the kind of a value is only compared with a type, as in 'x.kind == Square', or switched on")
            .at(n.loc);
      }
      return n;
    });
  }

  /// A local of the function that a switch has for itself.
  VarAccessNode _kindLocal(String type, String what, String? loc) {
    final d = VarDeclNode(type, false, 'kind~$what${++_kindSerial}')..loc = loc;
    types[d.name] = TypeInfo(type, false);
    locals[d.name] = 0;
    _kindLocals.add(d);
    return VarAccessNode(d.name)..loc = loc;
  }

  AstNode? _kindSwitch(SwitchNode sw) {
    final body = sw.body;
    final x = _kindOwner(sw.expr);
    if (x == null) {
      if (body is BlockNode) {
        for (final s in body.stmts) {
          if (s is CaseLabelNode && s.named != null) {
            throw CompileError("a name in a case is for a switch on the kind of a value of an interface or of an Err: "
                    "'switch (x.kind)'")
                .at(s.named!.loc);
          }
        }
      }
      return null;
    }
    final of = _kindedType(x)!;
    final isErr = _errKinds.contains(of);
    if (body is! BlockNode) throw CompileError('a switch has its cases in { }').at(sw.loc);

    // The cases: their labels, and their statements
    final cases = <(List<AstNode>, List<AstNode>)>[];
    for (final s in body.stmts) {
      if (s is CaseLabelNode || s is DefaultLabelNode) {
        final last = cases.lastOrNull;
        if (last != null && last.$2.isEmpty) {
          last.$1.add(s);
        } else {
          cases.add(([s], []));
        }
      } else if (cases.isNotEmpty && !(s is ContinueNode && s.implied)) {
        // The name of a case is declared right after its label
        if (!cases.last.$1.any((l) => l is CaseLabelNode && identical(l.named, s))) cases.last.$2.add(s);
      }
    }
    final types_ = <String, int>{};
    var hasDefault = false;
    for (final (labels, _) in cases) {
      for (final l in labels) {
        if (l is DefaultLabelNode) hasDefault = true;
        if (l is! CaseLabelNode) continue;
        final type = _typeNamed(l.expr, of, "a case here is a type, as in 'case ${isErr ? 'ParseErr' : 'Square'}:'");
        final number = _typeNumber(type);
        if (types_.containsKey(type)) throw CompileError("this switch has two cases for '${sourceName(type)}'").at(l.loc);
        final same = types_.entries.where((e) => e.value == number).firstOrNull;
        if (same != null) {
          throw CompileError("'${sourceName(type)}' and '${sourceName(same.key)}' have the same number, made from their "
                  'full names: give one of them another name')
              .at(l.loc);
        }
        types_[type] = number;
        if (l.named != null) l.named!.typeName = type;
      }
    }
    if (!hasDefault) {
      throw CompileError("a switch on a kind needs a 'default': ${isErr ? 'an Err can hold no error, or one of another kind' : "any type can fit '${sourceName(of)}'"}")
          .at(sw.loc);
    }
    VarDeclNode? nameOf((List<AstNode>, List<AstNode>) c) =>
        [for (final l in c.$1) if (l is CaseLabelNode && l.named != null) l.named!].firstOrNull;
    for (var i = 0; i < cases.length; i++) {
      final d = nameOf(cases[i]);
      if (d == null) continue;
      if (cases[i].$1.length > 1) {
        throw CompileError("a case with a name has one type: 'case ${sourceName('${d.typeName}')} ${sourceName(d.name)}:' "
                'and its own statements')
            .at(d.loc);
      }
      final c = i == 0 ? null : _continueIn(cases[i - 1].$2);
      if (c != null) {
        throw CompileError("'continue' here goes on in the next case, whose name '${sourceName(d.name)}' has no value then")
            .at(c.loc);
      }
    }

    final before = <AstNode>[];
    AstNode set(VarAccessNode to, AstNode v) =>
        ExprStmtNode(BinaryOpNode('=', VarAccessNode(to.name)..loc = v.loc, v)..loc = v.loc)..loc = v.loc;
    AstNode done() => before.isEmpty ? sw : (BlockNode([...before, sw])..loc = sw.loc);
    List<CaseLabelNode> labels() => [for (final (ls, _) in cases) ...ls.whereType<CaseLabelNode>()];

    if (isErr) {
      var e = x;
      if (e is! VarAccessNode) {
        final held = _kindLocal(of, 'e', x.loc);
        before.add(set(held, x));
        e = held;
      }
      final name = e.name;
      AstNode err() => VarAccessNode(name)..loc = x.loc;
      final pick = _kindLocal('u32', 'pick', sw.loc);
      final all = labels();
      AstNode chain = set(pick, IntLitNode(0)..loc = sw.loc);
      for (var i = all.length - 1; i >= 0; i--) {
        final type = _typeByName((all[i].expr as VarAccessNode).name);
        chain = IfNode(
            CallNode(_errIsExactly, [err(), IntLitNode(types_[type]!)..loc = all[i].loc])..loc = all[i].loc,
            set(pick, IntLitNode(i + 1)..loc = all[i].loc),
            chain)
          ..loc = all[i].loc;
        all[i].expr = IntLitNode(i + 1)..loc = all[i].loc;
        all[i].named?.initExpr = CallNode(_asFunc(type), [err()])..loc = all[i].loc;
      }
      before.add(chain);
      sw.expr = VarAccessNode(pick.name)..loc = sw.expr.loc;
      return done();
    }

    final named = cases.where((c) => nameOf(c) != null).toList();
    var value = x;
    if (named.isNotEmpty) {
      final whole = _pathText(x);
      for (final c in named) {
        _checkCaseNames(c.$2, nameOf(c)!, x, whole);
      }
      value = _heldKindPath(x, before, set);
    }
    for (final c in named) {
      final d = nameOf(c)!;
      d
        ..initExpr = (AsInterfaceNode(_copyPath(value, d.loc), of, '${d.typeName}')..loc = d.loc)
        ..isLoopItem = true;
    }
    for (final l in labels()) {
      l.expr = IntLitNode(types_[_typeByName((l.expr as VarAccessNode).name)]!)..loc = l.expr.loc;
    }
    sw.expr = _kindCall(value, of);
    return done();
  }

  /// A `continue` in [stmts] that goes to the next case.
  AstNode? _continueIn(List<AstNode> stmts) {
    AstNode? look(AstNode? s) => switch (s) {
          ContinueNode() => s,
          BlockNode() => _continueIn(s.stmts),
          IfNode() => look(s.thenBody) ?? look(s.elseBody),
          _ => null,
        };
    for (final s in stmts) {
      final c = look(s);
      if (c != null) return c;
    }
    return null;
  }

  /// The path [e] for the whole switch: an index in it is worked out once.
  AstNode _heldKindPath(AstNode e, List<AstNode> before, AstNode Function(VarAccessNode, AstNode) set) {
    if (e is VarAccessNode) return e;
    if (e is MemberAccessNode) return MemberAccessNode(_heldKindPath(e.expr, before, set), e.member)..loc = e.loc;
    if (e is ArrayAccessNode) {
      final base = _heldKindPath(e.base, before, set);
      var index = e.index;
      if (index is! IntLitNode) {
        final d = _kindLocal('u32', 'at', e.loc);
        before.add(set(d, index));
        index = VarAccessNode(d.name)..loc = e.loc;
      }
      return ArrayAccessNode(base, index)..loc = e.loc;
    }
    throw CompileError('a case with a name is for a variable, a field or an element of an array; give this value a name '
            'first')
        .at(e.loc);
  }

  String _pathText(AstNode e) => switch (e) {
        VarAccessNode() => e.name,
        MemberAccessNode() => '${_pathText(e.expr)}.${e.member}',
        ArrayAccessNode() =>
          '${_pathText(e.base)}[${e.index is IntLitNode ? (e.index as IntLitNode).val : _pathText(e.index)}]',
        _ => '?',
      };

  /// In [stmts], of the case with the name [d], the value is only borrowed: the
  /// name is not kept, destroyed or returned, and [x] keeps the value (AT-761).
  void _checkCaseNames(List<AstNode> stmts, VarDeclNode d, AstNode x, String whole) {
    final name = d.name, type = sourceName('${d.typeName}');
    bool isName(AstNode? e) => e is VarAccessNode && e.name == name;
    Never borrowed(String what, String? loc) {
      throw CompileError("'${sourceName(name)}' is the case's name for the value of '${sourceName(whole)}', so it can't "
              "be $what${what == 'given another value' || what == 'destroyed' ? '' : "; to take the value, use "
                  "'${sourceName(whole)}.as($type)' in a case without a name"}")
          .at(loc);
    }

    void change(AstNode e, String what, String? loc) {
      if (isName(e)) borrowed(what, loc);
      final t = _pathText(e);
      if (t == whole || whole.startsWith('$t.') || whole.startsWith('$t[')) {
        throw CompileError("'${sourceName(t)}' can't be $what in the case where '${sourceName(name)}' is "
                "${t == whole ? 'its value' : "the value of '${sourceName(whole)}'"}")
            .at(loc);
      }
    }

    void keep(AstNode? e, String? loc) {
      if (e == null) return;
      if (isName(e)) borrowed('kept', loc);
      final from = _asSource(e);
      if (from is VarAccessNode && x is VarAccessNode && from.name == x.name) change(from, 'moved', loc);
    }

    for (final s in stmts) {
      rewriteTree(s, (n) {
        switch (n) {
          case BinaryOpNode(op: '='):
            change(n.left, n.isUnset ? 'emptied' : 'given another value', n.loc);
            if (!n.isUnset) keep(n.right, n.loc);
          case VarDeclNode() when !n.isLoopItem:
            keep(n.initExpr, n.loc);
          case HeapAllocNode():
            for (final a in n.args) {
              keep(a, a.loc);
            }
          case HeapFreeNode():
            change(n.expr, 'destroyed', n.loc);
          case HeapArrayFreeNode():
            change(n.expr, 'destroyed', n.loc);
          case HeapArrayResizeNode():
            change(n.expr, 'resized', n.loc);
          case ReturnNode():
            if (isName(n.expr)) borrowed('returned', n.loc);
          case TupleReturnNode():
            if (n.exprs.any(isName)) borrowed('returned', n.loc);
          case TupleAssignNode():
            for (final t in n.targets) {
              if (t.name != null && t.typeName == null) change(VarAccessNode(t.name!), 'given another value', n.loc);
            }
          default:
        }
        return n;
      });
    }
  }
}
