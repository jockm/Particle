part of '../compiler.dart';

// Locals in registers (Road to fast Action, step 1).
//
// R5 to R10 are preserved across a call (memory_map_and_conventions.md,
// "Register Roles"), so a function may keep up to six of its locals and
// parameters there for its whole body, saving those it uses on entry and
// restoring them on the way out. A local qualifies only when nothing needs
// its address: a u32 or s32 scalar, every use of which is a plain read, the
// target of `=` or an `op=`, a for loop's variable, or a tuple's target.
// Anything else keeps it in the frame. The most used go first, uses inside
// loops counting more. A register local has no frame slot (it isn't in
// `locals`); a path that would take its address stops with an internal error
// (_emitLvalueAddr, _emitGlobalAddr) rather than compile it wrongly.
//
// An open-array parameter of one dimension (step 1b) is two words, its
// address and its length; both go into registers, as a pair, when the
// array is only indexed (`a[i]`) and asked its `.len` or `.capacity`. Its
// elements must be numbers: not strings, records or references. The pair
// is named as the frame names it: the array's name for the address,
// lenName for the length.

/// The registers locals may live in, in the order they are given out.
const List<int> _localRegs = [5, 6, 7, 8, 9, 10];

/// Whether inline assembly names R5 to R10, or swaps the register banks:
/// then the function keeps every local in its frame. (A routine it calls
/// keeps R5-R10, by the ABI.)
bool _asmTouchesLocalRegs(String text) =>
    RegExp(r'\bR(5|6|7|8|9|10)\b|XCHG', caseSensitive: false).hasMatch(text);

extension _RegLocals on CodeGen {
  /// The locals and parameters of [func] that live in registers: name to
  /// register. Empty when the function doesn't qualify at all.
  Map<String, int> _pickRegLocals(FuncDeclNode func) {
    if (!optimize) return {};
    if (func.isTask || (func.trapExpr != null && !func.isMbox) || func.isInline || func.isAsm || func.body == null) {
      return {};
    }
    // Parameters past the fourth slot are on the caller's stack, above the
    // return address: the saved registers would move them (not worth it)
    var slots = 0;
    for (final p in func.params) {
      slots += p.isOpenArr ? 1 + p.openRank : _isWide(p.type, p.isPtr) ? 2 : 1;
    }
    if (slots > 4) return {};

    bool scalar32(Object typeName, bool isPtr, ChanType? chan) {
      if (isPtr || chan != null || typeName is! String) return false;
      final t = cleanName(typeName);
      return t == 'u32' || t == 's32';
    }

    final weight = <String, int>{};
    final params = <String>{};
    // Open arrays of one dimension whose address and length may be a pair
    final open = <String>{};
    for (final p in func.params) {
      if (p.isOpenArr &&
          p.openRank == 1 &&
          !p.isRefArray &&
          p.chanType == null &&
          cleanName(p.type) != 'string' &&
          !structs.containsKey(cleanName(p.type))) {
        open.add(p.name);
        weight[p.name] = 0;
        weight[lenName(p.name)] = 0;
      }
    }
    for (final p in func.params) {
      if (!p.isOpenArr && !p.isRefArray && scalar32(p.type, p.isPtr, p.chanType)) {
        weight[p.name] = 0;
        params.add(p.name);
      }
    }
    void scope(LocalScope s) {
      for (final d in s.decls) {
        if (d.dimExprs.isEmpty &&
            !d.isConst &&
            d.boundAddrExpr == null &&
            !d.isRefArray &&
            !d.isRefDecl &&
            !d.isFast &&
            !d.isVolatile &&
            d.initList == null &&
            scalar32(d.typeName, d.isPtr, d.chanType)) {
          weight[d.name] = 0;
        }
      }
      for (final c in s.children) {
        scope(c);
      }
    }

    if (func.scopes != null) scope(func.scopes!);
    if (weight.isEmpty) return {};

    final bad = <String>{};
    var hasAsm = false;

    // Every variable used anywhere under [n] keeps its frame slot
    void allBad(AstNode n) {
      rewriteTree(n, (x) {
        if (x is VarAccessNode) bad.add(x.name);
        if (x is AsmNode && _asmTouchesLocalRegs(x.asmText)) hasAsm = true;
        return x;
      });
    }

    void use(String name, int depth, [int times = 1]) {
      final w = weight[name];
      if (w == null) return;
      var add = times;
      for (var i = 0; i < depth && i < 4; i++) {
        add *= 8;
      }
      weight[name] = w + add;
    }

    void visit(AstNode? n, int depth) {
      if (n == null) return;
      switch (n) {
        case LambdaNode():
          // A function of its own: its name here is its address
          break;
        case VarAccessNode():
          // An open array named on its own (an argument, even to osCall,
          // which takes its address) is in the frame
          if (open.contains(n.name)) {
            bad.add(n.name);
          } else {
            use(n.name, depth);
          }
        case IntLitNode() || FloatLitNode() || StringLitNode() || BreakNode() || ContinueNode():
          break;
        case DefaultLabelNode():
          break;
        case AsmNode():
          // Assembly can't name a local; it may only change R5-R10 itself
          if (_asmTouchesLocalRegs(n.asmText)) hasAsm = true;
        case BlockNode():
          for (final s in n.stmts) {
            visit(s, depth);
          }
        case VarDeclNode():
          visit(n.initExpr, depth);
          if (n.boundAddrExpr != null) allBad(n.boundAddrExpr!);
          if (n.initList != null) allBad(n.initList!);
        case IfNode():
          visit(n.cond, depth);
          visit(n.thenBody, depth);
          visit(n.elseBody, depth);
        case WhileNode():
          visit(n.cond, depth + 1);
          visit(n.body, depth + 1);
        case ForRangeNode():
          visit(n.startExpr, depth);
          visit(n.endExpr, depth);
          use(n.varName, depth + 1, 3);
          use(loopEndName(n.varName), depth + 1);
          if (n.stepExpr != null) {
            visit(n.stepExpr, depth);
            if (n.stepConst == null) use(loopStepName(n.varName), depth + 1);
          }
          visit(n.body, depth + 1);
        case SwitchNode():
          visit(n.expr, depth);
          visit(n.body, depth);
        case CaseLabelNode():
          break;
        case ReturnNode():
          visit(n.expr, depth);
        case TupleReturnNode():
          for (final e in n.exprs) {
            visit(e, depth);
          }
        case TupleAssignNode():
          visit(n.expr, depth);
          for (final t in n.targets) {
            if (t.name != null) use(t.name!, depth);
          }
        case ExprStmtNode():
          visit(n.expr, depth);
        case VerifyNode():
          visit(n.cond, depth);
        case BinaryOpNode():
          visit(n.left, depth);
          visit(n.right, depth);
        case UnaryOpNode():
          if (n.op == '-' || n.op == '~' || n.op == '!') {
            visit(n.operand, depth);
          } else {
            allBad(n);
          }
        case CompoundAssignNode():
          visit(n.lhs, depth);
          visit(n.rhs, depth);
        case ConvertNode():
          visit(n.expr, depth);
        case ArrayAccessNode():
          final b = n.base;
          if (b is VarAccessNode && open.contains(b.name)) {
            // Indexing an open array reads its address and (to check the
            // index) its length
            use(b.name, depth);
            if (boundsCheck) use(lenName(b.name), depth);
          } else {
            allBad(n.base);
          }
          visit(n.index, depth);
        case MemberAccessNode(expr: VarAccessNode(name: final a), member: 'len' || 'capacity')
            when open.contains(a):
          use(lenName(a), depth);
        case MemberAccessNode():
          // A field of an element (`ps[i].x`, `ps[i].p.x`): the record's
          // address is needed, but the index is only read (step 5)
          AstNode e = n.expr;
          while (e is MemberAccessNode) {
            e = e.expr;
          }
          if (e is ArrayAccessNode && e.base is! ArrayAccessNode) {
            allBad(e.base);
            visit(e.index, depth);
          } else {
            allBad(n);
          }
        case SliceNode():
          allBad(n.base);
          visit(n.startExpr, depth);
          visit(n.endExpr, depth);
        case HeapArrayAllocNode():
          visit(n.countExpr, depth);
        case HeapStringAllocNode():
          visit(n.capExpr, depth);
        case HeapArrayResizeNode():
          allBad(n.expr);
          visit(n.newLenExpr, depth);
        case CallNode():
          _visitCallArgs(n, (a, ok) => ok ? visit(a, depth) : allBad(a));
        default:
          // Anything else (a member's base, a reference, a free, sizeof,
          // exists, a channel operation, ...) may need an address
          allBad(n);
      }
    }

    visit(func.body, 0);
    if (hasAsm) return {};
    // Any other use of an open array keeps both its words in the frame
    for (final a in open) {
      if (bad.contains(a)) bad.add(lenName(a));
    }

    // Not one of the names the code generator also looks up elsewhere. An
    // open array's pair is one choice, weighed as both its words
    final lens = {for (final a in open) lenName(a)};
    final picked = <String>[];
    for (final e in weight.entries) {
      final n = e.key;
      if (bad.contains(n) || lens.contains(n)) continue;
      if (open.contains(n)) weight[n] = e.value + weight[lenName(n)]!;
      if (globals.contains(n) ||
          constants.containsKey(n) ||
          funcSignatures.containsKey(n) ||
          inlineFuncs.containsKey(n) ||
          boundAddrs.containsKey(n) ||
          fastAddrs.containsKey(n)) {
        continue;
      }
      // Saving and restoring a register costs two instructions a call: a
      // parameter or local used only once or twice isn't worth it
      if (e.value < 3) continue;
      picked.add(n);
    }
    picked.sort((a, b) {
      final c = weight[b]!.compareTo(weight[a]!);
      return c != 0 ? c : a.compareTo(b);
    });
    final out = <String, int>{};
    var next = 0;
    for (final n in picked) {
      if (open.contains(n)) {
        if (next + 2 > _localRegs.length) continue;
        out[n] = _localRegs[next++];
        out[lenName(n)] = _localRegs[next++];
      } else if (next < _localRegs.length) {
        out[n] = _localRegs[next++];
      }
    }
    return out;
  }

  /// Calls [f] with each argument of [call] and whether a scalar there is
  /// only read: a parameter taken by value of a function or inline function
  /// whose signature is known. Anything else (a builtin, a method, a
  /// channel operation, a call through a variable) may take its address.
  void _visitCallArgs(CallNode call, void Function(AstNode arg, bool byValue) f) {
    final inl = inlineFuncs[call.name];
    if (inl != null) {
      for (var i = 0; i < call.args.length; i++) {
        final byValue = i < inl.params.length &&
            !inl.params[i].isOpenArr &&
            !(structs.containsKey(cleanName(inl.params[i].type)) && !inl.params[i].isPtr);
        f(call.args[i], byValue);
      }
      return;
    }
    final sig = funcSignatures[call.name];
    if (sig == null || locals.containsKey(call.name) || globals.contains(call.name)) {
      for (final a in call.args) {
        f(a, false);
      }
      return;
    }
    for (var i = 0; i < call.args.length; i++) {
      final ps = i < sig.params.length ? sig.params[i] : null;
      final byValue = ps != null &&
          !ps.isOpen &&
          !ps.isRefArray &&
          !(ps.type != null && structs.containsKey(cleanName(ps.type!)) && !ps.isPtr);
      f(call.args[i], byValue);
    }
  }

  /// Loads local [name] into [reg]: from its register, or from its frame
  /// slot (the code the frame always had).
  void _loadLocal(String name, int reg, [String comment = '']) {
    final r = regLocals[name];
    if (r != null) {
      if (r != reg) emit('LD      R$reg, R$r', comment.isEmpty ? "'$name' (in R$r)" : comment);
      return;
    }
    final off = stackOffset - locals[name]!;
    emitImmediate(14, off);
    emit('ADD     R14, R15');
    emit('LD32    R$reg, (R14)', comment);
  }

  /// Stores [reg] into local [name] (a 32-bit one).
  void _storeLocal(String name, int reg, [String comment = '']) {
    final r = regLocals[name];
    if (r != null) {
      if (r != reg) emit('LD      R$r, R$reg', comment.isEmpty ? "'$name' (in R$r)" : comment);
      return;
    }
    final off = stackOffset - locals[name]!;
    emitImmediate(14, off);
    emit('ADD     R14, R15');
    emit('ST32    (R14), R$reg', comment);
  }

  /// Loads the length of open array [name] into [reg] when it is in a
  /// register (step 1b); false when it is in the frame, and nothing emitted.
  bool _openLenInReg(String name, int reg, String comment) {
    final r = regLocals[lenName(name)];
    if (r == null) return false;
    if (r != reg) emit('LD      R$reg, R$r', comment);
    return true;
  }

  /// Stops with an internal error: a register local reached a path that
  /// needs its address, which _pickRegLocals should have ruled out.
  void _noRegLocal(String name) {
    if (regLocals.containsKey(name)) {
      throw StateError("internal: local '${sourceName(name)}' is in R${regLocals[name]}, "
          'but this needs its address (reg_locals.dart)');
    }
  }
}
