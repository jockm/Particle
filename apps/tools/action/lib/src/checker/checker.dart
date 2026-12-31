part of '../compiler.dart';

// ------------------------------------------------------------------------------
// Checker: the meaning of a program
// ------------------------------------------------------------------------------
//
// The checker finds every error in a program before any code is generated:
// it lays out the user-defined types, evaluates the constants, records the
// signatures of the functions, classifies references and follows them, and
// then walks every function as code generation would (see check_walk.dart),
// recording the type of each expression. A code generator (CodeGen for
// Particle) extends it and only emits code for a program that has passed.

/// Type information recorded for a variable or parameter:
/// `(type name, is pointer, is reference)`.
class TypeInfo {
  /// Usually a type name; for tuple-typed declarations a list of
  /// [TupleElemType].
  final Object name;
  final bool isPtr;
  final bool isRef;

  /// `ref T a[N]` or `ref T a[]`: the elements are references to [name]
  /// values (one address each).
  final bool refElems;
  const TypeInfo(this.name, this.isPtr, [this.isRef = false, this.refElems = false]);
}

/// Layout of one field of a record type.
class FieldInfo {
  final int offset;
  final String type;
  final bool isPtr;

  /// `null`, an int dimension or a `List<int>` of dimensions.
  final Object? dim;

  /// `T name[]`: a reference to a heap array. A field with [isPtr] alone is
  /// `ref T name`.
  final bool isArrayRef;

  /// `ref T name[N]` or `ref T name[]`: the elements are references.
  final bool refElems;
  const FieldInfo(this.offset, this.type, this.isPtr, this.dim,
      {this.isArrayRef = false, this.refElems = false});
}

/// Layout of a record type: its fields (including promoted fields of
/// embedded types), total size and embedded types with their offsets.
class StructInfo {
  final Map<String, FieldInfo> fields;

  /// Size in bytes, padded to a multiple of [align].
  final int size;
  final List<(String, int)> embedded;

  /// Alignment in bytes: that of the most-aligned field.
  final int align;
  StructInfo(this.fields, this.size, this.embedded, [this.align = 1]);
}

/// Parameter signature: `(type, is pointer, is open array)`.
class ParamSig {
  final String? type;
  final bool isPtr;
  final bool isOpen;

  /// `ref T name[]`: an open array of references.
  final bool isRefArray;

  /// The dimensions of an open array (`T m[][]` is 2).
  final int openRank;
  const ParamSig(this.type, this.isPtr, this.isOpen, [this.isRefArray = false, this.openRank = 1]);

  /// The call slots the argument takes: an open array's address and one
  /// length per dimension; two for a 64-bit number, the low word first.
  int get slots => isOpen
      ? 1 + openRank
      : !isPtr && (type == 'u64' || type == 's64')
          ? 2
          : 1;
}

/// Function signature: return type (a name or a tuple list), whether it
/// returns a pointer, and the parameter signatures.
class FuncSig {
  final Object retType;
  final bool retPtr;
  final List<ParamSig> params;

  /// A C function (`extern`), and whether it takes `...` after [params].
  final bool isExtern;
  final bool isVariadic;

  /// Returns a heap array of references (`ref T[] f()`).
  final bool retRefArray;
  const FuncSig(this.retType, this.retPtr, this.params,
      {this.isExtern = false, this.isVariadic = false, this.retRefArray = false});
}

const _defaultField = FieldInfo(0, 'u32', false, null);

/// Thrown while laying out record types when a constant needs the size of a
/// type that has not been laid out yet; the type is retried on the next pass.
class _LayoutDeferred implements Exception {}
const _signedTypes = ['s8', 's16', 's32', 's64'];

/// Built-in memory access: name, argument count and result type. `peek8`,
/// `peek16` and `peek32` read a byte, halfword or word at an address (zero-
/// extended), `poke8`, `poke16` and `poke32` write one, and `callAddr` calls
/// the code at an address and gives what it returns in R1. The address is
/// any value computed at run time. A program that declares a function of the
/// same name uses that instead.
const Map<String, (int, String)> _memoryBuiltins = {
  'peek8': (1, 'u8'),
  'peek16': (1, 'u16'),
  'peek32': (1, 'u32'),
  'poke8': (2, 'void'),
  'poke16': (2, 'void'),
  'poke32': (2, 'void'),
  'callAddr': (1, 'u32'),
};

class Checker {
  /// The target the program is checked for: its pointer size, alignment
  /// rules, trap vectors and supported types.
  final Target target;

  Map<String, String> affineState = {};
  final Set<String> dynamicArrays = {};
  final Set<String> borrowedParams = {};
  Map<String, int> locals = {};
  final Set<String> globals = {};

  /// The globals declared `T name[]`: heap arrays, wherever in the program
  /// they are made (a function that only destroys one doesn't show it).
  final Set<String> globalArrays = {};
  Map<String, TypeInfo> types = {};
  final Map<String, StructInfo> structs = {};
  final Map<String, int> arrayLens = {};
  final Map<String, int> stringLens = {};
  final Map<String, List<int>> arrayDims = {};
  final Map<String, int> boundAddrs = {};
  final Set<String> volatiles = {};
  final Map<String, FuncSig> funcSignatures = {};

  /// The versions of each overloaded function, by the name it is declared
  /// with (see names.dart); the static functions of types; the functions,
  /// methods and fields declared `pub`; the program's types.
  final Map<String, List<String>> _overloads = {};
  final Set<String> _staticFuncs = {};
  final Set<String> _pubFuncs = {};
  final Set<String> _pubFields = {};
  final Map<String, TypeDefNode> _typeDefs = {};
  final Map<String, String> _callChoices = {};

  /// The prelude's functions the program does not use, which are not
  /// compiled (see [_findUnusedPrelude]).
  final Set<String> unusedPrelude = {};
  final Map<String, (List<String>, String)> fnTypes = {};
  String currentFuncName = '';
  (Object?, bool) currentFuncRet = (null, false);

  /// Trap handlers (`trap(N) name() { ... }`): they run only as traps.
  final Set<String> _trapHandlerNames = {};

  /// Of those, the ones for an `MBOX` (`mbox(N)`).
  final Set<String> _mboxHandlerNames = {};

  /// True while generating a task function.
  bool currentFuncIsTask = false;

  /// While lowering coroutine operations: the function being lowered, and
  /// the next resume point number.
  FuncDeclNode? _loweringFunc;
  int _nextStep = 1;

  /// Functions declared without a body (prototypes).
  final Set<String> _prototypeNames = {};
  final List<_FlowContext> flowStack = [];
  final Map<String, int> constants = {};

  /// The expression of the expression statement being checked: `unset()`
  /// and calls to functions that return nothing are allowed only there.
  AstNode? _statementExpr;

  /// The call whose values the tuple assignment being checked takes.
  AstNode? _severalValues;

  /// Warnings and information found while generating code, in order.
  final List<CompileNote> notes = [];

  /// Records a warning or information about the program, located at [at]
  /// when it has a location.
  void note(NoteSeverity severity, String message, [AstNode? at]) {
    final located = CompileError(message).at(at?.loc).message;
    // Deferred code is checked at each way out of its block: say it once
    if (notes.any((n) => n.severity == severity && n.message == located)) return;
    notes.add(CompileNote(severity, located));
  }

  /// Declared type of constant [name], or null when it is untyped (an enum
  /// member, a `-D` value) or not a constant.
  String? constTypeOf(String name) => _constTypes[name];

  /// Global `const` declarations and enum members not evaluated yet, keyed
  /// by name. They are evaluated on first use, so constants may refer to
  /// each other (and to `sizeof`) regardless of declaration order.
  final Map<String, AstNode> _pendingConsts = {};
  final Set<String> _constsInProgress = {};

  /// Declared type of each `const` (absent for enum members and `-D`
  /// values, which are untyped).
  final Map<String, String?> _constTypes = {};

  /// Exact value and type of each evaluated constant; [constants] holds
  /// the same values as 32-bit patterns.
  final Map<String, _ConstVal> _constExactValues = {};

  /// Constants defined on the command line with `-D`. They take precedence
  /// over a `const` of the same name in the source, which therefore acts as
  /// a default value.
  final Map<String, int> predefinedConstants;

  /// Names of all record types declared in the program, laid out or not.
  final Set<String> _declaredTypes = {};

  /// Record variables that are references, per function, and globally.
  final Map<String, Set<String>> _functionRefs = {};
  final Set<String> _globalRefs = {};
  final Map<String, FuncDeclNode> inlineFuncs = {};
  final List<(String, int)> inlineReturnStack = [];
  final Set<String> openArrays = {};

  Checker(this.target, {Map<String, int> predefinedConstants = const {}})
      : predefinedConstants = Map.of(predefinedConstants);

  /// The core whose image is built, for a program with a network (CSP
  /// layer 4, `--core`); [networkNeedsCore] when code is made, so a network
  /// without a core is an error; the cluster it must fit.
  int? networkCore;
  bool networkNeedsCore = false;

  /// `--process NAME`: build the image spawn starts for that process
  String? processImage;
  ClusterSize clusterSize = const ClusterSize();

  /// The program's global declarations and functions, in source order, and
  /// the handler bound to each trap number; set by [_prepare].
  List<VarDeclNode> _dataDecls = const [];
  List<FuncDeclNode> _funcDecls = const [];
  Map<int, String> _trapHandlers = const {};

  /// While checking a function: the number of enclosing loops and switches
  /// (for `break`), of those `continue` may name, and of inline functions
  /// being expanded.
  int _breakDepth = 0;
  int _flowDepth = 0;
  int _inlineDepth = 0;

  /// The program's global scope, which every function starts from (see
  /// scopes.dart); the names of the global constants and enum members,
  /// and of the globals at fixed addresses.
  _ScopeSnapshot? _globalScope;
  final Set<String> _globalConstNames = {};
  final Set<String> _globalBoundNames = {};

  /// The local constants of each enclosing block, innermost last, and the
  /// names of the parameters and local variables of the function (or
  /// inline function) being walked.
  final List<Map<String, _Hidden>> _constScopes = [];
  Set<String> _localVarNames = {};

  /// While an inline function's body is walked: the variables and
  /// constants of the functions it is expanded into, which it may not use.
  Set<String> _hiddenCallerNames = {};

  /// Variables that cannot be written: `main`'s command line.
  final Set<String> _readOnly = {};

  /// The string variables of this function without a size or brackets
  /// (`string s = CODES[i];`) that name a string that can't be changed.
  final Set<String> _namesConstant = {};

  /// The parameters (by index) each function writes through (see
  /// readonly.dart).
  final Map<String, Set<int>> _writtenParams = {};

  /// Floating-point constants (`const f64 PI = 3.14159;`): value and type.
  final Map<String, _FloatConst> _floatConsts = {};

  /// String constants (`const string NAME = "text";`) and their text, so
  /// that `.len` is a constant.
  final Map<String, String> _stringConsts = {};

  /// The open array parameters of the function being compiled that have
  /// more than one dimension, and how many; their lengths are in the locals
  /// `name__len` (the first), `name__len1`, ...
  final Map<String, int> openRanks = {};

  /// Constant tables (`const T name[N] = {...}`): globals that cannot be
  /// written.
  final Set<String> _readOnlyGlobals = {};

  /// The inline functions being expanded, innermost last.
  final Set<String> _inlineExpanding = {};

  /// The type of each expression checked, as `(type name, is pointer)`.
  /// An inline function's body is checked at every call; the last call
  /// checked is recorded.
  final Map<AstNode, (Object, bool)> exprTypes = Map.identity();

  /// Parts of the path being worked out that already have their value
  /// (order_rules.dart).
  final Set<AstNode> heldNodes = Set.identity();

  /// Checks [root] and throws the first error found. The program-level
  /// state (types, constants, signatures, the types of locals...) is left
  /// as checking left it.
  void check(ProgramNode root) {
    _prepareProgram(root);
    _checkProgramBody();
  }

  /// [_prepare], where an error in a template's text says which function it
  /// was found for.
  void _prepareProgram(ProgramNode root) {
    _program = root;
    try {
      _prepare(root);
    } on CompileError catch (e) {
      throw withTemplateNote(e, root, _atFunc);
    }
  }

  late ProgramNode _program;

  /// While the names are resolved, and references followed: in which function.
  FuncDeclNode? _atFunc;

  /// The methods made from generic types; and those that the program adds to
  /// such a type itself.
  final Set<String> _genericMethods = {};

  // Interfaces (interfaces.dart)
  final Map<String, _Interface> _interfaces = {};
  final Map<String, InterfaceTable> _tables = {};
  final Map<String, FuncDeclNode?> _funcByName = {};

  /// The word of a table that each method of an interface is in; the places of
  /// the interfaces among a function's results; the function types that return
  /// one; and the values of other types that are given to interfaces.
  final Map<String, int> _interfaceSlots = {};
  final Map<String, List<int>> _interfaceResults = {};
  final Set<String> _interfaceFnTypes = {};
  final Set<AstNode> _asInterface = Set.identity();

  /// What the switches on a kind of the function being resolved have for
  /// themselves (type_switch.dart).
  final List<VarDeclNode> _kindLocals = [];
  int _kindSerial = 0;

  /// The types that the aliases of the program name.
  final Map<String, String> _aliasTargets = {};

  /// The variables whose value a variable, field or result of an interface
  /// keeps: in which function, and what it does with it.
  final List<(String, VarAccessNode, AsInterfaceNode, String)> _keptAsInterface = [];

  /// How many arguments of a call come after the places for its errors.
  final Map<AstNode, int> _argsAfterErrors = Map.identity();
  bool _interfacesLowered = false;
  final Set<String> _ownMethods = {};

  /// A parameter of a function type. Only the compiler's own have an open
  /// string among them (`string[]`: err_types.dart).
  ParamSig _fnParam(String p) =>
      p == 'string[]' ? const ParamSig('string', true, true) : ParamSig(cleanName(p), false, false);

  /// The checks of the whole program: constants, types, signatures, trap
  /// handlers, globals, coroutine operations, prototypes and references.
  void _prepare(ProgramNode root) {
    // A network: checked, then taken out; building a core gives it a main
    lowerNetwork(root, clusterSize, core: networkCore, needCore: networkNeedsCore);
    if (processImage != null) lowerProcessImage(root, processImage!);
    // -D NAME also sets a constant NAME declared in a package (93)
    for (final d in root.decls) {
      final names = d is VarDeclNode && d.isConst
          ? [d.name]
          : d is EnumDeclNode
              ? d.members.map((m) => m.$1)
              : const <String>[];
      for (final n in names) {
        final v = predefinedConstants[baseName(n)];
        if (n != baseName(n) && v != null) predefinedConstants[n] = v;
      }
    }
    // Type constants, then the versions of overloaded functions (names.dart)
    _makeErrors(root);
    _makeInterfaces(root);
    _rewriteTypeConstants(root);
    final declaredFuncs = root.decls.whereType<FuncDeclNode>().toList();
    _nameOverloads(declaredFuncs);
    for (final f in declaredFuncs) {
      if (f.isPub) _pubFuncs.add(f.name);
      if (f.madeFor is GenericUse) {
        _genericMethods.add(f.name);
      } else if (root.madeNodes.isNotEmpty) {
        _ownMethods.add(f.name);
      }
    }
    for (final t in root.decls.whereType<TypeDefNode>()) {
      _typeDefs[t.name] = t;
      for (final f in t.fields) {
        if (f.isPub) _pubFields.add(methodFuncName(t.name, f.name));
      }
    }
    // Locals are block-scoped: give each its own name first
    resolveBlockScopes(root, {
      for (final d in root.decls)
        if (d is VarDeclNode && !d.isConst) d.name
    }, {
      ...predefinedConstants.keys,
      for (final d in root.decls)
        if (d is VarDeclNode && d.isConst) d.name
        else if (d is FuncDeclNode) d.name
        else if (d is EnumDeclNode) ...[d.name, ...d.members.map((m) => m.$1)],
      ..._overloads.keys,
    });
    // A const string named as a global's starting value (start_values.dart)
    _nameConstStrings(root);
    // Mode.IDLE and Mode.name(v) (enums.dart)
    _lowerEnums(root);
    // Channel ends: their method calls become channel operations (CSP layer 1)
    lowerChannels(root, hosted: target.isHosted);
    // Constants: -D definitions first, then the program's enum members and
    // global consts, evaluated lazily in any order.
    constants.addAll(predefinedConstants);
    for (final d in root.decls) {
      if (d is EnumDeclNode) {
        // Process Enum declarations into compile-time constants (zero memory allocated)
        AstNode next = IntLitNode(0);
        for (final (mName, mExpr) in d.members) {
          final valueExpr = mExpr ?? next;
          if (!predefinedConstants.containsKey(mName)) {
            _pendingConsts[mName] = valueExpr;
          }
          next = BinaryOpNode('+', VarAccessNode(mName), IntLitNode(1));
        }
      } else if (d is VarDeclNode && d.isConst && _isFloatName(d.typeName)) {
        _validateBackendType(d.typeName, "constant '${d.name}'");
        _defineFloatConst(d);
      } else if (d is VarDeclNode && d.isConst) {
        // Register global constants upfront (before verify evaluation)
        if (!predefinedConstants.containsKey(d.name)) {
          _pendingConsts[d.name] = d.initExpr ?? IntLitNode(0);
          _constTypes[d.name] = cleanName(d.typeName);
        } else {
          _typePredefinedConst(d.name, cleanName(d.typeName));
        }
      }
    }

    // Function types first: a record's field may have one
    for (final d in root.decls) {
      try {
        if (d is FnTypeNode) {
          fnTypes[d.name] = (d.paramTypes, d.retType);
        }
      } on CompileError catch (e) {
        throw e.at(d.loc);
      }
    }

    final typeDefs = root.decls.whereType<TypeDefNode>().toList();
    _declaredTypes.addAll(typeDefs.map((t) => t.name));
    for (final d in root.decls) {
      if (d is! FnTypeNode) continue;
      try {
        for (final p in d.paramTypes) {
          _validateBackendType(p, "function type '${d.name}'");
        }
        _validateBackendType(d.retType, "function type '${d.name}'");
      } on CompileError catch (e) {
        throw e.at(d.loc);
      }
    }
    _layoutStructs(typeDefs);
    _makeEnumNames(root);
    _makeStartCode(root);
    _enumDecls.addAll({for (final d in root.decls) if (d is EnumDeclNode) d.name: d});
    _dataDecls = root.decls.whereType<VarDeclNode>().toList();
    _readOnlyGlobals.addAll([for (final d in _dataDecls) if (d.isReadOnly) d.name]);
    for (final d in _dataDecls) {
      final init = d.initExpr;
      if (d.isReadOnly && cleanName(d.typeName) == 'string' && init is StringLitNode) {
        _stringConsts[d.name] = init.val;
      }
    }
    final rawFuncDecls = root.decls.whereType<FuncDeclNode>().toList();
    for (final f in rawFuncDecls) {
      if (!f.isLazy) _checkSignatureTypes(f);
      funcSignatures[f.name] = FuncSig(
          cleanType(f.retType),
          f.retPtr,
          [
            for (final p in f.params)
              ParamSig(cleanName(p.type), p.isPtr, p.isOpenArr, p.isRefArray, p.openRank)
          ],
          isExtern: f.isExtern,
          isVariadic: f.isVariadic,
          retRefArray: f.retRefArray);
    }
    _checkTargetDecls(rawFuncDecls);
    for (final f in rawFuncDecls) {
      if (!f.isInline) continue;
      for (final p in f.params) {
        if (p.openRank > 1) {
          throw CompileError("inline function '${f.name}': an open array parameter of an inline "
                  "function has one dimension; '${p.name}' has ${p.openRank}")
              .at(p.loc ?? f.loc);
        }
      }
    }
    // A field and a method of one name would make t.f(x) ambiguous. And
    // .len and .capacity are an array's and a string's: a field of either
    // name would be hidden by them (t.len read as 0)
    for (final td in typeDefs) {
      for (final f in td.fields) {
        if (f.name == 'len' || f.name == 'capacity') {
          throw CompileError("type '${td.name}': a field can't be named '${f.name}', which is an "
                  "array's and a string's (.${f.name}); give it another name")
              .at(f.loc ?? td.loc);
        }
        if (funcSignatures.containsKey(methodFuncName(td.name, f.name))) {
          throw CompileError("type '${td.name}' has both a field and a method named '${f.name}'")
              .at(f.loc ?? td.loc);
        }
      }
    }
    _funcDecls = rawFuncDecls;
    final funcDecls = rawFuncDecls;
    final dataDecls = _dataDecls;

    _trapHandlers = _collectTrapHandlers(funcDecls);

    // Register global types and dims (constants may take their sizes)
    for (final d in dataDecls) {
      try {
        if (d.isConst && d.isFast) {
          throw CompileError("constant '${d.name}' cannot be 'fast': it has no storage");
        }
        if (d.isConst) continue;
        _resolveVarDecl(d);
        _validateBackendType(d.typeName, "global variable '${d.name}'");
        if (d.isRefArray) _checkRefArrayElem(d.name, d.typeName, d.loc);
        if (d.isFast) _checkFast(d);
        if (d.isVolatile || d.boundAddr != null) {
          volatiles.add(d.name);
        }
        types[d.name] = TypeInfo(d.typeName, d.isPtr, false, d.isRefArray);
        var dims = d.arrayDims;
        if ((dims == null || dims.isEmpty) && d.arrayDim != null && d.arrayDim != 0) {
          dims = [d.arrayDim!];
        }
        if (dims != null && dims.isNotEmpty) {
          arrayDims[d.name] = dims;
          arrayLens[d.name] = dims[0];
        }
        if (d.boundAddr != null) {
          boundAddrs[d.name] = d.boundAddr!;
        } else {
          globals.add(d.name);
          if (d.isPtr && !d.isRefDecl) globalArrays.add(d.name);
        }
      } on CompileError catch (e) {
        throw e.at(d.loc);
      }
    }

    // Evaluate every enum member and global constant (zero memory
    // allocated); this reports errors in constants nothing refers to.
    for (final name in List.of(_pendingConsts.keys)) {
      _constValue(name);
    }
    _checkEnumTypes(root);

    // Evaluate top-level verify assertions
    for (final d in root.decls) {
      if (d is VerifyNode) {
        final res = _evalConstExpr(d.cond);
        if (res == 0) {
          final tok = d.token;
          final loc = tok != null ? tok.loc : 'verify';
          throw CompileError("$loc: Compile-time verification failed: '${d.msg}'");
        }
      }
    }

    // Calls of static functions and of overloaded functions name the
    // function they call (see names.dart)
    _checkOwnDestroys(root);
    if (_hasKinds) {
      for (final d in root.decls) {
        if (d is TypeAliasNode) _aliasTargets[d.name] = d.target;
      }
    }
    _resolveNames(root, funcDecls);
    _checkGivenBack(funcDecls);
    if (_errKinds.isNotEmpty) _lowerErrors(funcDecls);
    if (_interfaces.isNotEmpty) _lowerInterfaces(root, funcDecls);
    _checkPackageFuncs(root, funcDecls);
    _findUnusedPrelude(root, funcDecls);
    _findWrittenParams(rawFuncDecls);

    // Coroutine operations become statements (see coroutines.dart)
    _prototypeNames
      ..clear()
      ..addAll([for (final f in funcDecls) if (f.body == null && !f.isInline) f.name]);
    _lowerCoroutineOps(funcDecls);
    _checkPrototypes(funcDecls);

    // Deferred code (see defer_rules.dart)
    _checkDefers(funcDecls);
    // Decide which record variables are references (see references.dart)
    final savedTypes = Map<String, TypeInfo>.of(types);
    _classifyReferences(funcDecls, dataDecls);
    if (_keptAsInterface.isNotEmpty) _checkKeptAsInterface(funcDecls);
    types = savedTypes;
    // Follow references through every path (see ownership.dart)
    _checkReferenceFlow(funcDecls);
    for (final g in _globalRefs) {
      final t = types[g]!;
      types[g] = TypeInfo(t.name, t.isPtr, true);
    }


    // Inline functions are expanded where they are called, wherever they
    // are declared
    for (final f in funcDecls) {
      _atFunc = f;
      if (!f.isInline) continue;
      _checkInlineResult(f);
      inlineFuncs[f.name] = f;
    }

    // The global scope every function starts from
    for (final d in root.decls) {
      if (d is EnumDeclNode) {
        _globalConstNames.addAll([for (final (m, _) in d.members) m]);
      } else if (d is VarDeclNode && d.isConst) {
        _globalConstNames.add(d.name);
      }
    }
    _globalBoundNames.addAll(boundAddrs.keys);
    _globalScope = _ScopeSnapshot(this);
  }

  /// Checks every function (see check_walk.dart) and then the initial
  /// values of the globals.
  void _checkProgramBody() {
    FuncDeclNode? at;
    try {
      for (final f in _funcDecls) {
        at = f;
        if (f.body != null) _checkEndsWithReturn(f);
      }
      for (final f in _funcDecls) {
        at = f;
        if (!f.isInline && f.body != null) _checkFunc(f);
      }
      // An inline function on its own too, as nothing may call it. (After its
      // callers: a name of theirs in it has an error that says so.)
      for (final f in _funcDecls) {
        at = f;
        if (f.isInline && f.body != null) _checkFunc(f);
      }
      at = null;
      _checkGlobalData(_dataDecls);
    } on CompileError catch (e) {
      throw withTemplateNote(e, _program, at);
    }
  }

  /// `Err` and the kinds of errors, when the program has any (err_types.dart),
  /// and each function that returns errors: the types it returns.
  final Set<String> _errKinds = {};
  final Map<String, _ErrResults> _errResults = {};
  final Set<String> _errFnTypes = {};

  /// Whether the program has start code ([_makeStartCode]); whether what is
  /// built is a dynamic library, which has an end too; and the function that
  /// calls the start, when no startup code of the compiler's does.
  bool _hasStartCode = false;
  bool get makesLibrary => false;
  bool get makesModule => false;

  /// The packages' `init` and `teardown` functions, and where the one being
  /// looked at calls what it calls (start_values.dart).
  final List<FuncDeclNode> _runForPackages = [];
  final Map<String, String?> _callLocs = {};

  /// The functions with a body.
  late final Set<String> _definedFuncs = {for (final f in _funcDecls) if (f.body != null) f.name};

  /// The function each method call runs (names.dart).
  final Map<CallNode, String> _methodCallees = Map.identity();
  String? get startCodeCaller => null;

  /// The program's enums; those whose `name(v)` is used; each function's
  /// variables with the enums they are declared as; and the switches looked
  /// at (enums.dart).
  final Map<String, EnumDeclNode> _enumDecls = {};
  final Set<String> _namedEnums = {};
  final Map<String?, Map<String, String?>> _enumVars = {};
  final Set<SwitchNode> _enumSwitches = Set.identity();

  /// Type information for [name], or [def] when it is unknown.
  TypeInfo typeOf(String? name, [TypeInfo def = const TypeInfo('u32', false)]) =>
      types[name] ?? def;

  /// Field layout of [member] in record [sName], or the default
  /// `(0, 'u32', false, null)` when either is unknown.
  FieldInfo fieldOf(String sName, String member) =>
      structs[sName]?.fields[member] ?? _defaultField;

  /// Size of record [sName], or 4 if it is unknown.
  int structSize(String sName) => structs[sName]?.size ?? 4;

  /// Strips legacy `struct ` / `type ` prefixes from a type name. Tuple
  /// types (lists) are cleaned element by element.
  Object cleanType(Object? t) {
    if (t == null) return '';
    if (t is List) {
      return [
        for (final item in t)
          if (item is TupleElemType)
            (cleanType(item.$1) as String, item.$2)
          else
            cleanType(item)
      ];
    }
    final s = t as String;
    if (s.isEmpty) return '';
    return s.replaceAll('struct ', '').replaceAll('type ', '').trim();
  }

  /// [cleanType] for a type known to be a plain name; tuple types become ''.
  String cleanName(Object? t) {
    final c = cleanType(t);
    return c is String ? c : '';
  }

  /// `fast` is for a global holding one value: a number, bool, function
  /// value or reference.
  void _checkFast(VarDeclNode d) {
    final what = "'${d.name}'";
    if (d.boundAddr != null) {
      throw CompileError("$what has an address (@); 'fast' chooses its address itself");
    }
    final dims = d.arrayDims ?? (d.arrayDim != null ? [d.arrayDim!] : const <int>[]);
    final clean = cleanName(d.typeName);
    String? kind;
    if (d.typeName is List) {
      kind = 'a tuple';
    } else if (dims.isNotEmpty || d.isRefArray) {
      kind = 'an array';
    } else if (clean == 'string') {
      kind = 'a string';
    } else if (structs.containsKey(clean) && !d.isPtr && !d.isRefDecl) {
      kind = "a '$clean' record";
    }
    if (kind != null) {
      throw CompileError("$what is $kind; 'fast' applies only to single values "
          '(numbers, bool, function values and references)');
    }
  }

  static const _builtinTypeNames = {
    'u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'bool', 'string', 'f32', 'f64', 'void',
    'string[]', // (_fnParam)
  };

  /// The types of [f]'s result and parameters exist, and the target has them.
  void _checkSignatureTypes(FuncDeclNode f) {
    try {
      _validateBackendType(f.retType, "return type of function '${_displayFuncName(f)}'");
    } on CompileError catch (e) {
      throw e.at(f.loc);
    }
    for (final p in f.params) {
      try {
        _validateBackendType(
            p.type,
            p.name == 'this'
                ? "method '${f.name}'"
                : "parameter '${p.name}' of function '${_displayFuncName(f)}'");
      } on CompileError catch (e) {
        throw e.at(p.loc ?? f.loc);
      }
    }
  }

  void _validateBackendType(Object tName, [String context = '']) {
    if (tName is List) {
      for (final sub in tName) {
        _validateBackendType((sub as TupleElemType).$1, context);
      }
      return;
    }
    final clean = cleanName(tName);
    if (clean.isNotEmpty &&
        !_builtinTypeNames.contains(clean) &&
        !_declaredTypes.contains(clean) &&
        !fnTypes.containsKey(clean)) {
      final ctxStr = context.isNotEmpty ? ' (in $context)' : '';
      _notAGeneric(clean, ctxStr);
      throw CompileError("type '$clean' is not declared; declare it with 'type $clean { ... }', "
          'or import the file that does$ctxStr');
    }
    if ((clean == 'f32' || clean == 'f64') && !target.supportsType(clean)) {
      final ctxStr = context.isNotEmpty ? ' in $context' : '';
      throw CompileError("floating-point type '$clean' is not supported by target backend "
          "'${target.name}' yet; it is available with the LLVM compiler$ctxStr");
    }
    if (clean == 'u64' || clean == 's64') {
      if (!target.supportsType(clean)) {
        final targetName = target.name;
        final ctxStr = context.isNotEmpty ? ' in $context' : '';
        throw CompileError(
            "64-bit integer type '$clean' is not supported by target backend '$targetName'$ctxStr");
      }
    }
  }

  (String?, int) _resolveMethod(String structName, String methodName) {
    final direct = methodFuncName(structName, methodName);
    if (funcSignatures.containsKey(direct)) {
      return (direct, 0);
    }
    final sInfo = structs[structName];
    for (final (embedType, embedOffset) in sInfo?.embedded ?? <(String, int)>[]) {
      final (subFunc, subOff) = _resolveMethod(embedType, methodName);
      if (subFunc != null) {
        return (subFunc, embedOffset + subOff);
      }
    }
    for (final part in _interfaces[structName]?.parts ?? const <String>[]) {
      final own = methodFuncName(part, methodName);
      if (funcSignatures.containsKey(own)) return (own, 0);
    }
    // A kind of error has the methods of an Err
    if (structName != _errType && _errKinds.contains(structName)) return _resolveMethod(_errType, methodName);
    return (null, 0);
  }

  /// Lays out every record type, resolving them in dependency order.
  void _layoutStructs(List<TypeDefNode> structDefs) {
    var remaining = List<TypeDefNode>.of(structDefs);
    final maxIters = remaining.length + 1;
    for (var iter = 0; iter < maxIters; iter++) {
      var progress = false;
      final nextRemaining = <TypeDefNode>[];
      for (final d in remaining) {
        var canResolve = true;
        try {
          for (final f in d.fields) {
            try {
              f.dim = _evalDims(f.dimExprs, "field '${f.name}' of type '${d.name}'");
            } on CompileError catch (e) {
              throw e.at(f.loc ?? d.loc);
            }
          }
        } on _LayoutDeferred {
          canResolve = false;
        }
        for (final f in d.fields) {
          if (!canResolve) break;
          final fType = cleanName(f.type);
          try {
            _validateBackendType(fType, "field '${f.name}' of type '${d.name}'");
          } on CompileError catch (e) {
            throw e.at(f.loc ?? d.loc);
          }
          if (f.isRefArray && fType != 'string' && !_declaredTypes.contains(fType)) {
            throw CompileError(
                    "field '${f.name}' of type '${d.name}': an array of references needs a user-defined type or 'string', not '$fType'")
                .at(f.loc);
          }
          if (f.isPtr && !f.isArrayRef && !_declaredTypes.contains(fType)) {
            throw CompileError(
                    "field '${f.name}' of type '${d.name}': 'ref' needs a user-defined type, not '$fType'")
                .at(f.loc);
          }
          if (!f.isPtr &&
              !f.isRefArray &&
              !fnTypes.containsKey(fType) &&
              !['u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'f32', 'f64', 'bool', 'string', 'void']
                  .contains(fType)) {
            if (!structs.containsKey(fType)) {
              canResolve = false;
              break;
            }
          }
        }
        if (canResolve) {
          // Each field is placed at a multiple of its alignment (from the
          // backend); the record aligns to its most-aligned field
          var offset = 0;
          var recordAlign = 1;
          int alignUp(int v, int a) => (v + a - 1) ~/ a * a;
          final fields = <String, FieldInfo>{};
          final embeddedList = <(String, int)>[];
          for (final f in d.fields) {
            final fType = cleanName(f.type);
            final fPtr = f.isPtr;
            final fName = f.name;
            final fDim = f.dim;
            if (f.isEmbedded) {
              final embedSz = structs[fType]!.size;
              final embedAlign = structs[fType]!.align;
              if (embedAlign > recordAlign) recordAlign = embedAlign;
              offset = alignUp(offset, embedAlign);
              final embedBaseOff = offset;
              embeddedList.add((fType, embedBaseOff));
              // The part as a whole goes by its type's name, without its
              // package: `this.Part` in the package and outside
              fields[fName.substring(fName.lastIndexOf('.') + 1)] = FieldInfo(embedBaseOff, fType, false, null);
              for (final sub in structs[fType]!.fields.entries) {
                if (sub.key.contains('~') && !sub.key.endsWith(_tableMark)) continue;
                final sv = sub.value;
                fields.putIfAbsent(
                    sub.key,
                    () => FieldInfo(embedBaseOff + sv.offset, sv.type, sv.isPtr, sv.dim,
                        isArrayRef: sv.isArrayRef, refElems: sv.refElems));
              }
              offset += embedSz;
              continue;
            }
            if (fType == 'string' && fDim == null && !fPtr && !f.isArrayRef && !f.isRefArray) {
              // One byte, and `p.s = "text"` would write an address there
              throw CompileError("string field '${sourceName(fName)}' of '${sourceName(d.name)}' needs a size, "
                      "for example 'string ${sourceName(fName)}[32];'; for a heap string use "
                      "'string ${sourceName(fName)}[];'")
                  .at(f.loc ?? d.loc);
            }
            int elemSz;
            if (fPtr || f.isRefArray) {
              // An interface in an array: the value and its table
              elemSz = target.pointerSize * (f.isRefArray && !fPtr && _isInterface(fType) ? 2 : 1);
            } else if (fType == 'u32' || fType == 's32') {
              elemSz = 4;
            } else if (fType == 'u64' || fType == 's64' || fType == 'f64') {
              elemSz = 8;
            } else if (fnTypes.containsKey(fType)) {
              elemSz = target.pointerSize;
            } else if (fType == 'u16' || fType == 's16') {
              elemSz = 2;
            } else if (structs.containsKey(fType)) {
              elemSz = structs[fType]!.size;
            } else if (['u8', 's8', 'bool', 'string'].contains(fType)) {
              elemSz = 1;
            } else {
              elemSz = 4;
            }
            int fSize;
            if (fDim is List<int>) {
              var totalElems = 1;
              for (final dm in fDim) {
                totalElems *= dm;
              }
              fSize = elemSz * totalElems;
            } else if (fDim is int) {
              fSize = elemSz * fDim;
            } else {
              fSize = elemSz;
            }
            final fAlign = structs.containsKey(fType) && !fPtr && !f.isRefArray
                ? structs[fType]!.align
                : target.alignOf(math.min(elemSz, fPtr || f.isRefArray ? target.pointerSize : 8));
            if (fAlign > recordAlign) recordAlign = fAlign;
            offset = alignUp(offset, fAlign);
            // A field of an interface is where the table says, and its
            // companion after it (interfaces.dart)
            if (d.methods != null) offset = fName.endsWith(_tableMark) ? target.pointerSize : 0;
            fields[fName] =
                FieldInfo(offset, fType, fPtr, fDim, isArrayRef: f.isArrayRef, refElems: f.isRefArray);
            offset += fSize;
          }
          // Every error has the size of an Err, and a kind's fields are whole
          // words (err_types.dart)
          if (d.isError) {
            recordAlign = math.max(recordAlign, 4);
            if (_errKinds.contains(d.name)) offset = target.pointerSize + _errBytes;
          }
          structs[d.name] =
              StructInfo(fields, alignUp(offset, recordAlign), embeddedList, recordAlign);
          progress = true;
        } else {
          nextRemaining.add(d);
        }
      }
      remaining = nextRemaining;
      if (remaining.isEmpty || !progress) break;
    }

    if (remaining.isNotEmpty) {
      // A field of a type that is not declared, or types that contain
      // each other
      const builtin = ['u8', 's8', 'u16', 's16', 'u32', 's32', 'u64', 's64', 'f32', 'f64', 'bool', 'string', 'void'];
      for (final d in remaining) {
        for (final f in d.fields) {
          final fType = cleanName(f.type);
          if (f.isPtr || builtin.contains(fType) || _declaredTypes.contains(fType)) continue;
          throw CompileError("type '${d.name}': '$fType' is not a declared type").at(f.loc ?? d.loc);
        }
      }
      final unresolved = remaining.map((d) => "'${d.name}'").join(', ');
      throw CompileError(
              'types $unresolved contain each other; a field that refers to another record must be a reference (ref)')
          .at(remaining.first.loc);
    }
  }

  /// Every prototype must be either defined in the Action sources or marked
  /// `asm` (a routine supplied by an .asm file), but not both. The coroutine
  /// operations of protokernel.act are generated by the compiler.
  void _checkPrototypes(List<FuncDeclNode> funcs) {
    final defined = {for (final f in funcs) if (f.body != null) f.name};
    final asmNames = {for (final f in funcs) if (f.isAsm || f.isExtern) f.name};
    for (final f in funcs) {
      if (f.body != null || f.isInline || f.ofInterface) continue;
      if (f.isExtern) {
        if (defined.contains(f.name)) {
          throw CompileError(
              "'${f.name}' is declared 'extern' (a C function) but is also defined in Action").at(f.loc);
        }
        continue;
      }
      if (f.isAsm) {
        if (defined.contains(f.name)) {
          throw CompileError(
              "'${_displayName(f)}' is declared 'asm' but is also defined in Action").at(f.loc);
        }
        continue;
      }
      if (_coroutineOps.containsKey(baseName(f.name))) continue;
      // A function of a library imported dynamic is defined in the library
      // (its interface gives only prototypes)
      if (_inDynamicLibrary(f.name)) continue;
      if (!defined.contains(f.name) && !asmNames.contains(f.name)) {
        throw CompileError(
            "'${_displayName(f)}' is declared but never defined; if it is written in assembly, declare it 'asm'").at(f.loc);
      }
    }
  }

  /// Whether function [name] belongs to a library the program imports
  /// dynamic (the Particle code generator knows; see CodeGen).
  bool _inDynamicLibrary(String name) => false;

  /// Declarations that only one kind of target has: `extern` C functions
  /// (LLVM), and assembly routines and trap handlers (Particle).
  void _checkTargetDecls(List<FuncDeclNode> funcs) {
    for (final f in funcs) {
      // The compiler's own (osCall) is no one's declaration
      if (f.isBuiltin) continue;
      CompileError? err;
      if (f.isVariadic && !f.isExtern) {
        err = CompileError("'${f.name}': only a C function declared 'extern' can take '...'");
      } else if (f.isExtern && !target.isHosted) {
        err = CompileError(
            "'${f.name}' is declared 'extern', a C function; C functions need the LLVM compiler (action_llvm)");
      } else if (f.isAsm && target.isHosted) {
        err = CompileError(
            "'${_displayName(f)}' is declared 'asm', a routine in Particle assembly, which the LLVM compiler cannot use; declare a C function with 'extern' instead");
      } else if (f.trapExpr != null && target.isHosted) {
        err = CompileError(
            "'${f.name}' is ${f.handlerKind}; trap handlers are Particle hardware, which the LLVM compiler does not have");
      }
      if (err != null) throw err.at(f.loc);
      for (final p in f.params) {
        if (p.isRefArray) _checkRefArrayElem(p.name, p.type, p.loc ?? f.loc);
      }
      if (f.name == 'main' && f.body != null) _checkMainSignature(f);
      if (f.isExtern && f.params.any((p) => p.isOpenArr)) {
        final p = f.params.firstWhere((p) => p.isOpenArr);
        throw CompileError(
                "'${f.name}': parameter '${p.name}' is an open array, which a C function cannot take")
            .at(p.loc ?? f.loc);
      }
    }
  }

  /// The elements of an array of references are references to a
  /// user-defined type or to strings.
  void _checkRefArrayElem(String name, Object type, String? loc) {
    final t = cleanName(type);
    if (t == 'string' || _declaredTypes.contains(t)) return;
    throw CompileError(
            "'$name': an array of references needs a user-defined type or 'string', not '$t'")
        .at(loc);
  }

  /// `main` takes nothing, or the command line: `ref string args[]`.
  void _checkMainSignature(FuncDeclNode f) {
    final ps = f.params;
    final ok = ps.isEmpty ||
        (ps.length == 1 && ps[0].isRefArray && ps[0].isOpenArr && cleanName(ps[0].type) == 'string');
    if (!ok) {
      throw CompileError(
              "'main' takes no parameters, or the command line as 'ref string args[]'")
          .at(f.loc);
    }
  }

  /// A function's name as written in the source (`Type.method` for methods).
  String _displayName(FuncDeclNode f) {
    if (f.params.isNotEmpty && f.params.first.name == 'this') {
      final t = '${f.params.first.type}';
      if (f.name.startsWith('$t.')) return f.name;
    }
    return f.name;
  }

  /// Checks the handlers (`trap(N) name() { ... }`, `mbox(N) name(...) { ... }`) in [funcs] and returns the handler's
  /// name for each bound trap number.
  Map<int, String> _collectTrapHandlers(List<FuncDeclNode> funcs) {
    final handlers = <int, String>{};
    for (final f in funcs) {
      final e = f.trapExpr;
      if (e == null) continue;
      int n;
      try {
        n = _evalConstExpr(e);
      } on NotConstantError {
        throw CompileError("'${f.name}': the trap number must be a constant").at(f.loc);
      }
      if (n < 0 || n >= target.vectorCount) {
        throw CompileError(
            "'${f.name}': trap $n is out of range (0-${target.vectorCount - 1})").at(f.loc);
      }
      if (n == 0) {
        throw CompileError(
            "'${f.name}': binding trap 0 (reset) is not supported yet; vector 0 runs the startup code").at(f.loc);
      }
      if (f.isMbox && n >= 14) {
        throw CompileError("'${f.name}': vector $n is a fault's, which an mbox handler cannot "
            'return from; use a trap handler for it, and another vector here').at(f.loc);
      }
      final other = handlers[n];
      if (other != null) {
        throw CompileError("trap $n is bound to both '$other' and '${f.name}'").at(f.loc);
      }
      handlers[n] = f.name;
      _trapHandlerNames.add(f.name);
      if (f.isMbox) _mboxHandlerNames.add(f.name);
    }
    return handlers;
  }

  /// True when local [d]'s declaration clears its storage first: it is in
  /// an inner block (whose words another block may have used, or an earlier
  /// pass of a loop) and its value does not set all of it.
  bool _declClearsFirst(VarDeclNode d) {
    if (!d.nested) return false;
    if (d.initExpr == null) return true;
    if (d.isPtr) return false;
    if (d.dimExprs.isNotEmpty || d.typeName == 'string') return true;
    return structs.containsKey(cleanName(d.typeName)) && !(types[d.name]?.isRef ?? false);
  }

  // ------------------------------------------------------- missing return

  /// A function that returns a value must not run off the end of its body
  /// (Go's rule): its last statement must be a terminating one.
  void _checkEndsWithReturn(FuncDeclNode f) {
    if (f.isTask) return;
    final ret = cleanType(f.retType);
    if (ret is String && ret == 'void') return;
    if (_terminates(f.body!)) return;
    throw CompileError("missing return at the end of ${_shownFunc(f.name)}: a function that "
            'returns a value must end with a return, or with an if/else, a switch with a default, '
            'or an endless while loop whose every path returns (or with inline assembly that '
            'leaves the result in R1)')
        .at(f.body!.endLoc ?? f.loc);
  }

  /// How messages name function [name]: `'f'`, or for one made from a
  /// lambda, `lambda 'cmp'` or `lambda at main.act:12:9`.
  String _shownFunc(String name) {
    for (final f in _funcDecls) {
      if (f.name == name) return f.lambdaShown ?? "'${_displayFuncName(f)}'";
    }
    return "'$name'";
  }

  String _displayFuncName(FuncDeclNode f) {
    if (f.params.isNotEmpty && f.params.first.name == 'this') {
      final t = cleanName(f.params.first.type);
      if (f.name.startsWith('$t.')) return f.name;
    }
    return f.name;
  }

  /// True when control cannot run past the end of [s]: a return, `trap(0)`
  /// (reset), inline assembly (which sets the result), a block ending in one, an if/else whose branches both end in
  /// one, a switch with a default whose every case ends in one, or a while
  /// loop with a constant true condition that no break leaves.
  bool _terminates(AstNode? s) {
    if (s == null) return false;
    if (s is ReturnNode || s is TupleReturnNode) return true;
    // Inline assembly at the end leaves the result in R1 itself
    if (s is AsmNode) return true;
    if (s is TrapNode) return s.trapNum == 0;
    if (s is ExprStmtNode) return _terminates(s.expr);
    if (s is CallNode) {
      if (s.name != 'trap' || s.args.length != 1 || funcSignatures.containsKey('trap')) return false;
      final c = _tryConst(s.args[0]);
      return c != null && c.value == BigInt.zero;
    }
    if (s is BlockNode) {
      final stmts = s.stmts.where((x) => !(x is BlockNode && x.stmts.isEmpty)).toList();
      return stmts.isNotEmpty && _terminates(stmts.last);
    }
    if (s is IfNode) {
      return s.elseBody != null && _terminates(s.thenBody) && _terminates(s.elseBody);
    }
    if (s is WhileNode) {
      final c = _tryConst(s.cond);
      return c != null && c.value != BigInt.zero && !_hasBreak(s.body, inLoop: false);
    }
    if (s is SwitchNode) {
      final body = s.body;
      if (body is! BlockNode) return false;
      var hasDefault = false;
      final cases = <List<AstNode>>[];
      var afterLabel = false;
      for (final x in body.stmts) {
        if (x is CaseLabelNode || x is DefaultLabelNode) {
          if (x is DefaultLabelNode) hasDefault = true;
          if (!afterLabel) cases.add([]);
          afterLabel = true;
          continue;
        }
        afterLabel = false;
        if (cases.isEmpty) cases.add([]);
        cases.last.add(x);
      }
      if (!hasDefault || cases.isEmpty) return false;
      for (var i = 0; i < cases.length; i++) {
        final c = cases[i];
        if (c.any((x) => _hasBreak(x, inLoop: false))) return false;
        final last = c.isEmpty ? null : c.last;
        // continue falls through into the next case
        if (last is ContinueNode && i + 1 < cases.length) continue;
        if (!_terminates(BlockNode(c))) return false;
      }
      return true;
    }
    return false;
  }

  /// True when [s] has a `break` that leaves the loop or switch around it
  /// (not one inside a nested loop or switch).
  bool _hasBreak(AstNode? s, {required bool inLoop}) {
    if (s == null) return false;
    if (s is BreakNode) return !inLoop;
    if (s is BlockNode) return s.stmts.any((x) => _hasBreak(x, inLoop: inLoop));
    if (s is IfNode) {
      return _hasBreak(s.thenBody, inLoop: inLoop) || _hasBreak(s.elseBody, inLoop: inLoop);
    }
    if (s is WhileNode || s is ForRangeNode || s is SwitchNode) return false;
    return false;
  }

  void _collectLocalDecls(AstNode? node, List<VarDeclNode> decls) {
    if (node == null) return;
    if (node is BlockNode) {
      for (final s in node.stmts) {
        _collectLocalDecls(s, decls);
      }
    } else if (node is IfNode) {
      _collectLocalDecls(node.thenBody, decls);
      if (node.elseBody != null) {
        _collectLocalDecls(node.elseBody, decls);
      }
    } else if (node is WhileNode) {
      _collectLocalDecls(node.body, decls);
    } else if (node is ForRangeNode) {
      decls.add(node.loopVar);
      decls.add(node.loopEnd);
      if (node.stepInLocal) decls.add(node.loopStep);
      _collectLocalDecls(node.body, decls);
    } else if (node is ForEachNode) {
      if (node.key != null) decls.add(node.key!);
      decls.add(node.value);
      _collectLocalDecls(node.body, decls);
    } else if (node is SwitchNode) {
      _collectLocalDecls(node.body, decls);
    } else if (node is VarDeclNode) {
      if (!node.isConst && node.boundAddrExpr == null) {
        decls.add(node);
      }
    } else if (node is TupleAssignNode) {
      decls.addAll(node.targetDecls);
    }
  }

  void _collectCoroutineSteps(AstNode node, List<(int, AstNode)> steps) {
    if (node is YieldNode) {
      steps.add((node.stepConst, node.taskRef));
    } else if (node is WaitUntilNode) {
      steps.add((node.stepConst, node.taskRef));
    } else if (node is BlockNode) {
      for (final s in node.stmts) {
        _collectCoroutineSteps(s, steps);
      }
    } else if (node is IfNode) {
      _collectCoroutineSteps(node.thenBody, steps);
      if (node.elseBody != null) {
        _collectCoroutineSteps(node.elseBody!, steps);
      }
    } else if (node is WhileNode) {
      _collectCoroutineSteps(node.body, steps);
    } else if (node is ForRangeNode) {
      _collectCoroutineSteps(node.body, steps);
    } else if (node is SwitchNode) {
      _collectCoroutineSteps(node.body, steps);
    }
  }

  /// Evaluates the array dimensions and `@` address of [d].
  void _resolveVarDecl(VarDeclNode d) {
    if (d.dimExprs.isNotEmpty && d.arrayDims == null) {
      final dims = [
        for (final e in d.dimExprs) _evalConstIn(e, "array dimension of '${d.name}'")
      ];
      d.arrayDims = dims;
      d.arrayDim = dims[0];
    }
    if (d.boundAddrExpr != null && d.boundAddr == null) {
      d.boundAddr = _evalConstIn(d.boundAddrExpr!, "address of '${d.name}'");
    }
  }

  /// Evaluates field dimensions: `null`, one int, or a list of ints.
  Object? _evalDims(List<AstNode> exprs, String what) {
    if (exprs.isEmpty) return null;
    final dims = [for (final e in exprs) _evalConstIn(e, 'array dimension of $what')];
    return dims.length > 1 ? dims : dims[0];
  }

  /// Evaluates [e] as a constant, naming [what] in the error if it is not.
  int _evalConstIn(AstNode e, String what) {
    try {
      return _evalConstExpr(e);
    } on NotConstantError catch (err) {
      throw CompileError('The $what must be a constant expression: ${err.message}');
    }
  }

  /// Value of a global scalar's initializer, which must be constant.
  int _globalInitValue(VarDeclNode d) {
    _checkConstFits(d.initExpr, cleanName(d.typeName), d.isPtr, "global variable '${d.name}'");
    try {
      return _evalConstExpr(d.initExpr);
    } on NotConstantError catch (err) {
      throw CompileError(
          "The initializer of global variable '${d.name}' must be a constant expression: ${err.message}");
    }
  }

  /// Value of the named constant (as a 32-bit pattern), evaluating it now
  /// if it is still pending.
  int? _constValue(String name) {
    final c = _constInfo(name);
    return c == null ? null : constants[name];
  }

  /// For a call through a function value: the expression giving the
  /// function, its function type and the arguments. That is `t[i](x)` and
  /// `f()(x)`, and `r.f(x)` when `f` is a field of function type (not a
  /// method). Null for any other call.
  (AstNode, String, List<AstNode>)? _callValue(CallNode call) {
    if (call.name == callValueName) {
      final callee = call.args[0];
      return (callee, cleanName(_getExprType(callee).$1), call.args.sublist(1));
    }
    if (isMethodCall(call.name)) {
      final m = methodOfCall(call.name);
      final Object rcvT;
      try {
        rcvT = _getExprType(call.args[0]).$1;
      } on CompileError {
        return null;
      }
      final t = cleanName(rcvT);
      if (_resolveMethod(t, m).$1 != null) return null;
      final f = structs[t]?.fields[m];
      if (f == null || f.isPtr || f.dim != null || !fnTypes.containsKey(cleanName(f.type))) {
        return null;
      }
      return (
        MemberAccessNode(call.args[0], m)..loc = call.loc,
        cleanName(f.type),
        call.args.sublist(1)
      );
    }
    return null;
  }

  /// The dimensions of a fixed array variable or field [e] (for a string,
  /// with its capacity last), or null.
  List<int>? _fixedDimsOf(AstNode e) {
    if (e is VarAccessNode) {
      final d = arrayDims[e.name];
      if (d != null && d.isNotEmpty) return d;
      final n = arrayLens[e.name];
      return n != null ? [n] : null;
    }
    if (e is MemberAccessNode) {
      final FieldInfo f;
      try {
        f = fieldOf(cleanName(_getExprType(e.expr).$1), e.member);
      } on CompileError {
        return null;
      }
      if (f.isArrayRef || f.isPtr) return null;
      final d = f.dim;
      return d is List<int> ? d : (d is int ? [d] : null);
    }
    return null;
  }

  /// The length of [e], a row of an array with fixed dimensions (`m[1]` of
  /// `u32 m[4][3]` is 3), or null when it is none.
  int? _rowLen(AstNode e) {
    if (e is! ArrayAccessNode) return null;
    final (root, indices) = _splitIndex(e);
    if (root is VarAccessNode && openArrays.contains(root.name)) return null;
    final dims = _fixedDimsOf(root);
    if (dims == null || indices.length >= dims.length) return null;
    final refElems = root is VarAccessNode ? typeOf(root.name).refElems : _refArrayRank(root) != null;
    final isText = cleanType(_getExprType(root).$1) == 'string' && !refElems;
    return isText && indices.length == dims.length - 1 ? null : dims[indices.length];
  }

  /// True when [call] is one of the memory built-ins (see [_memoryBuiltins]).
  bool _isMemoryBuiltin(CallNode call) =>
      _memoryBuiltins.containsKey(call.name) && !funcSignatures.containsKey(call.name);

  /// Gives local [d] its type (a record reference when [funcRefs], the
  /// function's reference variables, holds it) and array dimensions, and
  /// returns its size in bytes.
  int _declareLocal(Set<String> funcRefs, VarDeclNode d) {
    _resolveVarDecl(d);
    final cleanT = cleanName(d.typeName);
    final isRecordRef = funcRefs.contains(d.name) &&
        structs.containsKey(cleanT) &&
        (d.arrayDims == null || d.arrayDims!.isEmpty);
    types[d.name] = TypeInfo(d.typeName, d.isPtr, isRecordRef, d.isRefArray);
    // T x[]: a heap array, however it gets its value (createArray, another
    // heap array, or a function's result)
    if (d.isPtr && (d.isRefArray || (cleanT != 'string' && !structs.containsKey(cleanT)))) {
      dynamicArrays.add(d.name);
    }
    var elemSize = 4;
    if (d.isRefArray) {
      // An array of references: one address per element
      elemSize = target.pointerSize;
    } else if (['u8', 's8', 'bool', 'string'].contains(d.typeName)) {
      elemSize = 1;
    } else if (['u16', 's16'].contains(d.typeName)) {
      elemSize = 2;
    } else if (['u64', 's64', 'f64'].contains(d.typeName)) {
      elemSize = 8;
    } else if (isRecordRef || d.isPtr || d.isRefArray || fnTypes.containsKey(cleanT)) {
      // A reference (record, heap array or string) or function holds one
      // address
      elemSize = target.pointerSize;
    } else if (structs.containsKey(cleanT)) {
      elemSize = structs[cleanT]!.size;
    }

    var dims = d.arrayDims;
    if ((dims == null || dims.isEmpty) && d.arrayDim != null && d.arrayDim != 0) {
      dims = [d.arrayDim!];
    }
    if (dims != null && dims.isNotEmpty) {
      arrayDims[d.name] = dims;
      arrayLens[d.name] = dims[0];
      var totalElems = 1;
      for (final dm in dims) {
        totalElems *= dm;
      }
      return elemSize * totalElems;
    }
    return elemSize;
  }

}
