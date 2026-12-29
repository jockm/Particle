part of '../compiler.dart';

// ------------------------------------------------------------------------------
// DWARF debug information for the LLVM generator
// ------------------------------------------------------------------------------
//
// Builds the metadata of a module: the compile unit, a file per source,
// a subprogram per function, a location per source position, and the types
// and variables, so that a debugger shows Action lines, variables and
// values. DWARF version 4.
//
// Types have the names Action gives them (`u32`, `string`, `Mode`). What
// DWARF for C can't say is left to lldb/action_lldb.py, which reads these:
//
//   * a reference to an array is a pointer with the name `u32[]`; the length
//     of a heap array is in the header before its elements
//   * an open array parameter is one too, through a type named `open array`;
//     its lengths are the hidden variables `a.len`, `a.len1`, ... With more
//     than one dimension it is a record, `u32[][]`, that holds the address
//   * an Err's kind is a function: its result, for the debugger, is a pointer
//     to a value of the kind
//   * a value of an interface is a pointer to the record `interface Shape`,
//     which has no members. Its table is in the hidden variable `s.table`, or
//     in memory in the word after it; an element of an array of them is the
//     record `ref Shape`. The table's symbol, `act.itab~Square~Shape`, says what
//     the type of the value is

class _DebugInfo {
  final LlvmGen g;

  /// Metadata nodes by number; each is the text after `!N = `.
  final List<String> _nodes = [];
  final Map<String, int> _unique = {};
  final Map<String, int> _files = {};
  final Map<String, int> _types = {};
  final Map<String, int> _enums = {};
  final List<int> _globals = [];

  /// Types that no variable may have, but that a debugger needs.
  final Set<int> _kept = {};
  late final int cu;
  late final int _globalsList;
  late final int _keptList;
  int _firstFile = -1;

  _DebugInfo(this.g, String mainPath) {
    _firstFile = file(mainPath);
    cu = _reserve();
    _globalsList = _reserve();
    _keptList = g._interfaces.isEmpty ? -1 : _reserve();
    _set(cu,
        'distinct !DICompileUnit(language: DW_LANG_C99, file: !$_firstFile, producer: "action_llvm", '
        'isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug, globals: !$_globalsList${_keptList < 0 ? '' : ', retainedTypes: !$_keptList'})');
  }

  int _reserve() {
    _nodes.add('');
    return _nodes.length - 1;
  }

  void _set(int id, String text) => _nodes[id] = text;

  /// A uniqued node: the same text gives the same number.
  int node(String text) => _unique.putIfAbsent(text, () {
        _nodes.add(text);
        return _nodes.length - 1;
      });

  int file(String path) => _files.putIfAbsent(path, () {
        final slash = path.lastIndexOf('/');
        final name = slash < 0 ? path : path.substring(slash + 1);
        final dir = slash < 0 ? '.' : path.substring(0, slash);
        _nodes.add('!DIFile(filename: "${_esc(name)}", directory: "${_esc(dir)}")');
        return _nodes.length - 1;
      });

  static String _esc(String s) => s.replaceAll('\\', '\\5C').replaceAll('"', '\\22');

  /// A subprogram for function [name] of [path], starting on [line].
  /// It gives [result] (null: nothing that a debugger can show) and takes
  /// [params]. No linkage name: a debugger would show that one.
  int subprogram(String name, String path, int line, int? result, List<int> params) {
    final f = file(path);
    final id = _reserve();
    _set(id,
        'distinct !DISubprogram(name: "${_esc(sourceName(name))}", '
        'scope: !$f, '
        'file: !$f, line: $line, type: !${_function(result, params)}, scopeLine: $line, '
        'flags: DIFlagPrototyped, spFlags: ${name == 'main' ? '' : 'DISPFlagLocalToUnit | '}DISPFlagDefinition, unit: !$cu, retainedNodes: !${node('!{}')})');
    return id;
  }

  int _function(int? result, List<int> params) =>
      node('!DISubroutineType(types: !${node('!{${[result == null ? 'null' : '!$result', for (final p in params) '!$p'].join(', ')}}')})');

  /// A block inside [scope] (a subprogram or another block), opened at
  /// [line]:[col] of [path].
  int lexicalBlock(int scope, String path, int line, int col) {
    final id = _reserve();
    _set(id, 'distinct !DILexicalBlock(scope: !$scope, file: !${file(path)}, line: $line, column: $col)');
    return id;
  }

  int location(int line, int col, int scope) =>
      node('!DILocation(line: $line, column: $col, scope: !$scope)');

  /// A parameter ([arg] from 1) or local variable.
  int variable(String name, int scope, String path, int line, int type,
      {int arg = 0, bool hidden = false}) {
    final a = arg > 0 ? 'arg: $arg, ' : '';
    return node('!DILocalVariable(name: "${_esc(_shown(name))}", ${a}scope: !$scope, '
        'file: !${file(path)}, line: $line, type: !$type${hidden ? ', flags: DIFlagArtificial' : ''})');
  }

  /// `s~table`, the second word of `s`, is `s.table` for a debugger.
  static String _shown(String name) => sourceName(name).replaceAll(_tableMark, '.table');

  void keep(String record_) => _kept.add(record(record_));

  int expression() => node('!DIExpression()');

  /// A global variable; returns its DIGlobalVariableExpression.
  int global(String name, String path, int line, int type) {
    final v = node('distinct !DIGlobalVariable(name: "${_esc(_shown(name))}", scope: !$cu, '
        'file: !${file(path)}, line: $line, type: !$type, isLocal: true, isDefinition: true)');
    final e = node('!DIGlobalVariableExpression(var: !$v, expr: !${expression()})');
    _globals.add(e);
    return e;
  }

  // ---------------------------------------------------------------- types

  /// [name] for type [base]. A debugger that knows C shows a basic type by
  /// C's name for it (`unsigned int`), and this name as it is.
  int _named(String name, int base) =>
      node('!DIDerivedType(tag: DW_TAG_typedef, name: "${_esc(name)}", file: !$_firstFile, baseType: !$base)');

  int _basic(String name, int bits, String enc) =>
      _named(name, node('!DIBasicType(name: "${_cName(name)}", size: $bits, encoding: $enc)'));

  static String _cName(String t) => switch (t) {
        'u8' => 'unsigned char',
        's8' => 'signed char',
        'u16' => 'unsigned short',
        's16' => 'short',
        'u32' => 'unsigned int',
        's32' => 'int',
        'u64' => 'unsigned long long',
        's64' => 'long long',
        'f32' => 'float',
        'f64' => 'double',
        _ => t,
      };

  /// A reference to an array of [elem], whose name is [name]; [open]: an open
  /// array parameter.
  int arrayRef(String name, int elem, {int rank = 1, bool open = false}) {
    final shown = '${isInterfaceItem(name) ? 'ref ' : ''}${sourceName(withoutItem(name))}${'[]' * rank}';
    // With more dimensions, a debugger would take m[1] for the second element:
    // so a record with the address in it, which can't be indexed as a pointer
    if (rank > 1) {
      final bits = g.target.pointerSize * 8;
      final at = node('!DIDerivedType(tag: DW_TAG_member, name: "__elements", '
          'baseType: !${pointerTo(elem)}, size: $bits)');
      return node('!DICompositeType(tag: DW_TAG_structure_type, name: "${_esc(shown)}", '
          'file: !$_firstFile, size: $bits, elements: !${node('!{!$at}')})');
    }
    return _named(shown, open ? _named('open array', pointerTo(elem)) : pointerTo(elem));
  }

  /// The type named by enum [name], with its members.
  int enumeration(String name) => _enums.putIfAbsent(name, () {
        final e = g._enumDecls[name]!;
        final signed = e.baseType.startsWith('s');
        final members = [
          for (final (m, _) in e.members)
            '!${node('!DIEnumerator(name: "${_esc(baseName(m))}", value: ${_value(m, signed)}${signed ? '' : ', isUnsigned: true'})')}'
        ];
        return node('!DICompositeType(tag: DW_TAG_enumeration_type, name: "${_esc(sourceName(name))}", '
            'file: !$_firstFile, baseType: !${scalar(e.baseType)}, size: ${_bitsOf(e.baseType)}, '
            'elements: !${node('!{${members.join(', ')}}')})');
      });

  BigInt _value(String member, bool signed) {
    final v = g._constExact(VarAccessNode(member)).value;
    if (signed) return v.toSigned(32);
    return v.toUnsigned(32);
  }

  int get _char => node('!DIBasicType(name: "char", size: 8, encoding: DW_ATE_unsigned_char)');

  int pointerTo(int base) =>
      node('!DIDerivedType(tag: DW_TAG_pointer_type, baseType: !$base, size: ${g.target.pointerSize * 8})');

  /// The type of a scalar, string, record or function type name; or of
  /// [enumName], the enum a value is declared as.
  int scalar(Object? tName, [String? enumName]) {
    final t = g.cleanName(tName);
    if (enumName != null && g._enumDecls.containsKey(enumName)) return enumeration(enumName);
    switch (t) {
      case 'u8':
      case 'u16':
      case 'u32':
      case 'u64':
        return _basic(t, _bitsOf(t), 'DW_ATE_unsigned');
      case 's8':
      case 's16':
      case 's32':
      case 's64':
        return _basic(t, _bitsOf(t), 'DW_ATE_signed');
      case 'bool':
        return node('!DIBasicType(name: "bool", size: 8, encoding: DW_ATE_boolean)');
      case 'f32':
        return _basic('f32', 32, 'DW_ATE_float');
      case 'f64':
        return _basic('f64', 64, 'DW_ATE_float');
      case 'string':
        return _named('string', pointerTo(_char));
    }
    if (t == _tableType) return scalar('u64');
    final fn = g.fnTypes[t];
    if (fn != null) {
      final known = _types[t];
      if (known != null) return known;
      // A function type may have itself in a record it takes
      final id = _types[t] = _reserve();
      final result = g.cleanName(fn.$2) == 'void' ? null : _passed(fn.$2);
      _set(id,
          '!DIDerivedType(tag: DW_TAG_typedef, name: "${_esc(sourceName(t))}", file: !$_firstFile, '
          'baseType: !${pointerTo(_function(result, [for (final p in fn.$1) _passed(p)]))})');
      return id;
    }
    if (g.structs.containsKey(t)) return record(t);
    return _basic('u32', 32, 'DW_ATE_unsigned');
  }

  /// How a value of [tName] is given to a function: a record by reference.
  int _passed(Object? tName, [String? enumName]) {
    final t = g.cleanName(tName);
    return g.structs.containsKey(t) ? pointerTo(record(t)) : scalar(t, enumName);
  }

  static int _bitsOf(String t) =>
      t.endsWith('8') ? 8 : (t.endsWith('16') ? 16 : (t.endsWith('64') ? 64 : 32));

  /// The element type of an array of [tName]: a string's elements are chars.
  int element(Object? tName, [String? enumName]) =>
      g.cleanName(tName) == 'string' ? _char : scalar(tName, enumName);

  /// A reference to an array of [tName] on the heap, or to a heap string;
  /// [refElems]: its elements are references.
  int heapArray(Object? tName, {bool refElems = false, String? enumName}) {
    final t = g.cleanName(tName);
    if (refElems) return arrayRef('ref $t', t == 'string' ? scalar('string') : pointerTo(scalar(t)));
    if (t == 'string') return scalar('string');
    return arrayRef(enumName ?? t, scalar(t, enumName));
  }

  int array(int elem, int elemBytes, List<int> dims) {
    var total = elemBytes;
    for (final d in dims) {
      total *= d;
    }
    final subs = [for (final d in dims) '!${node('!DISubrange(count: $d)')}'].join(', ');
    return node('!DICompositeType(tag: DW_TAG_array_type, baseType: !$elem, size: ${total * 8}, '
        'elements: !${node('!{$subs}')})');
  }

  int record(String name) {
    final known = _types[name];
    if (known != null) return known;
    final info = g.structs[name]!;
    final id = _reserve();
    _types[name] = id;
    final members = <String>[];
    final isInterface = g._isInterface(name);
    for (final e in info.fields.entries) {
      if (isInterface || e.key.contains('~') && e.key != _itemField) continue;
      final f = e.value;
      final en = g._fieldEnum(name, e.key, {});
      final int t;
      final int bytes;
      if (f.refElems) {
        final elem = g.cleanName(f.type) == 'string' ? scalar('string') : pointerTo(scalar(f.type));
        final dims = f.dim is List<int> ? f.dim as List<int> : (f.dim is int ? [f.dim as int] : <int>[]);
        t = f.isArrayRef || dims.isEmpty
            ? heapArray(f.type, refElems: true)
            : array(elem, g.target.pointerSize, dims);
        bytes = f.isArrayRef || dims.isEmpty
            ? g.target.pointerSize
            : dims.fold(g.target.pointerSize, (a, d) => a * d);
      } else if (f.isArrayRef) {
        t = heapArray(f.type, enumName: en);
        bytes = g.target.pointerSize;
      } else if (f.isPtr) {
        t = pointerTo(scalar(f.type, en));
        bytes = g.target.pointerSize;
      } else {
        final elemBytes = g._getElemSize(f.type, false);
        final dims = f.dim is List<int> ? f.dim as List<int> : (f.dim is int ? [f.dim as int] : <int>[]);
        t = dims.isEmpty ? scalar(f.type, en) : array(element(f.type, en), elemBytes, dims);
        bytes = dims.isEmpty ? elemBytes : dims.fold(elemBytes, (a, d) => a * d);
      }
      members.add('!${node('!DIDerivedType(tag: DW_TAG_member, name: "${_esc(e.key.replaceAll(_itemField, 'value'))}", scope: !$id, '
          'baseType: !$t, size: ${bytes * 8}, offset: ${f.offset * 8})')}');
    }
    _set(id,
        'distinct !DICompositeType(tag: DW_TAG_structure_type, name: "${isInterface ? 'interface ' : isInterfaceItem(name) ? 'ref ' : ''}'
        '${_esc(sourceName(withoutItem(name)))}", size: ${isInterface ? 0 : info.size * 8}, align: ${info.align * 8}, elements: !${node('!{${members.join(', ')}}')})');
    return id;
  }

  /// The metadata section of the module.
  List<String> emit() {
    final flags4 = node('!{i32 7, !"Dwarf Version", i32 4}');
    final flagsDi = node('!{i32 2, !"Debug Info Version", i32 3}');
    if (_keptList >= 0) _set(_keptList, '!{${_kept.map((e) => '!$e').join(', ')}}');
    _set(_globalsList, '!{${_globals.map((e) => '!$e').join(', ')}}');
    return [
      '!llvm.dbg.cu = !{!$cu}',
      '!llvm.module.flags = !{!$flags4, !$flagsDi}',
      '!llvm.ident = !{!${node('!{!"action_llvm"}')}}',
      for (var i = 0; i < _nodes.length; i++) '!$i = ${_nodes[i]}',
    ];
  }
}
