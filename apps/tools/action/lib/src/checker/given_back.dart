part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Values that a method gives back (AT-788)
// ------------------------------------------------------------------------------
//
//   Builder Builder.add(string s) { ...; return this; }
//
// b.add("x") gives b itself, which b still owns. So the result can be used at
// once: a method called on it, a field read, given to a function. Keeping it in
// a variable or a field, or destroying it, would make two owners of one value,
// and is an error. When the value has no other owner, as in
// `Builder b = Builder.create().add("x");`, it can be kept.
//
// A method gives its value back when every `return` in it gives `this`, or what
// another such method, called on `this`, gives back. A function that gives one of
// its parameters is not looked at: `Shape s = asShape(a);` gives a another name.

extension _GivenBack on Checker {
  void _checkGivenBack(List<FuncDeclNode> funcs) {
    final returns = <FuncDeclNode, List<AstNode>>{};
    var some = false;
    for (final f in funcs) {
      final t = f.retType;
      if (f.body == null || f.isStatic || f.params.firstOrNull?.name != 'this') continue;
      if (f.retPtr || f.retRefArray || t is List) continue;
      if (!structs.containsKey(cleanName(t))) continue;
      final own = <AstNode>[];
      final changed = <String>{};
      rewriteTree(f.body!, (n) {
        if (n is ReturnNode && n.expr != null) own.add(n.expr!);
        if (n is BinaryOpNode && n.op == '=' && n.left is VarAccessNode) changed.add((n.left as VarAccessNode).name);
        return n;
      });
      if (own.isEmpty || changed.contains('this')) continue;
      returns[f] = own;
      some = some || own.every(_isThis);
    }
    if (!some) return;

    final gives = <String>{};
    bool given(AstNode e) => e is CallNode ? gives.contains(_calleeOf(e)) && given(e.args.first) : _isThis(e);

    final saved = Map<String, TypeInfo>.of(types);
    final savedLocals = locals;
    for (var found = true; found;) {
      found = false;
      for (final MapEntry(key: f, value: own) in returns.entries) {
        if (gives.contains(f.name)) continue;
        _atFunc = f;
        _withTypesOf(f, saved, () {
          if (own.every(given)) found = gives.add(f.name) || found;
        });
      }
    }

    for (final f in funcs) {
      if (f.body == null) continue;
      _atFunc = f;
      _withTypesOf(f, saved, () => _checkKeeps(f, gives));
    }
    types = saved;
    locals = savedLocals;
  }

  bool _isThis(AstNode e) => e is AsInterfaceNode ? _isThis(e.expr) : e is VarAccessNode && e.name == 'this';

  void _checkKeeps(FuncDeclNode f, Set<String> gives) {
    void check(AstNode? v, String what) {
      while (v is AsInterfaceNode) {
        v = v.expr;
      }
      if (v is! CallNode) return;
      final callee = _calleeOf(v);
      if (!gives.contains(callee)) return;
      // What the first call of the chain is called on
      AstNode root = v;
      while (root is AsInterfaceNode || root is CallNode && gives.contains(_calleeOf(root))) {
        root = root is AsInterfaceNode ? root.expr : (root as CallNode).args.first;
      }
      if (root is HeapAllocNode || root is CallNode || what == 'return' && _isThis(root)) return;
      final on = root is VarAccessNode && !_isThis(root) ? ", or use '${sourceName(root.name)}'" : '';
      throw CompileError("cannot $what what '${sourceName(withoutOverload(callee))}' gives: that is the value that it was "
              'called on, which has an owner already; use it at once$on')
          .at(v.loc);
    }

    rewriteTree(f.body!, (n) {
      if (n is VarDeclNode && !n.isLoopItem) check(n.initExpr, 'keep');
      if (n is BinaryOpNode && n.op == '=' && !n.isUnset) check(n.right, 'keep');
      if (n is HeapAllocNode) {
        for (final a in n.args) {
          check(a, 'keep');
        }
      }
      if (n is HeapFreeNode) check(n.expr, 'destroy');
      if (n is ReturnNode && !gives.contains(f.name)) check(n.expr, 'return');
      if (n is TupleReturnNode) {
        for (final e in n.exprs) {
          check(e, 'return');
        }
      }
      return n;
    });
  }
}
