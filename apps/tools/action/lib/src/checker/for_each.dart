part of '../compiler.dart';

// Loops over containers (AT-754 to AT-757; road_to_action_tools.md, 4.4; the
// guide's 3.20)
// ------------------------------------------------------------------------------
//
//   for (T x : a) { ... }               for (u32 i, T x : a) { ... }
//   for (V v : table) { ... }           for (K k, V v : table) { ... }
//
// Once the types of a function's variables are known, each loop becomes one
// that the rest of the compiler has. Over an array, a string or a slice, a
// range loop over its indexes, whose body starts with `T x = a[i];`. Over a
// type, a `while` over the places that its methods give:
//
//   (P at, bool ok) = table.iterBegin();
//   while (ok) {
//       V v = table.iterValue(at);
//       ...                              // `continue` goes to the next place too
//       (at, ok) = table.iterNext(at);
//   }
//
// An item that is a value of a user-defined type is a reference to the one in
// the container. One that is stored in place, in an array, has no reference
// of its own in Action, so where the body does more than read a field, call a
// method or pass it on, `x` is `a[i]` again, with the rules of that; and an
// item that is a string stored in place is `a[i]` everywhere.

/// The names of the methods that `for` calls (AT-755).
const _iterBegin = 'iterBegin', _iterNext = 'iterNext', _iterValue = 'iterValue', _iterKey = 'iterKey';

extension _ForEach on Checker {
  /// Turns every loop over a container in [f] into loops over a range or
  /// with a condition. The types of its parameters and locals are in [types].
  void _lowerForEach(FuncDeclNode f) {
    rewriteTree(f.body!, (n) {
      if (n is! ForEachNode) return n;
      try {
        return _lowerLoop(n);
      } on CompileError catch (e) {
        throw e.at(n.loc);
      }
    });
  }

  AstNode _lowerLoop(ForEachNode n) {
    _checkLoopNames(n);
    final holds = <AstNode>[];
    var over = n.over;
    AstNode? from, to;
    if (over is SliceNode) {
      from = over.startExpr;
      to = over.endExpr;
      over = over.base;
    }
    over = _heldPath(n, over, holds);
    if (over is VarAccessNode && !_isVariableInScope(over.name) && !types.containsKey(over.name)) {
      throw CompileError("undefined identifier '${sourceName(over.name)}'").at(n.over.loc);
    }
    final kind = _kindOf(over);
    final AstNode loop;
    if (kind == _Kind.array || kind == _Kind.string) {
      loop = _overArray(n, over, kind, from, to, holds);
    } else if ((kind == _Kind.reference || kind == _Kind.record) && n.over is! SliceNode) {
      loop = _overType(n, over, holds);
    } else {
      throw CompileError("a for loop walks an array, a string or a type with '$_iterBegin()', not the "
              '${_kindWords(kind, over)}')
          .at(n.over.loc);
    }
    if (holds.isEmpty) {
      n.scope?.opener = loop;
      return loop..loc = n.loc;
    }
    final block = BlockNode([...holds, loop..loc = n.loc])..loc = n.loc;
    n.scope?.opener = block;
    return block;
  }

  /// A local that the loop has for itself.
  VarDeclNode _loopLocal(ForEachNode n, String type, String what, [AstNode? value]) {
    final d = VarDeclNode(type, false, '${n.value.name}~$what', value)
      ..nested = true
      ..loc = n.loc;
    _haveLocal(n, d);
    return d;
  }

  void _haveLocal(ForEachNode n, VarDeclNode d) {
    types[d.name] = TypeInfo(d.typeName, d.isPtr, false, d.isRefArray);
    locals[d.name] = 0;
    n.scope?.decls.add(d);
  }

  /// [e], a variable, field or element, to be used on every pass: an index in
  /// it that isn't a number is worked out once, before the loop.
  AstNode _heldPath(ForEachNode n, AstNode e, List<AstNode> holds) {
    if (e is VarAccessNode) return e;
    if (e is MemberAccessNode) return MemberAccessNode(_heldPath(n, e.expr, holds), e.member)..loc = e.loc;
    if (e is ArrayAccessNode) {
      final base = _heldPath(n, e.base, holds);
      var index = e.index;
      if (index is! IntLitNode) {
        final d = _loopLocal(n, 'u32', 'in${holds.length}', index);
        holds.add(d);
        index = VarAccessNode(d.name);
      }
      return ArrayAccessNode(base, index)..loc = e.loc;
    }
    throw CompileError('a for loop walks a variable, a field or an element of an array; give this value a name '
            'first')
        .at(e.loc ?? n.over.loc);
  }

  /// Another node for the same variable, field or element.
  AstNode _copyPath(AstNode e, String? loc) => switch (e) {
        VarAccessNode() => VarAccessNode(e.name)..loc = loc,
        MemberAccessNode() => MemberAccessNode(_copyPath(e.expr, loc), e.member)..loc = loc,
        ArrayAccessNode() => ArrayAccessNode(_copyPath(e.base, loc), _copyPath(e.index, loc))..loc = loc,
        IntLitNode() => IntLitNode(e.val, e.big)..loc = loc,
        _ => throw StateError('not a path'),
      };

  // ----------------------------------------------------------------- arrays

  AstNode _overArray(ForEachNode n, AstNode over, _Kind kind, AstNode? from, AstNode? to, List<AstNode> holds) {
    final value = n.value, key = n.key;
    if (from != null && from is! IntLitNode) {
      final d = _loopLocal(n, 'u32', 'from', from);
      holds.add(d);
      from = VarAccessNode(d.name);
    }
    // The index has the key's name where it can
    final keyIsIndex = key != null && from == null && key.typeName == 'u32' && !key.isPtr;
    final index = keyIsIndex ? key.name : '${value.name}~at';
    AstNode item(String? loc) =>
        ArrayAccessNode(_copyPath(over, loc), VarAccessNode(index)..loc = loc)..loc = loc;

    if (!keyIsIndex) {
      types[index] = const TypeInfo('u32', false);
      locals[index] = 0;
    }
    final first = item(n.over.loc);
    final itemKind = kind == _Kind.string ? _Kind.scalar : _kindOf(first);
    if (itemKind == _Kind.array) {
      throw CompileError("'${sourceName(_exprText(over))}' has rows: walk one of them, as in "
              "'for (... : ${sourceName(_exprText(over))}[row])'")
          .at(n.over.loc);
    }
    final itemType = kind == _Kind.string ? 'u8' : cleanName(_getExprType(first).$1);
    _checkItemType(value, itemKind, itemType, over, n.over.loc);
    final body = <AstNode>[];
    final inPlace = itemKind != _Kind.scalar && itemKind != _Kind.function && !_isRefElement(first);
    if (key != null && !keyIsIndex) {
      final AstNode at = VarAccessNode(index);
      key.initExpr = from == null ? at : BinaryOpNode('-', at, _copyPath(from, n.loc));
      _checkKeyNumber(key);
      body.add(key);
    }
    if (inPlace && itemKind == _Kind.string) {
      _useItem(n.body, value.name, item, everywhere: true);
      n.scope?.decls.remove(value);
    } else {
      if (inPlace) _useItem(n.body, value.name, item, everywhere: false);
      value.initExpr = first;
      value.isLoopItem = inPlace;
      value.mustExist = !inPlace && _holdsReference(itemKind) && !_asksExists(n.body, value.name);
      body.add(value);
    }
    final loop = ForRangeNode('u32', index, from ?? IntLitNode(0),
        to ?? (MemberAccessNode(_copyPath(over, n.over.loc), 'len')..loc = n.over.loc),
        BlockNode([...body, n.body])..loc = n.body.loc ?? n.loc)
      ..loc = n.loc
      ..walks = value.name
      ..itemDecl = value;
    if (keyIsIndex) {
      n.scope?.decls.remove(key);
    } else {
      loop.loopVar.loc = n.loc;
    }
    types[loop.loopEnd.name] = const TypeInfo('u32', false);
    locals[loop.loopEnd.name] = 0;
    n.scope?.decls.addAll([loop.loopVar, loop.loopEnd]);
    return loop;
  }

  static bool _holdsReference(_Kind k) => k == _Kind.reference || k == _Kind.record || k == _Kind.string;

  void _checkKeyNumber(VarDeclNode key) {
    if (!_intTypes.contains(key.typeName) || key.typeName == 'bool' || key.enumName != null) {
      throw CompileError("'${sourceName(key.name)}' is the index of the item, a number: 'u32 ${sourceName(key.name)}'")
          .at(key.loc);
    }
  }

  /// The variable for the items has their type.
  void _checkItemType(VarDeclNode value, _Kind kind, String type, AstNode over, String? loc) {
    final want = cleanName(value.typeName);
    bool isRecord(String t) => structs.containsKey(t);
    final ok = isRecord(type) || isRecord(want)
        ? isRecord(type) && isRecord(want)
        : (type == 'string') == (want == 'string');
    if (ok) return;
    throw CompileError("the items of '${sourceName(_exprText(over))}' are "
            "${type == 'string' ? 'strings' : "of type '${sourceName(type)}'"}, not '${sourceName(want)}'")
        .at(value.loc ?? loc);
  }

  /// In [body], the variable [name] for an item stored in place, as the
  /// element it is: [everywhere], or where it is not only looked into.
  void _useItem(AstNode body, String name, AstNode Function(String? loc) item, {required bool everywhere}) {
    final looked = Set<AstNode>.identity();
    if (!everywhere) {
      rewriteTree(body, (n) {
        if (n is MemberAccessNode) looked.add(n.expr);
        if (n is CallNode) looked.addAll(n.args);
        if (n is BinaryOpNode && n.op != '=') looked.addAll([n.left, n.right]);
        return n;
      });
    }
    rewriteTree(body, (n) => n is VarAccessNode && n.name == name && !looked.contains(n) ? item(n.loc) : n);
  }

  /// Whether [body] tests if the item [name] exists: then it may be empty.
  bool _asksExists(AstNode body, String name) {
    var found = false;
    rewriteTree(body, (n) {
      final e = n is ExistsNode ? n.expr : null;
      if (e is VarAccessNode && e.name == name) found = true;
      return n;
    });
    return found;
  }

  // ------------------------------------------------------------------ types

  AstNode _overType(ForEachNode n, AstNode over, List<AstNode> holds) {
    final type = cleanName(_getExprType(over).$1);
    final value = n.value, key = n.key;
    final shown = sourceName(type);
    FuncSig? sigOf(String method) {
      final (declType, versions) = _methodVersions(type, method);
      if (versions.isEmpty) return null;
      if (versions.length > 1 || _staticFuncs.contains(versions.first)) {
        throw CompileError("'${sourceName(methodFuncName(declType!, method))}' is a method with one version, for a "
                'for loop to walk with')
            .at(n.over.loc);
      }
      return funcSignatures[versions.first];
    }

    final begin = sigOf(_iterBegin), next = sigOf(_iterNext), item = sigOf(_iterValue);
    if (begin == null || next == null || item == null) {
      final missing = begin == null ? _iterBegin : next == null ? _iterNext : _iterValue;
      throw CompileError("a for loop can't walk a '$shown': it has no '$missing' method; a type that can be walked "
              "has '$_iterBegin', '$_iterNext' and '$_iterValue'")
          .at(n.over.loc);
    }
    final places = begin.retType;
    if (places is! List ||
        places.length != 2 ||
        cleanName((places[1] as TupleElemType).$1) != 'bool' ||
        (places[1] as TupleElemType).$2) {
      throw CompileError("'$shown.$_iterBegin()' gives the first place and whether there is an item there, such as "
              "'(u32, bool) $shown.$_iterBegin()'")
          .at(n.over.loc);
    }
    final (placeType, placeIsPtr) = places[0] as TupleElemType;
    final place = '${sourceName(cleanName(placeType))}${placeIsPtr ? '[]' : ''}';
    bool takesPlace(FuncSig s) =>
        s.params.length == 2 && cleanName(s.params[1].type ?? '') == cleanName(placeType);
    if ('${next.retType}' != '$places' || !takesPlace(next)) {
      throw CompileError("'$shown.$_iterNext()' takes a place and gives the next one, as '$_iterBegin()' does: "
              "'($place, bool) $shown.$_iterNext($place at)'")
          .at(n.over.loc);
    }
    if (!takesPlace(item) || item.retType is List || cleanName(item.retType) == 'void') {
      throw CompileError("'$shown.$_iterValue()' takes a place and gives the item there: "
              "'T $shown.$_iterValue($place at)'")
          .at(n.over.loc);
    }
    final keySig = key == null ? null : sigOf(_iterKey);
    if (key != null && keySig == null) {
      throw CompileError("a '$shown' has no '$_iterKey' method, so a for loop over it has one variable").at(key.loc);
    }
    if (keySig != null && (!takesPlace(keySig) || keySig.retType is List || cleanName(keySig.retType) == 'void')) {
      throw CompileError("'$shown.$_iterKey()' takes a place and gives the key there: "
              "'K $shown.$_iterKey($place at)'")
          .at(n.over.loc);
    }

    final at = '${value.name}~at', more = '${value.name}~ok';
    CallNode call(String method, String? loc, [bool withPlace = true]) =>
        CallNode(methodCallName(method), [_copyPath(over, loc), if (withPlace) VarAccessNode(at)..loc = loc])..loc = loc;
    final start = TupleAssignNode([
      TupleTarget(name: at, typeName: cleanName(placeType), isPtr: placeIsPtr),
      TupleTarget(name: more, typeName: 'bool'),
    ], call(_iterBegin, n.over.loc, false))
      ..loc = n.loc;
    for (final d in start.targetDecls) {
      _haveLocal(n, d..nested = true);
    }
    AstNode step() => TupleAssignNode([TupleTarget(name: at), TupleTarget(name: more)], call(_iterNext, n.over.loc))
      ..loc = n.loc;
    void fill(VarDeclNode d, String method, FuncSig sig) {
      final t = cleanName(sig.retType);
      final kind = t == 'string' ? _Kind.string : structs.containsKey(t) ? _Kind.reference : _Kind.scalar;
      _checkItemType(d, kind, t, over, n.over.loc);
      d
        ..initExpr = call(method, n.over.loc)
        ..isLoopItem = false
        ..mustExist = _holdsReference(kind) && !_asksExists(n.body, d.name);
    }

    fill(value, _iterValue, item);
    if (key != null) fill(key, _iterKey, keySig!);
    AstNode cond = VarAccessNode(more)..loc = n.over.loc;
    if (placeIsPtr || structs.containsKey(cleanName(placeType))) {
      cond = BinaryOpNode('&&', cond, ExistsNode(VarAccessNode(at)..loc = n.over.loc)..loc = n.over.loc)
        ..loc = n.over.loc;
    }
    final body = _withStep(n.body, step);
    final loop = WhileNode(
        cond,
        BlockNode([if (key != null) key, value, body, if (!_leaves(body)) step()])..loc = n.body.loc ?? n.loc)
      ..loc = n.loc
      ..walks = value.name;
    return BlockNode([start, loop]);
  }

  /// [s], a statement of a loop's body, with [step] before each `continue` of
  /// that loop. (Directly in a `switch`, a `continue` goes to the next case.)
  AstNode _withStep(AstNode s, AstNode Function() step) {
    if (s is ContinueNode) return BlockNode([step(), s])..loc = s.loc;
    if (s is BlockNode) {
      for (var i = 0; i < s.stmts.length; i++) {
        s.stmts[i] = _withStep(s.stmts[i], step);
      }
    } else if (s is IfNode) {
      s.thenBody = _withStep(s.thenBody, step);
      if (s.elseBody != null) s.elseBody = _withStep(s.elseBody!, step);
    }
    return s;
  }

  /// Whether nothing after [s] runs.
  static bool _leaves(AstNode s) =>
      s is BreakNode || s is ContinueNode || s is ReturnNode || s is TupleReturnNode ||
      s is BlockNode && s.stmts.isNotEmpty && _leaves(s.stmts.last) ||
      s is IfNode && s.elseBody != null && _leaves(s.thenBody) && _leaves(s.elseBody!);

  // ------------------------------------------------- what the body can't do

  /// The loop's variables keep the item they are for (AT-756), and the
  /// container is not destroyed, resized or replaced by name (AT-757).
  void _checkLoopNames(ForEachNode n) {
    final container = n.over is SliceNode ? (n.over as SliceNode).base : n.over;
    String textOf(AstNode e) => e is ArrayAccessNode
        ? '${textOf(e.base)}[${e.index is IntLitNode ? (e.index as IntLitNode).val : textOf(e.index)}]'
        : e is MemberAccessNode
            ? '${textOf(e.expr)}.${e.member}'
            : e is VarAccessNode
                ? e.name
                : '?';
    final whole = textOf(container);
    void change(AstNode e, String what, String? loc) {
      final name = e is VarAccessNode ? e.name : null;
      if (name != null && what != 'destroyed' && (name == n.value.name || name == n.key?.name)) {
        final shown = sourceName(name);
        throw CompileError("'$shown' is the loop's name for the ${name == n.value.name ? 'item' : 'key'}, and can't be "
                "given another value${name == n.value.name ? '; to change an item of an array, use its index: '
                    "'for (u32 i, ... : a) a[i] = ...'" : ''}")
            .at(loc ?? e.loc);
      }
      final t = textOf(e);
      if (t == whole || whole.startsWith('$t.') || whole.startsWith('$t[')) {
        throw CompileError("'${sourceName(t)}' can't be $what inside the loop that walks "
                "${t == whole ? 'it' : "'${sourceName(whole)}'"}")
            .at(loc ?? e.loc);
      }
    }

    rewriteTree(n.body, (x) {
      if (x is BinaryOpNode && x.op == '=') {
        change(x.left, x.isUnset ? 'emptied' : 'given another value', x.loc);
      } else if (x is CompoundAssignNode) {
        change(x.lhs, 'given another value', x.loc);
      } else if (x is HeapFreeNode) {
        change(x.expr, 'destroyed', x.loc);
      } else if (x is HeapArrayFreeNode) {
        change(x.expr, 'destroyed', x.loc);
      } else if (x is HeapArrayResizeNode) {
        change(x.expr, 'resized', x.loc);
      } else if (x is TupleAssignNode) {
        for (final t in x.targets) {
          if (t.name != null && t.typeName == null) change(VarAccessNode(t.name!), 'given another value', x.loc);
        }
      }
      return x;
    });
  }
}
