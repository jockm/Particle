part of '../compiler.dart';

// Debug information (`--debug`), second part: where each variable is, and its
// type (AT 6b.2). debug_lines.dart has the first part, the lines.
//
// In a function's code:
//   .debug variable frame -12 3 "x"   from here to the end of its block, x of
//                                     type 3 is 12 bytes below where R10 points
//   .debug variable at 4096 3 "x"     the same, at an address of its own
//   .debug open                       a block starts
//   .debug inline "twice"             an inline function's code, in place of
//                                     its call: a block that sees no other's
//   .debug close                      the innermost of these ends
//
// After the program:
//   .debug type 3 unsigned 4 0 0 "u32"  type 3: its kind, bytes, the type it is
//                                       made of (0: none), a count, its name
//   .debug field 12 3 "x"             a field of the type before it, 12 bytes
//                                     in; or a member of an enum, of value 12
//   .debug global _x 3 "x"            a global variable, at label _x
//   .debug kind _T 5                  what has the address _T in its first word
//                                     (an Err), or as its table (a value of an
//                                     interface), is of type 5
//
// `x.len` and `s.table`, the words that go with an open array and a value of
// an interface, are variables too, marked `hidden`.

/// The types that the program's variables have, by number from 1.
class _DebugTypes {
  final lines = <String>[];
  final _numbers = <String, int>{};
  int _next = 1;

  /// The number of the type that [key] is, which [write] describes when it is
  /// new. It has its number before that: a record can have itself in a field.
  int of(String key, List<String> Function(int) write) {
    final known = _numbers[key];
    if (known != null) return known;
    final n = _numbers[key] = _next++;
    lines.addAll(write(n));
    return n;
  }
}

extension _DebugVars on CodeGen {
  int _debugType(String kind, int bytes, {int of = 0, int count = 0, String name = ''}) => _debugTypes.of(
      '$kind $bytes $of $count $name', (n) => ['.debug  type $n $kind $bytes $of $count "$name"']);

  /// A value of [tName] itself: a number, a text's address, a record.
  int _debugScalar(Object? tName, [String? enumName]) {
    final t = cleanName(tName);
    if (enumName != null && _enumDecls.containsKey(enumName)) return _debugEnum(enumName);
    if (t == 'bool') return _debugType('bool', 1, name: 'bool');
    if (t == 'string') return _debugType('string', 4, name: 'string');
    if (t == 'f32' || t == 'f64') return _debugType('float', t == 'f32' ? 4 : 8, name: t);
    if (fnTypes.containsKey(t)) return _debugType('function', 4, name: sourceName(t));
    if (structs.containsKey(t)) return _debugRecord(t);
    final bytes = t.endsWith('8') ? 1 : t.endsWith('16') ? 2 : t.endsWith('64') ? 8 : 4;
    return _debugType(t.startsWith('s') ? 'signed' : 'unsigned', bytes, name: t);
  }

  int _debugEnum(String name) => _debugTypes.of('enum $name', (n) {
        final e = _enumDecls[name]!;
        final signed = e.baseType.startsWith('s');
        return [
          '.debug  type $n enum ${_getElemSize(e.baseType, false)} ${_debugScalar(e.baseType)} 0 "${sourceName(name)}"',
          for (final (m, _) in e.members)
            '.debug  field ${_debugValue(m, signed)} 0 "${baseName(m)}"',
        ];
      });

  BigInt _debugValue(String member, bool signed) {
    final v = _constExact(VarAccessNode(member)).value;
    return signed ? v.toSigned(32) : v.toUnsigned(32);
  }

  int _debugRecord(String t) {
    // Values of interfaces: the address, and the table that says its type
    if (_isInterface(t)) return _debugType('interface', 4, name: sourceName(t));
    if (isInterfaceItem(t)) return _debugType('interface', 8, name: sourceName(withoutItem(t)));
    return _debugTypes.of('record $t', (n) {
      final info = structs[t]!;
      final fields = <String>[];
      for (final e in info.fields.entries) {
        if (_debugMade(e.key)) continue;
        final f = e.value;
        final en = _fieldEnum(t, e.key, {});
        final dims = switch (f.dim) { final List<int> d => d, final int d => [d], _ => const <int>[] };
        final int of;
        if (f.isArrayRef || f.refElems && dims.isEmpty) {
          of = _debugHeapArray(f.type, refElems: f.refElems, enumName: en);
        } else if (dims.isNotEmpty) {
          of = _debugArray(f.type, dims, refElems: f.refElems, enumName: en);
        } else {
          of = f.isPtr ? _debugRef(f.type) : _debugScalar(f.type, en);
        }
        fields.add('.debug  field ${f.offset} $of "${e.key}"');
      }
      final kind = t == _errType ? 'error' : 'record';
      return ['.debug  type $n $kind ${info.size} 0 0 "${sourceName(t)}"', ...fields];
    });
  }

  /// The address of a record; a value of an interface is one already.
  int _debugRef(Object? tName) {
    final t = cleanName(tName);
    if (!structs.containsKey(t) || _isInterface(t)) return _debugScalar(t);
    return _debugType('reference', 4, of: _debugRecord(t));
  }

  int _debugElement(Object? tName, bool refElems, String? enumName) =>
      refElems ? _debugRef(tName) : _debugScalar(tName, enumName);

  /// The address of an array on the heap, or of a text there.
  int _debugHeapArray(Object? tName, {bool refElems = false, String? enumName}) {
    if (cleanName(tName) == 'string' && !refElems) return _debugType('string', 4, name: 'string[]');
    return _debugType('heap', 4, of: _debugElement(tName, refElems, enumName));
  }

  /// An array in place. The last length of an array of strings is each one's.
  int _debugArray(Object? tName, List<int> dims, {bool refElems = false, String? enumName}) {
    var rest = dims;
    var bytes = refElems ? 4 : _getElemSize(cleanName(tName), false);
    int of;
    if (cleanName(tName) == 'string' && !refElems) {
      bytes = dims.last;
      of = _debugType('text', bytes, name: 'string');
      rest = dims.sublist(0, dims.length - 1);
    } else {
      of = _debugElement(tName, refElems, enumName);
    }
    for (final d in rest.reversed) {
      bytes *= d;
      of = _debugType('array', bytes, of: of, count: d);
    }
    return of;
  }

  /// The type of variable [d]: [isRef], it holds a record's address.
  int _debugDeclared(VarDeclNode d, bool isRef) {
    var dims = d.arrayDims ?? const <int>[];
    if (dims.isEmpty && (d.arrayDim ?? 0) != 0) dims = [d.arrayDim!];
    if (dims.isNotEmpty) return _debugArray(d.typeName, dims, refElems: d.isRefArray, enumName: d.enumName);
    if (d.isRefArray) return _debugHeapArray(d.typeName, refElems: true);
    if (d.isPtr && !d.isRefDecl) return _debugHeapArray(d.typeName, enumName: d.enumName);
    return isRef ? _debugRef(d.typeName) : _debugScalar(d.typeName, d.enumName);
  }

  /// A name that the program doesn't have: one that the compiler made.
  bool _debugMade(String name) => name.startsWith('__') || sourceName(name).contains(internalNameMark);

  /// Local [name], which is in the frame, of type [of], from here on.
  void _debugLocal(String name, int of, {String? shown}) {
    final at = locals[name];
    if (at == null) return;
    asm.add('    .debug  variable frame ${8 - at} $of "${shown ?? sourceName(name)}"${shown == null ? '' : ' hidden'}');
  }

  /// The table that goes with [name], when it is a value of an interface.
  void _debugTable(String name) =>
      _debugLocal('$name$_tableMark', _debugScalar('u32'), shown: '${sourceName(name)}.table');

  /// The variables that statement [s], which has just been generated, declares.
  void _debugDeclares(AstNode s) {
    if (!debug) return;
    if (s is VarDeclNode) _debugDeclaration(s);
    if (s is TupleAssignNode) s.targetDecls.forEach(_debugDeclaration);
  }

  void _debugDeclaration(VarDeclNode d) {
    if (d.isConst || _debugMade(d.name)) return;
    final address = boundAddrs[d.name];
    if (d.boundAddrExpr != null && address != null) {
      asm.add('    .debug  variable at $address ${_debugDeclared(d, false)} "${sourceName(d.name)}"');
      return;
    }
    _debugLocal(d.name, _debugDeclared(d, d.isPtr || (types[d.name]?.isRef ?? false)));
    _debugTable(d.name);
  }

  /// The parameters of [f], whose code follows: its own, or in place of a call.
  void _debugParams(FuncDeclNode f) {
    if (!debug) return;
    for (final p in f.params) {
      if (_debugMade(p.name)) continue;
      if (!p.isOpenArr) {
        final isRef = structs.containsKey(cleanName(p.type));
        _debugLocal(p.name, p.isPtr && !isRef ? _debugHeapArray(p.type, enumName: p.enumName)
            : isRef ? _debugRef(p.type) : _debugScalar(p.type, p.enumName));
        _debugTable(p.name);
        continue;
      }
      final isText = cleanName(p.type) == 'string' && !p.isRefArray && p.openRank <= 1;
      _debugLocal(p.name, isText ? _debugHeapArray(p.type) : _debugType('open', 4,
          of: _debugElement(p.type, p.isRefArray, p.enumName), count: p.openRank < 1 ? 1 : p.openRank));
      for (var k = 0; k < p.openRank; k++) {
        _debugLocal(lenName(p.name, k), _debugScalar('u32'), shown: '${sourceName(p.name)}.len${k == 0 ? '' : k}');
      }
    }
  }

  /// A block starts, with the variable of the loop whose body it is.
  void _debugOpen(BlockNode block) {
    if (!debug) return;
    _debugNote('open');
    final loop = _debugLoops.remove(block);
    if (loop != null) _debugDeclaration(loop);
  }

  /// A case of a `switch` starts, and the one before it ends with its
  /// variables: this one's take their place.
  void _debugCase() {
    if (!debug) return;
    _debugNote('close');
    _debugNote('open');
  }

  /// After the program: its files, its types and its globals. They come here
  /// because a function that is left out takes its lines with it.
  void _debugProgram(List<VarDeclNode> globals) {
    if (!debug) return;
    asm.add('');
    String label(String name) => '_${name.replaceAll(internalNameMark, '.')}';
    final vars = <String>[];
    for (final d in globals) {
      if (_debugMade(d.name) || isEnumTable(d.name)) continue;
      final of = _debugDeclared(d, d.isPtr || _globalRefs.contains(d.name));
      final address = d.boundAddr ?? fastAddrs[d.name];
      final place = address == null ? 'global ${label(d.name)}' : 'variable at $address';
      vars.add('.debug  $place $of "${sourceName(d.name)}"');
      final table = '${d.name}$_tableMark';
      if (globals.any((g) => g.name == table)) {
        final at = fastAddrs[table];
        vars.add('.debug  ${at == null ? 'global ${label(table)}' : 'variable at $at'} ${_debugScalar('u32')} '
            '"${sourceName(d.name)}.table" hidden');
      }
    }
    for (final f in _funcDecls) {
      final kind = errorKindOf(f.name);
      if (kind != null) vars.add('.debug  kind ${label(f.name)} ${_debugRecord(kind)}');
    }
    for (final t in _tables.values) {
      vars.add('.debug  kind ${label(t.name)} ${_debugRecord(t.type)}');
    }
    for (final e in _debugFiles.entries) {
      asm.add('    .debug  file ${e.value} "${e.key}"');
    }
    for (final line in _debugTypes.lines.followedBy(vars)) {
      asm.add('    $line');
    }
  }
}
