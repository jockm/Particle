part of '../compiler.dart';

// ------------------------------------------------------------------------------
// LLVM generator: globals, functions, C functions and the run-time helpers
// ------------------------------------------------------------------------------

extension _LlvmFunctions on LlvmGen {
  /// The LLVM name of Action function [name].
  String _fnName(String name) =>
      name == 'main' ? '@main' : '@"act.${name.replaceAll(overloadMark, '..')}"';

  String _globalName(String name) => '@"act.$name"';

  /// The tables of the types that are given to interfaces (interfaces.dart).
  void _genInterfaceTables() {
    final thunks = <String>{};
    for (final t in _tables.values) {
      String at((String, int) f) {
        final (name, offset) = f;
        if (offset == 0) return 'ptr ${_fnName(name)}';
        // `this` is a part of the value
        final own = _fnName('$name~at$offset');
        if (thunks.add(own)) {
          final sig = funcSignatures[name]!;
          final ret = _retType(sig.retType, sig.retPtr);
          final types = [
            for (final p in sig.params)
              if (p.isOpen) ...['ptr', for (var k = 0; k < p.openRank; k++) 'i32'] else
                structs.containsKey(cleanName(p.type)) ? 'ptr' : _regTy(p.type, p.isPtr)
          ];
          final params = [for (var i = 0; i < types.length; i++) '${types[i]} %a$i'];
          final call = 'call $ret ${_fnName(name)}(${['ptr %this', ...params.skip(1)].join(', ')})';
          _funcIr.addAll([
            'define internal $ret $own(${params.join(', ')}) #0 {',
            '  %this = getelementptr i8, ptr %a0, i64 $offset',
            if (ret == 'void') ...['  $call', '  ret void'] else ...['  %r = $call', '  ret $ret %r'],
            '}',
            '',
          ]);
        }
        return 'ptr $own';
      }

      final words = [
        'i64 ${t.id}',
        t.destroy == null ? 'ptr null' : at(t.destroy!),
        for (final p in t.parts) 'ptr ${_fnName(p)}',
        for (final o in t.offsets) 'i64 $o',
        for (final m in t.methods) at(m),
      ];
      final type = '{ ${words.map((w) => w.split(' ').first).join(', ')} }';
      // With debug information it has a symbol, which a debugger reads
      if (debugInfo) _di.keep(t.type);
      _globalIr.add('${_fnName(t.name)} = ${debugInfo ? 'internal' : 'private'} constant $type { ${words.join(', ')} }');
    }
  }

  // ------------------------------------------------------------ globals

  void _genGlobal(VarDeclNode d) {
    final name = _globalName(d.name);
    var dims = d.arrayDims;
    if ((dims == null || dims.isEmpty) && d.arrayDim != null && d.arrayDim != 0) {
      dims = [d.arrayDim!];
    }
    final cleanT = cleanName(d.typeName);
    final (line, _) = _lineCol(d.loc);
    final path = _locFile(d.loc) ?? 'main.act';
    String text;
    int diType;
    if (dims != null && dims.isNotEmpty) {
      final elem = d.isRefArray ? target.pointerSize : _getElemSize(d.typeName, d.isPtr);
      final size = dims.fold(elem, (a, b) => a * b);
      final align = structs.containsKey(cleanT) && !d.isPtr && !d.isRefArray
          ? structs[cleanT]!.align
          : target.alignOf(elem);
      final (ty, init) = _dataInit(d, size);
      text = '$name = internal ${d.isReadOnly ? 'constant' : 'global'} $ty $init, align $align';
      diType = _di.array(_diElement(d.typeName, d.isRefArray, d.enumName), elem, dims);
    } else if (structs.containsKey(cleanT) && !d.isPtr && !_globalRefs.contains(d.name)) {
      final info = structs[cleanT]!;
      final (ty, init) = _dataInit(d, info.size);
      text = '$name = internal global $ty $init, align ${info.align}';
      diType = _di.record(cleanT);
    } else {
      final isRef = d.isPtr || _globalRefs.contains(d.name);
      final st = _storeTy(d.typeName, isRef);
      String init;
      final fnInit = d.initExpr;
      if (st == 'ptr' && !isRef && fnTypes.containsKey(cleanT) && fnInit is VarAccessNode) {
        init = _fnName(fnInit.name);
      } else if (st == 'ptr') {
        init = 'null';
      } else if (d.initExpr == null) {
        init = _zeroOf(st);
      } else if (_isFloatTy(st)) {
        final f = _tryFloatConst(d.initExpr);
        init = _fpLit(f?.$1 ?? _constExact(d.initExpr).value.toDouble(), st);
      } else {
        var v = _constExact(d.initExpr).value;
        if (cleanT == 'bool') v = v == BigInt.zero ? BigInt.zero : BigInt.one;
        init = _intText(v, int.parse(st.substring(1)));
      }
      final align = st == 'ptr' || st == 'double' ? 8 : (st == 'float' ? 4 : int.parse(st.substring(1)) ~/ 8);
      text = '$name = internal global $st $init, align $align';
      diType = _diHeld(d, isRef);
    }
    // Not the compiler's own tables
    if (debugInfo && !d.name.startsWith('__') && !isEnumTable(d.name)) text += ', !dbg !${_di.global(d.name, path, line, diType)}';
    _globalIr.add(text);
  }

  /// The type and initial contents of global [d] ([size] bytes), as an
  /// LLVM constant: an array of bytes, or, when it holds function values,
  /// a packed structure of byte runs and the functions' addresses.
  (String, String) _dataInit(VarDeclNode d, int size) {
    final hasImage = d.initList != null || d.initExpr is StringLitNode;
    if (!hasImage) return ('[$size x i8]', 'zeroinitializer');
    final funcs = <int, String>{};
    final bytes = _initImage(d, size, funcs);
    String run(List<int> part) {
      final b = StringBuffer('c"');
      for (final x in part) {
        if (x >= 0x20 && x < 0x7F && x != 0x22 && x != 0x5C) {
          b.writeCharCode(x);
        } else {
          b.write('\\${x.toRadixString(16).padLeft(2, '0').toUpperCase()}');
        }
      }
      b.write('"');
      return b.toString();
    }
    if (funcs.isEmpty) return ('[$size x i8]', run(bytes));
    final types = <String>[];
    final values = <String>[];
    var at = 0;
    for (final off in funcs.keys.toList()..sort()) {
      if (off > at) {
        types.add('[${off - at} x i8]');
        values.add('[${off - at} x i8] ${run(bytes.sublist(at, off))}');
      }
      types.add('ptr');
      values.add('ptr ${_fnName(funcs[off]!)}');
      at = off + target.pointerSize;
    }
    if (at < size) {
      types.add('[${size - at} x i8]');
      values.add('[${size - at} x i8] ${run(bytes.sublist(at, size))}');
    }
    return ('<{ ${types.join(', ')} }>', '<{ ${values.join(', ')} }>');
  }

  /// The debug type of an element of an array of [tName]: for an array of
  /// references, a pointer.
  int _diElement(Object tName, bool refElems, [String? enumName]) {
    if (!refElems) return _di.element(tName, enumName);
    final t = cleanName(tName);
    return t == 'string' ? _di.scalar('string') : _di.pointerTo(_di.scalar(t));
  }

  /// The debug type of variable [d], which is a value of a simple type or
  /// ([isRef]) a reference.
  int _diHeld(VarDeclNode d, bool isRef) {
    final t = cleanName(d.typeName);
    if (d.isRefArray) return _di.heapArray(t, refElems: true);
    if (d.isPtr && !d.isRefDecl) return _di.heapArray(t, enumName: d.enumName);
    if (isRef && structs.containsKey(t)) return _di.pointerTo(_di.record(t));
    return _di.scalar(t, d.enumName);
  }

  /// The debug information of [func]: its result as the code gives it (a
  /// tuple's values come back apart, which DWARF can't say), and what it takes.
  int _diFunction(FuncDeclNode func, String path, int line) {
    int? result;
    final kind = errorKindOf(func.name);
    if (kind != null) {
      result = _di.pointerTo(_di.record(kind));
    } else if (func.name == 'main') {
      result = _di.scalar('s32');
    } else if (func.retType is String && cleanName(func.retType) != 'void' && cleanName(func.retType) != '') {
      final t = cleanName(func.retType);
      result = func.retRefArray
          ? _di.heapArray(t, refElems: true)
          : func.retPtr
              ? _di.heapArray(t, enumName: func.retEnum)
              // Not as its enum: LLDB's `finish` shows no result of one
              : _di._passed(t);
    }
    final params = <int>[];
    for (final p in func.params) {
      if (func.name == 'main') break;
      final t = cleanName(p.type);
      if (p.isOpenArr) {
        params.add(_diOpenArray(p));
        for (var k = 0; k < p.openRank; k++) {
          params.add(_di.scalar('u32'));
        }
      } else {
        params.add(p.isPtr ? _di.heapArray(t, enumName: p.enumName) : _di._passed(t, p.enumName));
      }
    }
    return _di.subprogram(_displayName(func), path, line, result, params);
  }

  int _diOpenArray(Param p) {
    final t = cleanName(p.type);
    return _di.arrayRef(p.isRefArray ? 'ref $t' : (p.enumName ?? t), _diElement(p.type, p.isRefArray, p.enumName),
        rank: p.openRank < 1 ? 1 : p.openRank, open: true);
  }

  /// [v] wrapped to [bits] bits, written as a signed decimal.
  String _intText(BigInt v, int bits) {
    final mod = BigInt.one << bits;
    var w = v % mod;
    if (w >= (mod >> 1)) w -= mod;
    return '$w';
  }

  // ------------------------------------------------------- C functions

  /// The C type of an `extern` parameter or result of type [t].
  String _cType(Object? t, bool isPtr, {bool withAttr = true}) {
    final c = cleanName(t);
    if (isPtr || c == 'string' || structs.containsKey(c) || fnTypes.containsKey(c)) return 'ptr';
    String attr(String a) => withAttr ? ' $a' : '';
    switch (c) {
      case 'void':
        return 'void';
      case 'bool':
        return 'i1${attr('zeroext')}';
      case 'u8':
        return 'i8${attr('zeroext')}';
      case 's8':
        return 'i8${attr('signext')}';
      case 'u16':
        return 'i16${attr('zeroext')}';
      case 's16':
        return 'i16${attr('signext')}';
      case 'u64':
      case 's64':
        return 'i64';
      case 'f32':
        return 'float';
      case 'f64':
        return 'double';
    }
    return 'i32';
  }

  void _declareExtern(FuncDeclNode f) {
    final params = [for (final p in f.params) _cType(p.type, p.isPtr)];
    if (f.isVariadic) params.add('...');
    _declare('declare ${_cType(f.retType, f.retPtr)} @${f.name}(${params.join(', ')})');
  }

  /// Declares an exported function from a dynamic library imported with
  /// `import "path" dynamic;`.
  void _declareDynamic(FuncDeclNode f) {
    final ret = _retType(f.retType, f.retPtr);
    final sigParams = <String>[];
    for (final p in f.params) {
      final cleanPt = cleanName(p.type);
      final isRef = (structs.containsKey(cleanPt) && !p.isPtr) || p.isOpenArr;
      if (p.isOpenArr) {
        sigParams.add('ptr');
        for (var k = 0; k < p.openRank; k++) {
          sigParams.add('i32');
        }
      } else {
        sigParams.add(isRef ? 'ptr' : _regTy(p.type, p.isPtr));
      }
    }
    _declare('declare $ret ${_fnName(f.name)}(${sigParams.join(', ')})');
  }

  /// Emits the one-time start guard (AT-733) and unload destructor (AT-734)
  /// for a dynamic library built with action_llvm.
  void _genLibraryStartEnd() {
    _declare('declare i32 @atexit(ptr)');
    _globalIr.add('@"act.lib.started" = internal global i1 false');
    _globalIr.add(
        '@llvm.global_dtors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @"act.lib.end_once", ptr null }]');
    _funcIr.addAll([
      'define internal void @"act.lib.start_once"() #0 {',
      'entry:',
      '  %done = load i1, ptr @"act.lib.started"',
      '  br i1 %done, label %ret, label %run',
      'run:',
      '  store i1 true, ptr @"act.lib.started"',
      '  %ax = call i32 @atexit(ptr @"act.lib.end_once")',
      '  call void ${_fnName(_startFunc)}()',
      '  br label %ret',
      'ret:',
      '  ret void',
      '}',
      '',
      'define internal void @"act.lib.end_once"() #0 {',
      'entry:',
      '  %done = load i1, ptr @"act.lib.started"',
      '  br i1 %done, label %run, label %ret',
      'run:',
      '  store i1 false, ptr @"act.lib.started"',
      '  call void ${_fnName(_endFunc)}()',
      '  br label %ret',
      'ret:',
      '  ret void',
      '}',
      '',
    ]);
  }

  // --------------------------------------------------------- functions

  /// The LLVM result type of a function returning [retType].
  String _retType(Object retType, bool retPtr) {
    if (retType is List) {
      final elems = [
        for (final e in retType)
          if (e is (Object?, bool)) _regTy(e.$1, e.$2) else _regTy(e, false)
      ];
      return '{ ${elems.join(', ')} }';
    }
    final c = cleanName(retType);
    if (c == 'void' || c.isEmpty) return 'void';
    if (retPtr || structs.containsKey(c)) return 'ptr';
    return _regTy(c, false);
  }

  void _genFunction(FuncDeclNode func) {
    _globalScope?.restore(this);
    _func = func;
    currentFuncName = func.name;
    currentFuncRet = (cleanType(func.retType), func.retPtr);
    _body = [];
    _allocas = [];
    _slots.clear();
    _flows.clear();
    _tmpN = 0;
    _lblN = 0;
    _terminated = false;
    _curLoc = func.loc;
    locals = {};
    openArrays.clear();
    openRanks.clear();
    dynamicArrays.clear();
    borrowedParams.clear();
    affineState = {};

    final isMain = func.name == 'main';
    final ret = isMain ? 'i32' : _retType(func.retType, func.retPtr);
    _retTy = ret;
    final path = _locFile(func.loc) ?? 'main.act';
    final (line, _) = _lineCol(func.loc);
    _scope = debugInfo ? _diFunction(func, path, line) : null;
    _subprogram = _scope;
    _blockOf.clear();
    _declScope.clear();
    _diBlocks.clear();
    void mapScopes(LocalScope s) {
      if (s.opener != null) _blockOf[s.opener!] = s;
      for (final d in s.decls) {
        _declScope[d] = s;
      }
      s.children.forEach(mapScopes);
    }

    if (func.scopes != null) mapScopes(func.scopes!);

    // Parameters: each gets a slot
    final sigParams = <String>[];
    var argNo = 0;
    for (final p in func.params) {
      final cleanPt = cleanName(p.type);
      final isRef = (structs.containsKey(cleanPt) && !p.isPtr) || p.isOpenArr;
      types[p.name] = TypeInfo(p.type, p.isPtr, isRef, p.isRefArray);
      // The parameter hides a global array (or a bound one) of its name:
      // its lengths and its address are the global's, not the parameter's
      arrayLens.remove(p.name);
      arrayDims.remove(p.name);
      boundAddrs.remove(p.name);
      borrowedParams.add(p.name);
      locals[p.name] = 0;
      argNo++;
      if (p.isOpenArr) {
        openArrays.add(p.name);
        locals[lenName(p.name)] = 0;
        if (isMain) {
          // The command line: C's argc and argv
          sigParams.add('i32 %a.${p.name.replaceAll(internalNameMark, '.')}.len');
          sigParams.add('ptr %a.${p.name.replaceAll(internalNameMark, '.')}');
        } else {
          sigParams.add('ptr %a.${p.name.replaceAll(internalNameMark, '.')}');
          sigParams.add('i32 %a.${p.name.replaceAll(internalNameMark, '.')}.len');
        }
        _paramSlot(p.name, 'ptr', '%a.${p.name.replaceAll(internalNameMark, '.')}', _diParam(p, argNo, path, line));
        _paramSlot(lenName(p.name), 'i32', '%a.${p.name.replaceAll(internalNameMark, '.')}.len', _diLen(p, 0, path, line));
        if (p.openRank > 1) openRanks[p.name] = p.openRank;
        for (var k = 1; k < p.openRank; k++) {
          locals[lenName(p.name, k)] = 0;
          sigParams.add('i32 %a.${p.name.replaceAll(internalNameMark, '.')}.len$k');
          _paramSlot(lenName(p.name, k), 'i32', '%a.${p.name.replaceAll(internalNameMark, '.')}.len$k', _diLen(p, k, path, line));
        }
      } else {
        final ty = isRef ? 'ptr' : _regTy(p.type, p.isPtr);
        sigParams.add('$ty %a.${p.name.replaceAll(internalNameMark, '.')}');
        // The slot holds the value as stored (a u8 in one byte)
        final st = isRef ? 'ptr' : _storeTy(p.type, p.isPtr);
        final slot = _newSlot(p.name, st);
        _storeParam(slot, ty, st, '%a.${p.name.replaceAll(internalNameMark, '.')}', cleanPt == 'bool' && !p.isPtr);
        _declareVar(slot, _diParam(p, argNo, path, line));
      }
    }

    _enterFunctionScope(func);
    final decls = <VarDeclNode>[];
    _collectLocalDecls(func.body, decls);
    final funcRefs = _functionRefs[func.name] ?? const <String>{};
    for (final d in decls) {
      _declareLocal(funcRefs, d);
      locals[d.name] = 0;
      _localSlot(d, path);
    }

    currentFuncIsTask = func.isTask;
    if (func.isTask) _genTaskDispatch(func);

    _genBlock(func.body!);

    if (func.isTask) {
      _startBlock('task.end');
      _setTaskStep(func, 0);
      _terminator('ret i32 ${_pkStatus('PK_ENDED')}');
    }
    if (!_terminated) _terminator(_defaultReturn());

    final linkage = (isMain || (isLibrary && func.isPub)) ? '' : 'internal ';
    final attrs = func.isInline ? '#1' : '#0';
    final dbg = _subprogram != null ? ' !dbg !$_subprogram' : '';
    _funcIr.add('; Function: ${_displayName(func)}');
    _funcIr.add('define $linkage$ret ${_fnName(func.name)}(${sigParams.join(', ')}) $attrs$dbg {');
    _funcIr.add('entry:');
    _funcIr.addAll(_allocas);
    if (isLibrary && func.isPub && _hasStartCode) {
      _funcIr.add('  call void @"act.lib.start_once"()');
    }
    _funcIr.addAll(_body);
    _funcIr.add('}');
    _funcIr.add('');
    _scope = null;
    _subprogram = null;
    _func = null;
  }

  String _defaultReturn() {
    if (_retTy == 'void') return 'ret void';
    if (_retTy == 'ptr') return 'ret ptr null';
    if (_retTy.startsWith('{')) return 'ret $_retTy zeroinitializer';
    return 'ret $_retTy ${_zeroOf(_retTy)}';
  }

  int? _diParam(Param p, int arg, String path, int line) {
    if (!debugInfo || _scope == null) return null;
    final t = types[p.name]!;
    final int ty;
    if (p.isOpenArr) {
      ty = _diOpenArray(p);
    } else if (t.isRef) {
      ty = _di.pointerTo(_di.scalar(p.type));
    } else {
      ty = p.isPtr ? _di.heapArray(p.type, enumName: p.enumName) : _di.scalar(p.type, p.enumName);
    }
    return _di.variable(p.name, _scope!, path, _lineCol(p.loc ?? _func?.loc).$1, ty,
        arg: p.type == _tableType ? 0 : arg, hidden: _isMade(p.name));
  }

  /// The hidden variable that holds a length of open array [p]: `a.len`, and
  /// for the other dimensions `a.len1`, ...
  int? _diLen(Param p, int k, String path, int line) {
    if (!debugInfo || _scope == null) return null;
    return _di.variable('${sourceName(p.name)}.len${k == 0 ? '' : k}', _scope!, path, line, _di.scalar('u32'),
        hidden: true);
  }

  /// A stack slot of LLVM type [ty] for variable [name].
  String _newSlot(String name, String ty, {int? align}) {
    final slot = '%v.${name.replaceAll(internalNameMark, '.')}.${_slots.length}';
    _allocas.add('  $slot = alloca $ty${align != null ? ', align $align' : ''}');
    _slots[name] = slot;
    return slot;
  }

  void _paramSlot(String name, String ty, String value, int? diVar) {
    final slot = _newSlot(name, ty);
    _allocas.add('  store $ty $value, ptr $slot');
    _declareVar(slot, diVar);
  }

  void _storeParam(String slot, String ty, String st, String value, bool isBool) {
    if (st == ty) {
      _allocas.add('  store $ty $value, ptr $slot');
    } else if (isBool) {
      final n = '%b.${slot.substring(1)}';
      _allocas.add('  $n = icmp ne $ty $value, 0');
      _allocas.add('  $n.z = zext i1 $n to i8');
      _allocas.add('  store i8 $n.z, ptr $slot');
    } else {
      final n = '%c.${slot.substring(1)}';
      _allocas.add('  $n = trunc $ty $value to $st');
      _allocas.add('  store $st $n, ptr $slot');
    }
  }

  /// The location of the function's first line, for code in its entry.
  String _entryDbg() {
    if (_scope == null) return '';
    final (line, col) = _lineCol(_func?.loc);
    return ', !dbg !${_di.location(line, col, _scope!)}';
  }

  void _declareVar(String slot, int? diVar, {int? scope}) {
    if (diVar == null || _scope == null) return;
    _declare('declare void @llvm.dbg.declare(metadata, metadata, metadata)');
    final (line, col) = _lineCol(_func?.loc);
    _allocas.add('  call void @llvm.dbg.declare(metadata ptr $slot, metadata !$diVar, '
        'metadata !${_di.expression()}), !dbg !${_di.location(line, col, scope ?? _scope!)}');
  }

  /// The debug scope of block [s]: a lexical block, or for the outermost
  /// block (and a `switch` case) the scope around it.
  int _diScopeOf(LocalScope? s) {
    if (s == null || s.parent == null) return _subprogram!;
    if (s.isCase) return _diScopeOf(s.parent);
    return _diBlocks.putIfAbsent(s, () {
      final parent = _diScopeOf(s.parent);
      final loc = s.opener?.loc ?? _func?.loc;
      final (line, col) = _lineCol(loc);
      return _di.lexicalBlock(parent, _locFile(loc) ?? 'main.act', line, col);
    });
  }

  /// A zeroed stack slot for local [d].
  void _localSlot(VarDeclNode d, String path) {
    final t = types[d.name]!;
    final cleanT = cleanName(d.typeName);
    var dims = d.arrayDims;
    if ((dims == null || dims.isEmpty) && d.arrayDim != null && d.arrayDim != 0) {
      dims = [d.arrayDim!];
    }
    String slot;
    int? diType;
    if (dims != null && dims.isNotEmpty) {
      final elem = d.isRefArray ? target.pointerSize : _getElemSize(d.typeName, d.isPtr);
      final size = dims.fold(elem, (a, b) => a * b);
      final align = structs.containsKey(cleanT) && !d.isPtr && !d.isRefArray
          ? structs[cleanT]!.align
          : target.alignOf(elem);
      slot = _newSlot(d.name, '[$size x i8]', align: align);
      _slotInfo[d.name] = ('[', size);
      _zero(slot, size);
      if (debugInfo) diType = _di.array(_diElement(d.typeName, d.isRefArray, d.enumName), elem, dims);
    } else if (_isStorageRecord(d.typeName, d.isPtr) && !t.isRef) {
      final info = structs[cleanT]!;
      slot = _newSlot(d.name, '[${info.size} x i8]', align: info.align);
      _slotInfo[d.name] = ('[', info.size);
      _zero(slot, info.size);
      if (debugInfo) diType = _di.record(cleanT);
    } else {
      final st = _storeTy(d.typeName, d.isPtr || t.isRef);
      slot = _newSlot(d.name, st);
      _slotInfo[d.name] = (st, 0);
      _allocas.add('  store $st ${_zeroOf(st)}, ptr $slot');
      if (debugInfo) {
        diType = _diHeld(d, d.isPtr || t.isRef);
      }
    }
    final isTable = d.name.endsWith(_tableMark) && !_isMade(d.name.substring(0, d.name.length - _tableMark.length));
    if (debugInfo && _scope != null && (isTable || !_isMade(d.name))) {
      final line = _lineCol(d.loc ?? _func?.loc).$1;
      final scope = _diScopeOf(_declScope[d]);
      _declareVar(slot, _di.variable(d.name, scope, path, line, diType!, hidden: isTable), scope: scope);
    }
  }

  /// Whether local [name] is one that the compiler made, not the source.
  bool _isMade(String name) => sourceName(name).contains(internalNameMark) || name.startsWith('__');

  void _zero(String slot, int size) {
    _declare('declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)');
    _allocas.add('  call void @llvm.memset.p0.i64(ptr align 1 $slot, i8 0, i64 $size, i1 false)${_entryDbg()}');
  }

  // --------------------------------------------------------------- tasks

  /// The entry of a task: continue where it left off, from `t.lc`.
  void _genTaskDispatch(FuncDeclNode func) {
    final steps = <(int, AstNode)>[];
    _collectCoroutineSteps(func.body!, steps);
    final state = _load(_slots[func.params.first.name]!, 'ptr', true);
    final lc = _val('load i16, ptr ${state.v}');
    final cases = <String>[];
    final seen = <int>{};
    for (final (n, _) in steps) {
      if (seen.add(n)) cases.add('i16 $n, label %step.$n');
    }
    _terminator('switch i16 $lc, label %step.0 [ ${cases.join(' ')} ]');
    _body.add('step.0:');
    _terminated = false;
  }

  void _setTaskStep(FuncDeclNode func, int step) {
    final state = _load(_slots[func.params.first.name]!, 'ptr', true);
    _ins('store i16 $step, ptr ${state.v}');
  }

  // ------------------------------------------------------------- runtime

  /// The helpers run-time checks call: print a message, exit with 15.
  void _genRuntime() {
    // Windows' C library (UCRT) has no dprintf: the messages go to
    // fprintf(stderr), where stderr is __acrt_iob_func(2)
    final windows = os == 'windows';
    if (windows) {
      _declare('declare ptr @__acrt_iob_func(i32)');
      _declare('declare i32 @fprintf(ptr, ptr, ...)');
    } else {
      _declare('declare i32 @dprintf(i32, ptr, ...)');
    }
    _declare('declare void @exit(i32) #2');
    List<String> report(String fmt, String args) => windows
        ? [
            '  %err = call ptr @__acrt_iob_func(i32 2)',
            '  %r = call i32 (ptr, ptr, ...) @fprintf(ptr %err, ptr $fmt, $args)',
          ]
        : ['  %r = call i32 (i32, ptr, ...) @dprintf(i32 2, ptr $fmt, $args)'];
    final msgs = {
      'index': 'action: index %u is out of range for \'%s\' (length %u) at %s\n',
      'null': 'action: null reference in %s at %s\n',
      'oom': 'action: out of memory at %s\n',
      if (_checksStep) 'step': 'action: the step of a for loop is not more than 0 at %s\n',
      if (_checksKind) 'kind': 'action: the value is not a \'%s\' at %s\n',
    };
    final g = <String, String>{};
    msgs.forEach((k, m) => g[k] = _stringConst(m));
    _funcIr.addAll([
      // Where a debugger stops, with the message printed (action_lldb.py)
      'define internal void @act.failed() #3 {',
      '  call void @exit(i32 15)',
      '  unreachable',
      '}',
      '',
      'define internal void @act.fail.index(i32 %i, ptr %what, i32 %len, ptr %where) #2 {',
      ...report(g['index']!, 'i32 %i, ptr %what, i32 %len, ptr %where'),
      '  call void @act.failed()',
      '  unreachable',
      '}',
      '',
      'define internal void @act.fail.null(ptr %what, ptr %where) #2 {',
      ...report(g['null']!, 'ptr %what, ptr %where'),
      '  call void @act.failed()',
      '  unreachable',
      '}',
      '',
      'define internal void @act.fail.oom(ptr %where) #2 {',
      ...report(g['oom']!, 'ptr %where'),
      '  call void @act.failed()',
      '  unreachable',
      '}',
      '',
      if (_checksKind) ...[
        'define internal void @act.fail.kind(ptr %what, ptr %where) #2 {',
        ...report(g['kind']!, 'ptr %what, ptr %where'),
        '  call void @act.failed()',
        '  unreachable',
        '}',
        '',
      ],
      if (_checksStep) ...[        'define internal void @act.fail.step(ptr %where) #2 {',
        ...report(g['step']!, 'ptr %where'),
        '  call void @act.failed()',
        '  unreachable',
        '}',
        '',
      ],
    ]);
  }

  /// `@act.strcopy(dst, src, cap)`: copies a string into a buffer of cap
  /// bytes, at most cap - 1 characters and a terminator.
  void _genStrCopy() {
    _funcIr.addAll([
      'define internal void @act.strcopy(ptr %dst, ptr %src, i32 %cap) #0 {',
      'entry:',
      '  %room = sub i32 %cap, 1',
      '  br label %loop',
      'loop:',
      '  %i = phi i32 [ 0, %entry ], [ %next, %body ]',
      '  %full = icmp uge i32 %i, %room',
      '  br i1 %full, label %done, label %check',
      'check:',
      '  %sp = getelementptr inbounds i8, ptr %src, i32 %i',
      '  %c = load i8, ptr %sp',
      '  %end = icmp eq i8 %c, 0',
      '  br i1 %end, label %done, label %body',
      'body:',
      '  %dp = getelementptr inbounds i8, ptr %dst, i32 %i',
      '  store i8 %c, ptr %dp',
      '  %next = add i32 %i, 1',
      '  br label %loop',
      'done:',
      '  %tp = getelementptr inbounds i8, ptr %dst, i32 %i',
      '  store i8 0, ptr %tp',
      '  ret void',
      '}',
      '',
    ]);
  }

  /// A private constant holding [s] with its terminator; returns its name.
  String _stringConst(String s) {
    final key = s;
    final existing = _stringLits[key];
    if (existing != null) return existing.substring(0, existing.indexOf(' '));
    final name = '@.str.${_stringLits.length}';
    final bytes = <int>[...s.codeUnits, 0];
    final text = StringBuffer();
    for (final b in bytes) {
      if (b >= 32 && b < 127 && b != 34 && b != 92) {
        text.writeCharCode(b);
      } else {
        text.write('\\${(b & 0xFF).toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    _stringLits[key] = '$name = private unnamed_addr constant [${bytes.length} x i8] c"$text", align 1';
    return name;
  }

  /// Calls a run-time failure helper: it does not return.
  void _fail(String kind, List<String> args) {
    _runtimeUsed = true;
    _ins('call void @act.fail.$kind(${args.join(', ')})');
    _terminator('unreachable');
  }

  /// Exits with 15 when [i1] (an i1) is false.
  void _failUnless(String i1, String kind, List<String> args) {
    final ok = _newBlock('ok');
    final bad = _newBlock('fail');
    _terminator('br i1 $i1, label %$ok, label %$bad');
    _body.add('$bad:');
    _terminated = false;
    _fail(kind, args);
    _body.add('$ok:');
    _terminated = false;
  }

  /// With reference checks on: exits with 15 when [ptr] is null.
  void _nullCheck(String ptr, String what) {
    if (!referenceCheck) return;
    final ok = _val('icmp ne ptr $ptr, null');
    _failUnless(ok, 'null', ['ptr ${_stringConst(what)}', 'ptr ${_stringConst(_where)}']);
  }

  /// With bounds checks on: exits with 15 unless [idx] < [len] (unsigned).
  /// [wide]: the index is a 64-bit number, and one past 32 bits is taken as
  /// the largest that fits, which is past the end of every array.
  void _boundsCheck(_V idx, _V len, String what, {bool wide = false}) {
    if (!boundsCheck) return;
    var i = _conv(idx, 'i32');
    if (wide) i = _V(_val('select i1 ${_val('icmp ugt i64 ${idx.v}, 4294967295')}, i32 -1, i32 ${i.v}'), 'i32');
    final l = _conv(len, 'i32');
    final ok = _val('icmp ult i32 ${i.v}, ${l.v}');
    _failUnless(ok, 'index',
        ['i32 ${i.v}', 'ptr ${_stringConst(what)}', 'i32 ${l.v}', 'ptr ${_stringConst(_where)}']);
  }

  /// Exits with 15 when an allocation gave null (always: there is nothing
  /// to continue with).
  void _allocCheck(String ptr) {
    final ok = _val('icmp ne ptr $ptr, null');
    _failUnless(ok, 'oom', ['ptr ${_stringConst(_where)}']);
  }
}
