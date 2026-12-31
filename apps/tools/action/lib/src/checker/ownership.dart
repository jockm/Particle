part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Reference flow analysis
// ------------------------------------------------------------------------------
//
// The references held in a function's own variables (its record references,
// array references `T x[]`, heap strings, and its record parameters) are
// followed through every path of the function. At each point a reference is
// known to be valid, empty (unset(), destroyed, or never given a value), or
// moved (assigned to another variable), or it may be any mix of these when
// paths with different outcomes meet. Using a reference that is not
// definitely valid is an error: reading a field or element, `.len`, calling a
// method on it, passing it to a function, destroying or resizing it.
//
// `x.exists()` (also `x.exists() != 0`, `x.exists() == 1`, `x != 0`, and
// their negations) makes `x` valid where the test is true and null where it
// is false. Assigning, returning, comparing or testing a reference only needs
// it not to have been moved.
//
// `create()` and `createArray()` results are valid (allocation failure traps
// at run time). A call returns a valid reference when every `return` of the
// function returns a definitely valid one; otherwise its result may be null.
// References kept in fields, globals and array elements are not followed
// here; a variable given one may be null.
//
// Errors (AT-746): the local variables that hold an `Err` are followed too: no
// error, or one. For a reference and an error, the state that the reference
// has in each of these two cases is kept while it is not the same, so a test
// of the error (`e.failed()`, `e.ok()`, `e.is(...)`) says what the reference
// is. A call gives such a pair for each reference that comes with an error,
// when every `return` of the function that gives no error gives a valid one.

const int _refValid = 1;
const int _refNull = 2;
const int _refMoved = 4;
const int _refMaybeNull = _refValid | _refNull;

const int _errIsNone = 1;
const int _errIsOne = 2;

class _RefFacts extends FlowFacts<_RefFacts> {
  final Map<String, int> states;

  /// The errors followed: [_errIsNone], [_errIsOne], or both when unknown.
  final Map<String, int> errs;

  /// The states of a reference with no error in an error variable, and with
  /// one, where they are not just its state in [states].
  final Map<(String, String), (int, int)> links;
  _RefFacts(this.states, [Map<String, int>? errs, Map<(String, String), (int, int)>? links])
      : errs = errs ?? {},
        links = links ?? {};

  @override
  _RefFacts copy() => _RefFacts(Map.of(states), Map.of(errs), Map.of(links));

  /// The states of [ref] with no error in [err], and with one. 0: that is not
  /// the case here.
  (int, int) link(String ref, String err) => links[(ref, err)] ?? _plain(ref, err);
  (int, int) _plain(String ref, String err) {
    final st = states[ref] ?? _refValid, e = errs[err] ?? 0;
    return (e & _errIsNone != 0 ? st : 0, e & _errIsOne != 0 ? st : 0);
  }

  @override
  _RefFacts join(_RefFacts o) {
    final r = _RefFacts(Map.of(states), Map.of(errs));
    o.states.forEach((k, v) => r.states[k] = (r.states[k] ?? 0) | v);
    o.errs.forEach((k, v) => r.errs[k] = (r.errs[k] ?? 0) | v);
    for (final e in r.errs.keys) {
      for (final x in r.states.keys) {
        final (aNone, aOne) = link(x, e);
        final (bNone, bOne) = o.link(x, e);
        final both = (aNone | bNone, aOne | bOne);
        if (both != r._plain(x, e)) r.links[(x, e)] = both;
      }
    }
    return r;
  }

  @override
  bool sameAs(_RefFacts o) => _same(states, o.states) && _same(errs, o.errs) && _same(links, o.links);

  static bool _same<K, V>(Map<K, V> a, Map<K, V> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// [name] has a new value, whose state is [state].
  _RefFacts withState(String name, int state) {
    final r = copy();
    r.states[name] = state;
    r.links.removeWhere((k, _) => k.$1 == name);
    return r;
  }

  /// [name] is found to be [state], one of those it could have.
  _RefFacts narrowed(String name, int state) {
    final r = copy();
    r.states[name] = state;
    links.forEach((k, v) {
      if (k.$1 == name) r.links[k] = (v.$1 & state, v.$2 & state);
    });
    return r;
  }

  /// The error variable [name] has a new value.
  _RefFacts withErr(String name, int state) {
    final r = copy();
    r.errs[name] = state;
    r.links.removeWhere((k, _) => k.$2 == name);
    return r;
  }

  /// The error in [name] is found to be none, or one; null when it can't be.
  _RefFacts? whenErr(String name, int state) {
    if ((errs[name] ?? 0) & state == 0) return null;
    final found = {
      for (final k in links.keys)
        if (k.$2 == name) k.$1: state == _errIsNone ? links[k]!.$1 : links[k]!.$2
    };
    var r = this;
    for (final e in found.entries) {
      if (e.value != 0) r = r.narrowed(e.key, e.value);
    }
    return r.withErr(name, state);
  }
}

extension _Ownership on Checker {
  /// The field [e] names when it is a reference field (`ref T f` or
  /// `T f[]`), else null.
  FieldInfo? _refField(AstNode e) {
    if (e is! MemberAccessNode) return null;
    final (bt, _) = _getExprType(e.expr);
    final f = structs[cleanName(bt)]?.fields[e.member];
    return (f != null && f.isPtr) ? f : null;
  }

  /// `n.f = rhs` for a reference field: the value must be a reference.
  void _checkRefFieldAssignment(MemberAccessNode target, FieldInfo f, AstNode rhs) {
    final what = target.member == _itemField ? _storedRefName(target)! : "reference field '${target.member}'";
    if (f.isArrayRef) {
      if (rhs is HeapArrayAllocNode && cleanName(rhs.typeName) != cleanName(f.type)) {
        throw CompileError(
            "Array type mismatch: cannot assign '${cleanName(rhs.typeName)}[]' to '${cleanName(f.type)}[]'");
      }
      return;
    }
    if (rhs is VarAccessNode) {
      final rt = typeOf(rhs.name);
      if (_isRecordTypeName(rt.name) &&
          !rt.isRef &&
          !rt.isPtr &&
          !arrayDims.containsKey(rhs.name)) {
        throw CompileError(
            "cannot assign '${rhs.name}', a '${cleanName(rt.name)}' stored on the stack, to $what");
      }
    } else if (rhs is MemberAccessNode || rhs is ArrayAccessNode) {
      final (rt, isPtr) = _getExprType(rhs);
      if (_isRecordTypeName(rt) && !isPtr) {
        throw CompileError(
            "cannot assign a '${cleanName(rt)}' stored inside another type or an array to $what");
      }
    }
  }

  /// True when an element of a tuple result is a reference.
  bool _tupleElemIsReference(TupleElemType e) =>
      e.$2 || _isRecordTypeName(e.$1) || cleanName(e.$1) == 'string';

  /// True when [sig] returns a single reference (record, array or string).
  bool _returnsReference(FuncSig sig) {
    final t = sig.retType;
    if (t is List) return false;
    return sig.retPtr || _isRecordTypeName(t) || cleanName(t) == 'string';
  }

  /// Name of the function a call runs, or null for a call through a
  /// function value.
  String? _calleeName(CallNode call) {
    if (isMethodCall(call.name)) {
      final mName = methodOfCall(call.name);
      final (rcvT, _) = _getExprType(call.args[0]);
      final sName = cleanName(rcvT);
      final (resolved, _) = _resolveMethod(sName, mName);
      return resolved ?? methodFuncName(sName, mName);
    }
    return funcSignatures.containsKey(call.name) ? call.name : null;
  }

  /// Runs the reference flow analysis over every function. Functions
  /// returning references are first summarised (does every `return` give a
  /// valid reference?), starting from "yes" and settling on the answers that
  /// hold together, so recursive functions are handled; then each function
  /// is checked and the first error is reported.
  void _checkReferenceFlow(List<FuncDeclNode> funcs) {
    final bodies = [for (final f in funcs) if (f.body != null) f];
    final summaries = <String, bool>{
      for (final f in bodies)
        if (funcSignatures[f.name] != null && _returnsReference(funcSignatures[f.name]!))
          f.name: true,
      // Each reference of a tuple result, as 'name#index'
      for (final f in bodies)
        if (f.retType is List)
          for (var i = 0; i < (f.retType as List).length; i++)
            if (_tupleElemIsReference((f.retType as List)[i] as TupleElemType))
              '${f.name}#$i': true
    };
    // And whether it is valid when an error returned with it is none:
    // 'name!error' and 'name#index!error', with the error's place
    for (final k in summaries.keys.toList()) {
      final r = _errResults[k.split('#').first];
      if (r != null) summaries.addAll({for (final i in r.at) '$k!$i': true});
    }
    // Each function starts from the globals' types: a parameter of another one
    // may have a global's name
    final saved = Map<String, TypeInfo>.of(types);
    try {
      var changed = true;
      while (changed) {
        changed = false;
        for (final f in bodies) {
          bool of_(String k) => k == f.name || k.startsWith('${f.name}#') || k.startsWith('${f.name}!');
          if (!summaries.entries.any((e) => e.value && of_(e.key))) continue;
          types = Map.of(saved);
          final a = _analyzeReferences(f, summaries);
          if (!a.returnsValid && summaries[f.name] == true) {
            summaries[f.name] = false;
            changed = true;
          }
          for (final k in [for (final i in a.tupleInvalid) '${f.name}#$i', ...a.invalidWithNoError]) {
            if (summaries[k] == true) {
              summaries[k] = false;
              changed = true;
            }
          }
        }
      }
      for (final f in bodies) {
        _atFunc = f;
        types = Map.of(saved);
        final a = _analyzeReferences(f, summaries);
        if (a.errors.isNotEmpty) throw CompileError(a.errors.first);
      }
    } finally {
      types = saved;
    }
  }

  _RefAnalysis _analyzeReferences(FuncDeclNode f, Map<String, bool> summaries) {
    final refs = _functionRefs[f.name] ?? const <String>{};
    final tracked = <String>{};
    final start = <String, int>{};
    final errs = <String, int>{};
    final params = <String>{};
    for (final p in f.params) {
      final isRecordRef = _isRecordTypeName(p.type) && !p.isPtr && !p.isOpenArr;
      types[p.name] = TypeInfo(p.type, p.isPtr, isRecordRef || p.isOpenArr, p.isRefArray);
      params.add(p.name);
      if (isRecordRef && _isErrType(p.type, false)) errs[p.name] = _errIsNone | _errIsOne;
      if (isRecordRef) {
        tracked.add(p.name);
        start[p.name] = _refValid;
      }
    }
    final decls = <VarDeclNode>[];
    _collectLocalDecls(f.body, decls);
    for (final d in decls) {
      final isRecordRef = _isRecordTypeName(d.typeName) && refs.contains(d.name);
      types[d.name] = TypeInfo(d.typeName, d.isPtr, isRecordRef, d.isRefArray);
      if (d.dimExprs.isNotEmpty) continue;
      if (_isErrType(d.typeName, d.isPtr)) errs[d.name] = _errIsNone;
      if (isRecordRef || d.isPtr || (cleanName(d.typeName) == 'string')) {
        tracked.add(d.name);
        // Locals have no value until their declaration runs
        start[d.name] = _refNull;
      }
    }
    final sig = funcSignatures[f.name];
    final a = _RefAnalysis(this, f, tracked, params, {
      ...params,
      for (final d in decls) d.name
    }, {
      for (final d in decls)
        if (d.dimExprs.length == 1 && !d.isRefArray && cleanName(d.typeName) == 'string') d.name
    }, summaries,
        sig != null && _returnsReference(sig));
    try {
      FlowWalker<_RefFacts>(a).stmt(f.body!, _RefFacts(start, errs));
    } on CompileError catch (e) {
      // An error in typing an expression: place it where the walk was
      throw e.at(a._here ?? f.loc);
    }
    return a;
  }
}

class _RefAnalysis extends FlowAnalysis<_RefFacts> {
  final Checker g;
  final FuncDeclNode func;
  final Set<String> tracked;
  final Set<String> params;

  /// The function's locals, and those of them that are string buffers.
  final Set<String> locals, buffers;
  final Map<String, bool> summaries;
  final bool returnsRef;
  final List<String> errors = [];

  /// False once a `return` gives a reference that may not be valid.
  bool returnsValid = true;

  /// The positions of a tuple result some `return` gives a reference that
  /// may be empty.
  final Set<int> tupleInvalid = {};

  /// The summaries of this function that a `return` with no error makes false.
  final Set<String> invalidWithNoError = {};

  _RefAnalysis(this.g, this.func, this.tracked, this.params, this.locals, this.buffers, this.summaries,
      this.returnsRef);

  /// Location of the node being looked at, for error messages.
  String? _here;

  void _error(String msg) =>
      errors.add(CompileError("in '${func.name}': $msg$atDeferExit").at(_here ?? func.loc).message);

  void _visit(AstNode n) {
    if (n.loc != null) _here = n.loc;
  }

  /// A use that reads the reference itself (assigning, returning, testing
  /// or comparing it): it must not have been moved.
  void _valueUse(String name, _RefFacts s) {
    final st = s.states[name] ?? _refValid;
    if (st == _refMoved) {
      _error("'$name' was moved to another variable or field and can no longer be used");
    } else if (st & _refMoved != 0) {
      _error("'$name' may have been moved to another variable or field and can no longer be used");
    }
  }

  /// A use that goes through the reference: it must be definitely valid.
  void _derefUse(String name, _RefFacts s) {
    final st = s.states[name] ?? _refValid;
    if (st == _refValid) return;
    if (st & _refMoved != 0) {
      _valueUse(name, s);
      return;
    }
    if (st == _refNull) {
      _error("'$name' is empty here (it was emptied with unset(), destroyed, or never given a value)");
    } else {
      final e = [
        for (final l in s.links.entries)
          if (l.key.$1 == name && l.value.$1 == _refValid && !l.key.$2.startsWith(errorFuncMark)) l.key.$2
      ].firstOrNull;
      _error(e == null
          ? "'$name' may be empty here; check it with '$name.exists()' first"
          : "'$name' may be empty here; test the error that came with it first, as in 'if ($e.ok()) { ... }' "
              "or 'if ($e.failed()) return ...;'");
    }
  }

  bool _isTracked(AstNode e) => e is VarAccessNode && tracked.contains(e.name);

  @override
  _RefFacts? simpleStmt(AstNode stmt, _RefFacts s) {
    _visit(stmt);
    if (stmt is VarDeclNode) {
      if (stmt.isConst) return s;
      final init = stmt.initExpr;
      if (s.errs.containsKey(stmt.name)) return s.withErr(stmt.name, _errIsNone);
      if (tracked.contains(stmt.name)) {
        if (init == null) return s.withState(stmt.name, _refNull);
        final after = stmt.isLoopItem ? _ev(init, s) : _assignVar(stmt.name, init, s);
        // An item of a loop is there, or the program has stopped
        return stmt.isLoopItem || stmt.mustExist ? after.withState(stmt.name, _refValid) : after;
      }
      return init == null ? s : _ev(init, s);
    }
    if (stmt is TupleAssignNode) {
      var cur = _ev(stmt.expr, s);
      final call = stmt.expr;
      final callee = call is CallNode ? g._calleeName(call) : null;
      for (var i = 0; i < stmt.targets.length; i++) {
        final t = stmt.targets[i];
        if (!t.isWildcard && t.name != null && tracked.contains(t.name)) {
          final valid = callee != null && summaries['$callee#$i'] == true;
          cur = cur.withState(t.name!, valid ? _refValid : _refMaybeNull);
          cur = _linkResult(cur, t.name!, call, '$callee#$i');
        }
      }
      return cur;
    }
    if (stmt is WaitUntilNode) return _ev(stmt.cond, s);
    if (stmt is YieldNode ||
        stmt is PkExitNode ||
        stmt is AsmNode ||
        stmt is VerifyNode ||
        stmt is TrapNode) {
      return s;
    }
    return _ev(stmt, s);
  }

  @override
  _RefFacts expr(AstNode expr, _RefFacts s) => _ev(expr, s);

  @override
  _RefFacts forInit(ForRangeNode loop, _RefFacts s) => s;

  @override
  void onReturn(ReturnNode ret, _RefFacts s) {
    _visit(ret);
    final e = ret.expr;
    if (e == null) return;
    if (returnsRef) {
      final (st, _) = _refValue(e, s);
      if (st != _refValid) returnsValid = false;
      _checkWithNoError(func.name, e, st, s);
    } else {
      _ev(e, s);
    }
  }

  @override
  void onTupleReturn(TupleReturnNode ret, _RefFacts s) {
    var cur = s;
    for (var i = 0; i < ret.exprs.length; i++) {
      final e = ret.exprs[i];
      if (summaries.containsKey('${func.name}#$i')) {
        final (st, _) = _refValue(e, cur);
        if (st != _refValid) tupleInvalid.add(i);
        _checkWithNoError('${func.name}#$i', e, st, cur);
      }
      if (_isTracked(e)) {
        _valueUse((e as VarAccessNode).name, cur);
      } else {
        cur = _ev(e, cur);
      }
    }
  }

  @override
  (_RefFacts?, _RefFacts?) cond(AstNode c, _RefFacts s) {
    _visit(c);
    if (c is UnaryOpNode && c.op == '!') {
      final (t, f) = cond(c.operand, s);
      return (f, t);
    }
    if (c is BinaryOpNode && c.op == '&&') {
      final (lt, lf) = cond(c.left, s);
      if (lt == null) return (null, lf);
      final (rt, rf) = cond(c.right, lt);
      return (rt, joinFacts(lf, rf));
    }
    if (c is BinaryOpNode && c.op == '||') {
      final (lt, lf) = cond(c.left, s);
      if (lf == null) return (lt, null);
      final (rt, rf) = cond(c.right, lf);
      return (joinFacts(lt, rt), rf);
    }
    final tested = _existsTest(c);
    if (tested != null) {
      final (name, positive) = tested;
      _valueUse(name, s);
      // Narrow what is already known; an outcome the known state rules out
      // is not reached (null facts)
      final st = s.states[name] ?? _refValid;
      _RefFacts? narrow(int to) =>
          st & to != 0 ? s.narrowed(name, st & to) : (st & _refMoved != 0 ? s : null);
      final valid = narrow(_refValid);
      final isNull = narrow(_refNull);
      return positive ? (valid, isNull) : (isNull, valid);
    }
    final after = _ev(c, s);
    final error = _errorTest(c, after);
    if (error != null) {
      final (name, onlyThen) = error;
      return (after.whenErr(name, _errIsOne), onlyThen ? after.whenErr(name, _errIsNone) : after.copy());
    }
    return (after, after.copy());
  }

  /// The value [e] of a `return`, of the state [st], for the summary [key]:
  /// what it is when an error returned with it is none.
  void _checkWithNoError(String key, AstNode e, int st, _RefFacts s) {
    for (final i in g._errResults[func.name]?.at ?? const <int>[]) {
      final out = '$_errOut$i';
      final none = _isTracked(e)
          ? s.link((e as VarAccessNode).name, out).$1
          : (s.errs[out] ?? 0) & _errIsNone != 0
              ? st
              : 0;
      if (none & ~_refValid != 0) invalidWithNoError.add('$key!$i');
    }
  }

  /// [name] was given the result of [call] that the summary [key] is about:
  /// it goes with the errors that came with it.
  _RefFacts _linkResult(_RefFacts s, String name, AstNode call, String key) {
    if (call is! CallNode) return s;
    final r = g._results(call);
    if (r == null) return s;
    var out = s;
    for (var k = 0; k < r.at.length; k++) {
      final to = call.args[call.args.length - (g._argsAfterErrors[call] ?? 0) - r.at.length + k];
      if (to is! VarAccessNode || !s.errs.containsKey(to.name) || summaries['$key!${r.at[k]}'] != true) continue;
      if (identical(out, s)) out = s.copy();
      out.links[(name, to.name)] = (_refValid, s.states[name]!);
    }
    return out;
  }

  /// The error variable that [e] is, when it is followed.
  String? _errVar(AstNode e, _RefFacts s) => e is VarAccessNode && s.errs.containsKey(e.name) ? e.name : null;

  /// What [call] leaves in the error variables given to it.
  _RefFacts _setErrors(CallNode call, _RefFacts s) {
    if (s.errs.isEmpty || call.args.isEmpty) return s;
    if (call.name == copyFromName || call.name == _errCopy) {
      final copy = call.name == _errCopy;
      final to = _errVar(call.args[copy ? 1 : 0], s), from = _errVar(call.args[copy ? 0 : 1], s);
      if (to == null || to == from) return s;
      final out = s.withErr(to, from == null ? _errIsNone | _errIsOne : s.errs[from]!);
      if (from != null) {
        s.links.forEach((k, v) {
          if (k.$2 == from) out.links[(k.$1, to)] = v;
        });
      }
      return out;
    }
    if (call.name.startsWith(errorFuncMark)) {
      // K.make(...), and e.as(K), which traps when there is none
      final to = _errVar(call.args.last, s);
      return to == null ? s : s.withErr(to, _errIsOne);
    }
    if (call.name == _errNone) {
      final to = _errVar(call.args.last, s);
      return to == null ? s : s.withErr(to, _errIsNone);
    }
    var out = s;
    final n = g._results(call)?.at.length ?? 0;
    final end = call.args.length - (g._argsAfterErrors[call] ?? 0);
    for (final a in call.args.sublist(end - n, end)) {
      final to = _errVar(a, out);
      if (to != null) out = out.withErr(to, _errIsNone | _errIsOne);
    }
    return out;
  }

  /// When [c] tests an error variable: its name, and whether [c] is false
  /// only with no error in it. It is true only with one.
  (String, bool)? _errorTest(AstNode c, _RefFacts s) {
    if (c is ExistsNode && c.expr is MemberAccessNode && (c.expr as MemberAccessNode).member == _errKindField) {
      final e = _errVar((c.expr as MemberAccessNode).expr, s);
      if (e != null) return (e, true);
    }
    if (c is CallNode && (c.name == _errIs || c.name == _errIsExactly)) {
      final e = _errVar(c.args.first, s);
      if (e != null) return (e, false);
    }
    return null;
  }

  /// When [c] tests whether a tracked reference exists, its name and
  /// whether the condition is true when it does.
  (String, bool)? _existsTest(AstNode c) {
    String? existsName(AstNode e) {
      if (e is ExistsNode && _isTracked(e.expr)) return (e.expr as VarAccessNode).name;
      return null;
    }

    final direct = existsName(c);
    if (direct != null) return (direct, true);
    if (c is BinaryOpNode && (c.op == '==' || c.op == '!=')) {
      for (final (side, other) in [(c.left, c.right), (c.right, c.left)]) {
        final k = g._tryConst(other);
        if (k == null) continue;
        final isZero = k.value == BigInt.zero;
        final name = existsName(side);
        if (name != null && (isZero || k.value == BigInt.one)) {
          // exists() == 1, exists() != 0: true when it exists
          final whenExists = (c.op == '==') != isZero;
          return (name, whenExists);
        }
        if (_isTracked(side) && isZero) {
          // x != 0: true when it exists
          return ((side as VarAccessNode).name, c.op == '!=');
        }
      }
    }
    return null;
  }

  /// `name = rhs` for a tracked variable: the variable takes the value's
  /// state; a reference moved out of another variable leaves that one moved.
  _RefFacts _assignVar(String name, AstNode rhs, _RefFacts s) {
    final (st, after) = _refValue(rhs, s);
    var r = after.withState(name, st);
    if (rhs is CallNode) r = _linkResult(r, name, rhs, g._calleeName(rhs) ?? '');
    // `b = x.as(Binary)` moves the value out of x
    final from = _asSource(rhs);
    if (_isTracked(from) && (from as VarAccessNode).name != name) {
      after.links.forEach((k, v) {
        if (k.$1 == from.name) r.links[(name, k.$2)] = v;
      });
      r = r.withState(from.name, _refMoved);
    }
    return r;
  }

  /// State of the reference [e] produces, and the facts after evaluating it.
  (int, _RefFacts) _refValue(AstNode e, _RefFacts s) {
    if (e is HeapAllocNode || e is HeapArrayAllocNode || e is HeapStringAllocNode) {
      return (_refValid, _ev(e, s));
    }
    if (e is StringLitNode || _isBuffer(e) || g._kindOf(e) == _Kind.string && g._staysForGood(e)) {
      return (_refValid, _ev(e, s));
    }
    if (e is VarAccessNode) {
      if (tracked.contains(e.name)) {
        _valueUse(e.name, s);
        final st = s.states[e.name] ?? _refValid;
        return (st & ~_refMoved == 0 ? _refMaybeNull : st & ~_refMoved, s);
      }
      final c = g._tryConst(e);
      if (c != null) return (c.value == BigInt.zero ? _refNull : _refMaybeNull, s);
      // Other parameters (strings, open arrays) are valid; globals may be null
      if (params.contains(e.name)) return (_refValid, s);
      return (_refMaybeNull, s);
    }
    final c = g._tryConst(e);
    if (c != null) return (c.value == BigInt.zero ? _refNull : _refMaybeNull, s);
    if (e is CallNode && e.name.startsWith(_asIn)) return (_refValid, _ev(e, s));
    if (e is CallNode) {
      final after = _ev(e, s);
      final callee = g._calleeName(e);
      final valid = callee != null && summaries[callee] == true;
      return (valid ? _refValid : _refMaybeNull, after);
    }
    return (_refMaybeNull, _ev(e, s));
  }

  /// Whether [e] is a string stored in place: a heap string given it holds a
  /// copy, so it has a value (AT-731).
  bool _isBuffer(AstNode e) {
    if (e is VarAccessNode) {
      return buffers.contains(e.name) || (!locals.contains(e.name) && g._fixedStringCap(e) != null);
    }
    return (e is MemberAccessNode || e is ArrayAccessNode) &&
        g.cleanName(g._getExprType(e).$1) == 'string' &&
        g._fixedStringCap(e) != null;
  }

  /// Evaluates [e] for its uses of tracked references. A tracked variable
  /// met here is used through (it must be valid) unless an enclosing node
  /// says otherwise.
  _RefFacts _ev(AstNode? e, _RefFacts s) {
    if (e == null) return s;
    _visit(e);
    if (e is VarAccessNode) {
      if (tracked.contains(e.name)) _derefUse(e.name, s);
      return s;
    }
    if (e is ExprStmtNode) return _ev(e.expr, s);
    if (e is BinaryOpNode) {
      switch (e.op) {
        case '=':
          if (e.isUnset) {
            final t = e.left;
            if (t is VarAccessNode &&
                tracked.contains(t.name) &&
                !params.contains(t.name) &&
                (s.states[t.name] ?? _refValid) == _refValid) {
              _error("'${t.name}' still owns its value; destroy it, or move it to another "
                  'variable or field, before unset()');
            }
          }
          return _assign(e.left, e.right, s);
        case '&&' || '||':
          final (t, f) = cond(e, s);
          return joinFacts(t, f) ?? s;
        case '==' || '!=':
          var cur = s;
          for (final side in [e.left, e.right]) {
            if (_isTracked(side)) {
              _valueUse((side as VarAccessNode).name, cur);
            } else {
              cur = _ev(side, cur);
            }
          }
          return cur;
      }
      return _ev(e.right, _ev(e.left, s));
    }
    if (e is CompoundAssignNode) return _lvalue(e.lhs, _ev(e.rhs, s));
    if (e is UnaryOpNode) return _ev(e.operand, s);
    if (e is CallNode) return _call(e, s);
    if (e is MemberAccessNode) return _ev(e.expr, s);
    if (e is ArrayAccessNode) return _ev(e.index, _ev(e.base, s));
    if (e is SliceNode) return _ev(e.endExpr, _ev(e.startExpr, _ev(e.base, s)));
    if (e is HeapArrayAllocNode) return _ev(e.countExpr, s);
    if (e is HeapStringAllocNode) return _ev(e.capExpr, s);
    if (e is HeapAllocNode) {
      // A reference given to a field of the new value moves into it
      var cur = s;
      for (final a in e.args) {
        final from = _asSource(a);
        if (_isTracked(from)) {
          final name = (from as VarAccessNode).name;
          if (!identical(from, a)) cur = _ev(a, cur);
          _valueUse(name, cur);
          cur = cur.withState(name, _refMoved);
        } else {
          cur = _ev(a, cur);
        }
      }
      return cur;
    }
    if (e is HeapFreeNode || e is HeapArrayFreeNode) {
      final target = e is HeapFreeNode ? e.expr : (e as HeapArrayFreeNode).expr;
      final after = _ev(target, s);
      if (_isTracked(target)) {
        // The variable is cleared to 0 when its reference is destroyed
        return after.withState((target as VarAccessNode).name, _refNull);
      }
      return after;
    }
    if (e is HeapArrayResizeNode) return _ev(e.newLenExpr, _ev(e.expr, s));
    if (e is ConvertNode) return _ev(e.expr, s);
    if (e is ExistsNode) {
      if (_isTracked(e.expr)) {
        _valueUse((e.expr as VarAccessNode).name, s);
        return s;
      }
      return _ev(e.expr, s);
    }
    return s;
  }

  /// `left = right`.
  _RefFacts _assign(AstNode left, AstNode right, _RefFacts s) {
    if (left is MemberAccessNode && left.member == _errKindField) {
      // e = Err.none; (err_rules.dart)
      final e = _errVar(left.expr, s);
      if (e != null) return s.withErr(e, _errIsNone);
    }
    if (left is VarAccessNode && tracked.contains(left.name)) {
      return _assignVar(left.name, right, s);
    }
    // Storing a variable's reference elsewhere reads it.
    var cur = s;
    if (_isTracked(_asSource(right))) {
      final name = (_asSource(right) as VarAccessNode).name;
      if (!identical(_asSource(right), right)) cur = _ev(right, cur);
      _valueUse(name, cur);
      // A whole variable (a global), a reference field or an element of an
      // array of references takes it over. A string stored in place only gets a copy
      if (!_copiesInto(left) && (left is VarAccessNode || g._refField(left) != null || g._isRefElement(left))) {
        cur = cur.withState(name, _refMoved);
      }
    } else {
      cur = _ev(right, cur);
    }
    return _lvalue(left, cur);
  }

  /// Whether a string given to [target] is copied: a buffer, or a
  /// `string out[]` parameter, which is the caller's.
  bool _copiesInto(AstNode target) =>
      _isBuffer(target) ||
      target is VarAccessNode && params.contains(target.name) && g._kindOf(target) == _Kind.string;

  /// The parts of an assignment target that are evaluated: the record whose
  /// field is written and the array and index of an element.
  _RefFacts _lvalue(AstNode target, _RefFacts s) {
    if (target is VarAccessNode) return s;
    if (target is MemberAccessNode) return _ev(target.expr, s);
    if (target is ArrayAccessNode) return _ev(target.index, _ev(target.base, s));
    return _ev(target, s);
  }

  _RefFacts _call(CallNode call, _RefFacts s) {
    final callee = g._calleeName(call);
    final sig = callee != null ? g.funcSignatures[callee] : null;
    var cur = s;
    for (var i = 0; i < call.args.length; i++) {
      final arg = call.args[i];
      if (sig != null && i < sig.params.length) {
        final p = sig.params[i];
        final takesRecord = g._isRecordTypeName(p.type) && !p.isPtr && !p.isOpen;
        final k = g._tryConst(arg);
        if (takesRecord && k != null && k.value == BigInt.zero) {
          _error("argument ${i + 1} of '$callee' is 0; an argument of a user-defined type must be a reference that has a value");
        }
      }
      cur = _ev(arg, cur);
    }
    return _setErrors(call, cur);
  }
}
