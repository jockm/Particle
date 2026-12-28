part of '../compiler.dart';

// ------------------------------------------------------------------------------
// The order of evaluation (AT-739)
// ------------------------------------------------------------------------------
//
// The parts of a statement are worked out from left to right, the left side of
// an assignment first. Both back ends find an element's address last, when its
// value is ready; where that could be seen, the parts of the path that must be
// worked out earlier (its indices, and calls in it) are *held*: worked out in
// order, kept, and taken from there when the address is found. So the array is
// always the one there is when the element is read or stored, also when the
// right side has given it a new size.

extension _OrderRules on Checker {
  /// The parts of a path that are values of their own, in order: each index,
  /// and what a path starts with when that isn't a variable.
  void _pathParts(AstNode p, List<AstNode> out) {
    switch (p) {
      case ArrayAccessNode():
        _pathParts(p.base, out);
        out.add(p.index);
      case MemberAccessNode():
        _pathParts(p.expr, out);
      case SliceNode():
        _pathParts(p.base, out);
        if (p.startExpr != null) out.add(p.startExpr!);
        if (p.endExpr != null) out.add(p.endExpr!);
      case VarAccessNode():
        break;
      default:
        out.add(p);
    }
  }

  /// The parts of [path] to hold while the rest of it, and then [after], are
  /// worked out. With [effects], also each part that does something.
  List<AstNode> _partsToHold(AstNode path, List<AstNode> after, {bool effects = false}) {
    final parts = <AstNode>[];
    _pathParts(path, parts);
    parts.removeWhere(heldNodes.contains);
    final hold = <AstNode>[];
    for (var i = 0; i < parts.length; i++) {
      final later = [...parts.skip(i + 1), ...after];
      if ((effects && _hasEffects(parts[i])) || later.any((l) => _orderMatters(parts[i], l))) hold.add(parts[i]);
    }
    return hold;
  }

  /// Whether a program can tell which of [a] and [b] is worked out first.
  bool _orderMatters(AstNode a, AstNode b) {
    final ea = _hasEffects(a), eb = _hasEffects(b);
    return (ea && eb) || (ea && _canChange(a, b)) || (eb && _canChange(b, a));
  }

  /// Whether [by], which has effects, can change the value of [e].
  bool _canChange(AstNode by, AstNode e) {
    final assigned = <String>{};
    rewriteTree(by, (n) {
      final to = n is CompoundAssignNode ? n.lhs : (n is BinaryOpNode && n.op == '=' ? n.left : null);
      if (to is VarAccessNode) assigned.add(to.name);
      return n;
    });
    var found = false;
    rewriteTree(e, (n) {
      if (n is MemberAccessNode || n is ArrayAccessNode || n is ExistsNode) found = true;
      if (n is VarAccessNode &&
          !constants.containsKey(n.name) &&
          (assigned.contains(n.name) || (!locals.containsKey(n.name) && globals.contains(n.name)))) {
        found = true;
      }
      return n;
    });
    return found;
  }
}
