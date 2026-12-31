part of '../compiler.dart';

// ------------------------------------------------------------------------------
// destroy() (AT-738)
// ------------------------------------------------------------------------------
//
// `x.destroy()` frees the memory of the heap value x refers to. A type may
// have a `void T.destroy()` of its own, for what its fields refer to:
//
//   * a `T` on the heap: it runs first, and then the memory is freed;
//   * a heap array of `T`s stored in it: it runs for each, and then the
//     array is freed. An array of references destroys none of its elements;
//   * a `T` stored in place (a local, a global, a field or an element): it
//     runs, and there is nothing to free. Without one, destroying such a
//     value is an error.

/// Methods the compiler builds in for every type: one a type declares would
/// never be called.
const Set<String> _builtinMethods = {
  'createArray', 'destroyArray', 'resize', 'exists', 'unset', 'sameAs', 'copyFrom'
};

extension _DestroyRules on Checker {
  /// The declarations: [_builtinMethods], and the form of a type's `destroy`.
  void _checkOwnDestroys(ProgramNode root) {
    final pubTypes = {for (final d in root.decls) if (d is TypeDefNode && d.isPub) d.name};
    for (final f in root.decls) {
      if (f is! FuncDeclNode) continue;
      final name = f.name.split(internalNameMark).first;
      final dot = name.lastIndexOf('.');
      if (dot <= 0) continue;
      final type = name.substring(0, dot), method = name.substring(dot + 1);
      if (!structs.containsKey(type)) continue;
      final shown = sourceName(type);
      if (_builtinMethods.contains(method)) {
        throw CompileError("'$method' is built in for every type, so '$shown' cannot have a method of that name")
            .at(f.loc ?? '');
      }
      if (method != 'destroy') continue;
      final own = f.params.length == 1 && f.params.first.name == 'this' && f.retType == 'void' && !f.retPtr;
      if (!own || f.isInline || f.isAsm || f.isTask) {
        throw CompileError("a type's own destroy is an ordinary method without parameters or a result: "
                'void $shown.destroy() { ... }')
            .at(f.loc ?? '');
      }
      if (pubTypes.contains(type) && !f.isPub) {
        throw CompileError("'$shown' is pub, so its destroy must be pub too: whoever has one destroys it")
            .at(f.loc ?? '');
      }
    }
  }

  /// `x.destroy()` where x is not a reference to a heap value: true when it
  /// only runs the type's own ([HeapFreeNode.inPlace]).
  bool _destroysInPlace(HeapFreeNode n) {
    final e = n.expr;
    if (e is VarAccessNode && (borrowedParams.contains(e.name) || openArrays.contains(e.name))) return false;
    final k = _kindOf(e);
    if (k == _Kind.record) {
      if (n.own != null) return true;
      if (e is MemberAccessNode) {
        throw CompileError("cannot destroy '${_shownPath(e)}': it is stored inside its "
            "'${cleanName(_getExprType(e.expr).$1)}', and goes with it");
      }
      if (e is ArrayAccessNode) {
        throw CompileError("cannot destroy '${_shownPath(e)}': it is stored in its array, and goes with it");
      }
      return false;
    }
    if (k == _Kind.scalar || k == _Kind.function) {
      throw CompileError('cannot destroy the ${_kindWords(k, e)}: only values on the heap are destroyed');
    }
    final placed = k == _Kind.string
        ? e is StringLitNode || (e is CallNode || e is VarAccessNode) && _staysForGood(e) || _fixedStringCap(e) != null || _openRow(e) != null
        : k == _Kind.array && !_isHeapValue(e);
    if (placed) {
      throw CompileError("cannot destroy '${_shownPath(e)}': it is not on the heap, so there is nothing to free");
    }
    return false;
  }

  /// Whether working out [e] twice could do something twice: it has a call
  /// or an assignment in it.
  bool _hasEffects(AstNode e) {
    var found = false;
    rewriteTree(e, (n) {
      if (n is CallNode || n is CompoundAssignNode || (n is BinaryOpNode && n.op == '=')) found = true;
      return n;
    });
    return found;
  }

  String _shownPath(AstNode e) {
    if (e is VarAccessNode) return sourceName(e.name);
    if (e is MemberAccessNode) return '${_shownPath(e.expr)}.${e.member}';
    if (e is ArrayAccessNode) return '${_shownPath(e.base)}[...]';
    return e is StringLitNode ? 'a string literal' : 'this value';
  }

  /// Whether destroying [n] runs the type's own `destroy` for each element
  /// of a heap array.
  bool _destroysElements(HeapFreeNode n) {
    final e = n.expr;
    if (n.own == null || _kindOf(e) != _Kind.array) return false;
    if (e is VarAccessNode) return !typeOf(e.name).refElems;
    return !(_refField(e)?.refElems ?? false);
  }
}
