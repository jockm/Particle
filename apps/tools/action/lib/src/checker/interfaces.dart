part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Interfaces (Archived/road_to_generics.md, section 3; the guide's 3.21)
// ------------------------------------------------------------------------------
//
//   interface Shape { u32 area(); string name[8]; }
//
// A value of an interface type is two words: the address of the value, and
// the address of a table for its type and the interface. The table is a
// constant that the compiler makes for each pair the program uses:
//
//   word 0   a number for the type
//   word 1   the type's own destroy(), or 0
//   then     the table of each interface that this one is made of
//   then     the offset of each field in the type
//   then     the address of each method
//
// [_makeInterfaces] runs first. An interface becomes a type with its fields,
// whose values are always references, and a prototype for each method, so names
// and types are resolved as for any other type. While a function's names are
// resolved, [_giveInterfaces] marks each place where a value of another type is
// given to an interface ([AsInterfaceNode]) and checks that it fits.
//
// [_lowerInterfaces] then writes the second word out, before anything else
// looks at the functions: a variable or parameter `s` gets a companion
// `s~table`, a field `next` a field `next~table` after it, and an element of an
// array is a record of the two (`Shape~item`). A function that returns an
// interface gets a parameter more, a record of ours to put the table in. The
// last argument of a call of an interface's method is the table.

/// What the name of a companion ends with, and the type of a table's address:
/// a function type, which is as wide as an address on both targets.
const _tableMark = '~table', _tableType = '~table';

/// The first word of an item is the value, and its field for that.
const _itemField = interfaceItem;

/// `__ifaceTable~3(t)`: the table in word 3 of table t. `__ifaceField~4(s, t)`:
/// where the field is whose offset is in word 4 of t.
const _tableIn = '__ifaceTable~', _fieldIn = '__ifaceField~';

/// What the name of a table starts with: `itab~Square~Shape`.
const _tablePrefix = 'itab~';

class _Interface {
  final TypeDefNode def;
  _Interface(this.def);
  String get name => def.name;

  /// Every interface it is made of, at any depth.
  final List<String> parts = [];
  final List<FieldDecl> fields = [];
  final List<FuncDeclNode> methods = [];

  int partSlot(String part) => 2 + parts.indexOf(part);
  int fieldSlot(String field) => 2 + parts.length + fields.indexWhere((f) => f.name == field);
  int methodSlot(int i) => 2 + parts.length + fields.length + i;
}

/// The table of a type for an interface.
class InterfaceTable {
  final String type, interface;
  int id = 0;

  /// The type's own destroy, and each method: a function and where in the
  /// type its `this` is.
  (String, int)? destroy;
  final List<String> parts = [];
  final List<int> offsets = [];
  final List<(String, int)> methods = [];

  /// What it has that isn't pub, which only its own package may use this way.
  final List<String> private = [];
  InterfaceTable(this.type, this.interface);
  String get name => '$_tablePrefix$type~$interface';
}

extension _Interfaces on Checker {
  bool _isInterface(Object? t) => _interfaces.containsKey(cleanName(t));

  /// The type of a word of an item, `a[i].~item`, while its array still has
  /// the interface for the type of its elements.
  (Object, bool)? _itemWord(MemberAccessNode e) {
    final of = e.expr;
    if (_interfacesLowered || of is! ArrayAccessNode || !e.member.startsWith(_itemField)) return null;
    if (e.member != _itemField) return (_tableType, false);
    return (_getExprType(of).$1, true);
  }

  // ------------------------------------------------------------ declarations

  void _makeInterfaces(ProgramNode root) {
    final defs = [for (final d in root.decls) if (d is TypeDefNode && d.methods != null) d];
    if (defs.isEmpty) return;
    for (final d in defs) {
      _interfaces[d.name] = _Interface(d);
    }
    for (final i in _interfaces.values) {
      _collectParts(i, i.name, i.parts, []);
      for (final from in [i.name, ...i.parts]) {
        final d = _interfaces[from]!.def;
        for (final f in d.written ?? d.fields) {
          if (f.isEmbedded) continue;
          final other = i.fields.where((x) => x.name == f.name).firstOrNull;
          if (other != null) {
            throw CompileError("interface '${sourceName(i.name)}' has the field '${f.name}' twice"
                    "${from == i.name ? '' : ": '${sourceName(from)}' has it too"}")
                .at(f.loc ?? i.def.loc);
          }
          if (f.name == 'kind') {
            throw CompileError("interface '${sourceName(i.name)}': a field can't be named 'kind': x.kind is the type of the value")
                .at(f.loc ?? i.def.loc);
          }
          i.fields.add(f);
        }
      }
    }
    for (final i in _interfaces.values) {
      i.def.written = [...i.def.fields];
      i.def.fields
        ..clear()
        ..addAll([for (final f in i.fields) _copyField(f)]);
      final seen = <String, FuncDeclNode>{};
      for (final from in [i.name, ...i.parts]) {
        for (final m in _interfaces[from]!.def.methods!) {
          final key = '${m.name}(${writtenParamKey(m)})';
          final prior = seen[key];
          if (prior != null) {
            if (_sameResult(prior, m)) continue;
            throw CompileError("interface '${sourceName(i.name)}' has '${m.name}' twice, with other results")
                .at(m.loc);
          }
          if (i.fields.any((f) => f.name == m.name)) {
            throw CompileError("interface '${sourceName(i.name)}' has both a field and a method named '${m.name}'")
                .at(m.loc);
          }
          final f = FuncDeclNode(m.retType, m.retPtr, methodFuncName(i.name, m.name), [
            Param(i.name, false, 'this'),
            for (final p in m.params)
              Param(p.type, p.isPtr, p.name, p.isOpenArr)
                ..enumName = p.enumName
                ..isRefArray = p.isRefArray
                ..openRank = p.openRank
                ..loc = p.loc,
          ], null)
            ..retEnum = m.retEnum
            ..retRefArray = m.retRefArray
            ..isPub = true
            ..ofInterface = true
            ..loc = m.loc;
          seen[key] = f;
          i.methods.add(f);
        }
      }
      root.decls.addAll(i.methods);
    }
    root.decls.add(FnTypeNode(_tableType, const [], 'void'));
    for (final i in _interfaces.values) {
      root.decls.add(TypeDefNode(_itemOf(i.name), [
        FieldDecl(i.name, true, _itemField, [], false)..isPub = true,
      ])
        ..isPub = true
        ..loc = i.def.loc);
    }
    for (final d in root.decls) {
      if (d is TypeDefNode) _checkInterfaceFields(d);
      if (d is VarDeclNode) _checkInterfaceDecl(d);
      if (d is FuncDeclNode) {
        final on = d.params.firstOrNull;
        if (!d.ofInterface && !d.isStatic && on?.name == 'this' && _isInterface(on!.type) && d.name.contains('.')) {
          _checkOwnMethod(d, _interfaces[cleanName(on.type)]!);
        }
        final (ret, _, params) = d.asWritten ?? (d.retType, d.retPtr, d.params);
        final uses = [...params.map((p) => p.type), if (ret is List) ...ret.map((e) => (e as TupleElemType).$1) else ret];
        if ((d.isExtern || d.isAsm) && uses.any(_isInterface)) {
          throw CompileError("'${sourceName(d.name)}' is written in ${d.isExtern ? 'C' : 'assembly'}, which can't take or "
                  'return an interface: give it a value of a type')
              .at(d.loc);
        }
        for (final p in d.params) {
          _checkInterfaceChan(p.chanType, p.loc ?? d.loc);
          if (p.isOpenArr && !p.isRefArray && _isInterface(p.type)) _needsRef(p.type, '${p.name}[]', p.loc ?? d.loc);
        }
        if (d.retPtr && !d.retRefArray && _isInterface(d.retType)) {
          _needsRef(cleanName(d.retType), '[] ${sourceName(d.name)}(...)', d.loc);
        }
      }
      rewriteTree(d, (n) {
        if (n is VarDeclNode && !identical(n, d)) _checkInterfaceDecl(n);
        if (n is HeapAllocNode && _isInterface(n.typeName)) {
          throw CompileError("'${sourceName(n.typeName)}' is an interface, which has no values of its own: create "
                  'one of a type that fits it')
              .at(n.loc);
        }
        final size = n is SizeofNode ? n.target : null;
        if (size is String && _isInterface(size) || size is VarAccessNode && _isInterface(size.name)) {
          throw CompileError("an interface has no size: its values are of other types").at(n.loc);
        }
        return n;
      }, intoLambdas: true);
    }
  }

  /// A method of an interface with a body (AT-787): it is the same function for
  /// every type, and isn't in the tables.
  void _checkOwnMethod(FuncDeclNode d, _Interface i) {
    final name = d.name.substring(i.name.length + 1);
    if (d.body == null) {
      throw CompileError("'${sourceName(i.name)}' is an interface: a method without a body is in "
              "'interface ${sourceName(i.name)} { ... }'")
          .at(d.loc);
    }
    if (name == 'destroy') {
      throw CompileError("an interface has no destroy of its own: x.destroy() runs the one of the value's type").at(d.loc);
    }
    if (i.fields.any((f) => f.name == name)) {
      throw CompileError("interface '${sourceName(i.name)}' has a field '$name' already").at(d.loc);
    }
    final key = _paramTypes(d).join(',');
    if (i.methods.any((m) => m.name == d.name && _paramTypes(m).join(',') == key)) {
      throw CompileError("'${sourceName(i.name)}.$name' is a method that each type has for itself, so it can't have a body here")
          .at(d.loc);
    }
  }

  /// Whether two interfaces have the same methods and fields, so that a value
  /// of one is a value of the other, with the same table (AT-787).
  bool _alike(String a, String b) => _shapeOf(a) == _shapeOf(b);

  String _shapeOf(String interface, {bool ordered = true}) {
    final i = _interfaces[interface]!;
    final all = [
      for (final f in i.fields) _fieldText(f),
      for (final m in i.methods) _methodText(m, m.declaredName.substring(interface.length + 1)),
    ];
    if (!ordered) all.sort();
    return [if (ordered) ...i.parts, ...all].join(';');
  }

  static FieldDecl _copyField(FieldDecl f) => FieldDecl(f.type, f.isPtr, f.name, f.dimExprs, f.isEmbedded, isArrayRef: f.isArrayRef)
    ..enumName = f.enumName
    ..isRefArray = f.isRefArray
    ..isPub = true
    ..loc = f.loc;

  bool _sameResult(FuncDeclNode a, FuncDeclNode b) =>
      '${a.retType}' == '${b.retType}' && a.retPtr == b.retPtr && a.retRefArray == b.retRefArray;

  String _itemOf(String interface) => '$interface$interfaceItem';

  void _collectParts(_Interface i, String at, List<String> out, List<String> via) {
    final d = _interfaces[at]!.def;
    for (final f in d.written ?? d.fields) {
      if (!f.isEmbedded) continue;
      if (!_interfaces.containsKey(f.type)) {
        throw CompileError("'${sourceName(f.type)}' is not an interface, so '${sourceName(at)}' can't be made of it")
            .at(f.loc ?? d.loc);
      }
      if (f.type == i.name || via.contains(f.type)) {
        throw CompileError("interface '${sourceName(i.name)}' is made of itself").at(f.loc ?? d.loc);
      }
      if (!out.contains(f.type)) out.add(f.type);
      _collectParts(i, f.type, out, [...via, f.type]);
    }
  }

  Never _needsRef(String type, String rest, String? loc) {
    final t = sourceName(type);
    throw CompileError("'$t' is an interface, whose values are always references: write 'ref $t$rest'"
            .replaceFirst("'ref $t[]", "'ref $t[]")
            .replaceFirst(RegExp("'ref ${RegExp.escape(t)}(?=[A-Za-z_])"), "'ref $t "))
        .at(loc);
  }

  /// The fields of a type: one that holds an interface has a companion.
  void _checkInterfaceFields(TypeDefNode d) {
    if (d.name.contains('~') && !d.name.endsWith('~item')) return;
    final out = <FieldDecl>[];
    for (final f in d.fields) {
      out.add(f);
      if (!_isInterface(f.type)) continue;
      if (f.isEmbedded) {
        throw CompileError("'${sourceName(f.type)}' is an interface, which a type can't embed: it fits it when it has "
                'its methods')
            .at(f.loc ?? d.loc);
      }
      if (!f.isPtr && !f.isRefArray) {
        _needsRef(f.type, '${f.name}${f.isArrayRef || f.dimExprs.isNotEmpty ? '[...]' : ''}', f.loc ?? d.loc);
      }
      if (f.isPtr && !f.isArrayRef && !f.isRefArray) {
        out.add(FieldDecl(_tableType, false, '${f.name}$_tableMark', [], false)
          ..isPub = true
          ..loc = f.loc);
      }
    }
    if (out.length == d.fields.length) return;
    d.fields
      ..clear()
      ..addAll(out);
  }

  void _checkInterfaceChan(ChanType? c, String? loc) {
    if (c == null || !_isInterface(c.elem)) return;
    throw CompileError("a channel of ${sourceName(c.elem)}: a message carries values, never references, and a value of an "
            'interface is one')
        .at(loc);
  }

  void _checkInterfaceDecl(VarDeclNode d) {
    _checkInterfaceChan(d.chanType, d.loc);
    final t = d.typeName;
    if (t is! String || !_isInterface(t) || d.isRefArray || d.isRefDecl) return;
    if (d.isPtr || d.dimExprs.isNotEmpty) _needsRef(t, '${sourceName(d.name)}[]', d.loc);
    if (d.initExpr == null && !d.isLoopItem && !d.nested) _needsRef(t, sourceName(d.name), d.loc);
  }

  // ------------------------------------------------------- what fits, and how

  /// The table of [type] for [interface], for code of the package [from]:
  /// made, and its functions given to [used], the first time.
  InterfaceTable _tableFor(String type, String interface, String from, void Function(String f) used) {
    final key = '$_tablePrefix$type~$interface';
    final known = _tables[key];
    if (known != null) {
      _checkPrivate(known, from);
      return known;
    }
    final i = _interfaces[interface]!;
    final t = InterfaceTable(type, interface)..id = _kindNumber(_fullKindName(type));
    final missing = <String>[];
    for (final f in i.fields) {
      final have = structs[type]?.fields[f.name];
      final want = structs[interface]!.fields[f.name]!;
      if (have == null) {
        missing.add("the field '${_fieldText(f)}'");
      } else if (have.type != want.type || have.isPtr != want.isPtr || '${have.dim}' != '${want.dim}' ||
          have.isArrayRef != want.isArrayRef || have.refElems != want.refElems) {
        missing.add("the field '${_fieldText(f)}' (its '${f.name}' has another type)");
      } else {
        final owner = _fieldOwner(type, f.name);
        if (owner != null && !_pubFields.contains(methodFuncName(owner, f.name))) {
          t.private.add(methodFuncName(owner, f.name));
        }
        t.offsets.add(have.offset);
      }
    }
    for (final m in i.methods) {
      final name = m.declaredName.substring(interface.length + 1);
      final (owner, versions) = _methodVersions(type, name);
      final key = _paramTypes(m).join(',');
      FuncDeclNode? found, other;
      for (final v in versions) {
        final f = _funcNamed(v);
        if (f == null || f.isStatic) continue;
        other = f;
        if (_paramTypes(f).join(',') == key && _sameResult(f, m)) found = f;
      }
      if (found == null) {
        missing.add("the method '${_methodText(m, name)}'"
            "${other == null ? '' : " (its '$name' is '${_methodText(other, name)}')"}");
        continue;
      }
      if (!found.isPub) t.private.add(methodFuncName(owner!, name));
      t.methods.add((found.name, _offsetOf(type, owner!)));
    }
    if (missing.isNotEmpty) {
      throw CompileError("'${sourceName(type)}' doesn't fit the interface '${sourceName(interface)}': it doesn't have "
          '${missing.join(', or ')}');
    }
    _checkPrivate(t, from);
    final (owner, own) = _methodVersions(type, 'destroy');
    if (own.isNotEmpty) t.destroy = (own.first, _offsetOf(type, owner!));
    _tables[key] = t;
    for (final p in i.parts) {
      t.parts.add(_tableFor(type, p, from, used).name);
    }
    for (final (f, _) in [...t.methods, if (t.destroy != null) t.destroy!]) {
      used(f);
    }
    return t;
  }

  FuncDeclNode? _funcNamed(String name) => _funcByName[name] ??= _funcDecls.where((f) => f.name == name).firstOrNull;

  /// Where in [type] the one that it embeds, [owner], is.
  int _offsetOf(String type, String owner) {
    int? find(String t) {
      if (t == owner) return 0;
      for (final (e, at) in structs[t]?.embedded ?? const <(String, int)>[]) {
        final r = find(e);
        if (r != null) return at + r;
      }
      return null;
    }

    return find(type) ?? 0;
  }

  void _checkPrivate(InterfaceTable t, String from) {
    for (final member in t.private) {
      final pkg = _packageOfMember(member);
      if (pkg.isEmpty || pkg == from) continue;
      throw CompileError("'${sourceName(t.type)}' doesn't fit the interface '${sourceName(t.interface)}' here: its "
          "'${member.substring(member.lastIndexOf('.') + 1)}' is not pub");
    }
  }

  String _fieldText(FieldDecl f) => '${f.isPtr && !f.isArrayRef || f.isRefArray ? 'ref ' : ''}'
      '${sourceName(f.enumName ?? f.type)} ${f.name}${f.isArrayRef ? '[]' : f.dimExprs.isEmpty ? '' : '[...]'}';

  String _methodText(FuncDeclNode f, String name) {
    final (ret, isPtr, _) = f.asWritten ?? (f.retType, f.retPtr, f.params);
    String one(Object? t, bool ptr) => '${sourceName(cleanName(t))}${ptr ? '[]' : ''}';
    final r = ret is List
        ? '(${[for (final e in ret) one((e as TupleElemType).$1, e.$2)].join(', ')})'
        : '${f.retRefArray ? 'ref ' : ''}${one(ret, isPtr)}';
    return '$r $name(${_shownParams(f)})';
  }

  /// Whether a value of type [from] can be given to the interface [to]: that
  /// decides between the versions of a function.
  bool _fits(String from, String to) {
    if (_isInterface(from)) return _interfaces[from]!.parts.contains(to) || _alike(from, to);
    if (!structs.containsKey(from) || _errKinds.contains(from)) return false;
    try {
      final i = _interfaces[to]!;
      if (i.fields.any((f) => structs[from]!.fields[f.name] == null)) return false;
      for (final m in i.methods) {
        final (_, versions) = _methodVersions(from, m.declaredName.substring(to.length + 1));
        final key = _paramTypes(m).join(',');
        if (!versions.any((v) => _funcNamed(v) != null && _paramTypes(_funcNamed(v)!).join(',') == key)) return false;
      }
      return true;
    } on CompileError {
      return false;
    }
  }

  // -------------------------------------------------- where a value is given

  /// [v], which is given to something of type [want]: marked, when that is an
  /// interface and [v] is something else.
  AstNode _toInterface(AstNode v, Object? want, String owner, void Function(String f) used) {
    if (want is List) return v;
    final to = cleanName(want);
    if (!_interfaces.containsKey(to) || v is AsInterfaceNode) return v;
    try {
      if (v is IntLitNode && v.val == 0) return v;
      final kind = _kindOf(v);
      final from = cleanName(_getExprType(v).$1);
      if (from == to && kind != _Kind.array) return v;
      if (kind != _Kind.reference && kind != _Kind.record || _errKinds.contains(from)) {
        throw CompileError("a '${sourceName(to)}' is expected here, an interface, not the ${_kindWords(kind, v)}: only "
            'values of user-defined types fit an interface');
      }
      if (_isInterface(from)) {
        if (!_interfaces[from]!.parts.contains(to) && !_alike(from, to)) {
          final order = _shapeOf(from, ordered: false) == _shapeOf(to, ordered: false)
              ? 'which has the same methods, but in another order, or in an interface that it is made of'
              : 'which is not made of it';
          throw CompileError("a '${sourceName(to)}' is expected here; '${sourceName(from)}' is another interface, $order");
        }
      } else {
        _tableFor(from, to, _packageOfCode(owner), used);
      }
      return AsInterfaceNode(v, from, to)..loc = v.loc;
    } on CompileError catch (e) {
      throw e.at(v.loc);
    }
  }

  /// Marks the values that [f] gives to interfaces. Its names are resolved.
  void _giveInterfaces(AstNode body, String owner, Object? ret, bool retPtr, void Function(String f) used) {
    AstNode give(AstNode v, Object? want) => _toInterface(v, want, owner, used);
    // To something that keeps it: a reference, as for the type itself.
    // Which variables are references is known later
    AstNode keep(AstNode v, Object? want, String what) {
      final out = give(v, want);
      if (out is! AsInterfaceNode) return out;
      if (v is VarAccessNode) {
        _keptAsInterface.add((owner, v, out, what));
      } else if ((v is MemberAccessNode || v is ArrayAccessNode) && !_getExprType(v).$2) {
        throw _cannotKeep(v, out, what);
      }
      return out;
    }

    rewriteTree(body, (n) {
      try {
        final of = n is MemberAccessNode ? n.expr : null;
        if (n is MemberAccessNode && of is VarAccessNode && _isInterface(of.name) && !_isVariableInScope(of.name)) {
          final m = _interfaces[of.name]!.methods.where((m) => m.name == methodFuncName(of.name, n.member)).firstOrNull;
          final name = sourceName(of.name);
          if (m == null) throw CompileError("Type '$name' has no method '${n.member}'");
          final names = [for (final p in m.params.skip(1)) p.name].join(', ');
          throw CompileError("'$name.${n.member}' is another function for each type, so it has no address: use a function that "
              "calls it, as 'fn($name it${m.params.length > 1 ? ', ...' : ''}) -> ${sourceName(cleanName(m.retType))} { ... "
              "it.${n.member}($names) ... }'");
        }
        if (n is CallNode) {
          final callee = _calleeOf(n);
          // A method with a body, of an interface that this one is made of
          final on = isMethodCall(n.name) ? _funcNamed(callee)?.params.firstOrNull : null;
          if (on != null && on.name == 'this' && _isInterface(on.type)) n.args[0] = give(n.args[0], on.type);
          final (params, skip) = _paramsOf(n);
          final sig = funcSignatures[callee];
          if (sig != null && !sig.isVariadic && params.any((p) => _isInterface(p.type)) ||
              sig != null && _funcNamed(callee)?.ofInterface == true) {
            _checkArgCount(sourceName(callee), n.args.length - skip, params.length);
          }
          for (var i = skip; i < n.args.length && i - skip < params.length; i++) {
            final p = params[i - skip];
            if (p.isOpen && p.isRefArray && _isInterface(p.type)) {
              final v = n.args[i];
              final of = cleanName(_getExprType(v is SliceNode ? v.base : v).$1);
              if (of != cleanName(p.type) && _kindOf(v) == _Kind.array) {
                throw CompileError("an array of 'ref ${sourceName(cleanName(p.type))}' is expected here, not of "
                        "'${sourceName(of)}': each element of it says what type its value is")
                    .at(v.loc);
              }
            }
            if (!p.isOpen && !p.isPtr) n.args[i] = give(n.args[i], p.type);
          }
        } else if (n is BinaryOpNode && n.op == '=' && !n.isUnset) {
          final (t, _) = _getExprType(n.left);
          if (_isInterface(t) && _kindOf(n.left) != _Kind.array) n.right = keep(n.right, t, 'assign');
        } else if (n is VarDeclNode && n.initExpr != null && !n.isPtr && !n.isRefArray && n.dimExprs.isEmpty) {
          n.initExpr = n.isLoopItem ? give(n.initExpr!, n.typeName) : keep(n.initExpr!, n.typeName, 'assign');
        } else if (n is ReturnNode && n.expr != null && !retPtr) {
          n.expr = keep(n.expr!, ret, 'return');
        } else if (n is TupleReturnNode && ret is List && ret.length == n.exprs.length) {
          for (var i = 0; i < n.exprs.length; i++) {
            final (t, isPtr) = ret[i] as TupleElemType;
            if (!isPtr) n.exprs[i] = keep(n.exprs[i], t, 'return');
          }
        } else if (n is TupleAssignNode) {
          final from = _getExprType(n.expr).$1;
          if (from is! List || from.length != n.targets.length) return n;
          for (var i = 0; i < n.targets.length; i++) {
            final t = n.targets[i];
            if (t.isWildcard || t.isPtr) continue;
            final to = cleanName(t.typeName ?? typeOf(t.name!).name);
            final (have, isPtr) = from[i] as TupleElemType;
            if (isPtr || !_isInterface(to) || cleanName(have) == to) continue;
            throw CompileError("value ${i + 1} is a '${sourceName(cleanName(have))}', and '${sourceName(t.name!)}' a "
                "'${sourceName(to)}': take it in a variable of its own type first");
          }
        } else if (n is HeapAllocNode) {
          for (var i = 0; i < n.args.length; i++) {
            final slot = _fieldSlotOrNull(cleanName(n.typeName), n.fieldPaths[i]);
            if (slot != null && slot.isRef && !slot.isArray) n.args[i] = keep(n.args[i], slot.type, 'assign');
          }
        }
        return n;
      } on CompileError catch (e) {
        throw e.at(n.loc);
      }
    });
  }

  CompileError _cannotKeep(AstNode v, AsInterfaceNode made, String what, {bool global = false}) {
    final from = sourceName(made.from), to = sourceName(made.to);
    final it = v is VarAccessNode
        ? "'${sourceName(v.name)}', a '$from' stored ${global ? 'in place' : 'on the stack'},"
        : "a '$from' stored inside another type or an array";
    return CompileError("cannot $what $it as a '$to': use a reference value (for example '$from.create()'), "
            "or give it straight to a function that takes a '$to'")
        .at(v.loc);
  }

  /// The variables whose value an interface keeps are references.
  void _checkKeptAsInterface(List<FuncDeclNode> funcs) {
    final byName = {for (final f in funcs) f.name: f};
    for (final (owner, v, made, what) in _keptAsInterface) {
      final f = byName[owner];
      if (f?.body == null || (_functionRefs[owner]?.contains(v.name) ?? false)) continue;
      final own = _localRecordDecls(f!.body!).any((d) => d.name == v.name);
      final global = !own && !f.params.any((p) => p.name == v.name) && !_declaredLocalNames(f.body!).contains(v.name) &&
          !_globalRefs.contains(v.name);
      if (own || global) throw _cannotKeep(v, made, what, global: global);
    }
  }

  _FieldSlot? _fieldSlotOrNull(String type, List<Object> path) {
    try {
      return _fieldSlot(type, path);
    } on CompileError {
      return null;
    }
  }

  /// The parameters of what [call] calls, and how many of its arguments come
  /// before them.
  (List<ParamSig>, int) _paramsOf(CallNode call) {
    if (call.name == copyFromName || chanOps[call] != null) return (const [], 0);
    final cv = _callValue(call);
    if (cv != null) {
      return ([for (final p in fnTypes[cv.$2]?.$1 ?? const <String>[]) _fnParam(p)], call.args.length - cv.$3.length);
    }
    if (!isMethodCall(call.name) && _isVariableInScope(call.name)) {
      return ([for (final p in fnTypes[typeOf(call.name).name]?.$1 ?? const <String>[]) _fnParam(p)], 0);
    }
    final sig = funcSignatures[_calleeOf(call)];
    if (sig == null) return (const [], 0);
    return isMethodCall(call.name) ? (sig.params.skip(1).toList(), 1) : (sig.params, 0);
  }

  // --------------------------------------------------------------- lowering

  bool _isOneInterface(Object? t, bool isPtr) => t is! List && !isPtr && _isInterface(t);

  /// The results of type interface in [ret]: their places.
  List<int> _interfacesIn(Object? ret, bool isPtr) => ret is List
      ? [for (var i = 0; i < ret.length; i++) if (_isOneInterface((ret[i] as TupleElemType).$1, (ret[i] as TupleElemType).$2)) i]
      : [if (_isOneInterface(ret, isPtr)) 0];

  void _lowerInterfaces(ProgramNode root, List<FuncDeclNode> funcs) {
    for (final t in _tables.values) {
      funcSignatures[t.name] = const FuncSig('void', false, []);
    }
    for (final i in _interfaces.values) {
      for (var k = 0; k < i.methods.length; k++) {
        _interfaceSlots[i.methods[k].name] = i.methodSlot(k);
      }
    }
    // The results of each function, as they are before the lowering
    for (final f in funcs) {
      final r = _interfacesIn(f.retType, f.retPtr);
      if (r.isNotEmpty) _interfaceResults[f.name] = r;
      if (f.name == 'main' && r.isNotEmpty) throw CompileError("'main' can't return an interface").at(f.loc);
    }
    for (final e in fnTypes.entries) {
      if (_isInterface(e.value.$2)) _interfaceFnTypes.add(e.key);
    }
    final saved = Map<String, TypeInfo>.of(types);
    final savedLocals = locals;
    for (final f in funcs) {
      _atFunc = f;
      if (f.body != null) _withTypesOf(f, saved, () => _InterfaceLowering(this, f).run());
    }
    types = saved;
    locals = savedLocals;

    // Then what the functions look like from outside
    ParamSig item(ParamSig p) => p.isRefArray && _isInterface(p.type)
        ? ParamSig(_itemOf(cleanName(p.type)), p.isPtr, p.isOpen, false, p.openRank)
        : p;
    for (final f in funcs) {
      _atFunc = f;
      final results = _interfaceResults[f.name] ?? const <int>[];
      final sig = funcSignatures[f.name]!;
      if (results.isEmpty && !f.ofInterface && !f.params.any((p) => _isInterface(p.type)) &&
          !(f.retRefArray && _isInterface(f.retType))) {
        continue;
      }
      f.asWritten ??= (f.retType, f.retPtr, [...f.params]);
      final params = <Param>[], sigs = <ParamSig>[];
      for (var i = 0; i < f.params.length; i++) {
        final p = f.params[i];
        params.add(p);
        sigs.add(item(sig.params[i]));
        if (p.isRefArray && _isInterface(p.type)) {
          p
            ..type = _itemOf(p.type)
            ..isRefArray = false;
        } else if (_isOneInterface(p.type, p.isPtr) && !p.isOpenArr && !(f.ofInterface && i == 0)) {
          params.add(Param(_tableType, false, '${p.name}$_tableMark')..loc = p.loc);
          sigs.add(const ParamSig(_tableType, false, false));
        }
      }
      for (final k in results) {
        final t = _itemOf(cleanName(f.retType is List ? ((f.retType as List)[k] as TupleElemType).$1 : f.retType));
        params.add(Param(t, false, _outOf(k)));
        sigs.add(ParamSig(t, false, false));
      }
      if (f.ofInterface) {
        params.add(Param(_tableType, false, 'this$_tableMark'));
        sigs.add(const ParamSig(_tableType, false, false));
      }
      f.params
        ..clear()
        ..addAll(params);
      var retType = sig.retType;
      var refArray = sig.retRefArray;
      if (f.retRefArray && _isInterface(f.retType)) {
        f
          ..retType = _itemOf(cleanName(f.retType))
          ..retRefArray = false;
        retType = cleanType(f.retType);
        refArray = false;
      }
      funcSignatures[f.name] = FuncSig(retType, sig.retPtr, sigs,
          isExtern: sig.isExtern, isVariadic: sig.isVariadic, retRefArray: refArray);
    }
    // The kind of a value, and the value as its own type: from its table too
    for (final e in funcSignatures.entries.toList()) {
      if (!e.key.startsWith(_kindIn) && !e.key.startsWith(_asIn)) continue;
      funcSignatures[e.key] = FuncSig(
          e.value.retType, false, [e.value.params.first, const ParamSig(_tableType, false, false)]);
    }
    for (final e in fnTypes.entries.toList()) {
      final (params, ret) = e.value;
      if (!params.any((p) => _isInterface(p)) && !_isInterface(ret)) continue;
      fnTypes[e.key] = ([
        for (final p in params) ...[p, if (_isInterface(p)) _tableType],
        if (_isInterface(ret)) _itemOf(cleanName(ret)),
      ], ret);
    }
    // Globals, and the fields that are arrays
    for (final d in List.of(_dataDecls)) {
      if (!_isInterface(d.typeName)) continue;
      if (d.initExpr != null || d.initList != null) {
        throw CompileError("'${sourceName(d.name)}': a global of an interface type starts empty; give it a value when "
                'the program runs')
            .at(d.loc);
      }
      if (d.isRefArray) {
        d
          ..typeName = _itemOf(cleanName(d.typeName))
          ..isRefArray = false;
        types[d.name] = TypeInfo(d.typeName, d.isPtr, false);
        continue;
      }
      final t = VarDeclNode(_tableType, false, '${d.name}$_tableMark')..loc = d.loc;
      types[t.name] = const TypeInfo(_tableType, false);
      globals.add(t.name);
      _dataDecls.add(t);
      root.decls.add(t);
    }
    for (final s in structs.values) {
      for (final e in s.fields.entries.toList()) {
        final f = e.value;
        if (f.refElems && _isInterface(f.type)) {
          s.fields[e.key] =
              FieldInfo(f.offset, _itemOf(cleanName(f.type)), f.isPtr, f.dim, isArrayRef: f.isArrayRef);
        }
      }
    }
    _interfacesLowered = true;
  }

  static String _outOf(int k) => '__ifaceOut$k';
}

/// Lowers one function.
class _InterfaceLowering {
  final Checker c;
  final FuncDeclNode f;
  _InterfaceLowering(this.c, this.f);

  static int _serial = 0;
  final List<VarDeclNode> _hidden = [];

  /// Where a call that returns interfaces is to put their tables.
  final Map<CallNode, List<AstNode>> _outs = Map.identity();

  void run() {
    // The companions of the parameters
    for (final p in f.params) {
      if (c._isOneInterface(p.type, p.isPtr) && !p.isOpenArr) _companion(p.name);
    }
    final decls = <VarDeclNode>[];
    c._collectLocalDecls(f.body, decls);
    for (final d in decls) {
      if (c._isInterface(d.typeName) && !d.isPtr && !d.isRefArray) _companion(d.name);
    }
    final results = c._interfaceResults[f.name] ?? const <int>[];
    for (final k in results) {
      final t = c._itemOf(c.cleanName(f.retType is List ? ((f.retType as List)[k] as TupleElemType).$1 : f.retType));
      c.types[_Interfaces._outOf(k)] = TypeInfo(t, false, true);
      c.locals[_Interfaces._outOf(k)] = 0;
    }
    _block(f.body!);
    f.body!.stmts.insertAll(0, _hidden);
    f.scopes?.decls.insertAll(0, _hidden);
    // Arrays of interfaces are arrays of items
    for (final d in decls) {
      if (!d.isRefArray || !c._isInterface(d.typeName)) continue;
      d
        ..typeName = c._itemOf(c.cleanName(d.typeName))
        ..isRefArray = false;
    }
  }

  void _companion(String name) {
    c.types['$name$_tableMark'] = const TypeInfo(_tableType, false);
    c.locals['$name$_tableMark'] = 0;
  }

  VarDeclNode _temp(String type, String what) {
    final d = VarDeclNode(type, false, 'iface~$what${++_serial}')..loc = f.loc;
    c.types[d.name] = TypeInfo(type, false);
    c.locals[d.name] = 0;
    _hidden.add(d);
    return d;
  }

  static AstNode _var(String name, String? loc) => VarAccessNode(name)..loc = loc;

  AstNode _set(AstNode to, AstNode v, String? loc) =>
      ExprStmtNode(BinaryOpNode('=', to, v)..loc = loc)..loc = loc;

  // ----------------------------------------------------- a value's two words

  /// The table of the value [v], which is lowered; [again] gives another node
  /// for the same value, when it is a path. What must run once is held in a
  /// variable: the first use gives it its value.
  AstNode _tableOf(AstNode v) {
    if (v is AsInterfaceNode) {
      if (!c._isInterface(v.from)) return _var('$_tablePrefix${v.from}~${v.to}', v.loc);
      if (!c._interfaces[v.from]!.parts.contains(v.to)) return _tableOf(v.expr);
      final name = '$_tableIn${c._interfaces[v.from]!.partSlot(v.to)}';
      c.funcSignatures[name] ??=
          const FuncSig(_tableType, false, [ParamSig(_tableType, false, false)]);
      return CallNode(name, [_tableOf(v.expr)])..loc = v.loc;
    }
    if (v is VarAccessNode) return _var('${v.name}$_tableMark', v.loc);
    if (v is CallNode) {
      final outs = _outs[v];
      if (outs == null) throw CompileError("this call gives no '${sourceName(_typeOf(v))}'").at(v.loc);
      return MemberAccessNode(_again(outs.single), '$_itemField$_tableMark')..loc = v.loc;
    }
    if (v is MemberAccessNode) return MemberAccessNode(_again(v.expr), '${v.member}$_tableMark')..loc = v.loc;
    if (v is IntLitNode) return IntLitNode(0)..loc = v.loc;
    throw CompileError('give this value a name first').at(v.loc);
  }

  String _typeOf(AstNode e) => c.cleanName(c._getExprType(e).$1);

  /// Another node for the path [e]. An index or a call in it runs once.
  AstNode _again(AstNode e) {
    switch (e) {
      case VarAccessNode():
        return VarAccessNode(e.name)..loc = e.loc;
      case IntLitNode():
        return IntLitNode(e.val, e.big)..loc = e.loc;
      case MemberAccessNode():
        return MemberAccessNode(_again(e.expr), e.member)..loc = e.loc;
      case ArrayAccessNode():
        if (c._hasEffects(e.index)) {
          final d = _temp('u32', 'at');
          e.index = BinaryOpNode('=', _var(d.name, e.loc), e.index)..loc = e.loc;
          return ArrayAccessNode(_again(e.base), _var(d.name, e.loc))..loc = e.loc;
        }
        return ArrayAccessNode(_again(e.base), _copy(e.index))..loc = e.loc;
      case CallNode() when e.name.startsWith(_fieldIn):
        return CallNode(e.name, [_again(e.args[0]), _again(e.args[1])])..loc = e.loc;
      case CallNode() when e.name.startsWith(_asIn):
        return CallNode(e.name, [for (final a in e.args) _again(a)])..loc = e.loc;
      case CallNode() when e.name.startsWith(_tableIn):
        return CallNode(e.name, [_again(e.args[0])])..loc = e.loc;
      default:
        throw CompileError('give this value a name first').at(e.loc);
    }
  }

  /// A copy of [e], which has no effects.
  AstNode _copy(AstNode e) => switch (e) {
        BinaryOpNode() => BinaryOpNode(e.op, _copy(e.left), _copy(e.right))..loc = e.loc,
        UnaryOpNode() => UnaryOpNode(e.op, _copy(e.operand))..loc = e.loc,
        ConvertNode() => ConvertNode(e.typeName, _copy(e.expr))
          ..enumName = e.enumName
          ..loc = e.loc,
        _ => _again(e),
      };

  /// The first word of [v]: the value as it is.
  AstNode _valueOf(AstNode v) {
    var e = v;
    while (e is AsInterfaceNode) {
      e = e.expr;
    }
    if (!identical(e, v)) c._asInterface.add(e);
    return e;
  }

  // ------------------------------------------------------------- expressions

  AstNode _expr(AstNode e) => rewriteTree(e, (n) {
        try {
          return _node(n);
        } on CompileError catch (x) {
          throw x.at(n.loc);
        }
      });

  AstNode _node(AstNode n) {
    if (n is ArrayAccessNode && c._isRefElement(n) && c._isInterface(_typeOf(n))) {
      return MemberAccessNode(n, _itemField)..loc = n.loc;
    }
    if (n is HeapArrayAllocNode && c._isInterface(n.typeName)) {
      return HeapArrayAllocNode(c._itemOf(c.cleanName(n.typeName)), n.countExpr)..loc = n.loc;
    }
    if (n is MemberAccessNode && c._isInterface(_typeOrEmpty(n.expr)) && c._kindOf(n.expr) != _Kind.array) {
      final i = c._interfaces[_typeOf(n.expr)]!;
      if (i.fields.any((x) => x.name == n.member)) {
        final name = '$_fieldIn${i.fieldSlot(n.member)}~${i.name}';
        c.funcSignatures[name] ??= FuncSig(
            i.name, false, [ParamSig(i.name, false, false), const ParamSig(_tableType, false, false)]);
        final table = _tableOf(n.expr);
        n.expr = CallNode(name, [n.expr, table])..loc = n.loc;
      }
      return n;
    }
    if (n is CallNode) return _call(n);
    if (n is HeapAllocNode) {
      for (var i = n.args.length - 1; i >= 0; i--) {
        final slot = c._fieldSlotOrNull(c.cleanName(n.typeName), n.fieldPaths[i]);
        if (slot == null || !slot.isRef || slot.isArray || !c._isInterface(slot.type)) continue;
        final v = n.args[i];
        final path = n.fieldPaths[i];
        final table = _tableOf(v);
        n.args[i] = _valueOf(v);
        n.args.insert(i + 1, table);
        n.fieldPaths.insert(i + 1, [...path.sublist(0, path.length - 1), '${path.last}$_tableMark']);
      }
      return n;
    }
    if (n is BinaryOpNode && n.op == '=' && !n.isUnset && c._isOneInterface(_typeOrEmpty(n.left), false) &&
        c._kindOf(n.left) != _Kind.array) {
      throw CompileError('an interface is given to a variable in a statement of its own');
    }
    return n;
  }

  String _typeOrEmpty(AstNode e) {
    try {
      return _typeOf(e);
    } on CompileError {
      return '';
    }
  }

  AstNode _call(CallNode n) {
    if (n.name.startsWith(_fieldIn) || n.name.startsWith(_tableIn)) return n;
    if (n.name == copyFromName) {
      if (n.args.any((a) => c._isInterface(_typeOrEmpty(a)))) {
        throw CompileError("copyFrom() copies a value of one type, and an interface can hold values of several");
      }
      return n;
    }
    final (params, skip) = c._paramsOf(n);
    final callee = c._isCallByValue(n) ? null : c._calleeOf(n);
    final results = _resultsOf(n);
    final args = <AstNode>[...n.args.take(skip)];
    AstNode? thisTable;
    if (callee != null && c._interfaceSlots.containsKey(callee) && skip == 1) {
      thisTable = _tableOf(args.first);
      args[0] = _valueOf(args.first);
    } else if (callee != null && skip == 1) {
      // A method of an interface with a body: a function that takes one
      final on = c.funcSignatures[callee]?.params.first;
      if (on != null && c._isOneInterface(on.type, on.isPtr)) {
        final table = _tableOf(args.first);
        args
          ..[0] = _valueOf(args.first)
          ..add(table);
        n.name = callee;
      }
    }
    for (var i = skip; i < n.args.length; i++) {
      final v = n.args[i];
      final p = i - skip < params.length ? params[i - skip] : null;
      if (p == null || !c._isOneInterface(p.type, p.isPtr) || p.isOpen) {
        args.add(v);
        continue;
      }
      final table = _tableOf(v);
      args.addAll([_valueOf(v), table]);
    }
    if (results.isNotEmpty) {
      final outs = _outs[n] ??= [for (final (_, t) in results) _var(_temp(c._itemOf(t), 'out').name, n.loc)];
      args.addAll([for (final o in outs) _again(o)]);
    }
    if (thisTable != null) {
      args.add(thisTable);
      n.name = callee!;
    }
    final after = results.length + (thisTable == null ? 0 : 1);
    if (after > 0) c._argsAfterErrors[n] = after;
    n.args
      ..clear()
      ..addAll(args);
    return n;
  }

  /// The interfaces that [n] returns: their places, and their types.
  List<(int, String)> _resultsOf(AstNode n) {
    if (n is! CallNode) return const [];
    final List<int> at;
    if (c._isCallByValue(n)) {
      final cv = c._callValue(n);
      final t = cv != null ? cv.$2 : c.typeOf(n.name).name;
      if (!c._interfaceFnTypes.contains(t)) return const [];
      at = const [0];
    } else {
      at = c._interfaceResults[c._calleeOf(n)] ?? const [];
    }
    if (at.isEmpty) return const [];
    final ret = c._getExprType(n).$1;
    return [for (final i in at) (i, c.cleanName(ret is List ? (ret[i] as TupleElemType).$1 : ret))];
  }

  // -------------------------------------------------------------- statements

  void _block(BlockNode b) {
    final out = <AstNode>[];
    for (final s in b.stmts) {
      out.addAll(_stmt(s));
    }
    b.stmts
      ..clear()
      ..addAll(out);
  }

  AstNode _one(AstNode s) {
    final out = _stmt(s);
    return out.length == 1 ? out.single : (BlockNode(out)..loc = s.loc);
  }

  List<AstNode> _stmt(AstNode s) {
    try {
      return _stmtInner(s);
    } on CompileError catch (e) {
      throw e.at(s.loc);
    }
  }

  List<AstNode> _stmtInner(AstNode s) {
    switch (s) {
      case BlockNode():
        _block(s);
      case IfNode():
        s.cond = _expr(s.cond);
        s.thenBody = _one(s.thenBody);
        if (s.elseBody != null) s.elseBody = _one(s.elseBody!);
      case WhileNode():
        s.cond = _expr(s.cond);
        s.body = _one(s.body);
      case ForRangeNode():
        s.startExpr = _expr(s.startExpr);
        s.endExpr = _expr(s.endExpr);
        if (s.stepExpr != null) s.stepExpr = _expr(s.stepExpr!);
        s.body = _one(s.body);
      case SwitchNode():
        s.expr = _expr(s.expr);
        s.body = _one(s.body);
      case VarDeclNode():
        return _decl(s);
      case ExprStmtNode():
        return _exprStmt(s);
      case TupleAssignNode():
        return _tupleAssign(s);
      case ReturnNode():
        if (s.expr != null) return _return(s, [s.expr!]);
      case TupleReturnNode():
        return _return(s, s.exprs);
      default:
        return [_expr(s)];
    }
    return [s];
  }

  List<AstNode> _decl(VarDeclNode d) {
    if (d.initExpr != null) d.initExpr = _expr(d.initExpr!);
    final from = d.initExpr;
    // The name in a case, which refers to a value of an interface
    if (from is AsInterfaceNode && !c._isInterface(d.typeName)) d.initExpr = _valueOf(from);
    if (!c._isOneInterface(d.typeName, d.isPtr) || d.isRefArray || d.isConst) return [d];
    final t = VarDeclNode(_tableType, false, '${d.name}$_tableMark')
      ..nested = d.nested
      ..loc = d.loc;
    f.scopes == null ? null : _besideInScope(f.scopes!, d, t);
    d.isRefDecl = true;
    final v = d.initExpr;
    if (v == null) return [d, t];
    t.initExpr = _tableOf(v);
    d.initExpr = _valueOf(v);
    return [d, t];
  }

  /// [t] is declared where [d] is.
  static bool _besideInScope(LocalScope s, VarDeclNode d, VarDeclNode t) {
    final i = s.decls.indexWhere((x) => identical(x, d));
    if (i >= 0) {
      s.decls.insert(i + 1, t);
      return true;
    }
    return s.children.any((x) => _besideInScope(x, d, t));
  }

  List<AstNode> _exprStmt(ExprStmtNode s) {
    final e = s.expr;
    if (e is BinaryOpNode && e.op == '=' && !e.isUnset && c._isOneInterface(_typeOrEmpty(e.left), false) &&
        c._kindOf(e.left) != _Kind.array) {
      final to = _expr(e.left), v = _expr(e.right);
      return _assign(to, v, s.loc ?? e.loc);
    }
    if (e is HeapFreeNode && c._isOneInterface(_typeOrEmpty(e.expr), false) && c._kindOf(e.expr) != _Kind.array) {
      e.expr = _expr(e.expr);
      // Its type's own destroy is in the table
      final t = _temp(_tableType, 'table');
      final table = _tableOf(e.expr);
      e
        ..own = _tableType
        ..table = t.name;
      return [_set(_var(t.name, s.loc), table, s.loc), s];
    }
    s.expr = _expr(e);
    return [s];
  }

  List<AstNode> _assign(AstNode to, AstNode v, String? loc) {
    final toTable = _tableOf(to);
    final table = _tableOf(v);
    final value = _valueOf(v);
    // What `s = s.next;` reads through s is read first
    var uses = false;
    if (to is VarAccessNode) {
      rewriteTree(table, (n) {
        if (n is VarAccessNode && (n.name == to.name || n.name == '${to.name}$_tableMark')) uses = true;
        return n;
      });
    }
    if (!uses || value is CallNode) return [_set(to, value, loc), _set(toTable, table, loc)];
    final t = _temp(_tableType, 'table');
    return [_set(_var(t.name, loc), table, loc), _set(to, value, loc), _set(toTable, _var(t.name, loc), loc)];
  }

  List<AstNode> _tupleAssign(TupleAssignNode s) {
    final results = _resultsOf(s.expr);
    final after = <AstNode>[];
    if (results.isNotEmpty) {
      final outs = <AstNode>[];
      for (final (i, type) in results) {
        final o = _temp(c._itemOf(type), 'out');
        outs.add(_var(o.name, s.loc));
        final t = s.targets[i];
        if (t.isWildcard) continue;
        after.add(_set(_var('${t.name}$_tableMark', s.loc),
            MemberAccessNode(_var(o.name, s.loc), '$_itemField$_tableMark')..loc = s.loc, s.loc));
      }
      _outs[s.expr as CallNode] = outs;
    }
    final before = <AstNode>[];
    for (final d in s.targetDecls) {
      if (!c._isOneInterface(d.typeName, d.isPtr)) continue;
      d.isRefDecl = true;
      final t = VarDeclNode(_tableType, false, '${d.name}$_tableMark')
        ..nested = true
        ..loc = s.loc;
      if (f.scopes != null) _besideInScope(f.scopes!, d, t);
      before.add(t);
    }
    s.expr = _expr(s.expr);
    // A result past the fourth stays on the stack, over a table kept there
    final call = s.expr;
    if (call is CallNode && c._interfaceSlots.containsKey(call.name) && !c._isSimpleTable(call.args.last)) {
      final t = _temp(_tableType, 'table');
      before.add(_set(_var(t.name, s.loc), call.args.last, s.loc));
      call.args.last = _var(t.name, s.loc);
    }
    return [...before, s, ...after];
  }

  List<AstNode> _return(AstNode s, List<AstNode> values) {
    final at = c._interfaceResults[f.name] ?? const <int>[];
    final before = <AstNode>[];
    for (var i = 0; i < values.length; i++) {
      if (!at.contains(i)) {
        values[i] = _expr(values[i]);
        continue;
      }
      final out = _var(_Interfaces._outOf(i), s.loc);
      final v = values[i];
      if (v is CallNode && _resultsOf(v).length == 1) {
        // The call puts the table where ours goes
        _outs[v] = [out];
        values[i] = _expr(v);
        continue;
      }
      var low = _expr(v);
      final table = _tableOf(low);
      if (_valueOf(low) is CallNode && c._hasEffects(table)) {
        final type = _typeOf(_valueOf(low));
        final d = _temp(type, 'value')..isRefDecl = true;
        before.add(_set(_var(d.name, s.loc), _valueOf(low), s.loc));
        low = _var(d.name, s.loc);
        c._asInterface.add(low);
      }
      before.add(_set(MemberAccessNode(out, '$_itemField$_tableMark')..loc = s.loc, table, s.loc));
      values[i] = _valueOf(low);
    }
    if (s is ReturnNode) s.expr = values.single;
    return [...before, s];
  }
}

extension _InterfaceCalls on Checker {
  bool _isCallByValue(CallNode n) =>
      _callValue(n) != null || !isMethodCall(n.name) && _isVariableInScope(n.name);

  /// Whether the address of a table can be loaded when the arguments of a call
  /// are in their registers.
  bool _isSimpleTable(AstNode t) =>
      t is VarAccessNode && !globals.contains(t.name) ||
      t is MemberAccessNode && t.expr is VarAccessNode && (t.expr as VarAccessNode).name.startsWith('iface~out');
}
