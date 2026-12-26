// ------------------------------------------------------------------------------
// Channels (CSP layer 1; Documentation/Proposals/Action/action_csp_proposal.md)
// ------------------------------------------------------------------------------
//
// A channel end (`@T c` receives, `T@ c` sends; AT-725) is stored as a u32,
// its local channel number; the parser records its type on its declaration.
// This pass, after the block scopes are resolved (so every local has a name
// of its own), turns `c @= x`, `@c` and each method call on a channel end
// into a channel operation (a call named `__chan_<op>`, its ChanOp in
// [chanOps]), which the checker types and the code generator compiles to
// FIFO instructions, and checks that a channel end is used only as one:
//
//   * `c @= x;` and trySend (a sending end); `@c`, tryRecv, count (a
//     receiving end); ready (either);
//   * given to a parameter of the same channel type;
//   * assigned from, or initialized with, an end of the same type, or
//     chan.input(n) / chan.output(n), which take their message type from
//     there (AT-727).
//
// `@c` is a value when the message is a scalar. A record goes into a
// variable: `x = @c;` and `T x = @c;` become the operation recvInto, and
// `@c;` on its own recvDrop.
//
// Anything else (arithmetic on it, giving it to a u32, returning it) is an
// error. A message type is a scalar, a type whose fields are scalars or
// fixed arrays of them, or a fixed array of those, at most 64 words (the
// checker checks it). Moving ends (one sender, one receiver) comes with
// spawn (layer 5).

import 'ast.dart';
import 'errors.dart';
import 'scope_resolve.dart';

/// The message types that are values; the others are records
const _scalars = {'u8', 's8', 'u16', 's16', 'u32', 's32', 'bool'};

/// The error for `@c` inside an expression, where the message is a record
CompileError recordInExpression(String elem) =>
    CompileError("a message of $elem goes into a variable, and can't be used inside "
        "an expression: '$elem x = @c;' or 'x = @c;'");

/// How a channel and its two ends are made
String _createForm(String elem) {
  final t = elem.isEmpty ? 'T' : elem;
  return '($t@ a, @$t b) = chan.create();';
}

/// Turns channel method calls into channel operations and checks how
/// channel ends are used. [hosted]: the LLVM compiler, which has no
/// channels yet.
void lowerChannels(ProgramNode root, {required bool hosted}) {
  final globals = <String, ChanType>{};
  final funcParams = <String, List<ChanType?>>{};
  final procs = <String, FuncDeclNode>{};
  var any = false;
  for (final d in root.decls) {
    if (d is VarDeclNode && d.chanType != null) {
      globals[d.name] = d.chanType!;
      any = true;
    } else if (d is FuncDeclNode) {
      funcParams[d.name] = [for (final p in d.params) p.chanType];
      if (d.isProcess) procs[d.name] = d;
      if (d.params.any((p) => p.chanType != null)) any = true;
    }
  }
  // A program with no channels is untouched (no cost when unused)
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
    final pass = _Pass(ends, funcParams, hosted, procs);
    pass.run(d);
    pass.checkMoves(d);
  }
  if (any && hosted) {
    throw CompileError('channels (@T, T@) are Particle hardware for now: '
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
    if (x is TupleAssignNode) {
      for (final t in x.targets) {
        if (t.chanType != null && t.name != null) ends[t.name!] = t.chanType!;
      }
    }
    return x;
  });
}

/// A process `spawn` can start (CSP layer 5): its parameters are channel
/// ends only (PM-686), two at most, its worker's channels 2 and 3 (PM-682).
/// Null when it can, else why not.
String? spawnableProblem(FuncDeclNode f) {
  if (f.params.any((p) => p.chanType == null)) {
    return "a process that spawn starts takes channel ends only; send it values over a "
        'channel (PM-686)';
  }
  if (f.params.length > 2) {
    return 'a process that spawn starts has two ends at most: its worker\'s channels 2 and 3 '
        '(PM-682)';
  }
  return null;
}

/// An end's initializer: none, an end of the same type, or a made one
void _checkInit(VarDeclNode d, ChanType t, Map<String, ChanType> ends) {
  final init = d.initExpr;
  if (init == null) return;
  _adopt(init, t);
  final got = _endType(init, ends);
  final op = init is CallNode ? chanOps[init] : null;
  if (op != null && op.op == 'create') {
    throw CompileError("chan.create() gives a channel's two ends: ${_createForm(t.elem)}")
        .at(init.loc ?? d.loc ?? '');
  }
  if (got == null) {
    throw CompileError("'${sourceName(d.name)}' is ${t.shown}: give it a channel end, such as "
            'chan.${t.isIn ? 'input' : 'output'}(1)')
        .at(init.loc ?? d.loc ?? '');
  }
  if (!got.sameAs(t)) {
    throw CompileError("'${sourceName(d.name)}' is ${t.shown}, and this is ${got.shown}")
        .at(init.loc ?? d.loc ?? '');
  }
}

/// chan.input(n) and chan.output(n) take their message type from the end
/// they are given to, [t]
void _adopt(AstNode e, ChanType t) {
  if (e is! CallNode) return;
  final op = chanOps[e];
  if (op != null && op.op == 'make' && op.type.elem.isEmpty) {
    chanOps[e] = ChanOp('make', ChanType(op.type.isIn, t.elem));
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
    case 'recvDrop':
      return ('void', false);
  }
  return ('u32', false);
}

class _Pass {
  final Map<String, ChanType> ends;
  final Map<String, List<ChanType?>> funcParams;
  final bool hosted;
  final Map<String, FuncDeclNode> procs;
  _Pass(this.ends, this.funcParams, this.hosted, this.procs);

  /// Ends given to spawn: they went to the child (PM-685), and where
  final Map<String, String> _moved = {};

  /// The accesses spawn's own call keeps
  final Set<AstNode> _spawnUses = Set.identity();

  /// chan.create() calls, each to be a tuple's right side
  final List<CallNode> _creates = [];

  /// Each create's call and the names of its out and in ends
  final List<(CallNode, String, String)> _pairs = [];

  /// Each create says which end the caller keeps (PM-708): the one left when
  /// the other goes to a spawn in this function. ParticleMan then gives it
  /// only that half of a channel (PmCallChannel's R2: 1 the out end, 2 the
  /// in end, 0 not known, the whole channel)
  void _keepHints() {
    for (final (call, outName, inName) in _pairs) {
      final outMoved = _moved.containsKey(outName);
      final inMoved = _moved.containsKey(inName);
      var keep = 0;
      if (inMoved && !outMoved) keep = 1;
      if (outMoved && !inMoved) keep = 2;
      call.args.add(IntLitNode(keep)..loc = call.loc);
    }
  }

  /// An end given to spawn is used there only: no other access of it in the
  /// function, before or after
  void checkMoves(FuncDeclNode f) {
    for (final c in _creates) {
      if (chanOps[c]?.op == 'create') {
        throw CompileError("chan.create() gives a channel's two ends: ${_createForm('')}")
            .at(c.loc ?? '');
      }
    }
    _keepHints();
    if (_moved.isEmpty || f.body == null) return;
    rewriteTree(f.body!, (x) {
      if (x is VarAccessNode && _moved.containsKey(x.name) && !_spawnUses.contains(x)) {
        throw CompileError("'${sourceName(x.name)}' went to the child with spawn "
                '(${_moved[x.name]}): this process can\'t use it (PM-685)')
            .at(x.loc ?? '');
      }
      return x;
    });
  }

  AstNode _spawn(CallNode n, String name) {
    final f = procs[name];
    if (f == null) {
      throw CompileError(funcParams.containsKey(name)
              ? "'$name' is a function; spawn starts a process ('process $name(...) { ... }')"
              : "spawn: '$name' is not declared")
          .at(n.loc ?? '');
    }
    final problem = spawnableProblem(f);
    if (problem != null) throw CompileError("spawn $name: $problem").at(n.loc ?? '');
    final args = n.args.sublist(1);
    if (args.length != f.params.length) {
      throw CompileError("process '$name' takes ${f.params.length} end"
              "${f.params.length == 1 ? '' : 's'}, and is given ${args.length}")
          .at(n.loc ?? '');
    }
    // How: the ends' channels (4 bits each), how many, and which are in
    AstNode how = IntLitNode(args.length << 8);
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      final want = f.params[i].chanType!;
      final got = _endType(a, ends);
      if (got == null || a is! VarAccessNode) {
        throw CompileError("argument ${i + 1} of spawn $name is ${want.shown}: give it the end "
                'the child is to have, a variable')
            .at(a.loc ?? n.loc ?? '');
      }
      if (!got.sameAs(want)) {
        throw CompileError("argument ${i + 1} of spawn $name is ${want.shown}, and this is "
                '${got.shown}')
            .at(a.loc ?? n.loc ?? '');
      }
      if (_moved.containsKey(a.name)) {
        throw CompileError("'${sourceName(a.name)}' already went to a child (${_moved[a.name]})")
            .at(a.loc ?? n.loc ?? '');
      }
      _moved[a.name] = n.loc ?? 'spawn $name';
      _spawnUses.add(a);
      AstNode part = a;
      if (i > 0) part = BinaryOpNode('<<', a, IntLitNode(4 * i));
      how = BinaryOpNode('|', how, part);
      if (want.isIn) how = BinaryOpNode('|', how, IntLitNode(1 << (12 + i)));
    }
    final out = CallNode(spawnCallName, [n.args[0], how])..loc = n.loc;
    return out;
  }

  /// `(T@ a, @T b) = chan.create();`
  void _tupleEnds(TupleAssignNode n) {
    final e = n.expr;
    final op = e is CallNode ? chanOps[e] : null;
    final declared = n.targets.where((t) => t.chanType != null).toList();
    if (op == null || op.op != 'create') {
      if (declared.isNotEmpty) {
        throw CompileError('channel ends come in a pair from chan.create(): '
                '${_createForm(declared.first.chanType!.elem)}')
            .at(n.loc ?? '');
      }
      return;
    }
    final elem = declared.isEmpty ? '' : declared.first.chanType!.elem;
    final ok = n.targets.length == 2 &&
        declared.length == 2 &&
        declared[0].chanType!.isIn != declared[1].chanType!.isIn &&
        declared.every((t) => t.chanType!.elem == elem);
    if (!ok) {
      throw CompileError('chan.create() gives the two ends of one channel: ${_createForm(elem)}')
          .at(n.loc ?? e.loc ?? '');
    }
    chanOps[e as CallNode] = null;      // an ordinary call from here on
    final outT = declared.firstWhere((t) => !t.chanType!.isIn);
    final inT = declared.firstWhere((t) => t.chanType!.isIn);
    _pairs.add((e, outT.name!, inT.name!));
  }

  bool _isEnd(AstNode e) => _endType(e, ends) != null;

  void run(FuncDeclNode f) {
    final body = f.body;
    if (body == null) return;
    rewriteTree(body, _visit);
    // A received record that went into no variable
    rewriteTree(body, (x) {
      if (_record(x) != null) throw recordInExpression(chanOps[x]!.type.elem).at(x.loc ?? '');
      return x;
    });
  }

  CompileError _misuse(AstNode e, String what) {
    final t = _endType(e, ends)!;
    final name = e is VarAccessNode ? sourceName(e.name) : null;
    final c = name ?? 'c';
    return CompileError("${name == null ? 'this' : "'$name'"} is ${t.shown}: a channel end can't be "
            "$what; use '${t.isIn ? 'x = @$c' : '$c @= x'}' or its methods "
            "(${_methods(t)}), or give it to a parameter of the same type")
        .at(e.loc ?? '');
  }

  static String _methods(ChanType t) => t.isIn ? 'tryRecv, count, ready' : 'trySend, ready';

  /// The channel of a received record, when [e] is `@c` and c carries one
  CallNode? _record(AstNode? e) {
    if (e is! CallNode) return null;
    final op = chanOps[e];
    return op != null && op.op == 'recv' && !_scalars.contains(op.type.elem) ? e : null;
  }

  /// `x = @c`, a record: received into x
  CallNode _into(CallNode recv, AstNode x) {
    final out = CallNode(chanCallName('recvInto'), [recv.args[0], x])..loc = recv.loc;
    chanOps[out] = ChanOp('recvInto', chanOps[recv]!.type);
    return out;
  }

  /// `T x = @c;` where the message is a record: x declared, and the message
  /// received into it
  void _records(BlockNode b) {
    for (var i = 0; i < b.stmts.length; i++) {
      final d = b.stmts[i];
      if (d is! VarDeclNode || d.isConst) continue;
      final recv = _record(d.initExpr);
      if (recv == null) continue;
      d.initExpr = null;
      b.stmts.insert(
          ++i, ExprStmtNode(_into(recv, VarAccessNode(d.name)..loc = recv.loc))..loc = recv.loc);
    }
  }

  AstNode _visit(AstNode n) {
    if (n is BlockNode) {
      _records(n);
      return n;
    }
    if (n is ExprStmtNode) {
      if (_isEnd(n.expr)) throw _misuse(n.expr, 'a statement');
      // @c; with a record: its words are read, and kept nowhere
      final recv = _record(n.expr);
      if (recv != null) {
        n.expr = CallNode(chanCallName('recvDrop'), recv.args)..loc = recv.loc;
        chanOps[n.expr] = ChanOp('recvDrop', chanOps[recv]!.type);
      }
      return n;
    }
    if (n is IfNode && _isEnd(n.cond)) throw _misuse(n.cond, 'a condition');
    if (n is TupleAssignNode) {
      _tupleEnds(n);
      return n;
    }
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
        final to = n.left;
        if (to is CallNode && chanOps[to]?.op == 'recv') {
          final c = sourceName((to.args[0] as VarAccessNode).name);
          throw CompileError("'@$c' receives; to send, write '$c @= x;'").at(n.loc ?? '');
        }
        final record = _record(n.right);
        if (record != null) return _into(record, to);
        if (_endType(to, ends) != null) _adopt(n.right, _endType(to, ends)!);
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
    if (n is WhileNode && _isEnd(n.cond)) throw _misuse(n.cond, 'a condition');
    return n;
  }

  AstNode _call(CallNode n) {
    final spawned = spawnOf[n];
    if (spawned != null) return _spawn(n, spawned);
    if (chanOps[n]?.op == 'create') {
      _creates.add(n);
      return n;
    }
    if (chanOps[n] != null) return n;
    // c @= x, @c and c.method(args): channel operations
    if (isMethodCall(n.name) && n.args.isNotEmpty) {
      final t = _endType(n.args[0], ends);
      final m = methodOfCall(n.name);
      if ((m == chanSendOp || m == chanRecvOp) && (t == null || n.args[0] is! VarAccessNode)) {
        final c = n.args[0];
        final what = c is VarAccessNode && c is! LambdaNode ? "'${sourceName(c.name)}'" : 'this';
        throw CompileError(m == chanSendOp
                ? "'@=' sends on a channel end, a variable declared 'T@ c', and $what is not one"
                : "'@' receives from a channel end, a variable declared '@T c', and $what is not one")
            .at(n.loc ?? '');
      }
      if (t != null) {
        if (n.args[0] is! VarAccessNode) {
          throw CompileError('call a channel end\'s methods on a variable that holds it')
              .at(n.loc ?? '');
        }
        return _operation(n, m, t);
      }
    }
    // A function: an end only to a parameter of its type, and such a
    // parameter only an end
    final params = funcParams[n.name];
    for (var i = 0; i < n.args.length; i++) {
      final a = n.args[i];
      final want = params != null && i < params.length ? params[i] : null;
      if (want != null) _adopt(a, want);
      final at = _endType(a, ends);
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
    final c = sourceName((n.args[0] as VarAccessNode).name);
    String op;
    if (m == chanSendOp) {
      if (t.isIn) throw CompileError("'$c @= x' sends, and '$c' is ${t.shown}").at(n.loc ?? '');
      op = 'send';
    } else if (m == chanRecvOp) {
      if (!t.isIn) throw CompileError("'@$c' receives, and '$c' is ${t.shown}").at(n.loc ?? '');
      op = 'recv';
    } else if (m == 'send') {
      throw CompileError("a message is sent with '@=': '$c @= x;'").at(n.loc ?? '');
    } else if (m == 'recv') {
      throw CompileError("a message is received with '@': 'x = @$c;'").at(n.loc ?? '');
    } else if (m == 'trySend') {
      if (t.isIn) throw CompileError("trySend sends, and '$c' is ${t.shown}").at(n.loc ?? '');
      if (args.length != 1) throw CompileError('trySend takes the message').at(n.loc ?? '');
      op = m;
    } else if (m == 'tryRecv') {
      if (!t.isIn) throw CompileError("tryRecv receives, and '$c' is ${t.shown}").at(n.loc ?? '');
      if (args.length != 1) throw CompileError('tryRecv(x) puts the message in x').at(n.loc ?? '');
      op = m;
    } else if (m == 'count') {
      if (!t.isIn) {
        throw CompileError("count is for a receiving end, and '$c' is ${t.shown}").at(n.loc ?? '');
      }
      if (args.isNotEmpty) throw CompileError('count() takes no arguments').at(n.loc ?? '');
      op = m;
    } else if (m == 'ready') {
      if (args.isNotEmpty) throw CompileError('ready() takes no arguments').at(n.loc ?? '');
      op = m;
    } else {
      throw CompileError("'$c' is ${t.shown}, and has no method '$m': ${_methods(t)}")
          .at(n.loc ?? '');
    }
    for (final a in args) {
      if (_isEnd(a)) throw _misuse(a, 'sent as a message (with spawn, layer 5)');
    }
    final out = CallNode(chanCallName(op), n.args)..loc = n.loc;
    chanOps[out] = ChanOp(op, t);
    return out;
  }
}
