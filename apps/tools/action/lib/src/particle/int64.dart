part of '../compiler.dart';

// ------------------------------------------------------------------------------
// 64-bit integers on Particle (AT-717; road_to_action_tools.md, 4.7)
// ------------------------------------------------------------------------------
//
// A `u64` or `s64` is two registers, the low word in the first, and two words in
// memory, the low word at the lower address. An expression that is worked out
// in 64 bits ([_is64]) leaves its value in R1 (low) and R2 (high); one operand
// waits on the stack while the other is worked out, and is then in R3 and R4.
// As an argument it takes two slots, and as a result two of R1 to R4 (or of the
// words on the stack after them).
//
// Where 32 bits are wanted of such a value, [genExpr] gives its low word. A
// condition looks at both ([_genTruth]).
//
// Adding, multiplying, comparing and shifting by a constant are done in place.
// Dividing and shifting by a variable are calls of lib/int64.asm, which is in
// a program only when something calls it.

extension _Int64 on CodeGen {
  /// Whether [e] is a value that is worked out in 64 bits. (The name of a fixed
  /// array of them is not.)
  bool _is64(AstNode e) {
    try {
      if (e is BinaryOpNode && e.op == '=') return _is64(e.left);
      if (!_is64Operand(e)) return false;
      return !(e is VarAccessNode || e is MemberAccessNode || e is ArrayAccessNode) ||
          _tryConst(e) != null ||
          _kindOf(e) == _Kind.scalar;
    } on CompileError {
      return false;
    }
  }

  bool _isWide(Object? type, [bool isPtr = false]) => !isPtr && _is64Name(type);

  /// A comparison that looks at 64 bits.
  bool _compares64(AstNode e) =>
      e is BinaryOpNode && _isRelationalOp(e.op) && !e.identity && (_is64(e.left) || _is64(e.right));

  /// `lhs op= rhs` that is worked out in 64 bits.
  bool _isCompound64(CompoundAssignNode e) =>
      _is64(e.lhs) || (e.op != '<<=' && e.op != '>>=' && _is64(e.rhs));

  void _const64(BigInt v, int lo, int hi) {
    final bits = v.toUnsigned(64);
    emitImmediate(lo, (bits & _mask32).toInt());
    emitImmediate(hi, (bits >> 32).toInt());
  }

  void _load64(int at, int lo, int hi) {
    emit('LD32    R$lo, (R$at)', 'The low word');
    emit('ADD     R$at, 4');
    emit('LD32    R$hi, (R$at)', 'The high word');
  }

  void _store64(int at, [int lo = 1, int hi = 2]) {
    emit('ST32    (R$at), R$lo', 'The low word');
    emit('ADD     R$at, 4');
    emit('ST32    (R$at), R$hi', 'The high word');
  }

  void _push64(String why) {
    emit('PUSH32  R2', why);
    emit('PUSH32  R1');
    stackOffset += 8;
  }

  void _pop64(int lo, int hi) {
    emit('POP32   R$lo');
    emit('POP32   R$hi');
    stackOffset -= 8;
  }

  /// The address of variable [name] in R14. Changes nothing else.
  void _addressOf64(String name) {
    if (boundAddrs.containsKey(name)) {
      _emitFixedAddr(14, boundAddrs[name]!);
    } else if (locals.containsKey(name)) {
      emitImmediate(14, stackOffset - locals[name]!);
      emit('ADD     R14, R15', "Address of '${sourceName(name)}'");
    } else {
      _emitGlobalAddr(14, name);
    }
  }

  /// The value of [e], in 64 bits, in R1 and R2.
  void _gen64(AstNode e) {
    final c = _tryConst(e);
    if (c != null) {
      _const64(c.value, 1, 2);
      return;
    }
    if (!_is64(e)) {
      // 32 bits, made longer as its own type is
      genExpr(e, 1);
      _extend64(_isSignedOperand(e));
      return;
    }
    switch (e) {
      case VarAccessNode():
        _addressOf64(e.name);
        _load64(14, 1, 2);
      case MemberAccessNode():
        _emitLvalueAddr(e, 14);
        _load64(14, 1, 2);
      case ArrayAccessNode():
        _emitArrayElemAddr(e, 14, 2);
        _load64(14, 1, 2);
      case ConvertNode():
        _gen64(e.expr);
      case UnaryOpNode():
        _gen64(e.operand);
        emit('NOT     R1');
        emit('NOT     R2');
        if (e.op == '-') {
          emit('ADD     R1, 1');
          emit('LD      R3, R1');
          emit('SEQ     R3, R0', 'The carry');
          emit('ADD     R2, R3');
        }
      case CompoundAssignNode():
        _genCompound64(e);
      case BinaryOpNode() when e.op == '=':
        _genAssign64(e);
      case BinaryOpNode() when e.op == '<<' || e.op == '>>':
        _genShift64(e.op, e.left, e.right, _isSignedOperand(e.left));
      case BinaryOpNode():
        _operands64(e.left, e.right);
        _calc64(e.op, _isSignedBinary(e));
      case CallNode():
        _genCall(e, 1);
      default:
        throw CompileError('this 64-bit value can not be worked out here').at(e.loc);
    }
  }

  /// [genExpr] of a value that goes into a [type]: for a `bool`, both words of
  /// a 64-bit value count.
  void _genFor(Object? type, AstNode e, int reg) {
    if (type != null && cleanName(type) == 'bool' && _is64(e)) {
      _genTruth(e, reg);
    } else {
      genExpr(e, reg);
    }
  }

  /// Index [e] in R[reg]. One past 32 bits becomes the largest that fits, which
  /// is past the end of every array, so the check of its bounds stops it.
  void _genIndex(AstNode e, int reg) {
    if (!boundsCheck || heldAt.containsKey(e) || !_is64(e)) {
      genExpr(e, reg);
      return;
    }
    _gen64(e);
    final fits = newLabel('index');
    emit('FBRA.Z  R2, $fits');
    emit('LD      R1, 0', 'Past the end of any array');
    emit('NOT     R1');
    emitLabel(fits);
    if (reg != 1) emit('LD      R$reg, R1');
  }

  /// The value of argument [e] in R[lo] and the register after it. One that
  /// is a leaf ([_isLeafArg]) changes only those, and R14.
  void _gen64Into(AstNode e, int lo) {
    final hi = lo + 1;
    final c = _tryConst(e);
    if (c != null) {
      _const64(c.value, lo, hi);
    } else if (_is64(e) && e is VarAccessNode) {
      _addressOf64(e.name);
      _load64(14, lo, hi);
    } else if (!_is64(e) && _isLeafArg(e)) {
      genExpr(e, lo);
      _extend64(_isSignedOperand(e), lo, hi);
    } else {
      _gen64(e);
      if (lo == 1) return;
      emit('LD      R$hi, R2');
      emit('LD      R$lo, R1');
    }
  }

  /// R[hi] is the high word of the 32 bits in R[lo], made 64.
  void _extend64(bool signed, [int lo = 1, int hi = 2]) {
    if (!signed) {
      emit('LD      R$hi, 0', 'Made 64 bits');
      return;
    }
    emit('LD      R$hi, R$lo', 'Made 64 bits: its sign');
    emit('SSLT    R$hi, 0');
    emit('NEG     R$hi');
  }

  /// Gives a 64-bit parameter in slots [slot] and [slot] + 1 a home, with its
  /// words together, the low one first. Past the fourth slot they are so.
  void _bindParam64(int slot, String name) {
    if (slot > 4) {
      locals[name] = -(slot - 5) * 4;
      return;
    }
    if (slot == 4) {
      emitImmediate(14, stackOffset);
      emit('ADD     R14, R15');
      emit('LD32    R13, (R14)', "The high word of '$name', from the stack");
    }
    emit('PUSH32  R${slot == 4 ? 13 : slot + 1}', "Spill param '$name'");
    emit('PUSH32  R$slot');
    stackOffset += 8;
    locals[name] = stackOffset;
  }

  /// The values of [left], in R1 and R2, and of [right], in R3 and R4.
  void _operands64(AstNode left, AstNode right) {
    final c = _tryConst(right);
    // The conversion of a 64-bit value to the other 64-bit type is nothing
    while (right is ConvertNode && _isWide(right.typeName) && _is64(right.expr)) {
      right = right.expr;
    }
    if (c != null) {
      _gen64(left);
      _const64(c.value, 3, 4);
      return;
    }
    if (right is VarAccessNode && _is64(right) && !_hasEffects(left)) {
      _gen64(left);
      _addressOf64(right.name);
      _load64(14, 3, 4);
      return;
    }
    _gen64(left);
    _push64('The left value');
    _gen64(right);
    emit('LD      R3, R1');
    emit('LD      R4, R2');
    _pop64(1, 2);
  }

  /// R1:R2 = R1:R2 [op] R3:R4.
  void _calc64(String op, bool signed) {
    switch (op) {
      case '+':
        emit('ADD     R1, R3');
        emit('LD      R13, R1');
        emit('SLT     R13, R3', 'The carry');
        emit('ADD     R2, R4');
        emit('ADD     R2, R13');
      case '-':
        emit('LD      R13, R1');
        emit('SLT     R13, R3', 'The borrow');
        emit('SUB     R1, R3');
        emit('SUB     R2, R4');
        emit('SUB     R2, R13');
      case '*':
        emit('LD      R13, R1');
        emit('MULH    R13, R3', 'The high word of the low words');
        emit('MULL    R2, R3');
        emit('MULL    R4, R1');
        emit('MULL    R1, R3');
        emit('ADD     R2, R4');
        emit('ADD     R2, R13');
      case '/':
        _callRoutine64(signed ? 'sdiv' : 'div');
      case '%':
        _callRoutine64(signed ? 'smod' : 'mod');
      case '&' || '|' || '^':
        final ins = const {'&': 'AND', '|': 'OR ', '^': 'XOR'}[op]!;
        emit('$ins     R1, R3');
        emit('$ins     R2, R4');
      default:
        throw StateError("no 64-bit '$op'");
    }
  }

  void _callRoutine64(String name) {
    _uses64Routines = true;
    emit('RCALL   _i64_$name');
  }

  void _shiftImm(String ins, int reg, int by) {
    for (var left = by; left > 0; left -= 15) {
      emit('${ins.padRight(7)} R$reg, ${left < 15 ? left : 15}');
    }
  }

  /// The value of [left] shifted by the value of [by], of which 0 to 63 count.
  void _genShift64(String op, AstNode left, AstNode by, bool signed) {
    final c = _tryConst(by);
    _gen64(left);
    if (c == null) {
      if (_isLoadOnly(by) && !_hasEffects(left)) {
        genExpr(by, 3);
      } else {
        _push64('The value to shift');
        genExpr(by, 1);
        emit('LD      R3, R1', 'By how much');
        _pop64(1, 2);
      }
      _callRoutine64(op == '<<' ? 'shl' : signed ? 'sar' : 'shr');
      return;
    }
    _shiftConst64(op, (c.value & BigInt.from(63)).toInt(), signed);
  }

  void _shiftConst64(String op, int n, bool signed) {
    if (n == 0) return;
    final right = signed ? 'ASHIFTR' : 'SHIFTR';
    if (op == '<<') {
      if (n >= 32) {
        emit('LD      R2, R1', '<< $n');
        emit('LD      R1, 0');
        _shiftImm('SHIFTL', 2, n - 32);
        return;
      }
      emit('LD      R3, R1', '<< $n: what goes into the high word');
      _shiftImm('SHIFTR', 3, 32 - n);
      _shiftImm('SHIFTL', 1, n);
      _shiftImm('SHIFTL', 2, n);
      emit('OR      R2, R3');
      return;
    }
    if (n >= 32) {
      emit('LD      R1, R2', '>> $n');
      if (signed) {
        emit('SSLT    R2, 0');
        emit('NEG     R2');
      } else {
        emit('LD      R2, 0');
      }
      _shiftImm(right, 1, n - 32);
      return;
    }
    emit('LD      R3, R2', '>> $n: what goes into the low word');
    _shiftImm('SHIFTL', 3, 32 - n);
    _shiftImm('SHIFTR', 1, n);
    _shiftImm(right, 2, n);
    emit('OR      R1, R3');
  }

  /// `left op right`, looking at 64 bits: 0 or 1 in R1.
  void _genCompare64(BinaryOpNode e) {
    _operands64(e.left, e.right);
    final op = e.op;
    if (op == '==' || op == '!=') {
      emit('XOR     R1, R3');
      emit('XOR     R2, R4');
      emit('OR      R1, R2', 'Where they differ');
      emit('NEZ     R1');
      if (op == '==') emit('XOR     R1, 1');
      return;
    }
    // a < b: the high words say so, or they are the same and the low ones do.
    // a > b is b < a
    final less = _isSignedBinary(e) ? 'SSLT   ' : 'SLT    ';
    final swap = op == '>' || op == '<=';
    final (al, ah, bl, bh) = swap ? (3, 4, 1, 2) : (1, 2, 3, 4);
    emit('SLT     R$al, R$bl', 'The low words');
    emit('LD      R13, R$ah');
    emit('SEQ     R13, R$bh');
    emit('AND     R$al, R13');
    emit('$less R$ah, R$bh', 'The high words');
    emit('OR      R$al, R$ah');
    if (al != 1) emit('LD      R1, R$al');
    if (op == '<=' || op == '>=') emit('XOR     R1, 1');
  }

  /// R[reg] is 0 when [e] is, and else not: what a condition looks at.
  void _genTruth(AstNode e, [int reg = 1]) {
    if (!_is64(e)) {
      genExpr(e, reg);
      return;
    }
    _gen64(e);
    emit('OR      R1, R2', 'Either word');
    if (reg != 1) emit('LD      R$reg, R1');
  }

  /// `left = right`, with a 64-bit left side; the value is left in R1 and R2.
  void _genAssign64(BinaryOpNode e) {
    _assignValueUnused = false;
    final left = e.left, right = e.right;
    if (left is VarAccessNode) {
      _gen64(right);
      _addressOf64(left.name);
      _store64(14);
      return;
    }
    if (left is MemberAccessNode) {
      _emitLvalueAddr(left, 13);
      emit('PUSH32  R13', 'Where the field is');
      stackOffset += 4;
      _gen64(right);
      emit('POP32   R13', 'Where the field is');
      stackOffset -= 4;
      _store64(13);
      return;
    }
    final element = left as ArrayAccessNode;
    final hold = _partsToHold(element, [right]);
    _hold(hold);
    _gen64(right);
    _push64('The value');
    _emitArrayElemAddr(element, 14, 2, true);
    _pop64(1, 2);
    _store64(14);
    _release(hold);
  }

  /// `lhs op= rhs`, worked out in 64 bits: the old value is read first, then
  /// the right side. The value is left in R1 and R2.
  void _genCompound64(CompoundAssignNode e) {
    final op = e.op.substring(0, e.op.length - 1);
    final lhs = e.lhs;
    final (tName, isPtr) = _getExprType(lhs);
    final wide = _isWide(tName, isPtr);
    final signed = _isSignedCompound(tName, e.rhs);
    if (lhs is VarAccessNode && wide && op != '<<' && op != '>>' && !_hasEffects(e.rhs)) {
      _operands64(lhs, e.rhs);
      _calc64(op, signed);
      _addressOf64(lhs.name);
      _store64(14);
      return;
    }
    final hold = lhs is ArrayAccessNode ? _partsToHold(lhs, [e.rhs], effects: true) : <AstNode>[];
    _hold(hold);
    if (lhs is MemberAccessNode) {
      _emitLvalueAddr(lhs, 13);
      emit('PUSH32  R13', 'Where the field is');
      stackOffset += 4;
      if (wide) {
        _load64(13, 1, 2);
      } else {
        _emitLoadTyped(1, 13, tName, isPtr);
      }
    } else if (wide) {
      _gen64(lhs);
    } else {
      genExpr(lhs, 1);
    }
    if (!wide) {
      // A smaller number, made 64 bits
      _extend64(_isSignedName(cleanName(tName)));
    }
    final c = _tryConst(e.rhs);
    if (op == '<<' || op == '>>') {
      if (c != null) {
        _shiftConst64(op, (c.value & BigInt.from(63)).toInt(), _isSignedName(cleanName(tName)));
      } else {
        _push64('The value before');
        genExpr(e.rhs, 1);
        emit('LD      R3, R1', 'By how much');
        _pop64(1, 2);
        _callRoutine64(op == '<<' ? 'shl' : _isSignedName(cleanName(tName)) ? 'sar' : 'shr');
      }
    } else {
      if (c != null) {
        _const64(c.value, 3, 4);
      } else {
        _push64('The value before');
        _gen64(e.rhs);
        emit('LD      R3, R1');
        emit('LD      R4, R2');
        _pop64(1, 2);
      }
      _calc64(op, signed);
    }
    if (cleanName(tName) == 'bool') {
      emit('OR      R1, R2', 'Either word');
      emit('NEZ     R1', 'Store as a bool: 0 or 1');
    }
    void store(int at) => wide ? _store64(at) : _emitStoreTyped(at, 1, tName, isPtr);
    if (lhs is MemberAccessNode) {
      emit('POP32   R13', 'Where the field is');
      stackOffset -= 4;
      store(13);
    } else if (lhs is VarAccessNode && regLocals.containsKey(lhs.name)) {
      _storeLocal(lhs.name, 1);
    } else if (lhs is VarAccessNode) {
      _addressOf64(lhs.name);
      store(14);
    } else {
      _push64('The new value');
      _emitArrayElemAddr(lhs as ArrayAccessNode, 14, 2, true);
      _pop64(1, 2);
      store(14);
    }
    _release(hold);
  }

  /// `for` with a 64-bit variable, whose start and end are 64 bits too. The
  /// rules are those of [_genSteppedFor]: a pass follows only when the whole
  /// step fits before the end, so the variable never wraps.
  void _genFor64(ForRangeNode stmt, String lblEnd) {
    final loopLine = _debugAt;
    final v = VarAccessNode(stmt.varName)..loc = stmt.loc;
    final end = VarAccessNode(loopEndName(stmt.varName))..loc = stmt.loc;
    void set(VarAccessNode to, AstNode value) {
      _gen64(value);
      _addressOf64(to.name);
      _store64(14);
    }

    set(v, stmt.startExpr);
    set(end, stmt.endExpr);
    final constant = stmt.stepExpr == null ? 1 : stmt.stepConst;
    AstNode step = IntLitNode(constant ?? 1);
    if (constant == null) {
      final by = VarAccessNode(loopStepName(stmt.varName));
      set(by, stmt.stepExpr!);
      if (boundsCheck) {
        final ok = newLabel('step_ok');
        _genCondJumpTrue(BinaryOpNode('>', stmt.stepSigned ? ConvertNode('s64', by) : by, IntLitNode(0)), ok);
        emit('TRAP    15', "The step of the loop over '${sourceName(stmt.varName)}' is not more than 0");
        emitLabel(ok);
      }
      step = by;
    }
    void move() => _genCompound64(CompoundAssignNode(stmt.isDown ? '-=' : '+=', v, step));
    // How far it is from the end, which may be more than an s64 holds
    AstNode left(AstNode a, AstNode b) => ConvertNode('u64', BinaryOpNode('-', a, b));

    final lblBody = newLabel('for_body');
    final lblNext = newLabel('for_step');
    void body() {
      emitLabel(lblBody);
      flowStack.add(_FlowContext.loop(lblNext));
      genStmt(stmt.body);
      flowStack.removeLast();
    }

    if (stmt.isDown) {
      emit('JUMP    $lblNext', 'The test and the step are below the body');
      body();
      emitLabel(lblNext);
      _debugGoOn(loopLine);
      _genCondJump(BinaryOpNode('>=', v, end), lblEnd);
      _genCondJump(BinaryOpNode('>=', left(v, end), step), lblEnd);
      move();
      emit('JUMP    $lblBody', 'Round again');
    } else if (constant == 1) {
      final lblTest = newLabel('for_test');
      emit('JUMP    $lblTest', 'The test is below the body');
      body();
      emitLabel(lblNext);
      _debugGoOn(loopLine);
      move();
      emitLabel(lblTest);
      _genCondJumpTrue(BinaryOpNode('<', v, end), lblBody);
    } else {
      _genCondJump(BinaryOpNode('<', v, end), lblEnd);
      body();
      emitLabel(lblNext);
      _debugGoOn(loopLine);
      if (_writes(stmt.body, stmt.varName)) _genCondJump(BinaryOpNode('<', v, end), lblEnd);
      _genCondJump(BinaryOpNode('>', left(end, v), step), lblEnd);
      move();
      emit('JUMP    $lblBody', 'Round again');
    }
    emitLabel(lblEnd);
  }

  /// The dispatch of a switch on a 64-bit value.
  void _genSwitchTests64(SwitchNode stmt, List<(int, String)> cases) {
    _gen64(stmt.expr);
    for (final (_, label) in cases) {
      final value = _caseValues[label]!;
      final skip = newLabel('case_skip');
      _const64(value, 3, 4);
      emit('XOR     R3, R1');
      emit('XOR     R4, R2');
      emit('OR      R3, R4', 'Where they differ');
      emit('FBRA.NZ R3, $skip');
      emit('JUMP    $label', 'Wide branch to case target');
      emitLabel(skip);
    }
  }

  /// The words that a value of [type] takes in registers or on the stack.
  int _words(Object? type, bool isPtr) => _isWide(type, isPtr) ? 2 : 1;

  /// The place of each of the values [ret] among the words of the result, and
  /// how many words there are.
  (List<int>, int) _resultWords(List ret) {
    final at = <int>[];
    var n = 0;
    for (final r in ret) {
      final (t, p) = r as TupleElemType;
      at.add(n);
      n += _words(t, p);
    }
    return (at, n);
  }

  bool _has64(List ret) => ret.any((r) => _isWide((r as TupleElemType).$1, r.$2));

  /// `return (a, b, ...)` with a 64-bit value in it. Gives the number of words.
  int _genTupleReturn64(TupleReturnNode stmt, List rets) {
    final (_, words) = _resultWords(rets);
    for (var i = 0; i < stmt.exprs.length; i++) {
      final (t, p) = rets[i] as TupleElemType;
      if (_isWide(t, p)) {
        _gen64(stmt.exprs[i]);
        // The first word is pushed first, as every other value is
        emit('PUSH32  R1', 'Save tuple return elem ${i + 1}');
        emit('PUSH32  R2');
        stackOffset += 8;
        continue;
      }
      _genResult(stmt.exprs[i], 1, p ? null : t);
      if (!p) _normalizeBool(t, stmt.exprs[i], 1);
      emit('PUSH32  R1', 'Save tuple return elem ${i + 1}');
      stackOffset += 4;
    }
    final slots = funcSignatures[currentFuncName]!.params.fold(0, (n, p) => n + p.slots);
    for (var i = words - 1; i >= 4; i--) {
      emit('POP32   R1', 'Word ${i + 1} of the results');
      stackOffset -= 4;
      emitImmediate(14, stackOffset + ((slots > 4 ? slots - 4 : 0) + i - 4) * 4);
      emit('ADD     R14, R15');
      emit('ST32    (R14), R1', 'It goes back on the stack');
    }
    for (var i = (words > 4 ? 4 : words) - 1; i >= 0; i--) {
      emit('POP32   R${i + 1}', 'Word ${i + 1} of the results');
      stackOffset -= 4;
    }
    return words;
  }

  /// `(a, b, ...) = f()` with a 64-bit value in it.
  void _genTupleAssign64(TupleAssignNode stmt, List rets) {
    final (at, words) = _resultWords(rets);
    final onStack = words > 4 ? words - 4 : 0;
    _keepStackResults = onStack > 0;
    genExpr(stmt.expr, 1);
    // The words in registers go on the stack too: all are then in one place,
    // the first at the lowest address
    final inRegs = words > 4 ? 4 : words;
    for (var r = inRegs; r >= 1; r--) {
      emit('PUSH32  R$r', 'Word $r of the results');
    }
    stackOffset += inRegs * 4;
    for (var i = 0; i < stmt.targets.length; i++) {
      final target = stmt.targets[i];
      if (target.isWildcard) continue;
      final name = target.name!;
      final t = typeOf(name);
      final (rt, rp) = rets[i] as TupleElemType;
      if (at[i] == 0) {
        emit('LD      R14, R15');
      } else {
        emitImmediate(14, at[i] * 4);
        emit('ADD     R14, R15');
      }
      final from = _isWide(rt, rp), to = _isWide(t.name, t.isPtr);
      if (from) {
        _load64(14, 1, 2);
      } else {
        emit('LD32    R1, (R14)', 'Value ${i + 1}');
        if (to) {
          _extend64(_isSignedName(cleanName(rt)));
        }
      }
      if (cleanName(t.name) == 'bool' && !t.isPtr && cleanName(rt) != 'bool') {
        if (from) emit('OR      R1, R2', 'Either word');
        emit('NEZ     R1', 'Store as a bool: 0 or 1');
      }
      if (regLocals.containsKey(name)) {
        _storeLocal(name, 1);
        continue;
      }
      _addressOf64(name);
      if (to) {
        _store64(14);
      } else {
        _emitStoreTyped(14, 1, t.name, t.isPtr || t.isRef);
      }
    }
    emitImmediate(14, (inRegs + onStack) * 4);
    emit('ADD     R15, R14', 'Release the results');
    stackOffset -= (inRegs + onStack) * 4;
  }
}
