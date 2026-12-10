// ------------------------------------------------------------------------------
// Channels (CSP layer 1; Documentation/Proposals/Action/action_csp_proposal.md)
// ------------------------------------------------------------------------------
//
// A channel end (`in chan<T>`, `out chan<T>`) is stored as a u32, its local
// channel number; the parser records its type on its declaration. This
// pass, after the block scopes are resolved (so every local has a name of
// its own), turns each method call on a channel end into a channel
// operation (a call named `__chan_<op>`, its ChanOp in [chanOps]), which the
// checker types and the code generator compiles to FIFO instructions, and
// checks that a channel end is used only as one:
//
//   * its methods: send, trySend (an out end); recv, tryRecv, count (an in
//     end); ready (either);
//   * given to a parameter of the same channel type;
//   * assigned from, or initialized with, an end of the same type, or
//     chan<T>.input(n) / chan<T>.output(n).
//
// Anything else (arithmetic on it, giving it to a u32, returning it) is an
// error. A message type is a scalar, a type whose fields are scalars or
// fixed arrays of them, or a fixed array of those, at most 64 words (the
// checker checks it). Moving ends (one sender, one receiver) comes with
// spawn (layer 5).

import 'ast.dart';
import 'errors.dart';
import 'scope_resolve.dart';

const _sendOps = {'send', 'trySend'};
const _recvOps = {'recv', 'tryRecv', 'count'};

/// Turns channel method calls into channel operations and checks how
/// channel ends are used. [hosted]: the LLVM compiler, which has no
/// channels yet.
void lowerChannels(ProgramNode root, {required bool hosted}) {
  final globals = <String, ChanType>{};
  final funcParams = <String, List<ChanType?>>{};
  var any = false;
  for (final d in root.decls) {
    if (d is VarDeclNode && d.chanType != null) {
      globals[d.name] = d.chanType!;
      any = true;
    } else if (d is FuncDeclNode) {
      funcParams[d.name] = [for (final p in d.params) p.chanType];
      if (d.params.any((p) => p.chanType != null)) any = true;
    }
  }
  // A program with no channels is untouched (no cost when unused), but for
  // chan<T>.input(n) / .output(n) given to a plain variable
  for (final d in root.decls.whereType<FuncDeclNode>()) {
    final ends = <String, ChanType>{...globals};
    for (final p in d.params) {
      if (p.chanType != null) ends[p.name] = p.chanType!;
    }
    final body = d.body;
    if (body == null) continue;
    for (final s in body.stmts) {
      _collectLocals(s, ends);
    }
    if (ends.length > globals.length) any = true;
    _Pass(ends, funcParams, hosted).run(d);
  }
  if (any && hosted) {
    throw CompileError('channels (in chan<T>, out chan<T>) are Particle hardware for now: '
        'the LLVM compiler has none yet (CSP layer 1)');
  }
  for (final d in root.decls) {
    if (d is VarDeclNode && d.chanType != null) {
      _checkInit(d, d.chanType!, globals);
    }
  }
}

void _collectLocals(AstNode n, Map<String, ChanType> ends) {
  rewriteTree(n, (x) {
    if (x is VarDeclNode && x.chanType != null) ends[x.name] = x.chanType!;
    return x;
  });
}

/// An end's initializer: none, an end of the same type, or a made one
void _checkInit(VarDeclNode d, ChanType t, Map<String, ChanType> ends) {
  final init = d.initExpr;
  if (init == null) return;
  final got = _endType(init, ends);
  if (got == null) {
    throw CompileError("'${sourceName(d.name)}' is ${t.shown}: give it a channel end, such as "
            "chan<${t.elem}>.${t.isIn ? 'input' : 'output'}(1)")
        .at(init.loc ?? d.loc ?? '');
  }
  if (!got.sameAs(t)) {
    throw CompileError("'${sourceName(d.name)}' is ${t.shown}, and this is ${got.shown}")
        .at(init.loc ?? d.loc ?? '');
  }
}

/// The channel type of [e] when it is an end: a variable that is one, or a
/// made one; else null
ChanType? _endType(AstNode e, Map<String, ChanType> ends) {
  if (e is VarAccessNode && e is! LambdaNode) return ends[e.name];
  if (e is CallNode) {
    final op = chanOps[e];
    if (op != null && op.op == 'make') return op.type;
  }
  return null;
}

/// The type of a channel operation's result
(String, bool) chanResultType(ChanOp op) {
  switch (op.op) {
    case 'recv':
      return (op.type.elem, false);
    case 'trySend':
    case 'tryRecv':
    case 'ready':
      return ('bool', false);
    case 'send':
    case 'recvInto':
      return ('void', false);
  }
  return ('u32', false);
}

class _Pass {
  final Map<String, ChanType> ends;
  final Map<String, List<ChanType?>> funcParams;
  final bool hosted;
  _Pass(this.ends, this.funcParams, this.hosted);

  bool _isEnd(AstNode e) => _endType(e, ends) != null;

  void run(FuncDeclNode f) {
    final body = f.body;
    if (body == null) return;
    for (var i = 0; i < body.stmts.length; i++) {
      body.stmts[i] = rewriteTree(body.stmts[i], _visit);
    }
  }

  CompileError _misuse(AstNode e, String what) {
    final t = _endType(e, ends)!;
    final name = e is VarAccessNode ? "'${sourceName(e.name)}' " : '';
    return CompileError("${name}is ${t.shown}: a channel end can't be $what; use its methods "
            "(${t.isIn ? 'recv, tryRecv, count, ready' : 'send, trySend, ready'}), or give it "
            'to a parameter of the same type')
        .at(e.loc ?? '');
  }

  AstNode _visit(AstNode n) {
    if (n is VarDeclNode) {
      final t = n.chanType;
      if (t != null) {
        _checkInit(n, t, ends);
      } else if (n.initExpr != null && _isEnd(n.initExpr!)) {
        throw _misuse(n.initExpr!, "given to '${sourceName(n.name)}', which isn't one");
      }
      return n;
    }
    if (n is CallNode) return _call(n);
    if (n is BinaryOpNode) {
      if (n.op == '=') {
        final lt = _endType(n.left, ends);
        final rt = _endType(n.right, ends);
        if (lt != null && n.left is VarAccessNode) {
          if (rt == null) throw _misuse(n.left, 'given a value that is not an end');
          if (!rt.sameAs(lt)) {
            throw CompileError("${lt.shown} can't be given ${rt.shown}").at(n.loc ?? '');
          }
          return n;
        }
        if (rt != null) throw _misuse(n.right, 'given to a variable that is not an end');
        return n;
      }
      if (_isEnd(n.left)) throw _misuse(n.left, "an operand of '${n.op}'");
      if (_isEnd(n.right)) throw _misuse(n.right, "an operand of '${n.op}'");
      return n;
    }
    if (n is UnaryOpNode && _isEnd(n.operand)) throw _misuse(n.operand, 'an operand');
    if (n is CompoundAssignNode) {
      if (_isEnd(n.lhs)) throw _misuse(n.lhs, 'changed by arithmetic');
      if (_isEnd(n.rhs)) throw _misuse(n.rhs, 'an operand');
    }
    if (n is ReturnNode && n.expr != null && _isEnd(n.expr!)) {
      throw _misuse(n.expr!, 'returned (CSP layer 1)');
    }
    if (n is TupleReturnNode) {
      for (final e in n.exprs) {
        if (_isEnd(e)) throw _misuse(e, 'returned (CSP layer 1)');
      }
    }
    if (n is ArrayAccessNode && _isEnd(n.index)) throw _misuse(n.index, 'an index');
    if (n is IfNode && _isEnd(n.cond)) throw _misuse(n.cond, 'a condition');
    if (n is WhileNode && _isEnd(n.cond)) throw _misuse(n.cond, 'a condition');
    return n;
  }

  AstNode _call(CallNode n) {
    if (chanOps[n] != null) return n;
    // c.method(args): a channel operation
    if (isMethodCall(n.name) && n.args.isNotEmpty) {
      final t = _endType(n.args[0], ends);
      if (t != null) {
        if (n.args[0] is! VarAccessNode) {
          throw CompileError('call a channel end\'s methods on a variable that holds it')
              .at(n.loc ?? '');
        }
        return _operation(n, methodOfCall(n.name), t);
      }
    }
    // A function: an end only to a parameter of its type, and such a
    // parameter only an end
    final params = funcParams[n.name];
    for (var i = 0; i < n.args.length; i++) {
      final a = n.args[i];
      final at = _endType(a, ends);
      final want = params != null && i < params.length ? params[i] : null;
      if (want != null) {
        if (at == null) {
          throw CompileError("argument ${i + 1} of '${sourceName(n.name)}' is ${want.shown}: "
                  'give it a channel end')
              .at(a.loc ?? n.loc ?? '');
        }
        if (!at.sameAs(want)) {
          throw CompileError("argument ${i + 1} of '${sourceName(n.name)}' is ${want.shown}, "
                  'and this is ${at.shown}')
              .at(a.loc ?? n.loc ?? '');
        }
      } else if (at != null) {
        throw _misuse(a, "given to '${sourceName(n.name)}', whose parameter isn't one");
      }
    }
    return n;
  }

  AstNode _operation(CallNode n, String m, ChanType t) {
    final args = n.args.sublist(1);
    String op;
    if (m == 'send' || m == 'trySend') {
      if (t.isIn) throw CompileError("$m sends: ${t.shown} receives").at(n.loc ?? '');
      if (args.length != 1) throw CompileError('$m takes the message').at(n.loc ?? '');
      op = m;
    } else if (m == 'recv') {
      if (!t.isIn) throw CompileError("recv receives: ${t.shown} sends").at(n.loc ?? '');
      if (args.length > 1) {
        throw CompileError('recv() gives the message; recv(x) puts it in x').at(n.loc ?? '');
      }
      op = args.isEmpty ? 'recv' : 'recvInto';
    } else if (m == 'tryRecv') {
      if (!t.isIn) throw CompileError("tryRecv receives: ${t.shown} sends").at(n.loc ?? '');
      if (args.length != 1) throw CompileError('tryRecv(x) puts the message in x').at(n.loc ?? '');
      op = m;
    } else if (m == 'count') {
      if (!t.isIn) throw CompileError("count is for an in end: ${t.shown} sends").at(n.loc ?? '');
      if (args.isNotEmpty) throw CompileError('count() takes no arguments').at(n.loc ?? '');
      op = m;
    } else if (m == 'ready') {
      if (args.isNotEmpty) throw CompileError('ready() takes no arguments').at(n.loc ?? '');
      op = m;
    } else {
      throw CompileError("${t.shown} has no method '$m': "
              "${t.isIn ? 'recv, tryRecv, count, ready' : 'send, trySend, ready'}")
          .at(n.loc ?? '');
    }
    for (final a in args) {
      if (_isEnd(a)) throw _misuse(a, 'sent as a message (with spawn, layer 5)');
    }
    assert(_sendOps.contains(op) || _recvOps.contains(op) || op == 'recvInto' || op == 'ready');
    final out = CallNode(chanCallName(op), n.args)..loc = n.loc;
    chanOps[out] = ChanOp(op, t);
    return out;
  }
}
