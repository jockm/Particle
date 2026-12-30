part of '../compiler.dart';

// Small functions inline (Road to fast Action, step 6).
//
// A call of a small function whose body only works a value out of its
// parameters (`bool isRed(u8 p) { return p == RedMan || p == RedKing; }`)
// is compiled as that expression, in the caller, with the arguments in
// place of the parameters: no call, no frame, and the caller's registers.
// The body may be a chain of `if (c) return e;` ending in `return e;`
// (as `mayGo`), which becomes branches in the caller.
//
// A function is small when:
// * it is a plain function, of this package or another (not a method, an
//   `inline` or `asm` one, a task or a trap handler), declared once, with
//   scalar parameters (numbers and
//   bools: no arrays, records, references or channel ends) and a scalar
//   result;
// * its body is that chain, and each condition and value uses only its
//   parameters, constants, literals, operators, conversions and calls of
//   other small functions: nothing it does can be seen outside it;
// * the whole of it is at most [_smallFnNodes] nodes.
//
// A call is inlined when each argument may be put where its parameter is,
// with the same result as the call:
// * it changes nothing (no call, no assignment) and reads no volatile
//   variable or fixed address, so reading it twice, or not at all, is the
//   same as reading it once;
// * if it may trap (an element, which is bounds-checked; a field through a
//   reference; a division), its parameter is read on every path through the
//   body (by a condition, or by the value of each arm it may lead to), so
//   the trap still happens (only perhaps later in the body, which changes
//   nothing else);
// * its type is the parameter's, or it is converted to it as the call
//   would (`u8` keeps the low byte); a `bool` parameter takes a `bool`
//   (or `true` or `false`, which are the literals 1 and 0).
// The names the body uses must mean the same in the caller (a local of the
// caller's may not hide a constant the body uses). Anything else is called
// as before, and so is everything at `-O0`.

const int _smallFnNodes = 24;

/// A small function: its arms (`if (cond) return value;`, the last with no
/// condition), and the parameters read on every path.
class _SmallFn {
  final FuncDeclNode decl;
  final List<(AstNode?, AstNode)> arms;
  final Set<String> always;
  final Set<String> names;
  _SmallFn(this.decl, this.arms, this.always, this.names);
}

extension _InlineSmall on CodeGen {
  bool _scalarType(Object t) {
    if (t is! String) return false;
    const ok = {'u8', 's8', 'u16', 's16', 'u32', 's32', 'bool'};
    return ok.contains(cleanName(t));
  }

  /// The small function called [name], or null (worked out once).
  _SmallFn? _smallFn(String name) {
    if (smallFns.containsKey(name)) return smallFns[name];
    smallFns[name] = null; // While it is worked out: a call of itself isn't small
    final r = _analyseSmall(name);
    smallFns[name] = r;
    return r;
  }

  _SmallFn? _analyseSmall(String name) {
    // Declared once (an overloaded function's versions have names of their
    // own); a method's receiver is a record, so it is never small
    final decls = _funcDecls.where((f) => f.name == name).toList();
    if (decls.length != 1) return null;
    final f = decls.first;
    if (f.isInline || f.isAsm || f.isTask || f.trapExpr != null || f.body == null) return null;
    if (f.retPtr || !_scalarType(f.retType)) return null;
    final params = <String>{};
    for (final p in f.params) {
      if (p.isOpenArr || p.isPtr || p.isRefArray || p.chanType != null || !_scalarType(p.type)) return null;
      params.add(p.name);
    }
    // The chain of returns
    final arms = <(AstNode?, AstNode)>[];
    final stmts = f.body!.stmts;
    if (stmts.isEmpty) return null;
    AstNode? returned(AstNode s) {
      if (s is ReturnNode) return s.expr;
      if (s is BlockNode && s.stmts.length == 1 && s.stmts.first is ReturnNode) {
        return (s.stmts.first as ReturnNode).expr;
      }
      return null;
    }

    for (var i = 0; i < stmts.length; i++) {
      final s = stmts[i];
      if (i == stmts.length - 1) {
        final e = returned(s);
        if (e == null) return null;
        arms.add((null, e));
      } else {
        if (s is! IfNode || s.elseBody != null) return null;
        final e = returned(s.thenBody);
        if (e == null) return null;
        arms.add((s.cond, e));
      }
    }
    // Only its parameters, constants and operators; no more than so many
    var nodes = 0;
    final names = <String>{};
    bool pure(AstNode e) {
      nodes++;
      switch (e) {
        case IntLitNode():
          return true;
        case LambdaNode():
          return false;
        case VarAccessNode():
          if (params.contains(e.name)) return true;
          if (constants.containsKey(e.name)) {
            names.add(e.name);
            return true;
          }
          return false;
        case BinaryOpNode():
          return e.op != '=' && !e.identity && pure(e.left) && pure(e.right);
        case UnaryOpNode():
          return (e.op == '-' || e.op == '~' || e.op == '!') && pure(e.operand);
        case ConvertNode():
          return _scalarType(e.typeName) && pure(e.expr);
        case CallNode():
          if (e.name == name || _smallFn(e.name) == null) return false;
          return e.args.every(pure);
        default:
          return false;
      }
    }

    for (final (c, e) in arms) {
      if (c != null && !pure(c)) return null;
      if (!pure(e)) return null;
    }
    if (nodes > _smallFnNodes) return null;
    // The parameters read on every path. What an expression always reads:
    // the left of && and ||, but not the right. Then through the chain: a
    // parameter is read on every path from arm i on when arm i's condition
    // always reads it, or its value does and so do the arms after it
    Set<String> reads(AstNode e) {
      final out = <String>{};
      void mark(AstNode e) {
        switch (e) {
          case VarAccessNode():
            if (params.contains(e.name)) out.add(e.name);
          case BinaryOpNode():
            mark(e.left);
            if (e.op != '&&' && e.op != '||') mark(e.right);
          case UnaryOpNode():
            mark(e.operand);
          case ConvertNode():
            mark(e.expr);
          case CallNode():
            final g = _smallFn(e.name)!;
            for (var i = 0; i < e.args.length && i < g.decl.params.length; i++) {
              if (g.always.contains(g.decl.params[i].name)) mark(e.args[i]);
            }
          default:
            break;
        }
      }

      mark(e);
      return out;
    }

    var always = reads(arms.last.$2);
    for (var i = arms.length - 2; i >= 0; i--) {
      final (c, e) = arms[i];
      always = reads(c!).union(reads(e).intersection(always));
    }
    return _SmallFn(f, arms, always, names);
  }

  /// How an argument may be put in place of its parameter: 'safe' (read any
  /// number of times), 'traps' (the same, but it may trap, so it must be
  /// read on every path), or null (it can't be).
  String? _argKind(AstNode e) {
    var traps = false;
    bool ok(AstNode n) {
      switch (n) {
        case IntLitNode():
          return true;
        case LambdaNode():
          return false;
        case VarAccessNode():
          final v = n.name;
          if (volatileNames.contains(v) || boundAddrs.containsKey(v) || fastAddrs.containsKey(v)) return false;
          if (funcSignatures.containsKey(v) && !locals.containsKey(v) && !regLocals.containsKey(v)) return false;
          return true;
        case BinaryOpNode():
          if (n.op == '=' || n.identity) return false;
          if (n.op == '/' || n.op == '%') traps = true;
          return ok(n.left) && ok(n.right);
        case UnaryOpNode():
          return (n.op == '-' || n.op == '~' || n.op == '!') && ok(n.operand);
        case ConvertNode():
          return _scalarType(n.typeName) && ok(n.expr);
        case ArrayAccessNode():
          traps = true;
          return ok(n.base) && ok(n.index);
        case MemberAccessNode():
          traps = true;
          return ok(n.expr);
        default:
          return false;
      }
    }

    if (!ok(e)) return null;
    return traps ? 'traps' : 'safe';
  }

  /// [e] with each parameter replaced by its argument: new nodes, so the
  /// function's own body is untouched.
  AstNode _substitute(AstNode e, Map<String, AstNode> args) {
    AstNode s(AstNode n) => _substitute(n, args);
    final AstNode out = switch (e) {
      LambdaNode() => e,
      VarAccessNode() => args[e.name] ?? e,
      BinaryOpNode() => BinaryOpNode(e.op, s(e.left), s(e.right)),
      UnaryOpNode() => UnaryOpNode(e.op, s(e.operand)),
      ConvertNode() => ConvertNode(e.typeName, s(e.expr)),
      CallNode() => CallNode(e.name, [for (final a in e.args) s(a)]),
      _ => e,
    };
    if (!identical(out, e)) {
      out.loc ??= e.loc;
      if (e is! VarAccessNode) out.asFloat = e.asFloat;
    }
    return out;
  }

  /// Compiles call [call] as its small function's body into [targetReg];
  /// false, with nothing emitted, when it isn't one or can't be.
  bool _genSmallInline(CallNode call, int targetReg) {
    if (!optimize || inlining.length >= 4 || inlining.contains(call.name)) return false;
    if (locals.containsKey(call.name) ||
        regLocals.containsKey(call.name) ||
        globals.contains(call.name) ||
        boundAddrs.containsKey(call.name)) {
      return false;
    }
    final sf = _smallFn(call.name);
    if (sf == null) return false;
    final ps = sf.decl.params;
    if (call.args.length != ps.length) return false;
    for (final n in sf.names) {
      if (locals.containsKey(n) || regLocals.containsKey(n)) return false;
    }
    final args = <String, AstNode>{};
    for (var i = 0; i < ps.length; i++) {
      final p = ps[i];
      final a = call.args[i];
      final kind = _argKind(a);
      if (kind == null) return false;
      if (kind == 'traps' && !sf.always.contains(p.name)) return false;
      final Object aType;
      final bool aPtr;
      try {
        (aType, aPtr) = _getExprType(a);
      } on CompileError {
        return false;
      }
      if (aPtr || aType is! String) return false;
      final pt = cleanName(p.type);
      final at = cleanName(aType);
      if (pt == 'bool' && a is IntLitNode && (a.val == 0 || a.val == 1)) {
        // true and false are the literals 1 and 0
        args[p.name] = a;
      } else if (pt == 'bool' || at == 'bool') {
        if (pt != at) return false;
        args[p.name] = a;
      } else if (pt == at) {
        args[p.name] = a;
      } else {
        args[p.name] = ConvertNode(pt, a)..loc = a.loc;
      }
    }

    final ret = sf.decl.retType;
    // With constant arguments the body may become a constant expression the
    // call never was, one that doesn't compile (`-x` of the smallest s32,
    // which the call wraps): then what was emitted goes, and it is called
    final mark = asm.length;
    final offset = stackOffset;
    inlining.add(call.name);
    try {
      emit("; ${call.name}(...) inline");
      final end = newLabel('inline_end');
      for (final (c, e) in sf.arms) {
        final value = _substitute(e, args);
        if (c == null) {
          _genFor(ret, value, targetReg);
          _normalizeBool(ret, value, targetReg);
          break;
        }
        final next = newLabel('inline_next');
        _genCondJump(_substitute(c, args), next);
        _genFor(ret, value, targetReg);
        _normalizeBool(ret, value, targetReg);
        emit('JUMP    $end');
        emitLabel(next);
      }
      if (sf.arms.length > 1) emitLabel(end);
    } on CompileError {
      asm.removeRange(mark, asm.length);
      stackOffset = offset;
      return false;
    } finally {
      inlining.remove(call.name);
    }
    return true;
  }
}
