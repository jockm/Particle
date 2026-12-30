part of '../compiler.dart';

extension _Statements on CodeGen {
  /// A record that is a global, or in an array or a field, and not a
  /// reference to one.
  bool _isRecordInPlace(AstNode e) =>
      (e is VarAccessNode || e is MemberAccessNode || e is ArrayAccessNode) && _kindOf(e) == _Kind.record;

  /// The value a function returns, into [reg]: of a record, its address.
  void _genResult(AstNode e, int reg, [Object? type]) {
    if (_isRecordInPlace(e)) {
      _emitLvalueAddr(e, reg);
    } else {
      _genFor(type, e, reg);
    }
  }

  /// Keeps the function's result, in R1 to R[n], while the deferred code of a
  /// `return` runs ([ReturnNode.holds]).
  void _holdResult(int n) {
    for (var i = 1; i <= n; i++) {
      emit('PUSH32  R$i', 'The result, while the deferred code runs');
      stackOffset += 4;
    }
    _heldResults.add(n);
  }

  void genStmt(AstNode stmt) {
    // A loop's body that is one statement: a block for the loop's variable
    final loop = stmt is BlockNode ? null : _debugLoops.remove(stmt);
    if (loop != null) {
      _debugNote('open');
      _debugDeclaration(loop);
    }
    _genStmt(stmt);
    if (loop != null) _debugNote('close');
  }

  void _genStmt(AstNode stmt) {
    _debugLine(stmt);
    if (stmt is BlockNode) {
      genBlock(stmt);
      return;
    } else if (stmt is AsmNode) {
      for (final l in _splitLines(stmt.asmText)) {
        if (l.trim().isNotEmpty) {
          asm.add('    ${l.trim()}');
        }
      }
      return;
    } else if (stmt is BreakNode) {
      emit('JUMP    ${breakStack.last}', 'Break jump');
      return;
    } else if (stmt is ContinueNode) {
      final ctx = flowStack.last;
      if (stmt.implied) {
        // The next label follows: nothing to jump over
        ctx.goesOn = true;
        return;
      }
      if (ctx.isSwitch) {
        // Fall through into the next case (or leave the switch after the last)
        final next = ctx.currentCase + 1;
        final target =
            next < ctx.caseLabels.length ? ctx.caseLabels[next] : ctx.endLabel!;
        emit('JUMP    $target', 'Continue: fall through to next case');
      } else {
        // A while loop re-tests its condition above; a for loop steps below.
        const op = 'JUMP';
        emit('$op    ${ctx.loopTarget}', 'Continue: next loop iteration');
      }
      return;
    } else if (stmt is CaseLabelNode) {
      _debugCase();
      if (stmt.label != null) {
        _emitCaseLabel(stmt.label!);
      }
      return;
    } else if (stmt is DefaultLabelNode) {
      _debugCase();
      if (stmt.label != null) {
        _emitCaseLabel(stmt.label!);
      }
      return;
    } else if (stmt is SwitchNode) {
      final lblEnd = newLabel('switch_end');
      breakStack.add(lblEnd);

      final cases = <(int, String)>[];
      final defaultHolder = <String?>[null];
      final orderedLabels = <String>[];
      _collectSwitchLabels(stmt.body, cases, defaultHolder, orderedLabels);

      final wide = _is64(stmt.expr);
      if (wide) _genSwitchTests64(stmt, cases);

      // Evaluate switch discriminant into R1
      if (!wide) genExpr(stmt.expr, 1);

      // Generate dispatch checks without modifying stack
      for (final (val, cLbl) in wide ? const <(int, String)>[] : cases) {
        final lblMatch = newLabel('case_match');
        final lblSkip = newLabel('case_skip');
        emit('LD      R3, R1', 'Copy discriminant for comparison');
        emitImmediate(2, val);
        emit('SUB     R3, R2');
        emit('FBRA.Z  R3, $lblMatch', 'Hop if matched (1 instruction)');
        emit('JUMP    $lblSkip', 'Skip to next case check');
        emitLabel(lblMatch);
        emit('JUMP    $cLbl', 'Wide dispatch to case $val');
        emitLabel(lblSkip);
      }

      // Default or exit branch
      final targetDefault = defaultHolder[0] ?? lblEnd;
      emit('JUMP    $targetDefault', 'Dispatch default or exit');

      // Emit nested body (which contains the CaseLabelNodes and code).
      // Each case ends with an implicit break; 'continue' falls through.
      flowStack.add(_FlowContext.switchBlock(orderedLabels, lblEnd));
      genStmt(stmt.body);
      flowStack.removeLast();

      emitLabel(lblEnd);
      breakStack.removeLast();
      return;
    } else if (stmt is VarDeclNode) {
      if (stmt.isConst) {
        _declareLocalConst(stmt);
        return;
      }
      _resolveVarDecl(stmt);
      if (stmt.boundAddr != null) {
        boundAddrs[stmt.name] = stmt.boundAddr!;
        return;
      }

      if (_declClearsFirst(stmt)) _clearLocal(stmt.name);
      final init = stmt.initExpr;
      if (init != null) {
        if (stmt.typeName == 'string' && init is StringLitNode && !stmt.isPtr) {
          _emitStringInit(stmt.name, init);
          return;
        }
        final cap = _fixedStringCap(VarAccessNode(stmt.name));
        if (cap != null) {
          // A string buffer starts as a copy of another string
          _genStringCopy(VarAccessNode(stmt.name), init, cap);
          return;
        }
        if (stmt.dimExprs.isEmpty && _isWide(stmt.typeName, stmt.isPtr)) {
          _gen64(init);
          _addressOf64(stmt.name);
          _store64(14);
          return;
        }
        final isPlain = !stmt.isLoopItem && !stmt.mustExist;
        if (isPlain && _genIntoRegLocal(stmt.name, init)) return;
        if (stmt.isLoopItem) {
          _genResult(init, 1);
        } else {
          _genFor(stmt.isPtr || stmt.dimExprs.isNotEmpty ? null : stmt.typeName, init, 1);
        }
        if (stmt.mustExist && referenceCheck) backend.genNullTrap(1, 'an item of a loop');
        if (!stmt.isPtr && stmt.dimExprs.isEmpty) _normalizeBool(stmt.typeName, init, 1);
        if (_copiesIntoHeapString(VarAccessNode(stmt.name), init)) _emitHeapStringCopy();
        final name = stmt.name;
        if (init is HeapAllocNode ||
            init is HeapArrayAllocNode ||
            init is HeapStringAllocNode) {
          affineState[name] = 'VALID';
        }
        if (init is HeapArrayAllocNode) {
          dynamicArrays.add(name);
        }
        final t = typeOf(name);
        if (regLocals.containsKey(name)) {
          _storeLocal(name, 1);
          return;
        }
        final offset = stackOffset - locals[name]!;
        emitImmediate(14, offset);
        emit('ADD     R14, R15');
        _emitStoreTyped(14, 1, t.name, t.isPtr);
      }
    } else if (stmt is CompoundAssignNode) {
      genExpr(stmt, 1);
    } else if (stmt is ExprStmtNode) {
      final e = stmt.expr;
      final lhsReg = e is CompoundAssignNode && e.lhs is VarAccessNode ? regLocals[(e.lhs as VarAccessNode).name] : null;
      if (optimize && lhsReg != null && !_isCompound64(e as CompoundAssignNode) && !_orderMatters(e.lhs, e.rhs)) {
        // Nothing reads its value: the operation on the register only (step 7)
        _genCompoundInReg(e.lhs as VarAccessNode, e.op.substring(0, e.op.length - 1), e.rhs, lhsReg);
        return;
      }
      _assignValueUnused = optimize && e is BinaryOpNode && e.op == '=';
      genExpr(e, 1);
      _assignValueUnused = false;
    } else if (stmt is YieldNode) {
      // yield(task, step): task.lc = step; return PK_YIELDED; case step:
      // Step value first: loading it may need R14 (LOAD macro)
      emitImmediate(1, stmt.stepConst);
      _emitLvalueAddr(stmt.taskRef, 14);
      emit('LD16     (R14), R1', 'Set continuation counter');
      final yielded = _pkStatus('PK_YIELDED');
      emitImmediate(1, yielded);
      emit('JUMP    ._epilogue_$currentFuncName');
      emitLabel('._step_${currentFuncName}_${stmt.stepConst}');
      return;
    } else if (stmt is WaitUntilNode) {
      // waitUntil(task, step, cond): case step: if (!cond) { task.lc = step; return PK_WAITING; }
      emitLabel('._step_${currentFuncName}_${stmt.stepConst}');
      final lblContinue = newLabel('wait_cont');
      _genTruth(stmt.cond);
      emit('FBRA.NZ  R1, $lblContinue', 'Condition satisfied, proceed');
      // Step value first: loading it may need R14 (LOAD macro)
      emitImmediate(1, stmt.stepConst);
      _emitLvalueAddr(stmt.taskRef, 14);
      emit('LD16     (R14), R1', 'Set continuation counter');
      final waiting = _pkStatus('PK_WAITING');
      emitImmediate(1, waiting);
      emit('JUMP    ._epilogue_$currentFuncName');
      emitLabel(lblContinue);
      return;
    } else if (stmt is PkExitNode) {
      // pkExit(task): task.lc = 0; return PK_EXITED;
      _emitLvalueAddr(stmt.taskRef, 14);
      emit('LD16     (R14), R0', 'Reset continuation counter (lc = 0)');
      final exited = _pkStatus('PK_EXITED');
      emitImmediate(1, exited);
      emit('JUMP    ._epilogue_$currentFuncName', 'Exit coroutine');
      return;
    } else if (stmt is VerifyNode) {
      return;
    } else if (stmt is TupleReturnNode) {
      final numReturns = stmt.exprs.length;
      // Check if all return expressions are simple leaves (IntLitNode or VarAccessNode)
      // which can safely be placed directly into R1..Rn without evaluation clobbering
      final rets = currentFuncRet.$1 as List;
      if (_has64(rets)) {
        final words = _genTupleReturn64(stmt, rets);
        if (stmt.holds) {
          _holdResult(words > 4 ? 4 : words);
          return;
        }
        emit('JUMP    ._epilogue_$currentFuncName');
        return;
      }
      void asBool(int i, int reg) {
        final (type, isPtr) = rets[i] as TupleElemType;
        if (!isPtr) _normalizeBool(type, stmt.exprs[i], reg);
      }

      final allSimple = numReturns <= 4 &&
          stmt.exprs.every((e) => e is IntLitNode || e is VarAccessNode && !_isRecordInPlace(e));
      if (allSimple) {
        for (var i = 0; i < stmt.exprs.length; i++) {
          genExpr(stmt.exprs[i], i + 1);
          asBool(i, i + 1);
        }
      } else {
        for (var i = 0; i < stmt.exprs.length; i++) {
          _genResult(stmt.exprs[i], 1);
          asBool(i, 1);
          emit('PUSH32  R1', 'Save tuple return elem ${i + 1}');
          stackOffset += 4;
        }
        // The fifth and later: to where the caller keeps room, above the
        // arguments that are on the stack
        final slots = funcSignatures[currentFuncName]!.params.fold(0, (n, p) => n + p.slots);
        for (var i = numReturns - 1; i >= 4; i--) {
          emit('POP32   R1', 'Tuple return elem ${i + 1}');
          stackOffset -= 4;
          emitImmediate(14, stackOffset + ((slots > 4 ? slots - 4 : 0) + i - 4) * 4);
          emit('ADD     R14, R15');
          emit('ST32    (R14), R1', 'It goes back on the stack');
        }
        for (var i = (numReturns > 4 ? 4 : numReturns) - 1; i >= 0; i--) {
          final targetR = i + 1;
          emit('POP32   R$targetR', 'Restore tuple return into R$targetR');
          stackOffset -= 4;
        }
      }
      if (stmt.holds) {
        _holdResult(numReturns > 4 ? 4 : numReturns);
        return;
      }
      emit('JUMP    ._epilogue_$currentFuncName');
    } else if (stmt is TupleAssignNode) {
      // The first four values are in R1-R4, the others on top of the stack
      final onStack = stmt.targets.length > 4 ? stmt.targets.length - 4 : 0;
      final rets = _getExprType(stmt.expr).$1 as List;
      if (_has64(rets) ||
          stmt.targets.any((t) => !t.isWildcard && _isWide(typeOf(t.name!).name, typeOf(t.name!).isPtr))) {
        _genTupleAssign64(stmt, rets);
        return;
      }
      _keepStackResults = onStack > 0;
      genExpr(stmt.expr, 1);
      for (var i = 0; i < stmt.targets.length; i++) {
        final target = stmt.targets[i];
        if (target.isWildcard) continue;
        final regSrc = i < 4 ? i + 1 : 1;
        if (i >= 4) {
          emitImmediate(14, (i - 4) * 4);
          emit('ADD     R14, R15');
          emit('LD32    R1, (R14)', 'Value ${i + 1}, from the stack');
        }
        final name = target.name!;
        final t = typeOf(name);
        if (cleanName((rets[i] as TupleElemType).$1) != 'bool' && !t.isPtr) {
          _normalizeBoolResult(t.name, regSrc);
        }
        if (boundAddrs.containsKey(name)) {
          _emitFixedAddr(14, boundAddrs[name]!);
          _emitStoreTyped(14, regSrc, t.name, t.isPtr);
        } else if (regLocals.containsKey(name)) {
          _storeLocal(name, regSrc);
        } else if (locals.containsKey(name)) {
          final offset = stackOffset - locals[name]!;
          if (offset > 0) {
            emitImmediate(14, offset);
            emit('ADD     R14, R15');
          } else {
            emit('LD      R14, R15');
          }
          _emitStoreTyped(14, regSrc, t.name, t.isPtr || t.isRef);
        } else if (globals.contains(name)) {
          _emitGlobalAddr(14, name);
          _emitStoreTyped(14, regSrc, t.name, t.isPtr || t.isRef);
        }
      }
      if (onStack > 0) {
        emitImmediate(14, onStack * 4);
        emit('ADD     R15, R14', 'Release stack results');
        stackOffset -= onStack * 4;
      }
    } else if (stmt is ReturnNode) {
      final retTypeInfo = currentFuncRet;
      if (currentFuncIsTask && inlineReturnStack.isEmpty) {
        // A task's result is always its status: 'return;' ends the task
        emit('JUMP    ._task_end_$currentFuncName', 'End the task');
        return;
      }
      final wide = stmt.expr != null && _isWide(retTypeInfo.$1, retTypeInfo.$2);
      if (wide) {
        _gen64(stmt.expr!);
      } else if (stmt.expr != null) {
        _genResult(stmt.expr!, 1, retTypeInfo.$2 ? null : retTypeInfo.$1);
        if (!retTypeInfo.$2) _normalizeBool(retTypeInfo.$1, stmt.expr!, 1);
      }
      if (stmt.holds) {
        _holdResult(wide ? 2 : 1);
        return;
      }
      if (stmt.held) {
        for (var i = _heldResults.removeLast(); i >= 1; i--) {
          emit('POP32   R$i', 'The result');
          stackOffset -= 4;
        }
      }
      if (inlineReturnStack.isNotEmpty) {
        final (lblInlineEnd, initialOffset) = inlineReturnStack.last;
        final frameExtra = stackOffset - initialOffset;
        if (frameExtra > 0) {
          emitImmediate(14, frameExtra);
          emit('ADD     R15, R14', 'Unwind inline stack frame on return');
        }
        emit('JUMP    $lblInlineEnd', 'Return from inline function');
      } else {
        emit('JUMP    ._epilogue_$currentFuncName');
      }
    } else if (stmt is IfNode) {
      // Attempt compile-time constant branch pruning (replaces preprocessor #if/#ifdef)
      var isConstCond = false;
      var constVal = 0;
      try {
        constVal = _evalConstExpr(stmt.cond);
        isConstCond = true;
      } on NotConstantError {
        isConstCond = false;
      }

      if (isConstCond) {
        if (constVal != 0) {
          genStmt(stmt.thenBody);
        } else if (stmt.elseBody != null) {
          genStmt(stmt.elseBody!);
        }
        return;
      }

      final lblElse = newLabel('else');
      final lblEnd = newLabel('endif');
      final target = stmt.elseBody != null ? lblElse : lblEnd;

      _genCondJump(stmt.cond, target);

      _withFact(optimize ? _factOfCond(stmt.cond) : null, stmt.thenBody);
      if (stmt.elseBody != null) {
        emit('JUMP    $lblEnd');
        emitLabel(lblElse);
        genStmt(stmt.elseBody!);
      }
      emitLabel(lblEnd);
    } else if (stmt is WhileNode && optimize) {
      _genWhileTestBelow(stmt);
    } else if (stmt is WhileNode) {
      final lblLoop = newLabel('while_start');
      final lblEnd = newLabel('while_end');
      breakStack.add(lblEnd);

      emitLabel(lblLoop);
      _genCondJump(stmt.cond, lblEnd);

      flowStack.add(_FlowContext.loop(lblLoop));
      genStmt(stmt.body);
      flowStack.removeLast();
      emit('JUMP    $lblLoop', 'Loop back');
      emitLabel(lblEnd);
      breakStack.removeLast();
    } else if (stmt is ForRangeNode) {
      final loopLine = _debugAt;
      if (debug) _debugLoops[stmt.body] = stmt.loopVar;
      final lblLoop = newLabel('for_start');
      final lblBody = newLabel('for_body');
      final lblEnd = newLabel('for_end');
      breakStack.add(lblEnd);

      if (_isWide(stmt.varType)) {
        _genFor64(stmt, lblEnd);
        breakStack.removeLast();
        return;
      }

      final endVarName = loopEndName(stmt.varName);

      // 1. Initialize induction variable
      if (!_genIntoRegLocal(stmt.varName, stmt.startExpr)) {
        genExpr(stmt.startExpr, 1);
        if (stmt.cutStart) _cutToSmall(stmt);
        _storeLocal(stmt.varName, 1, "Init for-loop var '${stmt.varName}'");
      }

      // 2. Evaluate upper bound once and store into pre-allocated slot
      if (stmt.cutEnd || !_genIntoRegLocal(endVarName, stmt.endExpr)) {
        genExpr(stmt.endExpr, 1);
        if (stmt.cutEnd) _cutToSmall(stmt);
        _storeLocal(endVarName, 1, "Cache upper bound for loop '${stmt.varName}'");
      }

      if (stmt.isDown || (stmt.stepExpr != null && stmt.stepConst != 1)) {
        _genSteppedFor(stmt, endVarName, lblEnd);
        breakStack.removeLast();
        return;
      }

      if (optimize) {
        _genForTestBelow(stmt, endVarName, lblEnd);
        breakStack.removeLast();
        return;
      }

      // 3. Trampoline condition check
      emitLabel(lblLoop);
      _loadLocal(stmt.varName, 1, "Load induction var '${stmt.varName}'");
      _loadLocal(endVarName, 2, "Load cached upper bound for '${stmt.varName}'");

      if (_isSignedName(cleanName(stmt.varType))) {
        emit('SSLT    R1, R2', 'Loop condition i < end (signed)');
      } else {
        emit('SLT     R1, R2', 'Loop condition i < end');
      }
      emit('FBRA.NZ R1, $lblBody', 'Enter for body if true');
      emit('JUMP    $lblEnd', 'Exit for loop if false');

      // 4. Body
      emitLabel(lblBody);
      final loopCtx = _FlowContext.lazyLoop(() => newLabel('for_step'));
      flowStack.add(loopCtx);
      genStmt(stmt.body);
      flowStack.removeLast();

      // 5. Unit stride step (+1)
      if (loopCtx.continueLabel != null) {
        emitLabel(loopCtx.continueLabel!);
      }
      _debugGoOn(loopLine);
      final stepReg = regLocals[stmt.varName];
      if (stepReg != null) {
        emit('ADD     R$stepReg, 1', "Step '${stmt.varName}' +1");
      } else {
        final varOff = stackOffset - locals[stmt.varName]!;
        emitImmediate(14, varOff);
        emit('ADD     R14, R15');
        emit('LD32    R1, (R14)');
        emit('ADD     R1, 1', "Step '${stmt.varName}' +1");
        emit('ST32    (R14), R1');
      }

      // 6. Branch back
      emit('JUMP    $lblLoop', 'Loop back');

      // 7. Epilogue
      emitLabel(lblEnd);
      breakStack.removeLast();
    }
  }

  /// Emits a case or default label of the innermost switch. Reaching a label
  /// from the case above ends that case: an implicit break is emitted first.
  void _emitCaseLabel(String label) {
    _FlowContext? ctx;
    for (final c in flowStack.reversed) {
      if (c.isSwitch) {
        ctx = c;
        break;
      }
    }
    if (ctx != null) {
      final idx = ctx.caseLabels.indexOf(label);
      if (!ctx.goesOn && (idx > 0 || (idx == 0 && ctx.currentCase >= 0))) {
        emit('JUMP    ${ctx.endLabel}', 'Implicit break at end of case');
      }
      ctx.goesOn = false;
      if (idx >= 0) ctx.currentCase = idx;
    }
    emitLabel(label);
  }

  void _genCondJump(AstNode condExpr, String falseTarget) {
    // A condition that is an operation on constants is decided now
    final folded = _foldedCondition(condExpr);
    if (folded != null) {
      if (!folded) emit('JUMP    $falseTarget', 'Constant condition is false');
      return;
    }
    if (optimize && _genBranchOn(condExpr, falseTarget, false)) return;
    // Optimized control-flow branch fusion for relational comparisons and short-circuiting
    if (condExpr is BinaryOpNode && condExpr.op == '&&') {
      _genCondJump(condExpr.left, falseTarget);
      _genCondJump(condExpr.right, falseTarget);
      return;
    } else if (condExpr is BinaryOpNode && condExpr.op == '||') {
      final lblBody = newLabel('or_body');
      _genCondJumpTrue(condExpr.left, lblBody);
      _genCondJump(condExpr.right, falseTarget);
      emitLabel(lblBody);
      return;
    }

    final lblHop = newLabel('hop_false');
    final lblCont = newLabel('hop_cont');

    if (condExpr is BinaryOpNode &&
        !_compares64(condExpr) &&
        !_comparesF32(condExpr) &&
        ['==', '!=', '<=', '>=', '<', '>'].contains(condExpr.op)) {
      if (optimize && _isLoadOnly(condExpr.right)) {
        // No push: the right side is only a load (step 2)
        genExpr(condExpr.left, 1);
        genExpr(condExpr.right, 2);
      } else if (optimize && _isConstOperand(condExpr.left)) {
        genExpr(condExpr.right, 2);
        genExpr(condExpr.left, 1);
      } else {
        genExpr(condExpr.left, 1);
        emit('PUSH32  R1', 'Save LHS for comparison branch');
        stackOffset += 4;
        genExpr(condExpr.right, 2);
        emit('POP32   R1', 'Restore LHS for comparison branch');
        stackOffset -= 4;
      }

      final op = condExpr.op;
      final isSigned = _isSignedBinary(condExpr);
      final sleOp = isSigned ? 'SSLE' : 'SLE';
      final kind = isSigned ? 'signed' : 'unsigned';

      if (op == '==') {
        emit('SEQ      R1, R2', 'Single-cycle equal');
        emit('FBRA.Z   R1, $lblHop', 'Hop if condition false (not equal)');
      } else if (op == '!=') {
        emit('SNE      R1, R2', 'Single-cycle not-equal');
        emit('FBRA.Z   R1, $lblHop', 'Hop if condition false (equal)');
      } else if (op == '<=') {
        emit('${sleOp.padRight(8)} R1, R2', 'Single-cycle $kind less-equal');
        emit('FBRA.Z   R1, $lblHop', 'Hop if condition false (!(L <= R))');
      } else if (op == '>=') {
        emit('${sleOp.padRight(8)} R2, R1',
            'Single-cycle $kind greater-equal (swapped <=)');
        emit('FBRA.Z   R2, $lblHop', 'Hop if condition false (!(R <= L))');
      } else if (op == '<') {
        emit('${sleOp.padRight(8)} R2, R1',
            'Single-cycle $kind less check via inverted SLE');
        emit('FBRA.NZ  R2, $lblHop', 'Hop if condition false (R <= L)');
      } else if (op == '>') {
        emit('${sleOp.padRight(8)} R1, R2',
            'Single-cycle $kind greater check via inverted SLE');
        emit('FBRA.NZ  R1, $lblHop', 'Hop if condition false (L <= R)');
      }
    } else {
      _genTruth(condExpr);
      emit('FBRA.Z   R1, $lblHop', 'Hop if condition false');
    }

    emit('JUMP    $lblCont', 'Enter body');
    emitLabel(lblHop);
    emit('JUMP    $falseTarget', 'Wide branch to target');
    emitLabel(lblCont);
  }

  void _genCondJumpTrue(AstNode condExpr, String trueTarget) {
    final folded = _foldedCondition(condExpr);
    if (folded != null) {
      if (folded) emit('JUMP    $trueTarget', 'Constant condition is true');
      return;
    }
    if (optimize && _genBranchOn(condExpr, trueTarget, true)) return;
    // Jump to true_target if cond_expr evaluates to TRUE (!= 0)
    if (condExpr is BinaryOpNode && condExpr.op == '||') {
      _genCondJumpTrue(condExpr.left, trueTarget);
      _genCondJumpTrue(condExpr.right, trueTarget);
    } else if (condExpr is BinaryOpNode && condExpr.op == '&&') {
      final lblSkip = newLabel('and_skip');
      _genCondJump(condExpr.left, lblSkip);
      _genCondJumpTrue(condExpr.right, trueTarget);
      emitLabel(lblSkip);
    } else {
      _genTruth(condExpr);
      final lblCont = newLabel('hop_cont');
      final lblHop = newLabel('hop_true');
      emit('FBRA.NZ R1, $lblHop', 'Hop if condition true (!= 0)');
      emit('JUMP    $lblCont', 'Fall through');
      emitLabel(lblHop);
      emit('JUMP    $trueTarget', 'Wide branch to true target');
      emitLabel(lblCont);
    }
  }

  // ---------------------------------------------------------------------------
  // Branches (Road to fast Action, step 3)
  // ---------------------------------------------------------------------------

  /// `while`: the test below the body, so a pass takes one branch. A
  /// `continue` goes to the test.
  void _genWhileTestBelow(WhileNode stmt) {
    final lblBody = newLabel('while_body');
    final lblTest = newLabel('while_test');
    final lblEnd = newLabel('while_end');
    breakStack.add(lblEnd);
    if (_foldedCondition(stmt.cond) != true) emit('JUMP    $lblTest', 'The test is below the body');
    emitLabel(lblBody);
    flowStack.add(_FlowContext.loop(lblTest));
    _withFact(_factOfCond(stmt.cond), stmt.body);
    flowStack.removeLast();
    emitLabel(lblTest);
    _genCondJumpTrue(stmt.cond, lblBody);
    emitLabel(lblEnd);
    breakStack.removeLast();
  }

  /// A `for` loop's test below its body and step (the variable and the end
  /// already set); a `continue` goes to the step.
  void _genForTestBelow(ForRangeNode stmt, String endVarName, String lblEnd) {
    final lblBody = newLabel('for_body');
    final lblTest = newLabel('for_test');
    emit('JUMP    $lblTest', 'The test is below the body');
    emitLabel(lblBody);
    final loopCtx = _FlowContext.lazyLoop(() => newLabel('for_step'));
    flowStack.add(loopCtx);
    // The variable is below its end in the body (step 5)
    final bound = cleanName(stmt.varType) == 'u32' && _isRegU32(stmt.varName) ? _boundOf(stmt.endExpr) : null;
    _withFact(bound == null ? null : _IdxFact(stmt.varName, bound.$1, bound.$2), stmt.body, whole: true);
    flowStack.removeLast();
    if (loopCtx.continueLabel != null) emitLabel(loopCtx.continueLabel!);
    final v = regLocals[stmt.varName];
    if (v != null) {
      emit('ADD     R$v, 1', "Step '${stmt.varName}' +1");
    } else {
      final varOff = stackOffset - locals[stmt.varName]!;
      emitImmediate(14, varOff);
      emit('ADD     R14, R15');
      emit('LD32    R1, (R14)');
      emit('ADD     R1, 1', "Step '${stmt.varName}' +1");
      emit('ST32    (R14), R1');
    }
    emitLabel(lblTest);
    _loadLocal(stmt.varName, 1, "'${stmt.varName}'");
    final e = regLocals[endVarName];
    var end = 'R2';
    if (e != null) {
      end = 'R$e';
    } else {
      _loadLocal(endVarName, 2, "The end of '${stmt.varName}'");
    }
    final slt = _isSignedName(cleanName(stmt.varType)) ? 'SSLT' : 'SLT';
    emit('${slt.padRight(7)} R1, $end', "'${stmt.varName}' < its end");
    emit('JUMP.NZ R1, $lblBody', 'Round again');
    emitLabel(lblEnd);
  }

  /// R1, an end of the range of [loop], cut to the numbers that its small
  /// variable holds, and one more.
  void _cutToSmall(ForRangeNode loop) {
    final t = cleanName(loop.varType);
    final (low, high) = _smallRanges[t]!;
    final signed = _isSignedName(t);
    final less = signed ? 'SSLT   ' : 'SLT    ';
    void cut(int limit, bool above) {
      final ok = newLabel('for_cut');
      emitImmediate(2, limit);
      emit('LD      R3, R${above ? 2 : 1}');
      emit('$less R3, R${above ? 1 : 2}', "Is the range past what a '$t' holds?");
      emit('FBRA.Z  R3, $ok');
      emit('LD      R1, R2', 'Then it ends there');
      emitLabel(ok);
    }

    cut(high + 1, true);
    if (signed) cut(low, false);
  }

  /// A `for` loop with a step, or one that counts down (the variable and the
  /// end already set). A pass follows only when the whole step fits before
  /// the end, so the variable never wraps:
  ///
  ///   up:   i < end at the start; then i < end and end - i > step
  ///   down: i >= end and i - end >= step, before every pass, as the high end
  ///         isn't one of its numbers (AT-749)
  void _genSteppedFor(ForRangeNode stmt, String endVarName, String lblEnd) {
    final loopLine = _debugAt;
    final v = stmt.varName;
    final less = _isSignedName(cleanName(stmt.varType)) ? 'SSLT   ' : 'SLT    ';
    final signed = less.startsWith('SS');
    final step = stmt.stepConst;
    final end = _tryConst(stmt.endExpr)?.value;
    final stepName = loopStepName(v);

    if (step == null) {
      if (!_genIntoRegLocal(stepName, stmt.stepExpr!)) {
        genExpr(stmt.stepExpr!, 1);
        _storeLocal(stepName, 1, "The step of '$v'");
      }
      if (boundsCheck) {
        final ok = newLabel('step_ok');
        _loadLocal(stepName, 2, "The step of '$v'");
        if (stmt.stepSigned) {
          emit('LD      R1, 0');
          emit('SSLT    R1, R2', 'It is more than 0');
          emit('FBRA.NZ R1, $ok');
        } else {
          emit('FBRA.NZ R2, $ok', 'It is more than 0');
        }
        emit('TRAP    15', "The step of the loop over '$v' is not more than 0");
        emitLabel(ok);
      }
    }

    // The variable changes by the step; R1 is kept
    void move() {
      final op = stmt.isDown ? 'SUB' : 'ADD';
      final r = regLocals[v];
      var by = '${step ?? ''}';
      if (step == null || step > 15) {
        final s = step == null ? regLocals[stepName] : null;
        if (s != null) {
          by = 'R$s';
        } else {
          step == null ? _loadLocal(stepName, 2, 'The step') : emitImmediate(2, step.toSigned(32));
          by = 'R2';
        }
      }
      if (r != null) {
        emit('$op     R$r, $by', "Step '$v'");
        return;
      }
      emitImmediate(14, stackOffset - locals[v]!);
      emit('ADD     R14, R15');
      emit('LD32    R3, (R14)');
      emit('$op     R3, $by', "Step '$v'");
      emit('ST32    (R14), R3');
    }

    // Leaves in R1 whether another pass follows, and steps the variable;
    // jumps to [body] when it does
    void next(String body) {
      final range = signed ? (-BigInt.from(0x80000000), BigInt.from(0x7FFFFFFF)) : (BigInt.zero, BigInt.from(0xFFFFFFFF));
      if (step != null && end != null) {
        // One comparison with a constant
        final limit = stmt.isDown ? end + BigInt.from(step) : end - BigInt.from(step);
        if (limit < range.$1 || limit > range.$2) return;
        _loadLocal(v, 1, "'$v'");
        emitImmediate(2, limit.toSigned(32).toInt());
        emit('$less R1, R2', stmt.isDown ? 'Too near the end for one more step?' : 'Is there one more?');
        move();
        emit('JUMP.${stmt.isDown ? 'Z ' : 'NZ'} R1, $body', 'Round again');
        return;
      }
      _loadLocal(v, 1, "'$v'");
      _loadLocal(endVarName, 2, "The end of '$v'");
      // After a body that never changes the variable, it is below its end
      if (stmt.isDown || _writes(stmt.body, v)) {
        emit('LD      R3, R1');
        emit('$less R3, R2', "'$v' < its end");
      }
      if (stmt.isDown) {
        emit('JUMP.NZ R3, $lblEnd', 'Past it already');
        emit('SUB     R1, R2', 'What is left');
      } else {
        if (_writes(stmt.body, v)) emit('JUMP.Z  R3, $lblEnd', 'Past it already');
        emit('SUB     R2, R1', 'What is left');
      }
      if (step != null) {
        emitImmediate(3, step.toSigned(32));
      } else {
        _loadLocal(stepName, 3, 'The step');
      }
      if (stmt.isDown) {
        emit('SLT     R1, R3', 'Less than a step?');
      } else {
        emit('SLT     R3, R2', 'More than a step?');
        emit('LD      R1, R3');
      }
      move();
      emit('JUMP.${stmt.isDown ? 'Z ' : 'NZ'} R1, $body', 'Round again');
    }

    final lblBody = newLabel('for_body');
    final lblNext = newLabel('for_step');
    if (stmt.isDown) {
      emit('JUMP    $lblNext', 'The test and the step are below the body');
    } else {
      _loadLocal(v, 1, "'$v'");
      _loadLocal(endVarName, 2, "The end of '$v'");
      emit('$less R1, R2', "'$v' < its end");
      emit('JUMP.Z  R1, $lblEnd', 'Not once');
    }
    emitLabel(lblBody);
    flowStack.add(_FlowContext.loop(lblNext));
    // The variable is below the high end in the body (step 5)
    final bound = optimize && cleanName(stmt.varType) == 'u32' && _isRegU32(v)
        ? _boundOf(stmt.isDown ? stmt.startExpr : stmt.endExpr)
        : null;
    _withFact(bound == null ? null : _IdxFact(v, bound.$1, bound.$2), stmt.body, whole: true);
    flowStack.removeLast();
    emitLabel(lblNext);
    _debugGoOn(loopLine);
    next(lblBody);
    emitLabel(lblEnd);
  }

  /// A branch to [target] when [cond] is [whenTrue]: a comparison leaves
  /// its result in R1 and branches on it, with no hop (JUMP.Z/NZ reach any
  /// distance, as JUMP does); `!c` branches on c the other way; any other
  /// value is tested where it is. False when [cond] is && or || (the
  /// callers split those).
  bool _genBranchOn(AstNode cond, String target, bool whenTrue) {
    if (cond is BinaryOpNode && (cond.op == '&&' || cond.op == '||')) return false;
    if (cond is UnaryOpNode && cond.op == '!') {
      if (whenTrue) {
        _genCondJump(cond.operand, target);
      } else {
        _genCondJumpTrue(cond.operand, target);
      }
      return true;
    }
    if (cond is BinaryOpNode && _isRelationalOp(cond.op)) {
      _genCompareBranch(cond, target, whenTrue);
      return true;
    }
    var r = 1;
    final inReg = cond is VarAccessNode ? regLocals[cond.name] : null;
    if (inReg != null) {
      r = inReg;
    } else {
      _genTruth(cond);
    }
    emit('${whenTrue ? 'JUMP.NZ' : 'JUMP.Z '} R$r, $target');
    return true;
  }

  void _genCompareBranch(BinaryOpNode c, String target, bool whenTrue) {
    if (_compares64(c)) {
      _genCompare64(c);
      emit('${whenTrue ? 'JUMP.NZ' : 'JUMP.Z '} R1, $target');
      return;
    }
    if (_comparesF32(c)) {
      _genF32Binary(c, 1);
      emit('${whenTrue ? 'JUMP.NZ' : 'JUMP.Z '} R1, $target');
      return;
    }
    final op = c.op;
    final signed = _isSignedBinary(c);
    final r = c.right;
    final rIn = r is VarAccessNode ? regLocals[r.name] : null;
    final ltGe = op == '<' || op == '>=';
    var rhs = 'R2';
    if (rIn != null) {
      genExpr(c.left, 1);
      rhs = 'R$rIn';
    } else if (ltGe && r is IntLitNode && r.val >= 0 && r.val <= (signed ? 7 : 15)) {
      genExpr(c.left, 1);
      rhs = '${r.val}';
    } else if (_isLoadOnly(r)) {
      genExpr(c.left, 1);
      genExpr(r, 2);
    } else if (_isConstOperand(c.left)) {
      genExpr(r, 2);
      genExpr(c.left, 1);
    } else {
      genExpr(c.left, 1);
      emit('PUSH32  R1', 'Save LHS for comparison branch');
      stackOffset += 4;
      genExpr(r, 2);
      emit('POP32   R1', 'Restore LHS for comparison branch');
      stackOffset -= 4;
    }
    final (ins, trueIsOne) = switch (op) {
      '==' => ('SEQ', true),
      '!=' => ('SNE', true),
      '<' => (signed ? 'SSLT' : 'SLT', true),
      '>=' => (signed ? 'SSLT' : 'SLT', false),
      '<=' => (signed ? 'SSLE' : 'SLE', true),
      _ => (signed ? 'SSLE' : 'SLE', false), // '>'
    };
    emit('${ins.padRight(7)} R1, $rhs', 'L $op R');
    emit('${whenTrue == trueIsOne ? 'JUMP.NZ' : 'JUMP.Z '} R1, $target');
  }
}

/// Python `str.splitlines()`.
List<String> _splitLines(String s) {
  final lines = s.split(RegExp(r'\r\n|\r|\n'));
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  return lines;
}
