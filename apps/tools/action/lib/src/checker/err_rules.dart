part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Errors as values: copying, passing and returning them (err_types.dart)
// ------------------------------------------------------------------------------
//
// An error is laid out as a record is, and records are not copied: they are
// passed by address, and `a = b` of two stored in place is an error. [_lowerErrors]
// writes what an error does out in what records can do, before anything else
// looks at the functions, so both compilers and every check see ordinary code:
//
//   * `e = x;` becomes `e.copyFrom(x);`.
//   * A function that returns an error has a parameter more, after its own,
//     for each: where the caller wants it. `Err f(u32 n)` becomes
//     `Err f(u32 n, Err out)`, which returns `out`, and `(u32, Err) g()`
//     becomes `u32 g(Err out)`.
//   * The caller gives it the variable the error is for, when nothing else can
//     see that, and otherwise a hidden variable of its own, to copy from.
//   * An error passed on is not copied, but for one that could change while
//     the callee runs (a global, a field, an element), and a parameter that the
//     callee assigns to is copied there.
//
// An error is made once: no field of one is assigned to (AT-745).

/// The errors a function returns: the place of each among its results, and
/// their types.
class _ErrResults {
  /// Its results as written, one for a function that returns one value.
  final List<TupleElemType> all;
  final bool isTuple;
  _ErrResults(this.all, this.isTuple);
  late final List<int> at = [];
}

extension _ErrRules on Checker {
  bool _isErrType(Object? t, bool isPtr) => !isPtr && _errKinds.contains(cleanName(t));

  _ErrResults? _errorsIn(Object? ret, bool retPtr) {
    final all = ret is List ? ret.cast<TupleElemType>() : [(cleanName(ret), retPtr)];
    final r = _ErrResults(all, ret is List);
    for (var i = 0; i < all.length; i++) {
      if (_isErrType(all[i].$1, all[i].$2)) r.at.add(i);
    }
    return r.at.isEmpty ? null : r;
  }

  void _lowerErrors(List<FuncDeclNode> funcs) {
    for (final f in funcs) {
      _atFunc = f;
      final r = _errorsIn(f.retType, f.retPtr);
      if (r == null) continue;
      _errResults[f.name] = r;
      if (f.name == 'main') {
        throw CompileError("'main' can't return an error: it has nobody to return it to").at(f.loc);
      }
    }
    for (final d in _dataDecls) {
      if (d.initExpr != null && _isErrType(d.typeName, d.isPtr) && d.dimExprs.isEmpty) {
        throw CompileError("'${sourceName(d.name)}': a global starts with no error; give it one when the "
                'program runs')
            .at(d.initExpr!.loc ?? d.loc);
      }
    }
    for (final e in fnTypes.entries) {
      if (_isErrType(e.value.$2, false)) _errFnTypes.add(e.key);
    }
    final saved = Map<String, TypeInfo>.of(types);
    final savedLocals = locals;
    try {
      for (final f in funcs) {
        _atFunc = f;
        if (f.inErrors) continue;
        _withTypesOf(f, saved, () => _ErrLowering(this, f).run());
      }
    } finally {
      types = saved;
      locals = savedLocals;
    }
    // Then the functions themselves: the calls are looked at as written
    for (final f in funcs) {
      _atFunc = f;
      final r = _errResults[f.name];
      if (r == null || f.inErrors) continue;
      final rest = _restOf(r);
      f.asWritten = (f.retType, f.retPtr, [...f.params]);
      for (final i in r.at) {
        f.params.add(Param(r.all[i].$1, false, '$_errOut$i'));
      }
      f.retType = rest.$1;
      f.retPtr = rest.$2;
      final sig = funcSignatures[f.name]!;
      funcSignatures[f.name] = FuncSig(cleanType(f.retType), f.retPtr,
          [...sig.params, for (final i in r.at) ParamSig(r.all[i].$1, false, false)],
          isExtern: sig.isExtern, isVariadic: sig.isVariadic, retRefArray: sig.retRefArray);
    }
    for (final t in _errFnTypes) {
      final (params, ret) = fnTypes[t]!;
      fnTypes[t] = ([...params, ret], ret);
    }
  }

  /// The errors that [e] returns, when it is a call that returns any.
  _ErrResults? _results(AstNode e) {
    if (e is! CallNode) return null;
    final cv = _callValue(e);
    if (cv != null) return _errFnTypes.contains(cv.$2) ? _errorsIn(fnTypes[cv.$2]!.$2, false) : null;
    if (_isVariableInScope(e.name)) {
      final t = typeOf(e.name).name;
      return _errFnTypes.contains(t) ? _errorsIn(fnTypes[t]!.$2, false) : null;
    }
    return _errResults[_calleeOf(e)];
  }

  String _calleeOf(CallNode e) => isMethodCall(e.name) ? _methodCallees[e] ?? '' : e.name;

  /// What a function that returns [r] returns itself: the results that are
  /// not errors, or the first error's place when all are.
  (Object, bool) _restOf(_ErrResults r) {
    final rest = [for (var i = 0; i < r.all.length; i++) if (!r.at.contains(i)) r.all[i]];
    if (rest.isEmpty) return (r.all.first.$1, false);
    if (rest.length == 1) return rest.first;
    return (rest, false);
  }
}

/// Lowers one function.
class _ErrLowering {
  final Checker c;
  final FuncDeclNode f;
  _ErrLowering(this.c, this.f);

  static int _serial = 0;
  final List<VarDeclNode> _hidden = [];

  void run() {
    final body = f.body!;
    _copyAssignedParams();
    _block(body);
    body.stmts.insertAll(0, _hidden);
    f.scopes?.decls.insertAll(0, _hidden);
  }

  bool _isErr(AstNode e) {
    try {
      final (t, isPtr) = c._getExprType(e);
      return c._isErrType(t, isPtr) && c._kindOf(e) != _Kind.array;
    } on CompileError {
      return false;
    }
  }

  String _typeOf(AstNode e) => c.cleanName(c._getExprType(e).$1);

  _ErrResults? _results(AstNode e) => c._results(e);
  String _calleeOf(CallNode e) => c._calleeOf(e);

  /// A new variable of type [type] that the program can't name.
  VarAccessNode _temp(String type, [bool isPtr = false]) {
    final d = VarDeclNode(type, isPtr, 'err${internalNameMark}${900000 + ++_serial}')..loc = f.loc;
    c.types[d.name] = TypeInfo(type, isPtr);
    c.locals[d.name] = 0;
    _hidden.add(d);
    return VarAccessNode(d.name)..loc = f.loc;
  }

  AstNode _stmtOf(AstNode e, AstNode at) => ExprStmtNode(e..loc ??= at.loc)..loc = at.loc;

  // ------------------------------------------------------------- statements

  void _block(BlockNode b) {
    final out = <AstNode>[];
    for (final s in b.stmts) {
      out.addAll(_stmt(s));
    }
    b.stmts
      ..clear()
      ..addAll(out);
  }

  AstNode _one(AstNode s) {
    final out = _stmt(s);
    return out.length == 1 ? out.single : (BlockNode(out)..loc = s.loc);
  }

  List<AstNode> _stmt(AstNode s) {
    try {
      return _stmtInner(s);
    } on CompileError catch (e) {
      throw e.at(s.loc);
    }
  }

  List<AstNode> _stmtInner(AstNode s) {
    switch (s) {
      case BlockNode():
        final d = s.defer;
        if (d != null && d.onError && s.deferExit == null) {
          final r = c._errResults[f.name];
          if (r == null || r.at.last != r.all.length - 1) throw CompileError(_noErrorToTest);
        }
        final first = s.stmts.firstOrNull;
        if ((first is ReturnNode && first.holds || first is TupleReturnNode && first.holds) &&
            s.stmts.any(_isOnError)) {
          _returnWithErrors(s);
        } else {
          _block(s);
        }
      case IfNode():
        s.cond = _expr(s.cond);
        s.thenBody = _one(s.thenBody);
        if (s.elseBody != null) s.elseBody = _one(s.elseBody!);
      case WhileNode():
        s.cond = _expr(s.cond);
        s.body = _one(s.body);
      case ForRangeNode():
        s.startExpr = _expr(s.startExpr);
        s.endExpr = _expr(s.endExpr);
        if (s.stepExpr != null) s.stepExpr = _expr(s.stepExpr!);
        s.body = _one(s.body);
      case SwitchNode():
        if (s.expr is MemberAccessNode && (s.expr as MemberAccessNode).member == 'kind' &&
            _isErr((s.expr as MemberAccessNode).expr)) {
          throw CompileError("a switch on the kind of an error is not there yet: use "
              "'if (e.kind == ...)', or e.is(...) for a kind and all that embed it");
        }
        s.expr = _expr(s.expr);
        s.body = _one(s.body);
      case VarDeclNode():
        return _decl(s);
      case ExprStmtNode():
        return _exprStmt(s);
      case TupleAssignNode():
        return _tupleAssign(s);
      case ReturnNode():
        return _return(s, s.expr == null ? null : [s.expr!]);
      case TupleReturnNode():
        return _return(s, s.exprs);
      default:
        return [_expr(s)];
    }
    return [s];
  }

  List<AstNode> _decl(VarDeclNode d) {
    if (d.isConst || !c._isErrType(d.typeName, d.isPtr) || d.dimExprs.isNotEmpty) {
      if (d.initExpr != null) d.initExpr = _expr(d.initExpr!);
      return [d];
    }
    final shown = sourceName(d.name);
    if (d.isRefDecl || d.isRefArray) {
      throw CompileError("'$shown': an error is a plain value, copied when it is given to a variable; "
          "leave out 'ref'");
    }
    final v = d.initExpr;
    if (v == null) return [d];
    d.initExpr = null;
    return [d, ..._assign(VarAccessNode(d.name)..loc = d.loc, v, "'$shown'")];
  }

  List<AstNode> _exprStmt(ExprStmtNode s) {
    final e = s.expr;
    if (e is BinaryOpNode && e.op == '=') {
      _rejectFieldChange(e.left);
      if (_isErr(e.left)) return _assign(_expr(e.left), e.right, "'${c._exprText(e.left)}'");
    }
    final r = _results(e);
    if (r != null) {
      final call = e as CallNode;
      if (!s.drops) {
        final what = r.isTuple ? '${r.all.length} values, one of them an error' : 'an error';
        throw CompileError("${c._calledName(call)} returns $what, which is dropped here: "
            "test it, or write '_ = ...;' to drop it on purpose");
      }
      _args(call);
      call.args.addAll([for (final i in r.at) _temp(r.all[i].$1)]);
      return [s];
    }
    s.expr = _expr(e);
    return [s];
  }

  /// `to = v;`
  List<AstNode> _assign(AstNode to, AstNode v, String what) {
    _checkGiven(v, _typeOf(to), what);
    if (v is CallNode) {
      if (v.name == _errNone) {
        // Only the word for the kind says that there is no error
        return [_stmtOf(BinaryOpNode('=', _kindWord(to), IntLitNode(0)..loc = v.loc), v)];
      }
      final r = _results(v);
      if (r != null) {
        _args(v);
        if (_onlyHere(to, v.args)) {
          v.args.add(to);
          return [_stmtOf(v, v)];
        }
        v.args.add(_temp(r.all.first.$1));
        return [_stmtOf(CallNode(copyFromName, [to, v]), v)];
      }
    }
    return [_stmtOf(CallNode(copyFromName, [to, _expr(v)]), v)];
  }

  AstNode _kindWord(AstNode e) => MemberAccessNode(e, _errKindField)..loc = e.loc;

  /// [v] is an error that a [type] can hold: an Err holds every kind.
  void _checkGiven(AstNode v, String type, String what) {
    if (v is HeapAllocNode && _isErrName(v.typeName)) _rejectCreate(v);
    if (!_isErr(v)) {
      final zero = v is IntLitNode && v.val == 0 ? '; no error is written Err.none' : '';
      throw CompileError('$what is ${_a(type)}, not the ${c._kindWords(c._kindOf(v), v)}$zero');
    }
    final from = _typeOf(v);
    if (type == _errType || type == from) return;
    if (from == _errType) {
      throw CompileError("$what is ${_a(type)}, and an Err may be of another kind: use e.as(${sourceName(type)}), "
          'after e.is(${sourceName(type)})');
    }
    throw CompileError('$what is ${_a(type)}, not ${_a(from)}');
  }

  String _a(String type) => type == _errType ? 'an Err' : "a '${sourceName(type)}'";

  /// No other code can see the local variable [to], and [args] don't use it:
  /// a callee may put its error straight into it.
  bool _onlyHere(AstNode to, List<AstNode> args) {
    if (to is! VarAccessNode) return false;
    final name = to.name;
    if (!name.startsWith(_errOut) && (!c.locals.containsKey(name) || f.params.any((p) => p.name == name))) {
      return false;
    }
    var used = false;
    for (final a in args) {
      rewriteTree(a, (n) {
        if (n is VarAccessNode && n.name == name) used = true;
        return n;
      });
    }
    return !used;
  }

  List<AstNode> _tupleAssign(TupleAssignNode s) {
    final call = s.expr;
    final r = _results(call);
    if (r == null) {
      if (call is CallNode && chanOps[call] == null) _args(call);
      return [s];
    }
    c._checkTupleAssign(s);
    call as CallNode;
    _args(call);
    final before = <AstNode>[], after = <AstNode>[];
    VarDeclNode? declOf(TupleTarget t) =>
        t.typeName == null ? null : s.targetDecls.firstWhere((d) => d.name == t.name);
    final outs = <AstNode>[];
    for (final i in r.at) {
      final t = s.targets[i];
      final type = r.all[i].$1;
      if (t.isWildcard) {
        outs.add(_temp(type));
        continue;
      }
      final to = VarAccessNode(t.name!)..loc = s.loc;
      final d = declOf(t);
      if (d != null) before.add(d);
      if (d != null || _onlyHere(to, [...call.args, ...outs])) {
        outs.add(to);
      } else {
        final own = _temp(type);
        outs.add(own);
        after.add(_stmtOf(CallNode(copyFromName, [to, own]), s));
      }
    }
    call.args.addAll(outs);
    final rest = [for (var i = 0; i < s.targets.length; i++) if (!r.at.contains(i)) s.targets[i]];
    final AstNode main;
    if (rest.isEmpty || rest.length == 1 && rest.single.isWildcard) {
      main = _stmtOf(call, s);
    } else if (rest.length == 1) {
      final d = declOf(rest.single);
      main = d != null
          ? (d..initExpr = call)
          : _stmtOf(BinaryOpNode('=', VarAccessNode(rest.single.name!)..loc = s.loc, call), s);
    } else {
      main = TupleAssignNode(rest, call)
        ..loc = s.loc
        ..targetDecls = [for (final d in s.targetDecls) if (rest.any((t) => t.name == d.name)) d];
    }
    return [...before, main, ...after];
  }

  List<AstNode> _return(AstNode s, List<AstNode>? values) {
    final r = c._errResults[f.name];
    if (r == null || values == null) {
      if (s is ReturnNode && s.expr != null) {
        if (_isErr(s.expr!)) {
          throw CompileError('${c._shownFunc(f.name)} does not return an error');
        }
        s.expr = _expr(s.expr!);
      } else if (s is TupleReturnNode) {
        for (var i = 0; i < s.exprs.length; i++) {
          s.exprs[i] = _expr(s.exprs[i]);
        }
      } else if (r != null && s is ReturnNode && !s.held) {
        throw CompileError("${c._shownFunc(f.name)} returns ${r.isTuple ? '${r.all.length} values' : _a(r.all.first.$1)}, "
            "and this 'return' gives none");
      }
      return [s];
    }
    if (values.length != r.all.length || (s is TupleReturnNode) != r.isTuple) {
      throw CompileError("${c._shownFunc(f.name)} returns ${r.all.length} value${r.all.length == 1 ? '' : 's'}, "
          "and this 'return' gives ${values.length}");
    }
    final before = <AstNode>[];
    final rest = <AstNode>[for (var i = 0; i < values.length; i++) if (!r.at.contains(i)) values[i]];
    final errs = [for (final i in r.at) values[i]];
    // The values are worked out in the order written (AT-739): the others are
    // kept while an error is worked out that could change them
    if (!rest.every(_isFixed) && !errs.every(_isFixed)) {
      var k = 0;
      for (var i = 0; i < values.length; i++) {
        if (r.at.contains(i)) {
          before.addAll(_give(i, r, values[i]));
          continue;
        }
        if (!_isFixed(values[i])) {
          final (type, isPtr) = r.all[i];
          final (own, d) = _keep(type, isPtr, _expr(values[i]));
          before.add(d);
          rest[k] = own;
        }
        k++;
      }
    } else {
      for (final i in r.at) {
        before.addAll(_give(i, r, values[i]));
      }
    }
    for (var i = 0; i < rest.length; i++) {
      rest[i] = _expr(rest[i]);
    }
    final holds = s is ReturnNode ? s.holds : (s as TupleReturnNode).holds;
    final AstNode last = rest.length > 1
        ? (TupleReturnNode(rest)..holds = holds)
        : (ReturnNode(rest.isEmpty ? VarAccessNode('$_errOut${r.at.first}') : rest.single)..holds = holds);
    return [...before, last..loc = s.loc];
  }

  static bool _isOnError(AstNode s) => s is BlockNode && (s.defer?.onError ?? false);

  /// A `return` with `onerror` code to run after it, as the parser leaves it:
  /// the return that holds its values, the copies of the deferred code, and
  /// the return that ends it. The code runs when the error returned is one:
  /// known here for `Err.none` and `Kind.make(...)`, and else tested.
  void _returnWithErrors(BlockNode b) {
    final leave = b.stmts.first;
    final r = c._errResults[f.name]!;
    final values = leave is TupleReturnNode ? leave.exprs : [(leave as ReturnNode).expr!];
    if (values.length != r.all.length) {
      _block(b); // which reports it
      return;
    }
    final err = values.last;
    bool? failed;
    if (err is CallNode) {
      if (err.name == _errNone) failed = false;
      if (err.name.startsWith(errorFuncMark) && err.name.contains('.make$internalNameMark')) failed = true;
    }
    // A reference that is returned and that `onerror` code uses: it is read
    // after that code, so the caller gets it empty when it was destroyed
    final late_ = <String>{};
    if (failed != false) {
      final used = <String>{};
      for (final s in b.stmts.where(_isOnError)) {
        rewriteTree(s, (n) {
          if (n is VarAccessNode) used.add(n.name);
          return n;
        });
      }
      for (var i = 0; i < values.length; i++) {
        final v = values[i];
        final (type, isPtr) = r.all[i];
        if (r.at.contains(i) || v is! VarAccessNode || c.globals.contains(v.name)) continue;
        if (isPtr || c._isRecordTypeName(type) || c.cleanName(type) == 'string') late_.add(v.name);
      }
      if (!late_.any(used.contains)) late_.clear();
    }
    final List<AstNode> begin;
    AstNode end = b.stmts.last;
    if (late_.isEmpty) {
      begin = _stmt(leave);
    } else {
      for (final s in b.stmts.whereType<BlockNode>()) {
        if (s.defer != null && !s.defer!.onError) c._checkNotReturned(f, leave, s);
      }
      begin = [];
      for (var i = 0; i < values.length; i++) {
        final v = values[i];
        if (r.at.contains(i)) {
          begin.addAll(_give(i, r, v));
        } else if (!(v is VarAccessNode && late_.contains(v.name)) && c._tryConst(v) == null) {
          final (type, isPtr) = r.all[i];
          final (own, d) = _keep(type, isPtr, _expr(v));
          begin.add(d);
          values[i] = own;
        }
      }
      final rest = [for (var i = 0; i < values.length; i++) if (!r.at.contains(i)) values[i]];
      end = (rest.length == 1 ? ReturnNode(rest.single) : TupleReturnNode(rest))..loc = leave.loc;
    }
    final out = [...begin];
    BlockNode? tested; // what the last test of the error runs
    for (final s in b.stmts.sublist(1, b.stmts.length - 1)) {
      if (!_isOnError(s) || failed == true) {
        out.add(_one(s));
        tested = null;
      } else if (failed == null) {
        if (tested == null) {
          tested = BlockNode([])..loc = s.loc;
          final kind = _kindWord(VarAccessNode('$_errOut${r.at.last}')..loc = s.loc);
          out.add(IfNode(ExistsNode(kind)..loc = s.loc, tested)..loc = s.loc);
        }
        tested.stmts.add(_one(s));
      }
    }
    b.stmts
      ..clear()
      ..addAll([...out, end]);
  }

  /// A hidden variable declared where it gets the value [v].
  (VarAccessNode, VarDeclNode) _keep(String type, bool isPtr, AstNode v) {
    final own = _temp(type, isPtr);
    final d = _hidden.removeLast()..initExpr = v;
    f.scopes?.decls.insert(0, d);
    return (own, d);
  }

  List<AstNode> _give(int i, _ErrResults r, AstNode v) {
    final name = '$_errOut$i';
    c.types[name] = TypeInfo(r.all[i].$1, false);
    c.locals[name] = 0;
    return _assign(VarAccessNode(name)..loc = v.loc, v,
        r.isTuple ? 'result ${i + 1} of ${c._shownFunc(f.name)}' : 'the result of ${c._shownFunc(f.name)}');
  }

  /// Working [e] out changes nothing, and nothing else changes it: a constant
  /// or a local variable, or an error made of such.
  bool _isFixed(AstNode e) {
    if (e is IntLitNode || e is StringLitNode || e is FloatLitNode) return true;
    if (e is VarAccessNode) return !c.globals.contains(e.name) && !c.boundAddrs.containsKey(e.name);
    if (e is UnaryOpNode) return _isFixed(e.operand);
    if (e is CallNode) {
      final made = e.name == _errNone || e.name.contains('.make$internalNameMark');
      return made && e.args.every(_isFixed);
    }
    return c._tryConst(e) != null;
  }

  // ------------------------------------------------------------ expressions

  /// Lowers the calls inside [e]; a call that returns an error gives the
  /// address of a variable of ours.
  AstNode _expr(AstNode e) => rewriteTree(e, (n) {
        try {
          return _node(n);
        } on CompileError catch (x) {
          throw x.at(n.loc);
        }
      });

  void _args(CallNode call) {
    for (var i = 0; i < call.args.length; i++) {
      call.args[i] = _expr(call.args[i]);
    }
    _passErrors(call);
  }

  AstNode _node(AstNode n) {
    if (n is CallNode) {
      final r = _results(n);
      _passErrors(n);
      // e.failed() and e.ok() look at one word
      if (_calleeOf(n) case final f when f == '$_errType.failed' || f == '$_errType.ok') {
        if (n.args.single is! CallNode) {
          final there = ExistsNode(_kindWord(n.args.single))..loc = n.loc;
          return f == '$_errType.failed' ? there : (UnaryOpNode('!', there)..loc = n.loc);
        }
      }
      if (r == null) return n;
      if (r.isTuple) {
        final names = [for (var i = 0; i < r.all.length; i++) i < 2 ? 'ab'[i] : '_'].join(', ');
        throw CompileError('${c._calledName(n)} returns ${r.all.length} values, which only ($names) = ... takes');
      }
      n.args.add(_temp(r.all.first.$1));
    } else if (n is BinaryOpNode && n.op == '=') {
      _rejectFieldChange(n.left);
      if (_isErr(n.left)) throw CompileError('an error is given to a variable in a statement of its own');
    } else if (n is BinaryOpNode && (n.op == '==' || n.op == '!=') && (_isErr(n.left) || _isErr(n.right))) {
      throw CompileError("errors are not compared with '${n.op}': use e.failed(), e.is(...) or e.kind == ...");
    } else if (n is CompoundAssignNode) {
      _rejectFieldChange(n.lhs);
    } else if (n is MemberAccessNode && n.member == 'kind' && _isErr(n.expr)) {
      throw CompileError("the kind of an error is only compared with a kind, as in e.kind == ParseErr");
    } else if (n is HeapAllocNode) {
      if (_isErrName(n.typeName)) _rejectCreate(n);
      for (final a in n.args) {
        if (_isErr(a)) {
          throw CompileError("give the field its error after ${sourceName(c.cleanName(n.typeName))}.create(...), "
              'as in x.field = ...;');
        }
      }
    }
    return n;
  }

  Never _rejectCreate(HeapAllocNode n) {
    final k = sourceName(c.cleanName(n.typeName));
    throw CompileError('an error is a plain value, not made with create(): '
        '${k == _errType ? "write 'Err e;', or make one with its kind, as in ParseErr.make(line: 3)" : 'write $k.make(...)'}');
  }

  bool _isErrName(Object? t) => c._errKinds.contains(c.cleanName(t));

  /// The arguments of [call] that are errors.
  void _passErrors(CallNode call) {
    if (call.name == copyFromName || chanOps[call] != null) return;
    final cv = c._callValue(call);
    final List<String?> params;
    var skip = 0;
    if (cv != null) {
      params = c.fnTypes[cv.$2]?.$1 ?? const [];
      skip = call.args.length - cv.$3.length;
    } else if (c._isVariableInScope(call.name)) {
      params = c.fnTypes[c.typeOf(call.name).name]?.$1 ?? const [];
    } else {
      final name = _calleeOf(call);
      if (isMethodCall(call.name) && _isErr(call.args.first)) {
        final m = methodOfCall(call.name);
        if ((m == 'is' || m == 'as') && call.args.length == 2) {
          throw CompileError("'${c._exprText(call.args[1])}' is not a kind of error");
        }
        if (m == 'make') throw CompileError('make(...) is called on a kind of error, as in ParseErr.make(line: 3)');
      }
      params = [for (final p in c.funcSignatures[name]?.params ?? const <ParamSig>[]) p.isPtr || p.isOpen ? null : p.type];
      // A method's `this` is only looked at
      if (isMethodCall(call.name)) skip = 1;
    }
    final offset = cv != null ? skip : 0;
    for (var i = skip; i < call.args.length && i - offset < params.length; i++) {
      final want = params[i - offset];
      final a = call.args[i];
      if (want == null || !c._errKinds.contains(want)) {
        if (want != null && _isErr(a)) {
          throw CompileError("argument ${i + 1 - skip} of ${c._calledName(call)} is ${_other(want)}, not an error");
        }
        continue;
      }
      _checkGiven(a, want, 'argument ${i + 1 - skip} of ${c._calledName(call)}');
      final local = a is VarAccessNode && !c.globals.contains(a.name);
      if (a is CallNode || local || call.name.startsWith('__err')) continue;
      call.args[i] = CallNode(_errCopy, [a, _temp(_typeOf(a))])..loc = a.loc;
    }
  }

  String _other(String type) => c.structs.containsKey(type) ? "a '${sourceName(type)}'" : 'a ${sourceName(type)}';

  void _rejectFieldChange(AstNode target) {
    var t = target;
    while (t is MemberAccessNode || t is ArrayAccessNode) {
      t = t is MemberAccessNode ? t.expr : (t as ArrayAccessNode).base;
      if (_isErr(t)) {
        throw CompileError("the fields of an error can't be changed: make a new one, as in "
            'e = ParseErr.make(line: 3);');
      }
    }
  }

  // ------------------------------------------------------------- parameters

  /// A parameter that is an error, and that the function gives another value,
  /// is copied into a variable of its own first: the caller's stays as it is.
  void _copyAssignedParams() {
    final given = <String>{};
    rewriteTree(f.body!, (n) {
      if (n is BinaryOpNode && n.op == '=' && n.left is VarAccessNode) given.add((n.left as VarAccessNode).name);
      if (n is TupleAssignNode) given.addAll([for (final t in n.targets) if (t.name != null) t.name!]);
      return n;
    });
    for (final p in f.params) {
      if (p.isOpenArr || !c._isErrType(p.type, p.isPtr) || !given.contains(p.name)) continue;
      if (p.name == 'this') continue;
      final own = _temp(p.type);
      rewriteTree(f.body!, (n) {
        if (n is VarAccessNode && n is! LambdaNode && n.name == p.name) n.name = own.name;
        if (n is TupleAssignNode) {
          for (final t in n.targets) {
            if (t.name == p.name) t.name = own.name;
          }
        }
        return n;
      });
      f.body!.stmts.insert(0, _stmtOf(CallNode(copyFromName, [own, VarAccessNode(p.name)..loc = p.loc]), f));
    }
  }
}
