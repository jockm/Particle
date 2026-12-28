part of 'parser.dart';

// ------------------------------------------------------------------------------
// defer and onerror (Road to Action Tools, 4.5; AT-713)
// ------------------------------------------------------------------------------
//
// `defer statement;` runs the statement when the `{ }` block that holds it is
// left: at its end, and at each `return`, `break` and `continue` that leaves
// it; the last one written runs first. The parser puts a copy of the code at
// each of these places, by parsing its tokens again, so nothing after it
// knows of `defer` but for this:
//
//   * a copy's names mean what they mean where the `defer` is written
//     (scope_resolve.dart);
//   * `return e;` works out its value before the copies run
//     ([ReturnNode.holds]);
//   * the copy at a block's end goes when control never gets there, and what
//     a copy may not do is checked (checker/defer_rules.dart).
//
// `onerror statement;` is the same, but only a `return` has a copy. Which of
// them run is decided where the error returned is known
// (checker/err_rules.dart).

enum _FrameKind { block, cases, loop, switchBody, function, deferred }

/// What the statement being parsed is in: a block, with the `defer`s written
/// in it so far, or something that `break`, `continue` or `return` stops at.
class _Frame {
  final _FrameKind kind;
  final List<Defer> defers = [];
  _Frame(this.kind);
}

extension _Defers on Parser {
  bool get _atDefer {
    final t = peek();
    return t.type == 'KEYWORD' && (t.val == 'defer' || t.val == 'onerror');
  }

  T _in<T>(_FrameKind kind, T Function() parse) {
    _frames.add(_Frame(kind));
    try {
      return parse();
    } finally {
      _frames.removeLast();
    }
  }

  bool get _inDeferred {
    for (final f in _frames.reversed) {
      if (f.kind == _FrameKind.function) return false;
      if (f.kind == _FrameKind.deferred) return true;
    }
    return false;
  }

  /// `defer statement;` in the block of the innermost frame: the empty block
  /// that marks its place.
  BlockNode _parseDefer() {
    final tok = consume('KEYWORD');
    if (_inDeferred) throw CompileError("${tok.loc}: deferred code cannot contain another '${tok.val}'");
    final d = Defer(tok.loc, pos, onError: tok.val == 'onerror');
    // Parsed here once for its errors, and to find its end
    final s = _in(_FrameKind.deferred, parseStatement);
    if (s is VarDeclNode || s is TupleAssignNode && s.targetDecls.isNotEmpty) {
      throw CompileError("${tok.loc}: '${tok.val}' runs a statement; a variable declared by it would be "
          'gone at once');
    }
    _frames.last.defers.add(d);
    return BlockNode([])
      ..defer = d
      ..loc = tok.loc;
  }

  /// Copies of the code of [defers], the last one first, for the way out at
  /// [exit].
  List<BlockNode> _copies(List<Defer> defers, String exit) {
    final at = pos;
    final out = <BlockNode>[];
    for (final d in defers.reversed) {
      pos = d.start;
      final s = _in(_FrameKind.deferred, parseStatement);
      // `defer f.close();` has nowhere to give an error to
      if (s is ExprStmtNode) s.drops = true;
      out.add(BlockNode([s])
        ..defer = d
        ..deferExit = exit
        ..loc = d.loc);
    }
    pos = at;
    return out;
  }

  /// The copies for the end of the block being parsed, or of its case.
  List<BlockNode> _endCopies(String exit) {
    final f = _frames.last;
    for (final d in f.defers) {
      if (d.onError && !d.used) {
        throw CompileError("${d.loc}: this 'onerror' never runs: no 'return' after it leaves its block");
      }
    }
    final out = _copies([for (final d in f.defers) if (!d.onError) d], exit);
    for (final c in out) {
      c.deferEnd = true;
    }
    f.defers.clear();
    return out;
  }

  /// [leave] (a `return`, `break` or `continue`, [what]), after the deferred
  /// code of every block it leaves.
  AstNode _leaving(AstNode leave, Token at, String what) {
    final defers = <List<Defer>>[];
    final stops = what == 'return' ? const <_FrameKind>{} : const {_FrameKind.loop, _FrameKind.switchBody};
    for (final f in _frames.reversed) {
      if (f.kind == _FrameKind.function || stops.contains(f.kind)) break;
      if (f.kind == _FrameKind.deferred) {
        throw CompileError("${at.loc}: deferred code cannot leave its block with '$what'");
      }
      final run = [for (final d in f.defers) if (!d.onError || what == 'return') d];
      for (final d in run) {
        d.used = true;
      }
      if (run.isNotEmpty) defers.add(run);
    }
    if (defers.isEmpty) return leave;
    final copies = [for (final d in defers) ..._copies(d, at.loc)];
    final last = ReturnNode()
      ..held = true
      ..loc = at.loc;
    if (leave is TupleReturnNode) {
      leave
        ..holds = true
        ..loc = at.loc;
      return BlockNode([leave, ...copies, last]);
    }
    if (leave is ReturnNode && leave.expr != null) {
      leave
        ..holds = true
        ..loc = at.loc;
      return BlockNode([leave, ...copies, last]);
    }
    return BlockNode([...copies, leave..loc = at.loc]);
  }
}
