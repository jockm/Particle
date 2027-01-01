part of '../compiler.dart';

extension _Expressions on CodeGen {
  void _emitLvalueAddr(AstNode node, [int targetReg = 14]) {
    if (node is VarAccessNode) {
      final name = node.name;
      _noRegLocal(name);
      final isRef = typeOf(name).isRef;
      if (boundAddrs.containsKey(name)) {
        _emitFixedAddr(targetReg, boundAddrs[name]!);
      } else if (locals.containsKey(name)) {
        final offset = stackOffset - locals[name]!;
        emitImmediate(targetReg, offset);
        emit('ADD     R$targetReg, R15', "Address of local '$name'");
        if (isRef) {
          emit('LD32    R$targetReg, (R$targetReg)', "Dereference ref param '$name'");
        }
      } else {
        _emitGlobalAddr(targetReg, name);
        if (isRef) {
          emit('LD32    R$targetReg, (R$targetReg)', "Dereference global reference '$name'");
          if (referenceCheck) backend.genNullTrap(targetReg, "global '$name'");
        }
      }
    } else if (node is MemberAccessNode) {
      final baseExpr = node.expr;
      final member = node.member;
      final (tName, baseIsPtr) = _getExprType(baseExpr);
      final sName = cleanName(tName);
      final f = fieldOf(sName, member);
      _emitLvalueAddr(baseExpr, targetReg);
      if (baseIsPtr) {
        emit('LD32    R$targetReg, (R$targetReg)',
            "Dereference pointer base '${baseExpr.nodeName ?? ''}'");
        _checkStoredRef(baseExpr, targetReg);
      }
      if (f.offset > 0) {
        if (targetReg == 14) {
          emitImmediateKeepR14(2, f.offset);
        } else {
          emitImmediate(2, f.offset);
        }
        emit('ADD     R$targetReg, R2', "Offset ${f.offset} for field '$member'");
      }
    } else if (node is ArrayAccessNode) {
      _emitArrayElemAddr(node, targetReg, 2);
    } else {
      genExpr(node, targetReg);
    }
  }

  (Object, int) _emitArrayElemAddr(ArrayAccessNode node,
      [int addrReg = 14, int idxScratch = 2, bool isWrite = false]) {
    // 1. Flatten nested ArrayAccessNodes from outermost to innermost (for a
    // character of a string in an array of references, the base is the
    // element)
    final (baseNode, idxList) = _splitIndex(node);
    final baseName = baseNode.nodeName;
    final refElems = _isRefArray(baseNode);
    final isOpen = baseName != null && openArrays.contains(baseName);
    if (isOpen && openRanks.containsKey(baseName)) {
      return _emitOpenElemAddr(baseNode, baseName, idxList, addrReg, idxScratch, isWrite);
    }

    var dims = arrayDims[baseName] ?? <int>[];
    if (dims.isEmpty && baseName != null && arrayLens.containsKey(baseName)) {
      dims = [arrayLens[baseName]!];
    } else if (baseNode is StringLitNode) {
      dims = [baseNode.val.length + 1];
    } else if (dims.isEmpty && baseNode is MemberAccessNode) {
      final (pT, _) = _getExprType(baseNode.expr);
      final sName = cleanName(pT);
      final mDim = fieldOf(sName, baseNode.member).dim;
      if (mDim is List<int>) {
        dims = mDim;
      } else if (mDim is int) {
        dims = [mDim];
      }
    }

    // What the path starts with is found after the indices, and maybe twice:
    // where that could be seen, its parts are worked out first, once
    final first = <AstNode>[];
    _pathParts(baseNode, first);
    first.removeWhere(heldNodes.contains);
    if (first.any((f) => _hasEffects(f) || idxList.any((x) => !heldNodes.contains(x) && _orderMatters(f, x)))) {
      final hold = _partsToHold(node, const [], effects: true);
      _hold(hold);
      final at = _emitArrayElemAddr(node, addrReg, idxScratch, isWrite);
      _release(hold);
      return at;
    }

    // 2. Evaluate flat offset across indices
    // We accumulate into R{idx_scratch}. A single index in a register local
    // that needs no check is used where it is (step 7)
    int? direct;
    for (var dimIdx = 0; dimIdx < idxList.length; dimIdx++) {
      final idxExpr = idxList[dimIdx];
      if (dimIdx > 0) {
        emit('PUSH32  R$idxScratch', 'Preserve accumulated flat index');
        stackOffset += 4;
      }

      // Runtime Bounds Check with TRAP 15 (use R13 to avoid clobbering);
      // none where a test has just shown the index in range (step 5)
      final proven = boundsCheck && idxList.length == 1 && !_is64(idxExpr) && _indexProven(baseNode, idxExpr, isOpen, dims);
      if (proven) {
        emit('; ${baseName ?? ''}[${idxExpr is VarAccessNode ? idxExpr.name : idxExpr is IntLitNode ? idxExpr.val : ''}] is in range: no check');
      }
      if (optimize &&
          idxList.length == 1 &&
          (proven || !boundsCheck) &&
          idxExpr is VarAccessNode &&
          !heldNodes.contains(idxExpr) &&
          regLocals.containsKey(idxExpr.name)) {
        direct = regLocals[idxExpr.name];
        continue;
      }

      // Evaluate current index into R3
      _genIndex(idxExpr, 3);
      if (boundsCheck && !proven) {
        final lblInBounds = newLabel('in_bounds');
        if (isOpen && dimIdx == 0) {
          final lenReg = regLocals[lenName(baseName)];
          if (lenReg == null) {
            final lenOff = stackOffset - locals[lenName(baseName)]!;
            emitImmediate(14, lenOff);
            emit('ADD     R14, R15');
            emit('LD32    R14, (R14)', "Load dynamic length for '$baseName'");
          }
          emit('LD      R13, R3', 'Preserve index for bounds check');
          emit('SLT     R13, R${lenReg ?? 14}', 'Check $baseName[i] < dynamic length');
          emit('FBRA.NZ R13, $lblInBounds', 'Branch if within array bounds');
          emit('TRAP    15', 'Open array out-of-bounds trap ($baseName)');
          emitLabel(lblInBounds);
        } else if (dimIdx == 0 && _refField(baseNode)?.isArrayRef == true) {
          // Heap array held in a field: check against its header
          final field = (baseNode as MemberAccessNode).member;
          emit('PUSH32  R3', 'Preserve index');
          stackOffset += 4;
          _emitLvalueAddr(baseNode, 14);
          emit('POP32   R3', 'Restore index');
          stackOffset -= 4;
          emit('LD32    R14, (R14)', "Load heap pointer for field '$field'");
          _checkFieldRef(field, 14);
          emit('SUB     R14, 4', 'Point to prefix header');
          emit('LD32    R14, (R14)', 'Read dynamic bound from prefix header');
          final (baseT, _) = _getExprType(baseNode);
          if (isWrite && !refElems && cleanType(baseT) == 'string') {
            emit('SUB     R14, 1', 'Reserve null terminator for dynamic string write');
          }
          emit('LD      R13, R3', 'Preserve index for bounds check');
          emit('SLT     R13, R14', 'Check dynamic $field[i] < bound');
          emit('FBRA.NZ R13, $lblInBounds', 'Branch if within array bounds');
          emit('TRAP    15', 'Dynamic heap out-of-bounds trap ($field)');
          emitLabel(lblInBounds);
        } else if (baseName != null &&
            (affineState.containsKey(baseName) || _isHeapArrayRef(baseName)) &&
            dimIdx == 0) {
          // Dynamic heap array / string bounds check via prefix header at (base - 4)
          final isGlobal = !locals.containsKey(baseName);
          if (!isGlobal) {
            final lenOff = stackOffset - locals[baseName]!;
            emitImmediate(14, lenOff);
            emit('ADD     R14, R15');
          } else {
            _emitGlobalAddr(14, baseName, "Address of global '$baseName'");
          }
          emit('LD32    R14, (R14)', "Load heap pointer for '$baseName'");
          if (isGlobal && referenceCheck) {
            backend.genNullTrap(14, "global '$baseName'");
          }
          emit('SUB     R14, 4', 'Point to prefix header');
          emit('LD32    R14, (R14)', 'Read dynamic bound from prefix header');
          final (baseT, _) = _getExprType(baseNode);
          if (isWrite && !refElems && cleanType(baseT) == 'string') {
            emit('SUB     R14, 1', 'Reserve null terminator for dynamic string write');
          }
          emit('LD      R13, R3', 'Preserve index for bounds check');
          emit('SLT     R13, R14', 'Check dynamic $baseName[i] < bound');
          emit('FBRA.NZ R13, $lblInBounds', 'Branch if within array bounds');
          emit('TRAP    15', 'Dynamic heap out-of-bounds trap ($baseName)');
          emitLabel(lblInBounds);
        } else if (dimIdx < dims.length) {
          final arrDim = dims[dimIdx];
          var bnd = arrDim;
          final (baseT, _) = _getExprType(baseNode);
          if (isWrite &&
              !refElems &&
              cleanType(baseT) == 'string' &&
              dimIdx == idxList.length - 1) {
            bnd = arrDim - 1 > 0 ? arrDim - 1 : 0;
          }
          emitImmediate(14, bnd);
          emit('LD      R13, R3', 'Preserve index for bounds check');
          emit('SLT     R13, R14', 'Check index < $bnd');
          emit('FBRA.NZ R13, $lblInBounds', 'Branch if within array bounds');
          emit('TRAP    15', 'Array out-of-bounds trap (${baseName ?? 'None'})');
          emitLabel(lblInBounds);
        }
      }

      if (dimIdx == 0) {
        emit('LD      R$idxScratch, R3', 'Initialize flat index');
      } else {
        emit('POP32   R$idxScratch', 'Restore accumulated flat index');
        stackOffset -= 4;
        final nextDim = dimIdx < dims.length ? dims[dimIdx] : 1;
        emitImmediate(14, nextDim);
        emit('MULL    R$idxScratch, R14', 'Multiply by dimension $nextDim');
        emit('ADD     R$idxScratch, R3', 'Add current dimension index');
      }
    }

    // 4. Scale index by remaining element/slice size. Done before the base
    //    address is computed: a stride of 16 or more needs a LOAD macro,
    //    which would clobber a base held in R14.
    final (baseType, _) = _getExprType(baseNode);
    final leafElemSz = _elemSizeOfBase(baseNode, baseType);
    var remainingStride = 1;
    for (final d in dims.skip(idxList.length)) {
      remainingStride *= d;
    }
    final stride = leafElemSz * remainingStride;
    if (direct != null && stride != 1) {
      emit('LD      R$idxScratch, R$direct', 'Initialize flat index');
      direct = null;
    }

    if (stride == 2) {
      emit('SHIFTL  R$idxScratch, 1', 'Scale index by 2');
    } else if (stride == 4) {
      emit('SHIFTL  R$idxScratch, 2', 'Scale index by 4');
    } else if (stride == 8) {
      emit('SHIFTL  R$idxScratch, 3', 'Scale index by 8');
    } else if (stride != 1) {
      final strideReg = addrReg == 14 ? 13 : 14;
      emitImmediate(strideReg, stride);
      emit('MULL    R$idxScratch, R$strideReg', 'Scale index by stride $stride');
    }

    // Save accumulated index before computing base address (which may
    // clobber scratch registers like R2). An open array's, a local's, a
    // bound one's or a global's base is only a load into the address
    // register (and R14): then no push (step 2)
    final baseIsLoad = optimize &&
        (isOpen ||
            (baseName != null &&
                (boundAddrs.containsKey(baseName) ||
                    locals.containsKey(baseName) ||
                    globals.contains(baseName))));
    if (!baseIsLoad && direct == null) {
      emit('PUSH32  R$idxScratch', 'Save flat index across base address computation');
      stackOffset += 4;
    }

    // 3. Compute Base Address into addr_reg
    if (isOpen && regLocals.containsKey(baseName)) {
      emit('LD      R$addrReg, R${regLocals[baseName]}', "Open array '$baseName' (in R${regLocals[baseName]})");
    } else if (isOpen) {
      final offset = stackOffset - locals[baseName]!;
      emitImmediate(addrReg, offset);
      emit('ADD     R$addrReg, R15');
      emit('LD32    R$addrReg, (R$addrReg)', "Dereference open array base '$baseName'");
    } else if (baseName != null && boundAddrs.containsKey(baseName)) {
      _emitFixedAddr(addrReg, boundAddrs[baseName]!);
    } else if (baseName != null && locals.containsKey(baseName)) {
      final offset = stackOffset - locals[baseName]!;
      emitImmediate(addrReg, offset);
      emit('ADD     R$addrReg, R15', "Base of local array '$baseName'");
      final tInfo = typeOf(baseName);
      final isLocalFixed =
          arrayDims.containsKey(baseName) || arrayLens.containsKey(baseName);
      if (tInfo.isRef || tInfo.isPtr || !isLocalFixed) {
        emit('LD32    R$addrReg, (R$addrReg)',
            "Dereference pointer/param base '$baseName'");
      }
    } else if (baseName != null && globals.contains(baseName)) {
      _emitGlobalAddr(addrReg, baseName, "Base of global array '$baseName'");
      final tInfo = typeOf(baseName);
      if (tInfo.isPtr && !arrayDims.containsKey(baseName) && !arrayLens.containsKey(baseName)) {
        // A global array reference (`T g[]`) holds the heap address
        emit('LD32    R$addrReg, (R$addrReg)',
            "Dereference global array reference '$baseName'");
        // With bounds checks on, the bounds check above already did this
        if (referenceCheck && !boundsCheck) {
          backend.genNullTrap(addrReg, "global '$baseName'");
        }
      }
    } else if (baseNode is MemberAccessNode) {
      _emitLvalueAddr(baseNode, addrReg);
      if (_refField(baseNode)?.isArrayRef == true) {
        emit('LD32    R$addrReg, (R$addrReg)',
            "Dereference heap array field '${baseNode.member}'");
        // With bounds checks on, the bounds check above already did this
        if (!boundsCheck) _checkFieldRef(baseNode.member, addrReg);
      }
    } else {
      genExpr(baseNode, addrReg);
      // A string an array of references points at
      if (_isRefElement(baseNode)) _checkStoredRef(baseNode, addrReg);
    }

    // Restore accumulated index
    if (!baseIsLoad && direct == null) {
      emit('POP32   R$idxScratch', 'Restore flat index');
      stackOffset -= 4;
    }

    // 5. Add offset to base address
    emit('ADD     R$addrReg, R${direct ?? idxScratch}', 'Indexed element address');
    // An element of an array of references is one address
    if (refElems) return (baseType, leafElemSz);
    // A string's elements are bytes
    if (cleanType(baseType) == 'string' && idxList.length >= dims.length) {
      return ('u8', 1);
    }
    return (baseType, leafElemSz);
  }

  /// `.len` and `.capacity` of an open array parameter with more than one
  /// dimension, or of one of its rows: the lengths passed in, or for a
  /// string the scan for its terminator. False for anything else.
  bool _genOpenRankMember(AstNode base, String member, int targetReg) {
    final (root, indices) = base is ArrayAccessNode ? _splitIndex(base) : (base, <AstNode>[]);
    final name = root is VarAccessNode ? root.name : null;
    if (name == null || !openRanks.containsKey(name) || !openArrays.contains(name)) return false;
    final rank = openRanks[name]!;
    final isString = cleanType(typeOf(name).name) == 'string';
    final n = indices.length;
    if (member == 'capacity') {
      _emitOpenLen(name, isString ? rank - 1 : n, targetReg);
      return true;
    }
    if (isString && n == rank - 1) {
      // One string of the array: its characters before the terminator
      _emitArrayElemAddr(base as ArrayAccessNode, 14, 2);
      _emitStringScanAt14(null, targetReg);
      return true;
    }
    _emitOpenLen(name, n, targetReg);
    return true;
  }

  /// Loads length [k] of open array parameter [name] (0 is the first
  /// dimension) into [reg].
  void _emitOpenLen(String name, int k, int reg) {
    final off = stackOffset - locals[lenName(name, k)]!;
    emitImmediate(reg, off);
    emit('ADD     R$reg, R15');
    emit('LD32    R$reg, (R$reg)', "Length ${k + 1} of '$name'");
  }

  /// The address of an element (or row) of an open array parameter with
  /// more than one dimension: the flat index is worked out from the
  /// lengths passed in, each index checked against its own.
  (Object, int) _emitOpenElemAddr(AstNode baseNode, String name, List<AstNode> idxList,
      int addrReg, int idxScratch, bool isWrite) {
    final rank = openRanks[name]!;
    final (baseType, _) = _getExprType(baseNode);
    final isString = cleanType(baseType) == 'string';
    for (var dimIdx = 0; dimIdx < idxList.length; dimIdx++) {
      if (dimIdx > 0) {
        emit('PUSH32  R$idxScratch', 'Preserve accumulated flat index');
        stackOffset += 4;
      }
      _genIndex(idxList[dimIdx], 3);
      if (boundsCheck) {
        final ok = newLabel('in_bounds');
        _emitOpenLen(name, dimIdx, 14);
        if (isWrite && isString && dimIdx == rank - 1) {
          emit('SUB     R14, 1', 'Reserve the terminator of a string written to');
        }
        emit('LD      R13, R3', 'Preserve index for bounds check');
        emit('SLT     R13, R14', 'Check $name[i] < its length');
        emit('FBRA.NZ R13, $ok', 'Branch if within array bounds');
        emit('TRAP    15', 'Open array out-of-bounds trap ($name)');
        emitLabel(ok);
      }
      if (dimIdx == 0) {
        emit('LD      R$idxScratch, R3', 'Initialize flat index');
      } else {
        emit('POP32   R$idxScratch', 'Restore accumulated flat index');
        stackOffset -= 4;
        _emitOpenLen(name, dimIdx, 14);
        emit('MULL    R$idxScratch, R14', 'Multiply by length ${dimIdx + 1}');
        emit('ADD     R$idxScratch, R3', 'Add current dimension index');
      }
    }
    // A row: skip the elements of the dimensions not indexed
    for (var k = idxList.length; k < rank; k++) {
      _emitOpenLen(name, k, 14);
      emit('MULL    R$idxScratch, R14', 'Times length ${k + 1}');
    }
    final elemSz = isString ? 1 : _getElemSize(baseType, false);
    if (elemSz == 2) {
      emit('SHIFTL  R$idxScratch, 1', 'Scale index by 2');
    } else if (elemSz == 4) {
      emit('SHIFTL  R$idxScratch, 2', 'Scale index by 4');
    } else if (elemSz == 8) {
      emit('SHIFTL  R$idxScratch, 3', 'Scale index by 8');
    } else if (elemSz != 1) {
      final strideReg = addrReg == 14 ? 13 : 14;
      emitImmediate(strideReg, elemSz);
      emit('MULL    R$idxScratch, R$strideReg', 'Scale index by $elemSz');
    }
    emit('PUSH32  R$idxScratch', 'Save flat index across base address computation');
    stackOffset += 4;
    final off = stackOffset - locals[name]!;
    emitImmediate(addrReg, off);
    emit('ADD     R$addrReg, R15');
    emit('LD32    R$addrReg, (R$addrReg)', "Dereference open array base '$name'");
    emit('POP32   R$idxScratch', 'Restore flat index');
    stackOffset -= 4;
    emit('ADD     R$addrReg, R$idxScratch', 'Indexed element address');
    if (isString && idxList.length >= rank) return ('u8', 1);
    return (baseType, elemSz);
  }

  /// Runs the type's own `destroy` before its memory, at R1, is freed
  /// (AT-738): once, or for each element of a heap array. Keeps R1.
  void _genOwnDestroy(HeapFreeNode n) {
    final table = n.table;
    if (table != null) {
      // Of an interface: the one its table has, if any
      final none = newLabel('no_destroy');
      emit('PUSH32  R1', "The value, while its own destroy runs");
      stackOffset += 4;
      _loadLocal(table, 13, 'Its table');
      emitImmediate(14, 4);
      emit('ADD     R14, R13');
      emit('LD32    R14, (R14)', "Its type's own destroy, from the table");
      emit('FBRA.Z  R14, $none');
      emit('ADD     R13, R14');
      emit('JMP     R13, R14', 'destroy()');
      emitLabel(none);
      emit('POP32   R1');
      stackOffset -= 4;
      return;
    }
    final type = cleanName(_getExprType(n.expr).$1);
    final (_, embedOffset) = _resolveMethod(type, 'destroy');
    void push(int r, String why) {
      emit('PUSH32  R$r', why);
      stackOffset += 4;
    }

    void pop(int r, [String why = '']) {
      emit('POP32   R$r', why);
      stackOffset -= 4;
    }

    void run() {
      if (embedOffset > 0) {
        emitImmediate(14, embedOffset);
        emit('ADD     R1, R14');
      }
      _emitCall(n.own!);
    }

    if (!_destroysElements(n)) {
      if (_kindOf(n.expr) == _Kind.array) return;
      push(1, "The value, while its own destroy runs");
      run();
      pop(1);
      return;
    }
    final next = newLabel('destroy_elem'), done = newLabel('destroy_done');
    push(1, 'The array, while its elements are destroyed');
    emit('LD      R2, R1');
    emit('SUB     R2, 4', 'Point to prefix header');
    emit('LD32    R2, (R2)', 'How many');
    push(1, 'The next element');
    push(2, 'How many are left');
    emitLabel(next);
    pop(2);
    pop(1);
    emit('JUMP.Z  R2, $done');
    emit('SUB     R2, 1');
    emit('LD      R3, R1');
    emitImmediate(14, structSize(type));
    emit('ADD     R3, R14');
    push(3, 'The next element');
    push(2, 'How many are left');
    run();
    emit('JUMP    $next');
    emitLabel(done);
    stackOffset -= 8;
    pop(1);
  }

  /// Works out [nodes] in order and keeps them on the stack, where [genExpr]
  /// takes them from until [_release] (order_rules.dart).
  void _hold(List<AstNode> nodes) {
    for (final n in nodes) {
      _genIndex(n, 1);
      emit('PUSH32  R1', 'Kept: worked out before what follows it');
      stackOffset += 4;
      heldAt[n] = stackOffset;
      heldNodes.add(n);
    }
  }

  void _release(List<AstNode> nodes) {
    if (nodes.isEmpty) return;
    for (var left = nodes.length * 4; left > 0; left -= 12) {
      emit('ADD     R15, ${left < 12 ? left : 12}', 'Drop what was kept');
    }
    stackOffset -= nodes.length * 4;
    nodes.forEach(heldAt.remove);
    heldNodes.removeAll(nodes);
  }

  /// `lhs op= rhs` where the right side can change the left one, or the other
  /// way round: the old value is read first, then the right side is worked
  /// out. The value is left in R1.
  void _genCompoundInOrder(CompoundAssignNode e) {
    final op = e.op.substring(0, e.op.length - 1);
    final lhs = e.lhs;
    final (tName, isPtr) = _getExprType(lhs);
    final hold = lhs is ArrayAccessNode ? _partsToHold(lhs, [e.rhs], effects: true) : <AstNode>[];
    _hold(hold);
    if (lhs is MemberAccessNode) {
      _emitLvalueAddr(lhs, 13);
      emit('PUSH32  R13', 'Where the field is');
      stackOffset += 4;
      _emitLoadTyped(1, 13, tName, isPtr);
    } else {
      genExpr(lhs, 1);
    }
    emit('PUSH32  R1', 'The value before');
    stackOffset += 4;
    genExpr(e.rhs, 2);
    emit('POP32   R1', 'The value before');
    stackOffset -= 4;
    if (cleanName(tName) == 'f32' && !isPtr) {
      _emitF32BinaryCalc(op, 1);
    } else {
      _emitBinaryCalc(op, 1, 2, signed: _isSignedCompound(tName, e.rhs));
    }
    _normalizeBoolResult(isPtr ? null : tName, 1);
    if (lhs is MemberAccessNode) {
      emit('POP32   R13', 'Where the field is');
      stackOffset -= 4;
      _emitStoreTyped(13, 1, tName, isPtr);
    } else if (lhs is VarAccessNode && regLocals.containsKey(lhs.name)) {
      _storeLocal(lhs.name, 1);
    } else {
      emit('PUSH32  R1', 'The new value');
      stackOffset += 4;
      if (lhs is ArrayAccessNode) {
        _emitArrayElemAddr(lhs, 14, 2, true);
      } else {
        _emitLvalueAddr(lhs, 14);
      }
      emit('POP32   R1', 'The new value');
      stackOffset -= 4;
      _emitStoreTyped(14, 1, tName, isPtr);
    }
    _release(hold);
  }

  void genExpr(AstNode expr, [int targetReg = 1]) {
    if (expr.asFloat case final v?) {
      _emitF32Lit(v, targetReg);
      return;
    }
    final kept = heldAt[expr];
    if (kept != null) {
      emitImmediate(targetReg, stackOffset - kept);
      emit('ADD     R$targetReg, R15');
      emit('LD32    R$targetReg, (R$targetReg)', 'Worked out before');
      return;
    }
    // An operation on constants is evaluated exactly at compile time
    if (_emitFoldedConst(expr, targetReg)) return;
    if (expr is FloatLitNode) {
      _emitF32Lit(expr.val, targetReg);
      return;
    }
    if (expr is VarAccessNode && !locals.containsKey(expr.name) && !globals.contains(expr.name)) {
      final fc = _floatConsts[expr.name];
      if (fc != null && fc.$2 == 'f32') {
        _emitF32Lit(fc.$1, targetReg);
        return;
      }
    }
    if (expr is CompoundAssignNode && _isCompound64(expr)) {
      _genCompound64(expr);
      if (targetReg != 1) emit('LD      R$targetReg, R1');
      return;
    }
    // The low word of a 64-bit value; a variable's is loaded as it is
    if (expr is! VarAccessNode && expr is! MemberAccessNode && expr is! ArrayAccessNode && _is64(expr)) {
      _gen64(expr);
      if (targetReg != 1) emit('LD      R$targetReg, R1', 'The low word');
      return;
    }
    if (expr is ConvertNode) {
      _genConvert(expr, targetReg);
      return;
    }
    if (expr is CallNode && expr.name == copyFromName) {
      _genCopyFrom(expr);
      return;
    }
    if (expr is HeapAllocNode) {
      final cleanT = cleanName(expr.typeName);
      final sz = structSize(cleanT);
      backend.genHeapAlloc(targetReg, sz);
      if (expr.args.isNotEmpty) _genCreateValues(expr, targetReg);
      return;
    } else if (expr is HeapArrayAllocNode) {
      final cleanT = cleanName(expr.typeName);
      final elemSz = expr.refElems ? backend.pointerSize : _getElemSize(cleanT, false);
      genExpr(expr.countExpr, 2);
      backend.genArrayAlloc(targetReg, elemSz, 2);
      return;
    } else if (expr is HeapStringAllocNode) {
      genExpr(expr.capExpr, 2);
      backend.genStringAlloc(targetReg, 2);
      return;
    } else if (expr is HeapFreeNode && expr.inPlace) {
      genExpr(CallNode(methodCallName('destroy'), [expr.expr])..loc = expr.loc, 1);
      return;
    } else if (expr is HeapFreeNode) {
      final targetVar = expr.expr is VarAccessNode ? (expr.expr as VarAccessNode).name : null;
      final field = _refField(expr.expr);
      final element = _isRefElement(expr.expr);
      // The address of a field or element, kept when it can't be worked out
      // again: that would run a call in it twice, or the type's own destroy
      // may have changed what it depends on
      final held = (field != null || element) && (expr.own != null || _hasEffects(expr.expr));
      if (held) {
        _emitLvalueAddr(expr.expr, 14);
        emit('PUSH32  R14', 'Where the reference is');
        stackOffset += 4;
        emit('LD32    R1, (R14)');
      } else {
        genExpr(expr.expr, 1);
      }
      _checkGlobalRef(expr.expr, 1);
      _checkStoredRef(expr.expr, 1);
      if (targetVar != null && affineState.containsKey(targetVar)) {
        affineState[targetVar] = 'MOVED';
      }
      // Arrays and heap strings carry a 4-byte header below the address
      final isArr = (field != null && field.isArrayRef) ||
          (element && cleanType(_getExprType(expr.expr).$1) == 'string') ||
          (targetVar != null &&
              (dynamicArrays.contains(targetVar) ||
                  (globalArrays.contains(targetVar) && !locals.containsKey(targetVar)) ||
                  arrayDims.containsKey(targetVar) ||
                  arrayLens.containsKey(targetVar) ||
                  openArrays.contains(targetVar) ||
                  cleanType(typeOf(targetVar).name) == 'string'));
      void free() {
        if (isArr) {
          backend.genArrayFree(1);
        } else {
          backend.genHeapFree(1);
        }
      }

      // With a destroy of its own the reference is cleared first, so that
      // it can't be used, or destroyed again, meanwhile
      if (expr.own == null && !held) free();
      if (held) {
        emit('POP32   R14', 'Where the reference is');
        stackOffset -= 4;
        emit('ST32    (R14), R0', 'Zero out destroyed reference');
      } else if (targetVar != null && locals.containsKey(targetVar)) {
        final off = stackOffset - locals[targetVar]!;
        emitImmediate(14, off);
        emit('ADD     R14, R15');
        emit('ST32    (R14), R0', "Zero out destroyed affine reference '$targetVar'");
      } else if (targetVar != null && globals.contains(targetVar)) {
        _emitGlobalAddr(14, targetVar);
        emit('ST32    (R14), R0', "Zero out destroyed global reference '$targetVar'");
      } else if (field != null) {
        _emitLvalueAddr(expr.expr, 14);
        emit('ST32    (R14), R0', "Zero out destroyed reference field '${(expr.expr as MemberAccessNode).member}'");
      } else if (element) {
        _emitLvalueAddr(expr.expr, 14);
        emit('ST32    (R14), R0', 'Zero out destroyed reference element');
      }
      if (expr.own != null) _genOwnDestroy(expr);
      if (expr.own != null || held) free();
      return;
    } else if (expr is HeapArrayResizeNode) {
      final targetVar = expr.expr is VarAccessNode ? (expr.expr as VarAccessNode).name : null;
      final field = _refField(expr.expr);
      // 1. Determine element size
      Object elemT = 'u32';
      if (targetVar != null) {
        elemT = typeOf(targetVar).name;
      } else if (field != null) {
        elemT = field.type;
      }
      final refElems = targetVar != null ? typeOf(targetVar).refElems : (field?.refElems ?? false);
      final elemSize = refElems ? backend.pointerSize : _getElemSize(elemT, false);

      if (field != null) {
        // The field's address computation may use R2, so load the array
        // pointer first and keep it while the count is evaluated
        if (_hasEffects(expr.expr)) {
          _emitLvalueAddr(expr.expr, 14);
          emit('PUSH32  R14', 'Where the reference is');
          stackOffset += 4;
          emit('LD32    R1, (R14)');
        } else {
          genExpr(expr.expr, 1);
        }
        _checkFieldRef((expr.expr as MemberAccessNode).member, 1);
        emit('PUSH32  R1', 'Preserve array pointer');
        stackOffset += 4;
        genExpr(expr.newLenExpr, 2);
        emit('POP32   R1', 'Restore array pointer');
        stackOffset -= 4;
      } else {
        // 2. Evaluate new count into R2
        genExpr(expr.newLenExpr, 2);

        // 3. Load current array pointer into R1
        genExpr(expr.expr, 1);
        _checkGlobalRef(expr.expr, 1);
      }

      // 4. Invoke backend resize (returns updated payload in R1)
      emit('LD      R3, R1');
      emit('SUB     R3, 4', 'Point to prefix header');
      emit('LD32    R3, (R3)', 'Old length');
      emit('PUSH32  R3', 'Keep old length');
      stackOffset += 4;
      backend.genArrayResize(1, 1, elemSize, 2);
      // New elements start at zero, as allocated ones do
      emit('POP32   R3', 'Old length');
      stackOffset -= 4;
      if (elemSize > 1) {
        emitImmediate(14, elemSize);
        emit('MULL    R3, R14', 'In bytes');
        emit('MULL    R2, R14');
      }
      final (step, store) = elemSize % 4 == 0 ? (4, 'ST32') : elemSize % 2 == 0 ? (2, 'ST16') : (1, 'ST8 ');
      final lblLoop = newLabel('new_clr');
      final lblDone = newLabel('new_clr_done');
      emitLabel(lblLoop);
      emit('LD      R13, R3');
      emit('SLT     R13, R2', 'Below the new end?');
      emit('FBRA.Z  R13, $lblDone');
      emit('LD      R14, R3');
      emit('ADD     R14, R1');
      emit('$store    (R14), R0', 'Zero');
      emit('ADD     R3, $step');
      emit('JUMP    $lblLoop');
      emitLabel(lblDone);
      if (cleanName(elemT) == 'string' && !refElems) {
        emit('LD      R14, R1');
        emit('ADD     R14, R2');
        emit('SUB     R14, 1');
        emit('ST8     (R14), R0', "A string's last byte is its end");
      }

      // 5. Rebind local variable stack slot to new pointer
      if (targetVar != null && locals.containsKey(targetVar)) {
        final off = stackOffset - locals[targetVar]!;
        emitImmediate(14, off);
        emit('ADD     R14, R15');
        emit('ST32    (R14), R1', "Update local reference '$targetVar' after resize");
      } else if (targetVar != null && globals.contains(targetVar)) {
        _emitGlobalAddr(14, targetVar);
        emit('ST32    (R14), R1', "Update global reference '$targetVar' after resize");
      } else if (field != null && _hasEffects(expr.expr)) {
        emit('POP32   R14', 'Where the reference is');
        stackOffset -= 4;
        emit('ST32    (R14), R1', 'Update reference field after resize');
      } else if (field != null) {
        emit('PUSH32  R1', 'Preserve resized pointer');
        stackOffset += 4;
        _emitLvalueAddr(expr.expr, 14);
        emit('POP32   R1', 'Restore resized pointer');
        stackOffset -= 4;
        emit('ST32    (R14), R1',
            "Update reference field '${(expr.expr as MemberAccessNode).member}' after resize");
      }

      if (targetReg != 1) {
        emit('LD      R$targetReg, R1');
      }
      return;
    } else if (expr is HeapArrayFreeNode) {
      final targetVar = expr.expr is VarAccessNode ? (expr.expr as VarAccessNode).name : null;
      genExpr(expr.expr, 1);
      _checkGlobalRef(expr.expr, 1);
      if (targetVar != null && affineState.containsKey(targetVar)) {
        affineState[targetVar] = 'MOVED';
      }
      backend.genArrayFree(1);
      if (targetVar != null && locals.containsKey(targetVar)) {
        final off = stackOffset - locals[targetVar]!;
        emitImmediate(14, off);
        emit('ADD     R14, R15');
        emit('ST32    (R14), R0', "Zero out destroyed affine array reference '$targetVar'");
      }
      return;
    } else if (expr is ExistsNode) {
      // Check liveness: if VarAccessNode and currently MOVED, we know it was destroyed -> evaluate to 0
      // Otherwise, read value from stack slot and check NEZ
      final inner = expr.expr;
      if (inner is VarAccessNode) {
        final varName = inner.name;
        if (locals.containsKey(varName)) {
          final offset = stackOffset - locals[varName]!;
          emitImmediate(14, offset);
          emit('ADD     R14, R15');
          emit('LD32    R$targetReg, (R14)', "Read reference for .exists() ('$varName')");
        } else if (globals.contains(varName)) {
          _emitGlobalAddr(14, varName);
          emit('LD32    R$targetReg, (R14)',
              "Read global reference for .exists() ('$varName')");
        } else {
          emitImmediate(targetReg, 0);
        }
      } else {
        genExpr(inner, targetReg);
      }
      emit('NEZ     R$targetReg', 'Check reference != 0 (.exists())');
      return;
    } else if (expr is SizeofNode) {
      final szVal = _evalConstExpr(expr);
      emitImmediate(targetReg, szVal);
      return;
    } else if (expr is IntLitNode) {
      emitImmediate(targetReg, expr.val);
    } else if (expr is MemberAccessNode) {
      _genMemberAccess(expr, targetReg);
    } else if (expr is ArrayAccessNode) {
      final (tName, _) = _emitArrayElemAddr(expr, 14, 2);
      if (_isStringRow(expr)) {
        // One string of a fixed array of them: its address
        if (targetReg != 14) emit('LD      R$targetReg, R14', 'Address of the string');
        return;
      }
      _emitLoadTyped(targetReg, 14, tName, false);
    } else if (expr is VarAccessNode) {
      final name = expr.name;
      if (constants.containsKey(name)) {
        emitImmediate(targetReg, constants[name]!);
        return;
      }
      if (regLocals.containsKey(name)) {
        _loadLocal(name, targetReg);
        return;
      }
      // A parameter or local hides a function of the same name
      if (funcSignatures.containsKey(name) && !locals.containsKey(name)) {
        _emitLabelAddr(targetReg, '_$name', "Function address '$name'");
        return;
      }
      final t = typeOf(name);
      if (boundAddrs.containsKey(name)) {
        _emitFixedAddr(14, boundAddrs[name]!);
        if (arrayLens.containsKey(name)) {
          emit('LD      R$targetReg, R14', "Address of bound array '$name'");
        } else {
          _emitLoadTyped(targetReg, 14, t.name, t.isPtr);
        }
      } else if (locals.containsKey(name)) {
        final offset = stackOffset - locals[name]!;
        emitImmediate(14, offset);
        emit('ADD     R14, R15', 'Compute local address');
        if (arrayLens.containsKey(name)) {
          emit('LD      R$targetReg, R14', "Address of local array '$name'");
        } else {
          _emitLoadTyped(targetReg, 14, t.name, t.isPtr);
        }
      } else {
        _emitGlobalAddr(14, name, "Address of global '$name'");
        if (arrayLens.containsKey(name)) {
          emit('LD      R$targetReg, R14', "Address of global array '$name'");
        } else {
          _emitLoadTyped(targetReg, 14, t.name, t.isPtr);
        }
      }
    } else if (expr is UnaryOpNode) {
      if (expr.op == '-') {
        if (_isF32(expr.operand)) {
          _genF32Neg(expr.operand, targetReg);
        } else {
          genExpr(expr.operand, targetReg);
          emit('NEG     R$targetReg');
        }
      } else if (expr.op == '~') {
        genExpr(expr.operand, targetReg);
        emit('NOT     R$targetReg');
      } else if (expr.op == '!') {
        final lblTrue = newLabel('not_true');
        final lblDone = newLabel('not_done');
        _genTruth(expr.operand);
        emit('FBRA.Z  R1, $lblTrue');
        emit('LD      R$targetReg, 0');
        emit('JUMP    $lblDone');
        emitLabel(lblTrue);
        emit('LD      R$targetReg, 1');
        emitLabel(lblDone);
      }
    } else if (expr is CompoundAssignNode) {
      // Compound assignment: lhs op= rhs
      if (_orderMatters(expr.lhs, expr.rhs)) {
        _genCompoundInOrder(expr);
        if (targetReg != 1) emit('LD      R$targetReg, R1');
        return;
      }
      final opChar = expr.op.substring(0, expr.op.length - 1); // Strip trailing '='
      final lhsReg = expr.lhs is VarAccessNode ? regLocals[(expr.lhs as VarAccessNode).name] : null;
      if (lhsReg != null && !_isF32(expr.lhs)) {
        // A local in a register: the right side, then the operation on it
        _genCompoundInReg(expr.lhs as VarAccessNode, opChar, expr.rhs, lhsReg);
        if (targetReg != lhsReg) emit('LD      R$targetReg, R$lhsReg');
        return;
      }
      if (_isF32(expr.lhs)) {
        _genF32Operand(expr.rhs, 2);
      } else {
        genExpr(expr.rhs, 2);
      }
      emit('PUSH32  R2', 'Save compound RHS');
      stackOffset += 4;

      final lhs = expr.lhs;
      if (lhs is VarAccessNode) {
        final name = lhs.name;
        final t = typeOf(name);
        if (boundAddrs.containsKey(name)) {
          _emitFixedAddr(14, boundAddrs[name]!);
        } else if (locals.containsKey(name)) {
          final offset = stackOffset - locals[name]!;
          emitImmediate(14, offset);
          emit('ADD     R14, R15');
        } else {
          _emitGlobalAddr(14, name);
        }
        _emitLoadTyped(1, 14, t.name, t.isPtr);
        emit('POP32   R2', 'Restore compound RHS');
        stackOffset -= 4;
        if (cleanName(t.name) == 'f32' && !t.isPtr) {
          emit('PUSH32  R14', 'Preserve address across f32 op');
          _emitF32BinaryCalc(opChar, 1);
          emit('POP32   R14', 'Restore address after f32 op');
        } else {
          _emitBinaryCalc(opChar, 1, 2, signed: _isSignedCompound(t.name, expr.rhs));
        }
        _normalizeBoolResult(t.isPtr ? null : t.name, 1);
        _emitStoreTyped(14, 1, t.name, t.isPtr);
        if (targetReg != 1) {
          emit('LD      R$targetReg, R1');
        }
      } else if (lhs is ArrayAccessNode) {
        // Each index is worked out in R3: with more than one, the flat index
        // is kept in R2
        final (tName, _) = _emitArrayElemAddr(lhs, 14, lhs.base is ArrayAccessNode ? 2 : 3, true);
        _emitLoadTyped(1, 14, tName, false);
        emit('POP32   R2', 'Restore compound RHS');
        stackOffset -= 4;
        if (cleanName(tName) == 'f32') {
          emit('PUSH32  R14', 'Preserve address across f32 op');
          _emitF32BinaryCalc(opChar, 1);
          emit('POP32   R14', 'Restore address after f32 op');
        } else {
          _emitBinaryCalc(opChar, 1, 2, signed: _isSignedCompound(tName, expr.rhs));
        }
        _normalizeBoolResult(tName, 1);
        _emitStoreTyped(14, 1, tName, false);
        if (targetReg != 1) {
          emit('LD      R$targetReg, R1');
        }
      } else if (lhs is MemberAccessNode) {
        final baseExpr = lhs.expr;
        final member = lhs.member;
        final (tName, _) = _getExprType(baseExpr);
        final sName = cleanName(tName);
        final f = fieldOf(sName, member);
        _emitLvalueAddr(baseExpr, 14);
        if (_getExprType(baseExpr).$2) {
          // A reference held in a field or an element: what it refers to
          emit('LD32    R14, (R14)', "Dereference pointer base '${baseExpr.nodeName ?? ''}'");
          _checkStoredRef(baseExpr, 14);
        }
        if (f.offset > 0) {
          emitImmediateKeepR14(3, f.offset);
          emit('ADD     R14, R3');
        }
        _emitLoadTyped(1, 14, f.type, f.isPtr);
        emit('POP32   R2', 'Restore compound RHS');
        stackOffset -= 4;
        if (cleanName(f.type) == 'f32' && !f.isPtr) {
          emit('PUSH32  R14', 'Preserve address across f32 op');
          _emitF32BinaryCalc(opChar, 1);
          emit('POP32   R14', 'Restore address after f32 op');
        } else {
          _emitBinaryCalc(opChar, 1, 2, signed: _isSignedCompound(f.type, expr.rhs));
        }
        _normalizeBoolResult(f.isPtr ? null : f.type, 1);
        _emitStoreTyped(14, 1, f.type, f.isPtr);
        if (targetReg != 1) {
          emit('LD      R$targetReg, R1');
        }
      }
    } else if (expr is BinaryOpNode) {
      _genBinaryOp(expr, targetReg);
    } else if (expr is StringLitNode) {
      final lbl = newLabel('str');
      strings.add((lbl, expr.val));
      _emitLabelAddr(targetReg, lbl, 'Load string address');
    } else if (expr is TrapNode) {
      emit('TRAP    ${expr.trapNum}', 'Trigger Trap #${expr.trapNum}');
      emit('LD      R$targetReg, 0');
    } else if (expr is CallNode) {
      _genCall(expr, targetReg);
    }
  }

  /// The named values of `T.create(...)`, stored into the new value whose
  /// address is in [reg] (kept on the stack while they are computed).
  void _genCreateValues(HeapAllocNode expr, int reg) {
    final t = cleanName(expr.typeName);
    emit('PUSH32  R$reg', 'Keep the new value while its fields are set');
    stackOffset += 4;
    void addressInR14(int off) {
      emit('LD32    R14, (R15)', 'The new value');
      if (off > 0) {
        emitImmediateKeepR14(13, off);
        emit('ADD     R14, R13');
      }
    }

    for (var i = 0; i < expr.args.length; i++) {
      final v = expr.args[i];
      final path = expr.fieldPaths[i];
      final slot = _fieldSlot(t, path);
      if (slot.stringCap != null) {
        // The value is zeroed, so the terminator is already there
        final text = (v as StringLitNode).val;
        for (var c = 0; c < text.length; c++) {
          emitImmediate(1, text.codeUnitAt(c) & 0xFF);
          addressInR14(slot.offset + c);
          emit('ST8     (R14), R1', "'${path.join('.')}'[$c]");
        }
        continue;
      }
      if (_isWide(slot.type, slot.isRef)) {
        _gen64(v);
        addressInR14(slot.offset);
        _store64(14);
        continue;
      }
      _genFor(slot.isRef ? null : slot.type, v, 1);
      if (!slot.isRef) _normalizeBool(slot.type, v, 1);
      if (_copiesIntoSlot(slot, v)) {
        _checkStoredRef(v, 1);
        _emitHeapStringCopy();
      }
      addressInR14(slot.offset);
      _emitStoreTyped(14, 1, slot.type, slot.isRef);
    }
    emit('POP32   R$reg', 'The new value');
    stackOffset -= 4;
  }

  /// `dst.copyFrom(src)`: copies the bytes of a record.
  void _genCopyFrom(CallNode expr) {
    final t = cleanName(_getExprType(expr.args[0]).$1);
    final info = structs[t]!;
    final sig = ParamSig(t, false, false);
    final hold = _partsToHold(expr.args[0], [expr.args[1]]);
    _hold(hold);
    _emitArgValue(expr.args[1], sig, 1);
    emit('PUSH32  R1', 'Source of copyFrom');
    stackOffset += 4;
    _emitArgValue(expr.args[0], sig, 1);
    emit('POP32   R2', 'Source of copyFrom');
    stackOffset -= 4;
    _release(hold);
    final words = info.size % 4 == 0 && info.align >= 4;
    final count = words ? info.size ~/ 4 : info.size;
    if (count == 0) return;
    final lbl = newLabel('copy');
    emitImmediate(13, count);
    emitLabel(lbl);
    emit(words ? 'LD32    R12, (R2)' : 'LD8     R12, (R2)', "copyFrom: a '$t'");
    emit(words ? 'ST32    (R1), R12' : 'ST8     (R1), R12');
    emit('ADD     R1, ${words ? 4 : 1}');
    emit('ADD     R2, ${words ? 4 : 1}');
    emit('SUB     R13, 1');
    emit('BBRA.NZ R13, $lbl');
  }

  /// `T(x)`: truncates to the width of `T` and extends by its signedness
  /// (from 32 bits, the width of every value in a register).
  void _genConvert(ConvertNode expr, int targetReg) {
    if (_genF32Convert(expr, targetReg)) return;
    _genFor(expr.typeName, expr.expr, targetReg);
    final scratch = targetReg == 14 ? 13 : 14;
    switch (expr.typeName) {
      case 'u8':
        emitImmediate(scratch, 0xFF);
        emit('AND     R$targetReg, R$scratch', 'u8(...): keep the low byte');
      case 'u16':
        emitImmediate(scratch, 0xFFFF);
        emit('AND     R$targetReg, R$scratch', 'u16(...): keep the low halfword');
      case 's8':
        emit('SEXT8   R$targetReg', 's8(...): sign-extend the low byte');
      case 's16':
        emit('SEXT16  R$targetReg', 's16(...): sign-extend the low halfword');
      case 'bool':
        if (!_isBoolValued(expr.expr)) emit('NEZ     R$targetReg', 'bool(...): 0 or 1');
      default:
        // u32 and s32 keep the bits; only the type changes
        break;
    }
  }

  /// `peek8/16/32(a)`, `poke8/16/32(a, v)` and `callAddr(a)`.
  void _genMemoryBuiltin(CallNode expr, int targetReg) {
    const widths = {'8': ('8', 'byte'), '16': ('16', 'halfword'), '32': ('32', 'word')};
    switch (expr.name) {
      case 'peek8' || 'peek16' || 'peek32':
        final (w, what) = widths[expr.name.substring(4)]!;
        genExpr(expr.args[0], targetReg);
        emit('LD$w${' ' * (4 - w.length)}  R$targetReg, (R$targetReg)', '${expr.name}: read the $what at the address');
      case 'poke8' || 'poke16' || 'poke32':
        final (w, what) = widths[expr.name.substring(4)]!;
        genExpr(expr.args[0], 1);
        _genExprKeeping(expr.args[1], 2, [1]);
        emit('ST$w${' ' * (4 - w.length)}  (R1), R2', '${expr.name}: write the $what at the address');
      case 'callAddr':
        genExpr(expr.args[0], 13);
        emit('JMP     R13, R14', 'callAddr: call the code at the address');
        if (targetReg != 1) emit('LD      R$targetReg, R1');
    }
  }

  void _genMemberAccess(MemberAccessNode expr, int targetReg) {
    final baseExpr = expr.expr;
    final member = expr.member;
    if ((member == 'len' || member == 'capacity') && _genOpenRankMember(baseExpr, member, targetReg)) {
      return;
    }
    final row = member == 'len' || member == 'capacity' ? _rowLen(baseExpr) : null;
    if (row != null) {
      emitImmediate(targetReg, row);
      return;
    }
    if ((member == 'len' || member == 'capacity') && baseExpr is CallNode) {
      // The heap array or string that a function returns
      genExpr(baseExpr, 14);
      if (referenceCheck) backend.genNullTrap(14, 'the result of a call');
      if (member == 'len' && _kindOf(baseExpr) == _Kind.string) {
        _emitStringScanAt14(null, targetReg);
      } else {
        emit('SUB     R14, 4', 'Point to prefix header');
        emit('LD32    R$targetReg, (R14)', 'Read .$member from its header');
      }
      return;
    }
    // An open array parameter carries its length in a hidden slot. Its type
    // is also marked as a pointer, so this must be checked before the
    // dynamic (heap header) cases below. For an open string the slot is the
    // capacity; its .len is still the scan for the terminator.
    if ((member == 'capacity' ||
            (member == 'len' &&
                !(baseExpr is VarAccessNode &&
                    cleanType(typeOf(baseExpr.name).name) == 'string' &&
                    !typeOf(baseExpr.name).refElems))) &&
        baseExpr is VarAccessNode &&
        openArrays.contains(baseExpr.name)) {
      if (_openLenInReg(baseExpr.name, targetReg, "Dynamic .$member for open array '${baseExpr.name}'")) return;
      final lenOff = stackOffset - locals[lenName(baseExpr.name)]!;
      emitImmediate(14, lenOff);
      emit('ADD     R14, R15');
      emit('LD32    R$targetReg, (R14)',
          "Dynamic .$member for open array '${baseExpr.name}'");
      return;
    }
    if ((member == 'len' || member == 'capacity') && _genStringArrayMember(baseExpr, member, targetReg)) {
      return;
    }
    final arrField = _refField(baseExpr);
    if (arrField != null && arrField.isArrayRef && (member == 'len' || member == 'capacity')) {
      // A heap array or string held in a field
      final field = (baseExpr as MemberAccessNode).member;
      genExpr(baseExpr, 14);
      _checkFieldRef(field, 14);
      if (cleanName(arrField.type) == 'string' && member == 'len' && !arrField.refElems) {
        _emitStringScanAt14(field, targetReg);
      } else {
        emit('SUB     R14, 4', 'Point to prefix header');
        emit('LD32    R$targetReg, (R14)', "Read .$member of field '$field' from its header");
      }
      return;
    }
    if (member == 'capacity') {
      if (baseExpr is VarAccessNode &&
          (affineState.containsKey(baseExpr.name) ||
              typeOf(baseExpr.name, const TypeInfo('', false)).isPtr)) {
        // Dynamic heap capacity header at base[-4]
        genExpr(baseExpr, 14);
        _checkGlobalRef(baseExpr, 14);
        emit('SUB     R14, 4', 'Point to prefix header');
        emit('LD32    R$targetReg, (R14)', 'Read dynamic capacity header');
        return;
      }
      if (baseExpr is MemberAccessNode) {
        final (pT, _) = _getExprType(baseExpr.expr);
        final sName = cleanName(pT);
        final fDim = fieldOf(sName, baseExpr.member).dim;
        final arrCap = fDim is List<int> ? fDim.last : ((fDim as int?) ?? 0);
        emitImmediate(targetReg, arrCap);
        return;
      }
      final arrName = baseExpr.nodeName ?? '';
      int arrCap;
      if (openArrays.contains(arrName)) {
        if (_openLenInReg(arrName, targetReg, "Dynamic .capacity for open array '$arrName'")) return;
        final lenOff = stackOffset - locals[lenName(arrName)]!;
        emitImmediate(14, lenOff);
        emit('ADD     R14, R15');
        emit('LD32    R$targetReg, (R14)', "Dynamic .capacity for open array '$arrName'");
        return;
      } else if (arrayDims.containsKey(arrName)) {
        arrCap = arrayDims[arrName]!.last;
      } else {
        arrCap = arrayLens[arrName] ?? 0;
      }
      emitImmediate(targetReg, arrCap);
      return;
    } else if (member == 'len' || member == 'capacity') {
      var arrName = baseExpr.nodeName ?? '';
      var tName = typeOf(arrName, const TypeInfo('', false)).name;
      final isP = typeOf(arrName, const TypeInfo('', false)).isPtr;
      final isDynamic = isP || affineState.containsKey(arrName);
      final refElems = typeOf(arrName, const TypeInfo('', false)).refElems;
      if (isDynamic && (tName != 'string' || refElems)) {
        // Dynamic heap array length header at base[-4]
        genExpr(baseExpr, 14);
        _checkGlobalRef(baseExpr, 14);
        emit('SUB     R14, 4', 'Point to prefix header');
        emit('LD32    R$targetReg, (R14)', 'Read dynamic array length header');
        return;
      } else if (isDynamic && tName == 'string' && member == 'capacity') {
        // Dynamic heap string capacity header at base[-4]
        genExpr(baseExpr, 14);
        _checkGlobalRef(baseExpr, 14);
        emit('SUB     R14, 4', 'Point to prefix header');
        emit('LD32    R$targetReg, (R14)', 'Read dynamic string capacity header');
        return;
      }
      arrName = baseExpr.nodeName ?? '';
      tName = typeOf(arrName, const TypeInfo('', false)).name;
      if (tName == 'string') {
        _emitStringScanLen(arrName, targetReg);
        return;
      }
      if (baseExpr is VarAccessNode) {
        final arrName2 = baseExpr.name;
        if (openArrays.contains(arrName2) &&
            _openLenInReg(arrName2, targetReg, "Dynamic .len for open array '$arrName2'")) {
        } else if (openArrays.contains(arrName2)) {
          final lenOff = stackOffset - locals[lenName(arrName2)]!;
          emitImmediate(14, lenOff);
          emit('ADD     R14, R15');
          emit('LD32    R$targetReg, (R14)', "Dynamic .len for open array '$arrName2'");
        } else {
          final arrLen = arrayLens[arrName2] ?? 0;
          emitImmediate(targetReg, arrLen);
        }
        return;
      } else if (baseExpr is MemberAccessNode) {
        final (parentT, _) = _getExprType(baseExpr.expr);
        final sName = cleanName(parentT);
        final fDim = fieldOf(sName, baseExpr.member).dim;
        final arrLen = fDim is List<int> ? fDim.first : ((fDim as int?) ?? 0);
        emitImmediate(targetReg, arrLen);
        return;
      }
    }

    // Method function pointer introspection (unbound Type.method only)
    if (baseExpr is VarAccessNode &&
        structs.containsKey(baseExpr.name) &&
        !locals.containsKey(baseExpr.name) &&
        !globals.contains(baseExpr.name) &&
        !boundAddrs.containsKey(baseExpr.name)) {
      final mangledFunc = methodFuncName(baseExpr.name, member);
      _emitLabelAddr(targetReg, '_$mangledFunc', "Method function address '$mangledFunc'");
      return;
    }

    final (tName, _) = _getExprType(baseExpr);
    final sName = cleanName(tName);
    final f = fieldOf(sName, member);
    _emitLvalueAddr(expr, 14);
    if (_fixedStringCap(expr) != null) {
      // The characters are in the record itself: their address
      if (targetReg != 14) emit('LD      R$targetReg, R14', 'Address of the string');
      return;
    }
    _emitLoadTyped(targetReg, 14, f.type, f.isPtr);
  }

  /// `.len` and `.capacity` of an array of references or of strings, of
  /// one string of a fixed array of them, and of a string an array of
  /// references points at. False when [baseExpr] is none of these.
  bool _genStringArrayMember(AstNode baseExpr, String member, int targetReg) {
    if (baseExpr is ArrayAccessNode && _isRefElement(baseExpr)) {
      if (cleanType(_getExprType(baseExpr).$1) != 'string') return false;
      // Every element owns a heap string, with its capacity in its header
      // (the checker rejects .capacity of the command line's strings)
      genExpr(baseExpr, 14);
      _checkStoredRef(baseExpr, 14);
      if (member == 'capacity') {
        emit('SUB     R14, 4', 'Point to prefix header');
        emit('LD32    R$targetReg, (R14)', 'Read string capacity header');
      } else {
        _emitStringScanAt14(null, targetReg);
      }
      return true;
    }
    if (baseExpr is ArrayAccessNode && _isStringRow(baseExpr)) {
      if (member == 'capacity') {
        emitImmediate(targetReg, _rowCapacity(baseExpr) ?? 0);
      } else {
        _emitArrayElemAddr(baseExpr, 14, 2);
        _emitStringScanAt14(null, targetReg);
      }
      return true;
    }
    if (baseExpr is MemberAccessNode && member == 'len' && _fixedStringCap(baseExpr) != null) {
      // A string field: the characters before the terminator
      _emitLvalueAddr(baseExpr, 14);
      _emitStringScanAt14(baseExpr.member, targetReg);
      return true;
    }
    if (baseExpr is VarAccessNode && member == 'len' && !openArrays.contains(baseExpr.name)) {
      final t = typeOf(baseExpr.name);
      final dims = arrayDims[baseExpr.name];
      final isStrings = cleanType(t.name) == 'string' && dims != null && dims.length > 1;
      if ((t.refElems && !t.isPtr) || isStrings) {
        emitImmediate(targetReg, dims?.first ?? arrayLens[baseExpr.name] ?? 0);
        return true;
      }
    }
    return false;
  }

  /// Replaces the string whose address is in R1 by a new heap string
  /// holding a copy of it (capacity: its length and the terminator).
  void _emitHeapStringCopy() {
    emit('PUSH32  R1', 'Keep source string');
    stackOffset += 4;
    emit('LD      R14, R1');
    _emitStringScanAt14(null, 2);
    emit('ADD     R2, 1', 'Capacity: length and terminator');
    backend.genStringAlloc(1, 2);
    emit('POP32   R13', 'Source string');
    stackOffset -= 4;
    emit('LD      R14, R1', 'New heap string');
    final lblLoop = newLabel('str_dup');
    final lblDone = newLabel('str_dup_done');
    emitLabel(lblLoop);
    emit('LD8     R12, (R13)', 'Fetch source byte');
    emit('FBRA.Z  R12, $lblDone', 'End of source string (the copy is already terminated)');
    emit('LD8     (R14), R12', 'Store byte');
    emit('ADD     R13, 1');
    emit('ADD     R14, 1');
    emit('JUMP    $lblLoop');
    emitLabel(lblDone);
  }

  /// `dst = src` for a fixed string buffer [left] of [cap] bytes: copies
  /// the characters of string [right] up to the terminator, at most
  /// cap - 1 of them, and ends the buffer with a terminator. An open string
  /// has no [cap] here: its own is read, and 0 (a literal) takes nothing.
  void _genStringCopy(AstNode left, AstNode right, int? cap) {
    if (cap == null) {
      genExpr(left, 13);
    } else {
      _emitLvalueAddr(left, 13);
    }
    emit('PUSH32  R13', 'Preserve string buffer address');
    stackOffset += 4;
    genExpr(right, 1);
    if (_isRefElement(right)) _checkStoredRef(right, 1);
    emit('POP32   R13', 'Restore string buffer address');
    stackOffset -= 4;
    final lblNone = cap == null ? newLabel('str_copy_none') : null;
    if (cap == null) {
      emit('PUSH32  R13', 'The buffer');
      stackOffset += 4;
      genExpr(MemberAccessNode(left, 'capacity'), 3);
      emit('POP32   R13');
      stackOffset -= 4;
      emit('FBRA.Z  R3, $lblNone', 'No room at all');
      emit('SUB     R3, 1');
    } else {
      emitImmediate(3, cap > 0 ? cap - 1 : 0);
    }
    final lblLoop = newLabel('str_copy');
    final lblDone = newLabel('str_copy_done');
    emitLabel(lblLoop);
    emit('FBRA.Z  R3, $lblDone', 'Buffer full');
    emit('LD8     R12, (R1)', 'Fetch source byte');
    emit('FBRA.Z  R12, $lblDone', 'End of source string');
    emit('LD8     (R13), R12', 'Store byte into string buffer');
    emit('ADD     R1, 1', 'src++');
    emit('ADD     R13, 1', 'dst++');
    emit('SUB     R3, 1', 'room--');
    emit('JUMP    $lblLoop', 'Copy next byte');
    emitLabel(lblDone);
    emit('LD8     (R13), R0', 'Store null terminator');
    if (lblNone != null) emitLabel(lblNone);
  }

  /// `left = right`; the value is left in R1.
  void _genAssignment(BinaryOpNode expr) {
    // A statement of its own: nothing reads its value (step 7)
    final unused = _assignValueUnused;
    _assignValueUnused = false;
    final left = expr.left;
    final right = expr.right;
    final cap = _fixedStringCap(left);
    if (cap != null) {
      _genStringCopy(left, right, cap);
      return;
    }
    if (_isOpenString(left)) {
      _genStringCopy(left, right, null);
      return;
    }
    if (unused && left is VarAccessNode && _genIntoRegLocal(left.name, right)) return;
    Object? targetType;
    if (left is VarAccessNode || left is MemberAccessNode || left is ArrayAccessNode) {
      final (lt, lp) = _getExprType(left);
      if (!lp) targetType = lt;
    }
    // A field's address is computed first and the RHS evaluated once
    // after it; every other target evaluates the RHS first, but for an
    // element given a literal, a constant or a register local (step 2)
    final elementFast = optimize &&
        left is ArrayAccessNode &&
        targetType != 'bool' &&
        !_copiesIntoHeapString(left, right) &&
        (_isConstOperand(right) || (right is VarAccessNode && regLocals.containsKey(right.name)));
    // The left side's parts first, where that could be seen
    final hold = left is ArrayAccessNode ? _partsToHold(left, [right]) : <AstNode>[];
    _hold(elementFast ? const [] : hold);
    if (left is! MemberAccessNode && !elementFast) {
      _genFor(targetType, right, 1);
      _normalizeBool(targetType, right, 1);
    }
    if (left is MemberAccessNode) {
      // Compute lvalue address into R13 BEFORE evaluating RHS or altering stack offset
      _emitLvalueAddr(left, 13);
      emit('PUSH32  R13', 'Preserve lvalue address');
      stackOffset += 4;
      _genFor(targetType, right, 1);
      _normalizeBool(targetType, right, 1);
      if (_copiesIntoHeapString(left, right)) _emitHeapStringCopy();
      emit('POP32   R13', 'Restore lvalue address');
      stackOffset -= 4;
      final (tName, isPtr) = _getExprType(left);
      _emitStoreTyped(13, 1, tName, isPtr);
      return;
    } else if (left is ArrayAccessNode) {
      if (_copiesIntoHeapString(left, right)) {
        _checkStoredRef(right, 1);
        _emitHeapStringCopy();
      }
      if (elementFast) {
        // The value needs nothing the address does (step 2): the address
        // first, then the value, with no push
        final (tName, _) = _emitArrayElemAddr(left, 14, 2, true);
        var src = 1;
        if (right is IntLitNode && right.val == 0) {
          src = 0;
        } else if (right is VarAccessNode && regLocals.containsKey(right.name)) {
          src = regLocals[right.name]!;
        } else {
          final f = right.asFloat;
          emitImmediateKeepR14(1, f != null
              ? _f32Bits(f)
              : right is IntLitNode ? right.val : constants[(right as VarAccessNode).name]!);
        }
        _emitStoreTyped(14, src, tName, false);
        if (src != 1 && !unused) emit('LD      R1, R$src', 'The value of the assignment');
        return;
      }
      emit('PUSH32  R1', 'Preserve RHS');
      stackOffset += 4;
      final (tName, _) = _emitArrayElemAddr(left, 14, 2, true);
      emit('POP32   R1', 'Restore RHS');
      stackOffset -= 4;
      _emitStoreTyped(14, 1, tName, false);
      _release(hold);
      return;
    } else if (left is VarAccessNode) {
      final name = left.name;
      if (_copiesIntoHeapString(left, right)) _emitHeapStringCopy();
      if (right is HeapAllocNode ||
          right is HeapArrayAllocNode ||
          right is HeapStringAllocNode) {
        affineState[name] = 'VALID';
        if (right is HeapArrayAllocNode) {
          dynamicArrays.add(name);
        }
      }
      // Affine move semantics
      if (right is VarAccessNode) {
        final rhsName = right.name;
        if (affineState.containsKey(rhsName)) {
          affineState[rhsName] = 'MOVED';
          affineState[name] = 'VALID';
          if (dynamicArrays.contains(rhsName)) {
            dynamicArrays.add(name);
          }
        }
      } else if (right is HeapAllocNode ||
          right is HeapArrayAllocNode ||
          right is HeapStringAllocNode) {
        affineState[name] = 'VALID';
      }
      final t = typeOf(name);
      if (regLocals.containsKey(name)) {
        _storeLocal(name, 1);
      } else if (boundAddrs.containsKey(name)) {
        _emitFixedAddr(14, boundAddrs[name]!);
        _emitStoreTyped(14, 1, t.name, t.isPtr);
      } else if (locals.containsKey(name)) {
        final offset = stackOffset - locals[name]!;
        emitImmediate(14, offset);
        emit('ADD     R14, R15');
        _emitStoreTyped(14, 1, t.name, t.isPtr);
      } else {
        _emitGlobalAddr(14, name);
        _emitStoreTyped(14, 1, t.name, t.isPtr);
      }
    }
  }

  void _genBinaryOp(BinaryOpNode expr, int targetReg) {
    if (expr.op == '=') {
      // Its value is in R1
      _genAssignment(expr);
      if (targetReg != 1) emit('LD      R$targetReg, R1');
      return;
    }
    if (_compares64(expr)) {
      _genCompare64(expr);
      if (targetReg != 1) emit('LD      R$targetReg, R1');
      return;
    }
    if (_comparesF32(expr) || (const ['+', '-', '*', '/'].contains(expr.op) && (_isF32(expr.left) || _isF32(expr.right)))) {
      _genF32Binary(expr, targetReg);
      return;
    }
    // The right operand can be longer than an Imm4 branch reaches, so the
    // register test hops over a wide (8-bit) branch, as _genCondJump does.
    if (expr.op == '&&') {
      _genTruth(expr.left, targetReg);
      final lblEnd = newLabel('sc_and_end');
      final lblRhs = newLabel('sc_and_rhs');
      emit('FBRA.NZ R$targetReg, $lblRhs', 'Hop to RHS if LHS true');
      emit('JUMP    $lblEnd', 'Short-circuit AND: exit with 0');
      emitLabel(lblRhs);
      _genTruth(expr.right, targetReg);
      emit('NEZ     R$targetReg', 'Normalize boolean result');
      emitLabel(lblEnd);
      return;
    } else if (expr.op == '||') {
      _genTruth(expr.left, targetReg);
      final lblTrue = newLabel('sc_or_true');
      final lblEnd = newLabel('sc_or_end');
      final lblRhs = newLabel('sc_or_rhs');
      emit('FBRA.Z  R$targetReg, $lblRhs', 'Hop to RHS if LHS false');
      emit('JUMP    $lblTrue', 'Short-circuit OR: exit with 1');
      emitLabel(lblRhs);
      _genTruth(expr.right, targetReg);
      emit('NEZ     R$targetReg', 'Normalize boolean result');
      emit('JUMP    $lblEnd');
      emitLabel(lblTrue);
      emitImmediate(targetReg, 1);
      emitLabel(lblEnd);
      return;
    }
    // Road to fast Action, step 2: an operand that is only a load (a
    // literal, a constant, a variable's value) needs no push. The right one
    // is loaded after the left, as before; a left literal or constant may be
    // loaded after the right, which can't change it.
    var rhs = 2;
    if (optimize && _isLoadOnly(expr.right)) {
      genExpr(expr.left, 1);
      if (_genImmediateOp(expr)) {
        if (targetReg != 1) emit('LD      R$targetReg, R1');
        return;
      }
      final r = expr.right;
      final inReg = r is VarAccessNode ? regLocals[r.name] : null;
      if (inReg != null && !_isRelationalOp(expr.op)) {
        rhs = inReg;
      } else {
        genExpr(r, 2);
      }
    } else if (optimize && _isConstOperand(expr.left)) {
      genExpr(expr.right, 2);
      genExpr(expr.left, 1);
    } else {
      genExpr(expr.left, 1);
      emit('PUSH32  R1', 'Save LHS');
      stackOffset += 4;
      genExpr(expr.right, 2);
      emit('POP32   R1', 'Restore LHS');
      stackOffset -= 4;
    }

    switch (expr.op) {
      case '+':
        emit('ADD     R1, R$rhs');
      case '-':
        emit('SUB     R1, R$rhs');
      case '*':
        emit('MULL    R1, R$rhs');
      case '/':
        emit(_isSignedBinary(expr) ? 'SDIV    R1, R$rhs' : 'DIV     R1, R$rhs');
      case '%':
        emit(_isSignedBinary(expr) ? 'SMOD    R1, R$rhs' : 'MOD     R1, R$rhs');
      case '&':
        emit('AND     R1, R$rhs');
      case '|':
        emit('OR      R1, R$rhs');
      case '^':
        emit('XOR     R1, R$rhs');
      case '<<':
        emit('SHIFTL  R1, R$rhs');
      case '>>':
        emit(_isSignedBinary(expr)
            ? 'ASHIFTR R1, R$rhs'
            : 'SHIFTR  R1, R$rhs');
      case '==' || '!=' || '<' || '<=' || '>' || '>=':
        _genRelational(expr.op, targetReg, _isSignedBinary(expr));
        return;
    }
    // The LHS was restored into R1, so the result is in R1
    if (targetReg != 1) {
      emit('LD      R$targetReg, R1');
    }
  }

  void _genCall(CallNode expr, int targetReg) {
    // trap(N) whose number is a constant other than a literal (a const)
    if (expr.name == 'trap' && expr.args.length == 1 && !funcSignatures.containsKey('trap')) {
      final n = _evalConstExpr(expr.args[0]);
      emit('TRAP    $n', 'Trigger Trap #$n');
      emit('LD      R$targetReg, 0');
      return;
    }
    final cv = _callValue(expr);
    if (cv != null) {
      _genCallValue(cv.$1, cv.$2, cv.$3, targetReg);
      return;
    }
    if (isMethodCall(expr.name)) {
      final mName = methodOfCall(expr.name);
      var rcvNode = expr.args[0];
      final (tName, _) = _getExprType(rcvNode);
      final sName = cleanName(tName);
      var (targetFunc, embedOffset) = _resolveMethod(sName, mName);
      targetFunc ??= methodFuncName(sName, mName);
      if (_genInlineMethod(targetFunc, rcvNode, embedOffset, expr, targetReg)) return;

      // Reserve any stack-argument area before the receiver is evaluated and
      // held on the stack. The receiver counts as the first slot(s).
      final stackArea = _beginStackArgs(
          expr.args, funcSignatures[targetFunc]?.params ?? <ParamSig>[], 1, targetFunc);

      if (rcvNode is CallNode) {
        // Evaluated receiver returned pointer in R1
        genExpr(rcvNode, 1);
      } else if (sName == 'string' && rcvNode is VarAccessNode && !arrayLens.containsKey(rcvNode.name)) {
        // A string variable that is not a fixed array (a parameter, an open
        // array, a heap string) holds the string's address
        genExpr(rcvNode, 1);
      } else if (_storedRefName(rcvNode) != null) {
        // A reference field or element holds the receiver's address
        genExpr(rcvNode, 1);
        _checkStoredRef(rcvNode, 1);
        if (embedOffset > 0) {
          emitImmediate(2, embedOffset);
          emit('ADD     R1, R2', 'Adjust receiver for embedded type (+$embedOffset)');
        }
      } else {
        // Pass receiver by reference into R1
        _emitLvalueAddr(rcvNode, 1);
        if (embedOffset > 0) {
          emitImmediate(2, embedOffset);
          emit('ADD     R1, R2', 'Adjust receiver for embedded type (+$embedOffset)');
        }
      }

      // Check if receiver parameter expects an open array (companion capacity register in R2)
      final sigInfo = funcSignatures[targetFunc];
      final paramSigs = sigInfo?.params ?? <ParamSig>[];
      final rcvPSig = paramSigs.isNotEmpty ? paramSigs[0] : const ParamSig(null, false, false);
      final rcvIsOpen = rcvPSig.isOpen;

      if (rcvIsOpen) {
        final rcvName = rcvNode.nodeName;
        if (rcvName != null && openArrays.contains(rcvName)) {
          final lenOff = stackOffset - locals[lenName(rcvName)]!;
          emitImmediate(2, lenOff);
          emit('ADD     R2, R15');
          emit('LD32    R2, (R2)', "Dynamic capacity for open array receiver '$rcvName'");
        } else if (rcvName != null && arrayDims.containsKey(rcvName)) {
          emitImmediate(2, arrayDims[rcvName]!.last);
        } else if (rcvNode is VarAccessNode &&
            typeOf(rcvNode.name).isPtr &&
            !arrayLens.containsKey(rcvNode.name)) {
          // A heap array or string: the count from the heap header just
          // below it
          emit('LD      R2, R1');
          emit('SUB     R2, 4', 'Point to prefix header');
          emit('LD32    R2, (R2)', "Heap array length for receiver '${rcvNode.name}'");
        } else if (arrayLens.containsKey(rcvName) || _fixedArgLength(rcvNode) == 0 && sName != 'string') {
          final arrSz = arrayLens[rcvName] ?? 0;
          emitImmediate(2, arrSz);
        } else if (_fixedArgLength(rcvNode) > 0) {
          // A fixed string or array held in a field, or a row
          emitImmediate(2, _fixedArgLength(rcvNode));
        } else {
          // A string whose capacity is not known here (a string parameter,
          // a literal): its length and the terminator
          emit('LD      R14, R1');
          _emitStringScanAt14(null, 2);
          emit('ADD     R2, 1', 'Length and terminator: the bytes it certainly has');
        }

        final methodParamSigs = paramSigs.length > 1 ? paramSigs.sublist(1) : <ParamSig>[];
        final hasArgs = expr.args.length > 1;
        if (hasArgs) {
          emit('PUSH32   R1', 'Preserve receiver pointer');
          emit('PUSH32   R2', 'Preserve receiver capacity');
          stackOffset += 8;
          _genCallArgList(expr.args.sublist(1), methodParamSigs, 3, stackArea);
          emit('POP32    R2', 'Restore receiver capacity');
          emit('POP32    R1', 'Restore receiver pointer');
          stackOffset -= 8;
        }
      } else {
        final methodParamSigs = paramSigs.length > 1 ? paramSigs.sublist(1) : <ParamSig>[];
        final hasArgs = expr.args.length > 1;
        if (hasArgs) {
          emit('PUSH32   R1', 'Preserve receiver pointer');
          stackOffset += 4;
          _genCallArgList(expr.args.sublist(1), methodParamSigs, 2, stackArea);
          emit('POP32    R1', 'Restore receiver pointer');
          stackOffset -= 4;
        }
      }

      _emitCall(targetFunc);
      _endStackArgs(stackArea);
      if (targetReg != 1) {
        emit('LD      R$targetReg, R1');
      }
      return;
    }

    final chanOp = chanOps[expr];
    if (chanOp != null) {
      _genChanOp(expr, chanOp, targetReg);
      return;
    }

    // FIFO.R and FIFO.W take the channel in a register, as TRYR does
    if (expr.name == 'readFifo') {
      final chan = _fifoChannel(expr);
      emitImmediate(14, chan);
      emit('FIFO.R  R$targetReg, R14', 'Blocking read from channel $chan');
      return;
    } else if (expr.name == 'writeFifo') {
      final chan = _fifoChannel(expr);
      genExpr(expr.args[1], 1);
      emitImmediate(14, chan);
      emit('FIFO.W  R1, R14', 'Write to channel $chan');
      return;
    } else if (expr.name == 'tryReadFifo') {
      // tryReadFifo(chan, x): if channel `chan` has data, x = data and the
      // result is 1; otherwise x is unchanged and the result is 0.
      // FIFO.TRYR takes the channel in a register and reports in R14.
      final chan = _fifoChannel(expr);
      final dest = expr.args[1];
      final (tName, isPtr) = _getExprType(dest);
      _emitLvalueAddr(dest, 3);
      _emitLoadTyped(1, 3, tName, isPtr);
      emitImmediate(2, chan);
      emit('FIFO.TRYR R1, R2', 'Non-blocking read; R14 = 1 if data');
      _emitStoreTyped(3, 1, tName, isPtr);
      emit('LD      R$targetReg, R14', 'tryReadFifo status');
      return;
    }

    if (_isMemoryBuiltin(expr)) {
      _genMemoryBuiltin(expr, targetReg);
      return;
    }

    if (expr.name.startsWith(_kindIn) || expr.name.startsWith(_asIn)) {
      _genInterfaceKind(expr, targetReg);
      return;
    }
    if (expr.name.startsWith(_tableIn) || expr.name.startsWith(_fieldIn)) {
      _genInterfacePart(expr, targetReg);
      return;
    }
    if (_interfaceSlots.containsKey(expr.name)) {
      _genInterfaceCall(expr, targetReg);
      return;
    }

    if (inlineFuncs.containsKey(expr.name) && !expandingInline.contains(expr.name)) {
      final func = inlineFuncs[expr.name]!;
      expandingInline.add(expr.name);
      final lblInlineEnd = newLabel('inline_end_${expr.name}');
      final initialOffset = stackOffset;

      // Evaluate the arguments in the caller's scope and spill them onto
      // the caller's stack frame
      final paramTypes = <TypeInfo>[];
      final paramSlots = <int>[];
      final lenSlots = <int, int>{};
      var wideParams = 0;
      for (var i = 0; i < func.params.length; i++) {
        final p = func.params[i];
        final argExpr = expr.args[i];
        final cleanPt = cleanName(p.type);
        final isRef = structs.containsKey(cleanPt) && !p.isPtr;
        paramTypes.add(TypeInfo(p.type, p.isPtr, isRef && !p.isOpenArr, p.isRefArray));
        if (p.isOpenArr) {
          // Its address, and its length as any open array parameter has
          _genCallArgList([argExpr], [funcSignatures[func.name]!.params[i]], 1);
          emit('PUSH32  R2', "Spill inline param '${p.name}': its length");
          stackOffset += 4;
          lenSlots[i] = stackOffset;
        } else if (isRef && _storedRefName(argExpr) != null) {
          // The reference that a field or an element holds, not its place
          _genCallArgList([argExpr], [funcSignatures[func.name]!.params[i]], 1);
        } else if (isRef) {
          _emitLvalueAddr(argExpr, 1);
        } else if (_isWide(p.type, p.isPtr)) {
          _gen64(argExpr);
          _push64("Spill inline param '${p.name}'");
          paramSlots.add(stackOffset);
          wideParams++;
          continue;
        } else {
          _genFor(p.isPtr ? null : p.type, argExpr, 1);
          if (!p.isPtr) _normalizeBool(p.type, argExpr, 1);
        }
        emit('PUSH32  R1', "Spill inline param '${p.name}'");
        stackOffset += 4;
        paramSlots.add(stackOffset);
      }

      // The body has a scope of its own (see scopes.dart): its parameters,
      // and its own locals in a frame below them. It can't see the caller's
      // locals, so none of them is in a register for it (its names may be
      // the same as theirs)
      final callerRegs = regLocals;
      regLocals = {};
      final caller = _enterInlineBody(func);
      final callLine = _debugAt;
      for (var i = 0; i < func.params.length; i++) {
        types[func.params[i].name] = paramTypes[i];
        locals[func.params[i].name] = paramSlots[i];
        final len = lenSlots[i];
        if (len != null) {
          openArrays.add(func.params[i].name);
          locals[lenName(func.params[i].name)] = len;
        }
      }
      final frameBytes = _allocateLocalFrame(func.name, func.scopes);

      inlineReturnStack.add((lblInlineEnd, stackOffset));
      _debugNote('inline "${sourceName(func.name)}"');
      _debugParams(func);
      genBlock(func.body!);
      _debugNote('close');
      emitLabel(lblInlineEnd);
      inlineReturnStack.removeLast();
      _debugGoOn(callLine);
      _leaveInlineBody(caller);
      expandingInline.remove(expr.name);
      regLocals = callerRegs;

      // Deallocate pushed inline params and locals
      final paramBytes = (func.params.length + lenSlots.length + wideParams) * 4 + frameBytes;
      if (paramBytes > 0) {
        emitImmediate(14, paramBytes);
        emit('ADD     R15, R14', "Deallocate inline '${expr.name}' parameters");
      }
      stackOffset = initialOffset;

      if (targetReg != 1) {
        emit('LD      R$targetReg, R1');
      }
      return;
    }

    // A small function's body in place of the call (step 6)
    if (_genSmallInline(expr, targetReg)) return;

    final isFnVar = locals.containsKey(expr.name) ||
        globals.contains(expr.name) ||
        boundAddrs.containsKey(expr.name);
    if (isFnVar) {
      _StackArgs? stackArea;
      final fnT = typeOf(expr.name).name;
      if (fnTypes.containsKey(fnT)) {
        final (pTypes, _) = fnTypes[fnT]!;
        final paramSigs = [for (final p in pTypes) _fnParam(p)];
        stackArea = _beginStackArgs(expr.args, paramSigs, 1);
        _genCallArgList(expr.args, paramSigs, 1, stackArea);
      } else {
        for (var i = 0; i < expr.args.length && i < 4; i++) {
          genExpr(expr.args[i], i + 1);
        }
      }
      // Load indirect target into R13 (uses only R14 for address calc, preserving R1-R4)
      genExpr(VarAccessNode(expr.name), 13);
      emit('JMP     R13, R14', "Indirect call through '${expr.name}'");
      _endStackArgs(stackArea);
      if (targetReg != 1) {
        emit('LD      R$targetReg, R1');
      }
    } else {
      final paramSigs = funcSignatures[expr.name]!.params;
      final area = _beginStackArgs(expr.args, paramSigs, 1, expr.name);
      _osCallArgs = expr.name == builtinOsCall && _builtinOsCall;
      _genCallArgList(expr.args, paramSigs, 1, area);
      _osCallArgs = false;
      _emitCall(expr.name);
      _endStackArgs(area);
      if (targetReg != 1) {
        emit('LD      R$targetReg, R1');
      }
    }
  }

  /// Puts the body of inline method [name] in place of its call, as that of an
  /// inline function: the receiver is its first argument. False when it isn't
  /// inline, or can only be called (it then has code of its own): one that
  /// calls itself, or a method of an embedded type on the result of a call.
  bool _genInlineMethod(String name, AstNode rcv, int embedOffset, CallNode call, int targetReg) {
    final f = inlineFuncs[name];
    if (f == null || expandingInline.contains(name)) return false;
    var at = rcv;
    final own = f.params.first.type;
    if (cleanName(_getExprType(rcv).$1) != cleanName(own)) {
      if (rcv is! VarAccessNode && rcv is! MemberAccessNode && rcv is! ArrayAccessNode) return false;
      at = MemberAccessNode(rcv, cleanName(own))..loc = rcv.loc;
      if (fieldOf(cleanName(_getExprType(rcv).$1), cleanName(own)).offset != embedOffset) return false;
    }
    _genCall(CallNode(name, [at, ...call.args.sublist(1)])..loc = call.loc, targetReg);
    return true;
  }

  /// The table in a table, or where a field of an interface's value is.
  void _genInterfacePart(CallNode e, int targetReg) {
    final isTable = e.name.startsWith(_tableIn);
    final slot = int.parse(e.name.substring((isTable ? _tableIn : _fieldIn).length).split('~').first);
    _genCallArgList(e.args, funcSignatures[e.name]!.params);
    final table = isTable ? 1 : 2;
    emitImmediate(14, slot * 4);
    emit('ADD     R14, R$table');
    emit('LD32    R14, (R14)', isTable ? 'The table of a part of the interface' : 'Where the field is');
    emit('ADD     R1, R14');
    if (targetReg != 1) emit('LD      R$targetReg, R1');
  }

  /// The number of the type of a value of an interface; or the value, which
  /// must have the type with the number in the name.
  void _genInterfaceKind(CallNode e, int targetReg) {
    _genCallArgList(e.args, funcSignatures[e.name]!.params);
    if (e.name.startsWith(_kindIn)) {
      emit('LD32    R1, (R2)', 'The number of its type');
    } else {
      final ok = newLabel('kind_ok');
      emit('LD32    R2, (R2)', 'The number of its type');
      emitImmediate(14, int.parse(e.name.split('~')[1]));
      emit('SEQ     R14, R2');
      emit('FBRA.NZ R14, $ok', 'Branch if it is that type');
      emit('TRAP    15', 'x.as(...): the value has another type');
      emitLabel(ok);
    }
    if (targetReg != 1) emit('LD      R$targetReg, R1');
  }

  /// A call of an interface's method: the last argument is the value's table,
  /// which has where the method is, from the table's own address.
  void _genInterfaceCall(CallNode e, int targetReg) {
    final sig = funcSignatures[e.name]!;
    final args = e.args.sublist(0, e.args.length - 1);
    final sigs = sig.params.sublist(0, sig.params.length - 1);
    final table = e.args.last;
    final late_ = _isSimpleTable(table);
    var at = 0;
    if (!late_) {
      genExpr(table, 1);
      emit('PUSH32  R1', 'The table of the interface');
      stackOffset += 4;
      at = stackOffset;
    }
    final area = _beginStackArgs(args, sigs, 1, e.name);
    _genCallArgList(args, sigs, 1, area);
    if (!late_) {
      emitImmediate(14, stackOffset - at);
      emit('ADD     R14, R15');
      emit('LD32    R13, (R14)', 'The table');
    } else if (table is VarAccessNode) {
      if (locals.containsKey(table.name)) {
        _loadLocal(table.name, 13, 'The table');
      } else {
        genExpr(table, 13);
      }
    } else {
      // A record of ours: its second word
      final cell = (table as MemberAccessNode).expr as VarAccessNode;
      emitImmediate(14, stackOffset - locals[cell.name]! + 4);
      emit('ADD     R14, R15');
      emit('LD32    R13, (R14)', 'The table');
    }
    emitImmediate(14, _interfaceSlots[e.name]! * 4);
    emit('ADD     R14, R13');
    emit('LD32    R14, (R14)', "Where '${sourceName(e.name)}' is");
    emit('ADD     R13, R14');
    emit('JMP     R13, R14', "Call '${sourceName(e.name)}' of the value's type");
    _endStackArgs(area);
    if (!late_) {
      emit('ADD     R15, 4', 'Release the table');
      stackOffset -= 4;
    }
    if (targetReg != 1) emit('LD      R$targetReg, R1');
  }

  void _emitArrayLen(AstNode baseExpr, [int targetReg = 14]) {
    final baseName = baseExpr.nodeName ?? '';
    if (baseExpr is StringLitNode) {
      emitImmediate(targetReg, baseExpr.val.length);
    } else if (baseName.isNotEmpty && openArrays.contains(baseName) &&
        _openLenInReg(baseName, targetReg, "Dynamic len for open array '$baseName'")) {
    } else if (baseName.isNotEmpty && openArrays.contains(baseName)) {
      final lenOff = stackOffset - locals[lenName(baseName)]!;
      emitImmediate(targetReg, lenOff);
      emit('ADD     R$targetReg, R15');
      emit('LD32    R$targetReg, (R$targetReg)', "Dynamic len for open array '$baseName'");
    } else if ((baseExpr is VarAccessNode &&
            baseName.isNotEmpty &&
            typeOf(baseName).isPtr &&
            !arrayDims.containsKey(baseName) &&
            !arrayLens.containsKey(baseName) &&
            (locals.containsKey(baseName) || globals.contains(baseName))) ||
        _refField(baseExpr)?.isArrayRef == true ||
        _isHeapArrayCall(baseExpr)) {
      // A heap array: its length is in the header just below it
      genExpr(baseExpr, targetReg);
      emit('SUB     R$targetReg, 4', 'Point to prefix header');
      emit('LD32    R$targetReg, (R$targetReg)', "Heap array length for '$baseName'");
    } else if (baseExpr is MemberAccessNode) {
      final (parentT, _) = _getExprType(baseExpr.expr);
      final sName = cleanName(parentT);
      final fDim = fieldOf(sName, baseExpr.member).dim;
      final arrLen = fDim is List<int> ? fDim.first : ((fDim as int?) ?? 0);
      emitImmediate(targetReg, arrLen);
    } else if (cleanType(_getExprType(baseExpr).$1) == 'string') {
      _emitStringScanLen(baseName, targetReg);
    } else {
      final arrLen = arrayLens[baseName] ?? 0;
      emitImmediate(targetReg, arrLen);
    }
  }

  /// A call through the function value [callee] (of function type [fnT]):
  /// the value is computed first and kept on the stack while the arguments
  /// are, then called.
  void _genCallValue(AstNode callee, String fnT, List<AstNode> args, int targetReg) {
    genExpr(callee, 1);
    emit('PUSH32  R1', "Function value '${callee is MemberAccessNode ? callee.member : 'called'}'");
    stackOffset += 4;
    final slot = stackOffset;
    final (pTypes, _) = fnTypes[fnT]!;
    final paramSigs = [for (final p in pTypes) _fnParam(p)];
    final area = _beginStackArgs(args, paramSigs, 1);
    _genCallArgList(args, paramSigs, 1, area);
    // Load the function into R13 (using only R14, so R1-R4 keep the arguments)
    final off = stackOffset - slot;
    if (off == 0) {
      emit('LD32    R13, (R15)');
    } else {
      emitImmediate(14, off);
      emit('ADD     R14, R15');
      emit('LD32    R13, (R14)');
    }
    emit('JMP     R13, R14', 'Indirect call through a function value');
    _endStackArgs(area);
    emit('ADD     R15, 4', 'Drop the function value');
    stackOffset -= 4;
    if (targetReg != 1) emit('LD      R$targetReg, R1');
  }

  /// Arguments in call slots 5 and up go in an area the caller reserves
  /// below its frame before evaluating any argument. Slot 5 is at the lowest
  /// address. [base] is the stackOffset position of that lowest word.
  /// Returns null when every argument fits in R1..R4.
  ///
  /// The fifth and later values [callee] returns go above them, the fifth at
  /// the lowest address (AT-723).
  _StackArgs? _beginStackArgs(
      List<AstNode> args, List<ParamSig> paramSigs, int startReg, [String? callee]) {
    final lastSlot = startReg - 1 + _argSlotCount(args, paramSigs);
    final argBytes = lastSlot <= 4 ? 0 : (lastSlot - 4) * 4;
    final resultBytes = callee == null ? 0 : _stackResults(funcSignatures[callee]?.retType) * 4;
    final keep = _keepStackResults;
    _keepStackResults = false;
    final bytes = argBytes + resultBytes;
    if (bytes == 0) return null;
    emitImmediate(14, bytes);
    emit('SUB     R15, R14',
        'Reserve $bytes bytes for stack ${resultBytes == 0 ? 'arguments' : argBytes == 0 ? 'results' : 'arguments and results'}');
    stackOffset += bytes;
    return _StackArgs(keep ? argBytes : bytes, stackOffset);
  }

  /// How many words of the values of return type [ret] come back on the stack.
  int _stackResults(Object? ret) {
    if (ret is! List) return 0;
    final (_, words) = _resultWords(ret);
    return words > 4 ? words - 4 : 0;
  }

  /// Releases the area of [_beginStackArgs] after the call returns.
  void _endStackArgs(_StackArgs? area) {
    if (area == null || area.bytes == 0) return;
    emitImmediate(14, area.bytes);
    emit('ADD     R15, R14', 'Release stack arguments');
    stackOffset -= area.bytes;
  }

  /// Loads call arguments. Slot k (counting the receiver of a method call)
  /// is register Rk for k <= 4 and the k-5th word of [area] above that.
  ///
  /// When every argument is a leaf and all fit in registers they are loaded
  /// directly, as before. Otherwise each argument is evaluated in turn
  /// into R1 (R1/R2 for an open array) and pushed, or stored into [area],
  /// and the register slots are popped at the end, so evaluating one
  /// argument cannot clobber another. The last argument, if it goes in
  /// registers, is moved into place instead of pushed.
  void _genCallArgList(List<AstNode> args, List<ParamSig> paramSigs,
      [int startReg = 1, _StackArgs? area]) {
    final lastSlot = startReg - 1 + _argSlotCount(args, paramSigs);
    if (lastSlot <= 4 && args.every(_isLeafArg)) {
      var curReg = startReg;
      for (var i = 0; i < args.length; i++) {
        final pSig = i < paramSigs.length ? paramSigs[i] : const ParamSig(null, false, false);
        _emitArgValue(args[i], pSig, curReg);
        curReg += pSig.slots;
      }
      return;
    }

    var slot = startReg;
    var pushed = 0;
    for (var i = 0; i < args.length; i++) {
      final pSig = i < paramSigs.length ? paramSigs[i] : const ParamSig(null, false, false);
      _emitArgValue(args[i], pSig, 1);
      final values = pSig.slots;
      final isLast = i == args.length - 1;
      // Highest value first so R1 -> R2 never overwrites a pending R2
      if (isLast && slot + values - 1 <= 4) {
        for (var v = values; v >= 1; v--) {
          final dst = slot + v - 1;
          if (dst != v) emit('LD      R$dst, R$v', 'Argument slot $dst');
        }
        break;
      }
      for (var v = 1; v <= values; v++, slot++) {
        if (slot <= 4) {
          emit('PUSH32  R$v', 'Hold argument slot $slot');
          stackOffset += 4;
          pushed++;
        } else {
          final pos = area!.base - (slot - 5) * 4;
          emitImmediate(14, stackOffset - pos);
          emit('ADD     R14, R15');
          emit('ST32    (R14), R$v', 'Stack argument slot $slot');
        }
      }
    }
    for (var r = startReg + pushed - 1; r >= startReg; r--) {
      emit('POP32   R$r', 'Argument slot $r');
      stackOffset -= 4;
    }
  }

  /// [genExpr] while registers in [live] hold values: unless [expr] is a
  /// leaf (see [_isLeafArg]) they are saved around it, since operators and
  /// calls use R1/R2 as scratch. [target] must not be one of [live].
  void _genExprKeeping(AstNode expr, int target, List<int> live) {
    if (_isLeafArg(expr)) {
      genExpr(expr, target);
      return;
    }
    for (final r in live) {
      emit('PUSH32  R$r', 'Keep R$r');
      stackOffset += 4;
    }
    genExpr(expr, target);
    for (final r in live.reversed) {
      emit('POP32   R$r');
      stackOffset -= 4;
    }
  }

  /// Emits one argument's value into [curReg] (and its length into
  /// curReg+1 for an open array parameter).
  void _emitArgValue(AstNode arg, ParamSig pSig, int curReg) {
    if (_osCallArgs && arg is VarAccessNode && openArrays.contains(arg.name)) {
      // osCall's buffer, an open array parameter: its address, not its slot's
      final off = stackOffset - locals[arg.name]!;
      emitImmediate(curReg, off);
      emit('ADD     R$curReg, R15');
      emit('LD32    R$curReg, (R$curReg)', "osCall: the address of open array '${arg.name}'");
      return;
    }
    if (pSig.isOpen && pSig.openRank > 1) {
      // An array of more dimensions: its address, then each length
      final name = arg.nodeName;
      if (arg is VarAccessNode && openRanks.containsKey(name)) {
        final off = stackOffset - locals[name]!;
        emitImmediate(curReg, off);
        emit('ADD     R$curReg, R15');
        emit('LD32    R$curReg, (R$curReg)', "Open array '$name'");
        for (var k = 0; k < pSig.openRank; k++) {
          _emitOpenLen(name!, k, curReg + 1 + k);
        }
        return;
      }
      _emitLvalueAddr(arg, curReg);
      final dims = _fixedDimsOf(arg)!;
      for (var k = 0; k < dims.length; k++) {
        emitImmediate(curReg + 1 + k, dims[k]);
      }
      return;
    }
    final pType = pSig.type;
    final pIsPtr = pSig.isPtr;
    final pOpen = pSig.isOpen;
    if (pOpen) {
      if (_isHeldString(arg, cleanName(pType) == 'string')) {
        final hold = _partsToHold(arg, const [], effects: true);
        if (hold.isNotEmpty) {
          _hold(hold);
          _emitArgValue(arg, pSig, curReg);
          _release(hold);
        } else {
          _emitHeldString(arg, curReg);
        }
        return;
      }
      if (arg is SliceNode) {
        // Its start is used twice, and its end before it
        final hold = _partsToHold(arg, const [], effects: true);
        if (_isHeapArrayCall(arg.base) && !heldNodes.contains(arg.base) && !hold.contains(arg.base)) {
          hold.insert(0, arg.base);
        }
        if (hold.isNotEmpty) {
          _hold(hold);
          _emitArgValue(arg, pSig, curReg);
          _release(hold);
          return;
        }
        final baseExpr = arg.base;
        final baseName = baseExpr.nodeName;
        final (elemT, _) = _getExprType(baseExpr);
        final elemSz = _getElemSize(elemT, false);
        if (baseName != null && openArrays.contains(baseName)) {
          final off = stackOffset - locals[baseName]!;
          emitImmediate(curReg, off);
          emit('ADD     R$curReg, R15');
          emit('LD32    R$curReg, (R$curReg)', "Base of open array slice '$baseName'");
        } else if (baseName != null &&
            baseExpr is VarAccessNode &&
            typeOf(baseName).isPtr &&
            !arrayDims.containsKey(baseName) &&
            !arrayLens.containsKey(baseName) &&
            (locals.containsKey(baseName) || globals.contains(baseName))) {
          // A heap array reference: the slice starts in what it refers to
          genExpr(baseExpr, curReg);
          _checkGlobalRef(baseExpr, curReg);
        } else if (_refField(baseExpr)?.isArrayRef == true) {
          // A heap array held in a field
          genExpr(baseExpr, curReg);
          _checkFieldRef((baseExpr as MemberAccessNode).member, curReg);
        } else if (_isHeapArrayCall(baseExpr)) {
          genExpr(baseExpr, curReg);
        } else {
          _emitLvalueAddr(baseExpr, curReg);
        }
        final startExpr = arg.startExpr;
        final endExpr = arg.endExpr;
        if (startExpr != null) {
          if (startExpr is IntLitNode) {
            final startVal = startExpr.val;
            if (startVal > 0) {
              emitImmediate(14, startVal * elemSz);
              emit('ADD     R$curReg, R14', 'Add slice start offset');
            }
          } else {
            _genExprKeeping(startExpr, 14, [curReg]);
            if (elemSz == 2) {
              emit('SHIFTL  R14, 1');
            } else if (elemSz == 4) {
              emit('SHIFTL  R14, 2');
            } else if (elemSz == 8) {
              emit('SHIFTL  R14, 3');
            } else if (elemSz != 1) {
              emitImmediateKeepR14(13, elemSz);
              emit('MULL    R14, R13');
            }
            emit('ADD     R$curReg, R14', 'Add dynamic slice start offset');
          }
        }
        final lenReg = curReg + 1;
        if (endExpr == null) {
          _emitArrayLen(baseExpr, lenReg);
          if (startExpr != null) {
            if (startExpr is IntLitNode) {
              if (startExpr.val > 0) {
                emitImmediate(14, startExpr.val);
                emit('SUB     R$lenReg, R14', 'Slice len = total_len - const_start');
              }
            } else {
              _genExprKeeping(startExpr, 14, [curReg, lenReg]);
              emit('SUB     R$lenReg, R14', 'Slice len = total_len - dynamic_start');
            }
          }
        } else if (startExpr == null) {
          if (endExpr is IntLitNode) {
            emitImmediate(lenReg, endExpr.val);
          } else {
            _genExprKeeping(endExpr, lenReg, [curReg]);
          }
        } else {
          if (startExpr is IntLitNode && endExpr is IntLitNode) {
            final d = endExpr.val - startExpr.val;
            final sliceLen = d > 0 ? d : 0;
            emitImmediate(lenReg, sliceLen);
          } else {
            _genExprKeeping(endExpr, lenReg, [curReg]);
            _genExprKeeping(startExpr, 14, [curReg, lenReg]);
            emit('SUB     R$lenReg, R14', 'Slice length = end - start');
          }
        }
      } else {
        final argName = arg.nodeName;
        if (argName != null && openArrays.contains(argName)) {
          final off = stackOffset - locals[argName]!;
          emitImmediate(curReg, off);
          emit('ADD     R$curReg, R15');
          emit('LD32    R$curReg, (R$curReg)', "Forward open array ptr '$argName'");
          final lenOff = stackOffset - locals[lenName(argName)]!;
          emitImmediate(curReg + 1, lenOff);
          emit('ADD     R${curReg + 1}, R15');
          emit('LD32    R${curReg + 1}, (R${curReg + 1})', "Forward open array len '$argName'");
        } else if (argName != null &&
            arg is VarAccessNode &&
            typeOf(argName).isPtr &&
            !arrayDims.containsKey(argName) &&
            !arrayLens.containsKey(argName) &&
            (locals.containsKey(argName) || globals.contains(argName))) {
          // A heap array reference: pass its address, and the count from
          // the heap header just below it
          genExpr(arg, curReg);
          _checkGlobalRef(arg, curReg);
          emit('LD      R${curReg + 1}, R$curReg');
          emit('SUB     R${curReg + 1}, 4', 'Point to prefix header');
          emit('LD32    R${curReg + 1}, (R${curReg + 1})',
              "Heap array length for '$argName'");
        } else if (_isHeapArrayCall(arg)) {
          genExpr(arg, curReg);
          emit('LD      R${curReg + 1}, R$curReg');
          emit('SUB     R${curReg + 1}, 4', 'Point to prefix header');
          emit('LD32    R${curReg + 1}, (R${curReg + 1})', 'Heap array length');
        } else if (_refField(arg)?.isArrayRef == true) {
          // A heap array held in a field: its address, and the count from
          // the heap header just below it
          genExpr(arg, curReg);
          _checkFieldRef((arg as MemberAccessNode).member, curReg);
          emit('LD      R${curReg + 1}, R$curReg');
          emit('SUB     R${curReg + 1}, 4', 'Point to prefix header');
          emit('LD32    R${curReg + 1}, (R${curReg + 1})',
              "Heap array length for field '${arg.member}'");
        } else if (arg is ArrayAccessNode && cleanType(_getExprType(arg).$1) == 'string') {
          // One string of an array: its address, and for a string parameter
          // its capacity (a heap string's from its header), for bytes its
          // length
          if (_isRefElement(arg)) {
            genExpr(arg, curReg);
            _checkStoredRef(arg, curReg);
            if (cleanName(pType) == 'string') {
              emit('LD      R${curReg + 1}, R$curReg');
              emit('SUB     R${curReg + 1}, 4', 'Point to prefix header');
              emit('LD32    R${curReg + 1}, (R${curReg + 1})', 'Heap string capacity');
            } else {
              emit('LD      R14, R$curReg');
              _emitStringScanAt14(null, curReg + 1);
            }
          } else {
            _emitLvalueAddr(arg, curReg);
            final row = _openRow(arg);
            final cap = _fixedArgLength(arg);
            final toString = cleanName(pType) == 'string';
            if (toString && row != null) {
              _emitOpenLen(row.$1, row.$2, curReg + 1);
            } else if (toString && cap > 0) {
              emitImmediate(curReg + 1, cap);
            } else {
              emit('LD      R14, R$curReg');
              _emitStringScanAt14(null, curReg + 1);
            }
          }
        } else {
          _emitLvalueAddr(arg, curReg);
          final (argT, _) = _getExprType(arg);
          final refElems = _isRefArray(arg);
          final row = _openRow(arg);
          if (row != null) {
            _emitOpenLen(row.$1, row.$2, curReg + 1);
          } else if (cleanType(argT) == 'string' &&
              !refElems &&
              (cleanName(pType) != 'string' || _fixedArgLength(arg) == 0)) {
            // A string passed as bytes, or whose capacity is not known here
            // (a parameter, a literal): its length
            if (arg is StringLitNode) {
              emitImmediate(curReg + 1, arg.val.length);
            } else {
              _emitStringScanLen(argName, curReg + 1);
            }
          } else {
            emitImmediate(curReg + 1, _fixedArgLength(arg));
          }
        }
      }
    } else if (pType != null && pType.isNotEmpty && structs.containsKey(pType) && !pIsPtr) {
      if (_storedRefName(arg) != null) {
        // A reference field or element holds the address to pass
        genExpr(arg, curReg);
        _checkStoredRef(arg, curReg);
      } else {
        _emitLvalueAddr(arg, curReg);
      }
    } else if (_isFixedStringField(arg)) {
      _emitLvalueAddr(arg, curReg);
    } else if (pSig.slots == 2) {
      _gen64Into(arg, curReg);
    } else {
      _genFor(pIsPtr ? null : pType, arg, curReg);
      if (!pIsPtr) _normalizeBool(pType, arg, curReg);
    }
  }

  /// The address of a string, or of a slice of one, into [curReg], and the
  /// number of its characters into the next register ([_isHeldString]).
  void _emitHeldString(AstNode arg, int curReg) {
    final lenReg = curReg + 1;
    final slice = arg is SliceNode ? arg : null;
    final base = slice?.base ?? arg, start = slice?.startExpr, end = slice?.endExpr;
    if (_isFixedStringField(base)) {
      _emitLvalueAddr(base, curReg);
    } else {
      genExpr(base, curReg);
    }
    if (_refField(base)?.isArrayRef == true) {
      _checkFieldRef((base as MemberAccessNode).member, curReg);
    } else if (_isRefElement(base)) {
      _checkStoredRef(base, curReg);
    } else {
      _checkGlobalRef(base, curReg);
    }
    if (end == null) {
      emit('LD      R14, R$curReg');
      _emitStringScanAt14(base.nodeName, lenReg);
    } else {
      _genExprKeeping(end, lenReg, [curReg]);
    }
    if (start == null || start is IntLitNode && start.val == 0) return;
    _genExprKeeping(start, 14, [curReg, lenReg]);
    emit('ADD     R$curReg, R14', 'Add slice start offset');
    emit('SUB     R$lenReg, R14', 'Slice length = end - start');
  }

  /// Emits `rDst = rDst op rSrc` for a compound assignment. [signed] selects
  /// SDIV, SMOD and ASHIFTR for '/', '%' and '>>'.
  void _emitBinaryCalc(String op, int rDst, int rSrc, {bool signed = false}) {
    switch (op) {
      case '+':
        emit('ADD     R$rDst, R$rSrc');
      case '-':
        emit('SUB     R$rDst, R$rSrc');
      case '*':
        emit('MULL    R$rDst, R$rSrc');
      case '/':
        emit(signed ? 'SDIV    R$rDst, R$rSrc' : 'DIV     R$rDst, R$rSrc');
      case '%':
        emit(signed ? 'SMOD    R$rDst, R$rSrc' : 'MOD     R$rDst, R$rSrc');
      case '&':
        emit('AND     R$rDst, R$rSrc');
      case '|':
        emit('OR      R$rDst, R$rSrc');
      case '^':
        emit('XOR     R$rDst, R$rSrc');
      case '<<':
        emit('SHIFTL  R$rDst, R$rSrc');
      case '>>':
        emit(signed ? 'ASHIFTR R$rDst, R$rSrc' : 'SHIFTR  R$rDst, R$rSrc');
    }
  }

  // ---------------------------------------------------------------------------
  // Channels (CSP layer 1; channels.dart). An end is its channel number. A
  // message is its words in order (a scalar is one word); a send waits until
  // the channel has room for all of them (FIFO.STAT: bit 1 full, bits 16:8
  // the words held, 256 at most), then writes them at once, so a message is
  // never split; a receive reads them in order.
  // ---------------------------------------------------------------------------

  static const _chanScalarTypes = {'u8', 's8', 'u16', 's16', 'u32', 's32', 'bool'};

  int _chanWords(String elem) {
    if (_chanScalarTypes.contains(elem)) return 1;
    return (_evalConstExpr(SizeofNode(elem)) + 3) ~/ 4;
  }

  /// Branches to [busy] unless the out channel in R2 has room for [k] words
  /// (its status in R3). Changes R3, R13.
  void _chanRoom(int k, String busy) {
    emit('FIFO.STAT R3, R2', 'The channel\'s status');
    emit('LD      R13, 2');
    emit('AND     R13, R3', 'Full: no room');
    emit('FBRA.NZ R13, $busy');
    if (k > 1) {
      emit('SHIFTR  R3, 8', 'Words held');
      emitImmediate(13, 256 - k);
      emit('SLT     R13, R3', 'Held > 256 - words: no room for the message');
      emit('FBRA.NZ R13, $busy');
    }
  }

  /// The words waiting on the in channel in R2, into R3. Changes R3.
  void _chanHeld() {
    emit('FIFO.STAT R3, R2', 'The channel\'s status');
    emit('SHIFTR  R3, 8', 'Words waiting');
  }

  /// Puts the message (the value of [v], or the value at its address) in R1,
  /// or its address, then the channel number in R2
  void _chanSendSetup(AstNode chan, AstNode v, bool scalar) {
    if (scalar) {
      genExpr(v, 1);
    } else {
      _emitLvalueAddr(v, 1);
    }
    emit('PUSH32  R1', 'The message, or its address');
    stackOffset += 4;
    genExpr(chan, 2);
    emit('POP32   R1');
    stackOffset -= 4;
  }

  /// Writes the message (R1: the value, or its address) to channel R2
  void _chanWrite(int k, bool scalar) {
    if (scalar) {
      emit('FIFO.W  R1, R2', 'The message');
      return;
    }
    for (var i = 0; i < k; i++) {
      emit('LD32    R3, (R1++)');
      emit('FIFO.W  R3, R2', 'Word ${i + 1} of $k');
    }
  }

  /// Reads a message from channel R2 into [x] (its address in R4)
  void _chanReadInto(int k, bool scalar, String elem) {
    if (scalar) {
      emit('FIFO.R  R1, R2', 'The message');
      _emitStoreTyped(4, 1, elem, false);
      return;
    }
    for (var i = 0; i < k; i++) {
      emit('FIFO.R  R1, R2', 'Word ${i + 1} of $k');
      emit('ST32    (R4++), R1');
    }
  }

  /// x's address in R4, the channel number in R2
  void _chanRecvSetup(AstNode chan, AstNode x) {
    _emitLvalueAddr(x, 4);
    emit('PUSH32  R4', 'Where the message goes');
    stackOffset += 4;
    genExpr(chan, 2);
    emit('POP32   R4');
    stackOffset -= 4;
  }

  void _genChanOp(CallNode expr, ChanOp op, int targetReg) {
    final elem = op.type.elem;
    if (op.op == 'make') {
      genExpr(expr.args[0], targetReg);
      return;
    }
    final scalar = _chanScalarTypes.contains(elem);
    final k = _chanWords(elem);
    final chan = expr.args[0];
    switch (op.op) {
      case 'send':
        _chanSendSetup(chan, expr.args[1], scalar);
        final wait = newLabel('chan_wait');
        final busy = newLabel('chan_busy');
        final go = newLabel('chan_go');
        emitLabel(wait);
        _chanRoom(k, busy);
        emit('FBRA    $go');
        emitLabel(busy);
        emit('BBRA    $wait', 'Wait for room for the whole message');
        emitLabel(go);
        _chanWrite(k, scalar);
      case 'trySend':
        _chanSendSetup(chan, expr.args[1], scalar);
        final busy = newLabel('chan_busy');
        final done = newLabel('chan_done');
        _chanRoom(k, busy);
        _chanWrite(k, scalar);
        emit('LD      R$targetReg, 1', 'Sent');
        emit('FBRA    $done');
        emitLabel(busy);
        emit('LD      R$targetReg, 0', 'No room: nothing sent');
        emitLabel(done);
      case 'recv':
        genExpr(chan, 2);
        emit('FIFO.R  R$targetReg, R2', 'Wait for the message');
      case 'recvInto':
        _chanRecvSetup(chan, expr.args[1]);
        _chanReadInto(k, scalar, elem);
      case 'recvDrop':
        genExpr(chan, 2);
        for (var i = 0; i < k; i++) {
          emit('FIFO.R  R1, R2', 'Word ${i + 1} of $k, dropped');
        }
      case 'tryRecv':
        _chanRecvSetup(chan, expr.args[1]);
        final none = newLabel('chan_none');
        final done = newLabel('chan_done');
        _chanHeld();
        emitImmediate(13, k);
        emit('SLT     R3, R13', 'Fewer words than a message');
        emit('FBRA.NZ R3, $none');
        _chanReadInto(k, scalar, elem);
        emit('LD      R$targetReg, 1', 'Received');
        emit('FBRA    $done');
        emitLabel(none);
        emit('LD      R$targetReg, 0', 'Nothing yet: x is unchanged');
        emitLabel(done);
      case 'ready':
        genExpr(chan, 2);
        final no = newLabel('chan_no');
        final done = newLabel('chan_done');
        if (op.type.isIn) {
          _chanHeld();
          emitImmediate(13, k);
          emit('SLT     R3, R13', 'Fewer words than a message');
          emit('FBRA.NZ R3, $no');
        } else {
          _chanRoom(k, no);
        }
        emit('LD      R$targetReg, 1');
        emit('FBRA    $done');
        emitLabel(no);
        emit('LD      R$targetReg, 0');
        emitLabel(done);
      case 'count':
        genExpr(chan, 2);
        _chanHeld();
        if (k == 1) {
          if (targetReg != 3) emit('LD      R$targetReg, R3', 'Messages waiting');
        } else {
          // Words / k, by subtracting (a core may have no divider)
          final loop = newLabel('chan_count');
          final done = newLabel('chan_counted');
          emit('LD      R1, 0');
          emitImmediate(13, k);
          emitLabel(loop);
          emit('LD      R2, R3');
          emit('SLT     R2, R13', 'Fewer words than a message left');
          emit('FBRA.NZ R2, $done');
          emit('SUB     R3, R13');
          emit('ADD     R1, 1');
          emit('BBRA    $loop');
          emitLabel(done);
          if (targetReg != 1) emit('LD      R$targetReg, R1', 'Messages waiting');
        }
    }
  }

  void _emitLoadTyped(int dst, int addrReg, Object tName, bool isPtr) {
    if (isPtr || _isWordType(tName)) {
      emit('LD32     R$dst, (R$addrReg)');
    } else if (tName == 'u8' || tName == 'bool') {
      emit('LD8      R$dst, (R$addrReg)');
    } else if (tName == 's8') {
      emit('LD8      R$dst, (R$addrReg)');
      emit('SEXT8   R$dst');
    } else if (tName == 'u16') {
      emit('LD16     R$dst, (R$addrReg)');
    } else if (tName == 's16') {
      emit('LD16     R$dst, (R$addrReg)');
      emit('SEXT16  R$dst');
    } else {
      emit('LD32     R$dst, (R$addrReg)');
    }
  }

  void _emitStoreTyped(int addrReg, int src, Object tName, bool isPtr) {
    if (isPtr || _isWordType(tName)) {
      emit('ST32     (R$addrReg), R$src');
    } else if (tName == 'u8' || tName == 's8' || tName == 'bool') {
      emit('ST8      (R$addrReg), R$src');
    } else if (tName == 'u16' || tName == 's16') {
      emit('ST16     (R$addrReg), R$src');
    } else {
      emit('ST32     (R$addrReg), R$src');
    }
  }

  /// Puts [value] straight into register local [name], when it is only a
  /// load (a literal, a constant, a variable): no copy through R1 (step 7).
  /// False, with nothing emitted, otherwise.
  bool _genIntoRegLocal(String name, AstNode value) {
    final r = regLocals[name];
    if (!optimize || r == null || !_isLoadOnly(value)) return false;
    genExpr(value, r);
    return true;
  }

  /// `x op= rhs` with x in register [r]: the operation on it directly, with
  /// an Imm4 form for a literal 0 to 15 where the ISA has one (step 2).
  void _genCompoundInReg(VarAccessNode lhs, String op, AstNode rhs, int r) {
    final signed = _isSignedCompound(typeOf(lhs.name).name, rhs);
    if (rhs is IntLitNode && rhs.val >= 0 && rhs.val <= 15) {
      final n = rhs.val;
      final imm = switch (op) {
        '+' => 'ADD',
        '-' => 'SUB',
        '&' => 'AND',
        '|' => 'OR',
        '^' => 'XOR',
        '<<' => 'SHIFTL',
        '>>' => signed ? 'ASHIFTR' : 'SHIFTR',
        '/' when !signed && n != 0 => 'DIV',
        '%' when !signed && n != 0 => 'MOD',
        _ => null,
      };
      if (imm != null) {
        emit('${imm.padRight(7)} R$r, $n');
        return;
      }
    }
    final inReg = rhs is VarAccessNode ? regLocals[rhs.name] : null;
    if (inReg != null) {
      _emitBinaryCalc(op, r, inReg, signed: signed);
      return;
    }
    genExpr(rhs, 2);
    _emitBinaryCalc(op, r, 2, signed: signed);
  }

  bool _isRelationalOp(String op) =>
      op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=';

  /// A literal or a named constant: its value can be loaded at any time.
  bool _isConstOperand(AstNode e) =>
      e is IntLitNode || (e is VarAccessNode && e is! LambdaNode && constants.containsKey(e.name));

  /// An operand whose code is only a load into its register (and R14 for
  /// the address): a literal, a constant, or a scalar variable's value.
  bool _isLoadOnly(AstNode e) {
    if (_isConstOperand(e)) return true;
    if (e is! VarAccessNode || e is LambdaNode) return false;
    final n = e.name;
    if (regLocals.containsKey(n)) return true;
    if (funcSignatures.containsKey(n) && !locals.containsKey(n)) return false;
    if (arrayLens.containsKey(n) || arrayDims.containsKey(n) || openArrays.contains(n)) return false;
    if (!(locals.containsKey(n) || globals.contains(n) || boundAddrs.containsKey(n))) return false;
    final t = typeOf(n);
    if (t.isRef || t.name is! String) return false;
    final c = cleanName(t.name);
    if (structs.containsKey(c) || c == 'string' || c == 'f32' || c == 'f64') return false;
    return true;
  }

  /// `x op n` with n a literal from 0 to 15, for the operations the ISA has
  /// an Imm4 form of: emits it on R1 (the left side) and returns true.
  bool _genImmediateOp(BinaryOpNode expr) {
    final r = expr.right;
    if (r is! IntLitNode || r.val < 0 || r.val > 15) return false;
    final n = r.val;
    final signed = _isSignedBinary(expr);
    final String ins;
    switch (expr.op) {
      case '+':
        ins = 'ADD';
      case '-':
        ins = 'SUB';
      case '&':
        ins = 'AND';
      case '|':
        ins = 'OR';
      case '^':
        ins = 'XOR';
      case '<<':
        ins = 'SHIFTL';
      case '>>':
        ins = signed ? 'ASHIFTR' : 'SHIFTR';
      case '/' when !signed && n != 0:
        ins = 'DIV';
      case '%' when !signed && n != 0:
        ins = 'MOD';
      default:
        return false;
    }
    emit('${ins.padRight(7)} R1, $n');
    return true;
  }

  void _genRelational(String op, int targetReg, [bool isSigned = false]) {
    // Native single-cycle Particle comparisons (SEQ, SNE, SLE, SSLE)
    // R1 is LHS, R2 is RHS
    final sleOp = isSigned ? 'SSLE' : 'SLE';
    final kind = isSigned ? 'signed' : 'unsigned';
    if (op == '==') {
      emit('SEQ     R1, R2', 'Single-cycle equal');
    } else if (op == '!=') {
      emit('SNE     R1, R2', 'Single-cycle not-equal');
    } else if (op == '<=') {
      emit('${sleOp.padRight(7)} R1, R2', 'Single-cycle $kind less-equal');
    } else if (op == '>=') {
      emit('${sleOp.padRight(7)} R2, R1', 'Single-cycle $kind greater-equal (swapped)');
      emit('LD      R1, R2');
    } else if (op == '<') {
      emit('${sleOp.padRight(7)} R2, R1', 'Single-cycle $kind less (< <=> !(R2 <= R1))');
      emit('XOR     R2, 1');
      emit('LD      R1, R2');
    } else if (op == '>') {
      emit('${sleOp.padRight(7)} R1, R2', 'Single-cycle $kind greater (> <=> !(R1 <= R2))');
      emit('XOR     R1, 1');
    }
    if (targetReg != 1) {
      emit('LD      R$targetReg, R1');
    }
  }
}

/// The stack-argument area of one call, see `_beginStackArgs`.
class _StackArgs {
  /// What the caller releases after the call.
  final int bytes;
  final int base;
  const _StackArgs(this.bytes, this.base);
}
