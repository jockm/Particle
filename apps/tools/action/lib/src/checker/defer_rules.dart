part of '../compiler.dart';

// ------------------------------------------------------------------------------
// What deferred code may do (Road to Action Tools, 4.5)
// ------------------------------------------------------------------------------
//
// The parser has put a copy of the code of each `defer` at every way out of
// its block (defers.dart). Each copy is checked like any code there: the
// reference flow finds a value that was destroyed or moved before it. This
// file does what takes the whole block.

extension _DeferRules on Checker {
  void _checkDefers(List<FuncDeclNode> funcs) {
    for (final f in funcs) {
      _atFunc = f;
      if (f.body == null) continue;
      var any = false;
      rewriteTree(f.body!, (n) {
        if (n is BlockNode && n.defer != null) any = true;
        return n;
      });
      if (!any) continue;
      _checkDeferBlock(f, f.body!);
      rewriteTree(f.body!, (n) {
        if (n is BlockNode && !identical(n, f.body)) _checkDeferBlock(f, n);
        return n;
      });
    }
  }

  void _checkDeferBlock(FuncDeclNode f, BlockNode block) {
    final kept = <AstNode>[];
    // The `defer`s of the block, or of the case, so far; and whether control
    // never gets past the statement before
    Defer? pending;
    var left = false;
    AstNode? result;
    for (final s in block.stmts) {
      if (s is CaseLabelNode || s is DefaultLabelNode) {
        pending = null;
        left = false;
      } else if (s is BlockNode && s.defer != null) {
        if (s.deferExit == null) {
          pending = s.defer;
        } else {
          if (s.deferEnd && left) continue;
          if (result != null) _checkNotReturned(f, result, s);
        }
      } else {
        if (pending != null && _pausesOrExits(s)) {
          throw CompileError("the '${pending.word}' at ${_lineCol(pending.loc)} is still to run when the task pauses or "
                  'exits here, and its locals would be gone; pause outside its block')
              .at(s.loc ?? block.loc ?? '');
        }
        if (s is ReturnNode && s.holds || s is TupleReturnNode && s.holds) result = s;
        left = _leaves(s) && !(s is ReturnNode && s.holds) && !(s is TupleReturnNode && s.holds);
      }
      kept.add(s);
    }
    block.stmts
      ..clear()
      ..addAll(kept);
  }

  static String _lineCol(String loc) => loc.split(':').skip(1).join(':');

  /// Whether control never goes on after [s]: [_terminates], and leaving a
  /// loop or a case. Unlike there, assembly goes on.
  bool _leaves(AstNode? s) {
    if (s == null || s is AsmNode) return false;
    if (s is BreakNode || s is ContinueNode || s is PkExitNode) return true;
    if (s is BlockNode) {
      final stmts = s.stmts.where((x) => !(x is BlockNode && x.stmts.isEmpty)).toList();
      return stmts.isNotEmpty && _leaves(stmts.last);
    }
    if (s is IfNode) return s.elseBody != null && _leaves(s.thenBody) && _leaves(s.elseBody);
    if (s is SwitchNode) return false;
    return _terminates(s);
  }

  bool _pausesOrExits(AstNode s) {
    var found = false;
    rewriteTree(s, (n) {
      if (n is YieldNode || n is WaitUntilNode || n is PkExitNode) found = true;
      return n;
    });
    return found;
  }

  /// A reference the function returns now belongs to its caller: deferred
  /// code, [copy], can't use the local it was in.
  void _checkNotReturned(FuncDeclNode f, AstNode ret, BlockNode copy) {
    final List<(AstNode, Object?, bool)> values;
    if (ret is TupleReturnNode) {
      final types = f.retType is List ? f.retType as List : const [];
      values = [
        for (var i = 0; i < ret.exprs.length && i < types.length; i++)
          types[i] is TupleElemType
              ? (ret.exprs[i], (types[i] as TupleElemType).$1, (types[i] as TupleElemType).$2)
              : (ret.exprs[i], types[i], false)
      ];
    } else {
      final e = (ret as ReturnNode).expr;
      values = [if (e != null) (e, f.retType, f.retPtr)];
    }
    final params = {for (final p in f.params) p.name};
    for (final (e, type, isPtr) in values) {
      if (e is! VarAccessNode || params.contains(e.name)) continue;
      if (!isPtr && !_isRecordTypeName(type) && cleanName(type) != 'string') continue;
      rewriteTree(copy, (n) {
        if (n is VarAccessNode && n.name == e.name) {
          throw CompileError("'${sourceName(e.name)}' is returned here, but the 'defer' at "
                  '${_lineCol(copy.loc ?? '')} uses it after that, when it is the caller\'s')
              .at(ret.loc ?? '');
        }
        return n;
      });
    }
  }
}
