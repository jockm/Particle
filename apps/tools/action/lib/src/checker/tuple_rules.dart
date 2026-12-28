part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Several return values (guide 1.7; AT-723)
// ------------------------------------------------------------------------------
//
// `(a, b) = f();` is the only thing that takes more than one value: it has a
// target, or `_`, for each, and each target can hold its value.

extension _TupleRules on Checker {
  void _checkTupleAssign(TupleAssignNode s) {
    final e = s.expr;
    if (e is CallNode && chanOps[e] != null) return; // chan.create()
    final ret = e is CallNode ? _getExprType(e).$1 : null;
    if (ret is! List) {
      throw CompileError(e is CallNode
          ? '${_calledName(e)} returns ${ret == 'void' ? 'no value' : 'one value'}, and is given ${s.targets.length} targets'
          : 'only a call of a function that returns several values can be on the right of (a, b) = ...');
    }
    if (ret.length != s.targets.length) {
      throw CompileError('${_calledName(e as CallNode)} returns ${ret.length} values, and is given '
          "${s.targets.length} target${s.targets.length == 1 ? '' : 's'}; '_' takes a value that isn't needed");
    }
    for (var i = 0; i < ret.length; i++) {
      final target = s.targets[i];
      if (target.isWildcard) continue;
      final (type, isPtr) = ret[i] as TupleElemType;
      final name = target.name!;
      final shown = sourceName(name);
      if (constants.containsKey(name)) throw CompileError("'$shown' is a constant; it cannot be changed");
      _checkDefined(name);
      _checkWritable(VarAccessNode(name));
      final to = typeOf(name);
      if (openArrays.contains(name) || arrayDims.containsKey(name) || arrayLens.containsKey(name)) {
        throw CompileError("'$shown' is an array, and value ${i + 1} of ${_calledName(e as CallNode)} is "
            '${_valueWords(type, isPtr)}');
      }
      if (_canTake(cleanName(to.name), to.isPtr, type, isPtr)) continue;
      // An Err holds an error of any kind
      if (cleanName(to.name) == _errType && _isErrType(type, isPtr)) continue;
      throw CompileError('value ${i + 1} of ${_calledName(e as CallNode)} is ${_valueWords(type, isPtr)}, '
          "and '$shown' is ${_valueWords(cleanName(to.name), to.isPtr)}");
    }
  }

  /// A call of a function with several values, used as if it had one.
  void _rejectTupleValue(CallNode e) {
    final ret = _getExprType(e).$1;
    if (ret is! List) return;
    final names = [for (var i = 0; i < ret.length; i++) i < 2 ? 'ab'[i] : '_'].join(', ');
    throw CompileError('${_calledName(e)} returns ${ret.length} values, which only ($names) = ... takes');
  }

  /// `inline` functions have one value: their code has no place for more.
  void _checkInlineResult(FuncDeclNode f) {
    if (f.retType is List) {
      throw CompileError("an inline function returns one value, or none: '${sourceName(f.name)}' cannot return several")
          .at(f.loc ?? '');
    }
  }

  /// A target of type [to] can hold a value of type [from]: both numbers, or
  /// both the same.
  bool _canTake(String to, bool toPtr, String from, bool fromPtr) {
    final a = cleanName(to), b = cleanName(from);
    final sameName = a == b;
    bool named(String t) => t == 'string' || structs.containsKey(t) || fnTypes.containsKey(t);
    if (toPtr != fromPtr) return false;
    if (toPtr || named(a) || named(b)) return sameName;
    return const {'f32', 'f64'}.contains(a) == const {'f32', 'f64'}.contains(b) &&
        (sameName || !const {'f32', 'f64'}.contains(a));
  }

  String _valueWords(String type, bool isPtr) {
    final t = cleanName(type);
    if (t == 'string') return isPtr ? 'a heap string' : 'a string';
    final shown = sourceName(t);
    final article = RegExp('^[aeiAEIO]').hasMatch(shown) ? 'an' : 'a';
    return isPtr && !structs.containsKey(t) ? "a heap array of '$shown'" : "$article '$shown'";
  }

  String _calledName(CallNode e) =>
      "'${sourceName(isMethodCall(e.name) ? methodOfCall(e.name) : e.name).split(internalNameMark).first}'";
}
