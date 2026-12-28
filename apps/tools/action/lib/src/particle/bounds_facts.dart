part of '../compiler.dart';

// Bounds checks that can't fail (Road to fast Action, step 5).
//
// An index is known to be in range where a test has just shown it: in the
// body of `for (u32 i : lo..a.len)`, and at the start of the body of
// `while (j < n)` or `if (j < n)` where `n` is `a.len`. There `a[i]` (or
// `a[j]`) needs no check. Such a fact is kept only while it stays true:
//
// * The index is a u32 local in a register (reg_locals.dart), so nothing
//   but a statement naming it can change it: `=`, an `op=`, a tuple
//   target, its declaration, a loop over it. Unsigned, so `j < n` also
//   means `j >= 0`.
// * A `for` loop's fact holds for its whole body when the body never
//   changes the variable (its end is worked out once, before the loop).
//   A `while` or `if`'s holds from the start of its body up to the first
//   statement that changes the index; nothing after it.
// * The length is a constant: an open array's (a parameter of one
//   dimension) or a fixed array's (one dimension). A heap array's can
//   change, and keeps its check; so does a string's.
// * `n` stands for `a.len` when it is a u32 local in a register, declared
//   `u32 n = a.len;`, and never changed after.
//
// A literal or a constant bound (`j < 100`) covers a fixed array at least
// that long, and so does a literal or constant index (`a[3]`) below its
// length. Every other index keeps its check; arrays stay safe.

/// The index [v] is less than the length of array [arr], or than [k].
class _IdxFact {
  final String v;
  final String? arr;
  final int? k;

  /// The statement of the body from which the fact no longer holds.
  AstNode? stopAt;
  _IdxFact(this.v, this.arr, this.k);
}

extension _BoundsFacts on CodeGen {
  /// The locals that stand for an array's length in [func] (`u32 n =
  /// a.len;`, never changed after): name to array. Only with optimisations.
  Map<String, String> _lengthAliases(FuncDeclNode func) {
    final out = <String, String>{};
    if (!optimize || func.body == null) return out;
    final writes = <String, int>{};
    rewriteTree(func.body!, (x) {
      for (final n in _namesWritten(x)) {
        writes[n] = (writes[n] ?? 0) + 1;
      }
      if (x is VarDeclNode &&
          !x.isPtr &&
          x.typeName is String &&
          cleanName(x.typeName as String) == 'u32' &&
          regLocals.containsKey(x.name)) {
        final init = x.initExpr;
        if (init is MemberAccessNode && init.member == 'len' && init.expr is VarAccessNode) {
          out[x.name] = (init.expr as VarAccessNode).name;
        }
      }
      return x;
    });
    out.removeWhere((n, _) => writes[n] != 1);
    return out;
  }

  /// The locals node [x] itself writes (not those under it).
  Iterable<String> _namesWritten(AstNode x) sync* {
    switch (x) {
      case BinaryOpNode(op: '=', left: VarAccessNode(name: final n)):
        yield n;
      case CompoundAssignNode(lhs: VarAccessNode(name: final n)):
        yield n;
      case TupleAssignNode():
        for (final t in x.targets) {
          if (t.name != null) yield t.name!;
        }
      case VarDeclNode():
        yield x.name;
      case ForRangeNode():
        yield x.varName;
      default:
        break;
    }
  }

  /// Whether anything in [node] writes local [v].
  bool _writes(AstNode node, String v) {
    var found = false;
    rewriteTree(node, (x) {
      if (!found && _namesWritten(x).contains(v)) found = true;
      return x;
    }, intoLambdas: true);
    return found;
  }

  /// The bound [e] puts on an index: an array whose length it is, or a
  /// constant. Null when it is neither.
  (String?, int?)? _boundOf(AstNode e) {
    if (e is MemberAccessNode &&
        (e.member == 'len' || e.member == 'capacity') &&
        e.expr is VarAccessNode) {
      return ((e.expr as VarAccessNode).name, null);
    }
    if (e is VarAccessNode && lengthAliases.containsKey(e.name)) {
      return (lengthAliases[e.name], null);
    }
    try {
      final k = _evalConstExpr(e);
      return k >= 0 ? (null, k) : null;
    } on NotConstantError {
      return null;
    } on CompileError {
      return null;
    }
  }

  bool _isRegU32(String v) =>
      regLocals.containsKey(v) && cleanName(typeOf(v).name) == 'u32' && !typeOf(v).isPtr;

  /// The fact a condition gives its body when it holds: `j < E` or `E > j`.
  _IdxFact? _factOfCond(AstNode cond) {
    if (cond is! BinaryOpNode) return null;
    AstNode? idx;
    AstNode? bound;
    if (cond.op == '<') {
      idx = cond.left;
      bound = cond.right;
    } else if (cond.op == '>') {
      idx = cond.right;
      bound = cond.left;
    }
    if (idx is! VarAccessNode || bound == null || !_isRegU32(idx.name)) return null;
    final b = _boundOf(bound);
    return b == null ? null : _IdxFact(idx.name, b.$1, b.$2);
  }

  /// Generates [body] with [fact] known at its start, up to the first
  /// statement that writes the index ([whole]: for the whole body, which
  /// must not write it at all).
  void _withFact(_IdxFact? fact, AstNode body, {bool whole = false}) {
    if (fact == null || !optimize) {
      genStmt(body);
      return;
    }
    final saved = idxFacts;
    if (whole) {
      if (!_writes(body, fact.v)) idxFacts = [...saved, fact];
    } else if (body is BlockNode) {
      for (final s in body.stmts) {
        if (_writes(s, fact.v)) {
          fact.stopAt = s;
          break;
        }
      }
      if (fact.stopAt != body.stmts.firstOrNull) idxFacts = [...saved, fact];
    } else if (!_writes(body, fact.v)) {
      idxFacts = [...saved, fact];
    }
    genStmt(body);
    idxFacts = saved;
  }

  /// Drops the facts that stop holding at [stmt] (called by genBlock).
  void _factsBefore(AstNode stmt) {
    if (idxFacts.any((f) => identical(f.stopAt, stmt))) {
      idxFacts = idxFacts.where((f) => !identical(f.stopAt, stmt)).toList();
    }
  }

  /// Whether `base[idx]` is known in range, so needs no check. [dims] are
  /// the fixed array's dimensions (empty for anything else).
  bool _indexProven(AstNode base, AstNode idx, bool isOpen, List<int> dims) {
    if (!optimize || base is! VarAccessNode || heldNodes.contains(idx)) return false;
    if (idx is! VarAccessNode || constants.containsKey(idx.name)) {
      return _constIndexInRange(base, idx, isOpen, dims);
    }
    if (idxFacts.isEmpty) return false;
    final a = base.name;
    final v = idx.name;
    // Only a register local can be relied on (not one of an inline body)
    if (!regLocals.containsKey(v)) return false;
    final t = typeOf(a);
    if (cleanType(t.name) == 'string' || t.refElems) return false;
    final int? fixedLen;
    if (isOpen) {
      if (openRanks.containsKey(a)) return false;
      fixedLen = null;
    } else {
      if (affineState.containsKey(a) || _isHeapArrayRef(a) || t.isPtr) return false;
      if (dims.length != 1 || arrayDims.containsKey(a) && arrayDims[a]!.length != 1) return false;
      fixedLen = dims.first;
    }
    for (final f in idxFacts) {
      if (f.v != v) continue;
      if (f.arr == a) return true;
      if (f.k != null && fixedLen != null && f.k! <= fixedLen) return true;
      if (f.arr != null && fixedLen != null) {
        // Another fixed array, no longer than this one
        final other = arrayLens[f.arr];
        final otherDims = arrayDims[f.arr];
        if (other != null &&
            (otherDims == null || otherDims.length == 1) &&
            !typeOf(f.arr!).isPtr &&
            !affineState.containsKey(f.arr) &&
            other <= fixedLen) {
          return true;
        }
      }
    }
    return false;
  }

  /// Whether constant index [idx] is below fixed array [base]'s length.
  bool _constIndexInRange(VarAccessNode base, AstNode idx, bool isOpen, List<int> dims) {
    final a = base.name;
    final t = typeOf(a);
    if (isOpen || dims.length != 1 || cleanType(t.name) == 'string' || t.refElems) return false;
    if (affineState.containsKey(a) || _isHeapArrayRef(a) || t.isPtr) return false;
    if (arrayDims.containsKey(a) && arrayDims[a]!.length != 1) return false;
    try {
      final k = _evalConstExpr(idx);
      return k >= 0 && k < dims.first;
    } on CompileError {
      return false;
    }
  }
}
