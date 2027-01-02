part of '../compiler.dart';

/// A loop or `switch` enclosing the statement being generated.
class _FlowContext {
  /// Loop: label of the next iteration. Null for a switch. A `for` loop
  /// creates its step label only when a `continue` needs it, see
  /// [lazyContinue].
  String? continueLabel;

  /// For a `for` loop: makes the step label on first use.
  final String Function()? lazyContinue;

  final bool isSwitch;

  /// Loop: true when [continueLabel] is above the body (while loops).
  final bool continueBackward;

  /// Switch: its case/default labels in source order, and its end label.
  final List<String> caseLabels;
  final String? endLabel;

  /// Switch: index in [caseLabels] of the case being generated (-1 before
  /// the first label).
  int currentCase = -1;

  /// Switch: the label just before goes on at the next one (AT-763).
  bool goesOn = false;

  _FlowContext.loop(String this.continueLabel)
      : caseLabels = const [],
        endLabel = null,
        lazyContinue = null,
        isSwitch = false,
        continueBackward = true;
  _FlowContext.lazyLoop(String Function() this.lazyContinue)
      : caseLabels = const [],
        endLabel = null,
        isSwitch = false,
        continueBackward = false;
  _FlowContext.switchBlock(this.caseLabels, String this.endLabel)
      : continueLabel = null,
        lazyContinue = null,
        isSwitch = true,
        continueBackward = false;

  /// The next-iteration label, creating it if this loop defers it.
  String get loopTarget => continueLabel ??= lazyContinue!();
}


class CodeGen extends Checker {
  final bool boundsCheck;

  /// Run-time null checks on references held in globals, and on allocation.
  final bool referenceCheck;
  final Backend backend;
  int stackOffset = 0;

  /// Road to fast Action: the optimisations, on unless `-O0` (OPT-1).
  bool optimize = true;

  /// `--debug` (debug_lines.dart): the files named so far, and the line that
  /// the code belongs to now.
  bool debug = false;
  final Map<String, int> _debugFiles = {};
  (int, int)? _debugAt;

  /// And the types of its variables, and the variable of each loop by the
  /// loop's body (debug_vars.dart).
  final _debugTypes = _DebugTypes();
  final Map<AstNode, VarDeclNode> _debugLoops = Map.identity();

  /// The current function's locals in registers (reg_locals.dart): name to
  /// register; and the registers its entry saved, in the order saved.
  Map<String, int> regLocals = {};

  /// Set by a tuple assignment for its call: the values that come back on the
  /// stack are left there, on top, for it to take (AT-723).
  bool _keepStackResults = false;

  /// The inline functions whose bodies are being put in place of a call.
  final Set<String> expandingInline = {};

  /// Whether anything calls lib/int64.asm (int64.dart).
  bool _uses64Routines = false;

  /// Whether anything calls lib/float32.asm (float32.dart).
  bool _usesFloat32Routines = false;

  /// Emit XTRA FPU32 instructions instead of lib/float32.asm calls.
  bool hardFloat = false;

  /// The exact value of each case, by its label.
  final Map<String, BigInt> _caseValues = {};

  /// The values kept by [_hold]: the stack offset of each.
  final Map<AstNode, int> heldAt = Map.identity();
  List<int> savedRegs = [];

  /// What is known of indexes here, and the locals that stand for an
  /// array's length (bounds_facts.dart).
  List<_IdxFact> idxFacts = [];

  /// The assignment being generated is a statement of its own, so nothing
  /// reads its value (set by genStmt, read and cleared by the `=` case).
  bool _assignValueUnused = false;

  /// Small functions inline (inline_small.dart): each one worked out (null
  /// when not small), those being inlined now, and the current function's
  /// volatile variables (with the program's), which an argument mayn't read.
  final Map<String, _SmallFn?> smallFns = {};
  final Set<String> inlining = {};
  Set<String> volatileNames = {};
  Map<String, String> lengthAliases = {};

  /// The bytes of the frame each local has (see [_allocateLocalFrame]).
  final Map<String, int> _localBytes = {};
  final List<(String, String)> strings = [];
  final List<String> breakStack = [];

  /// Innermost-last stack of loops and switches, for `continue`.

  /// The stack pointer the startup code sets (`--stack-top`).
  final int stackTop;

  /// What is made (`--type`): `bare`, `program`, `module` or `library`
  /// (see [CompileOptions.type]). Not called `emit` or `type`: the first is
  /// the method that writes a line of assembly.
  final String outputType;

  /// The name a `program` image carries in its header.
  final String imageName;

  /// A ParticleMan program for the worker stub (`--type program`): an image
  /// header at PmWorkerProgramBase and no vector table
  /// (Documentation/ParticleMan/contracts.md).
  bool get _programMode => outputType == 'program';

  /// PARTICLE.OS for StubOS (`--type os`, PM-626): an image header at
  /// PmBootPoint and no vector table. It owns core 0's zero page, sets its
  /// own stack, and a return from main is `TRAP 0`, which goes to StubOS's
  /// vector 0 (boot_and_memory.md, 4.3 and 5.2).
  bool get _osMode => outputType == 'os';

  /// A program or an OS: an image at a fixed address, with startup code
  /// that calls main.
  bool get _fixedImage => _programMode || _osMode;

  /// A ParticleMan mini program (`--type module`): position-independent,
  /// with an image header, its entry at [moduleEntryName], and no vector
  /// table, zero page or heap of its own
  /// (Documentation/ParticleMan/modules.md, 7.3).
  bool get _moduleMode => outputType == 'module' || _monitorMode;

  /// A ParticleMan monitor (`--type monitor`, phase 12, step 1): a mini
  /// program of its own kind, which the kernel starts from boot.cfg.
  bool get _monitorMode => outputType == 'monitor';

  /// The lines of assembly past which a module's data goes in the middle of
  /// its code: about 27 KiB of code.
  static const _bigModuleLines = 12000;

  /// The function a mini program starts at (modules.md, 7.1).
  static const moduleEntryName = 'ModuleMain';

  /// A ParticleMan dynamic library (`--type library`): position-independent
  /// as a module is, exporting the `pub` functions of its own source files
  /// through a dispatcher (modules.md, 7.4).
  @override
  bool get makesLibrary => _libraryMode;
  @override
  bool get makesModule => _moduleMode;
  @override
  String? get startCodeCaller => _moduleMode ? moduleEntryName : null;

  /// The start (start_values.dart), called by the startup code: after the
  /// `fast` globals have their values and the heap its place, and before a
  /// handler may run.
  void _emitStartCall() {
    if (_hasStartCode) emit('RCALL   _$_startFunc', 'The global strings on the heap');
  }

  bool get _libraryMode => outputType == 'library' || outputType == 'driver';

  /// A ParticleMan driver (`--type driver`): a library that exports exactly
  /// the calls of the driver interface (PM-622).
  bool get _driverMode => outputType == 'driver';

  /// `--type driver`: the prefix of the driver interface, loaded to check the
  /// driver against. Set by the driver.
  String? driverReference;

  /// Position-independent code: a module or a library (modules.md, 7.3).
  bool get _pic => _moduleMode || _libraryMode;

  /// What `--type` makes, as messages name it: `module` or `library`.
  String get _picKind => outputType;

  /// `--type library`: the exports its `.exports` file lists, in index order
  /// (null when there is no file yet), and the version it gives. Set by the
  /// driver, which reads and writes the file.
  List<String>? previousExports;
  (int, int) libraryVersion = (1, 0);

  /// `--type library`: the real paths of the source files given to the
  /// compiler. Only their `pub` functions are exported, not those of a file
  /// they import.
  Set<String> exportSources = const {};

  /// `--type library`: the exports in index order, after [generate].
  final List<String> exports = [];

  /// `--type library`: [exports] as the `.exports` file lists them, a version
  /// of an overloaded function with its parameter types (`put(u32, u8[])`).
  List<String> listedExports = const [];

  /// `--type library` made of a package's files: the package's prefix,
  /// which the names of its exports leave out (`add`, not `calc..add`).
  /// Set by the driver.
  String? libraryPrefix;

  /// `--type library`: the function each export calls, by export name.
  final Map<String, String> _exportLabels = {};

  /// The libraries the program imports `dynamic`, by package prefix, in
  /// the order of their import slots: their functions are called through
  /// their dispatchers (modules.md, 7.5). Set by the driver.
  Map<String, ImportedLibrary> dynamicLibraries = const {};

  /// The library name a module or library imports its host's allocator as
  /// (PM-619): a program, or core 0's kernel, exports it.
  static const hostImportName = 'host';

  /// The host's exports, in index order (PmHostAllocZero, PmHostFree,
  /// PmHostRealloc), and the runtime routine each is.
  static const hostExports = {
    'allocZero': 'rt_alloc_zero',
    'free': 'rt_free',
    'realloc': 'rt_realloc',
  };

  /// A module or library whose code allocates: it imports [hostImportName],
  /// whose slot comes after those of [dynamicLibraries].
  bool _usesHost = false;

  /// A program that imports libraries exports its allocator to them, as
  /// their host (PM-619).
  bool get _exportsHost => _programMode && dynamicLibraries.isNotEmpty;

  /// The header line giving the Exports, Imports and Relocs offsets of a
  /// module or library, by its index in [asm]: written again when the code
  /// turns out to need [hostImportName].
  int? _picTablesLine;

  CodeGen(
      {bool boundsCheck = true,
      bool referenceCheck = true,
      Backend? backend,
      Map<String, int> predefinedConstants = const {},
      int stackTop = 0x00010000,
      String type = 'bare',
      String imageName = 'program'})
      : this._(backend ?? ParticleAsmBackend(), boundsCheck, referenceCheck,
            predefinedConstants, stackTop, type, imageName);

  CodeGen._(this.backend, this.boundsCheck, this.referenceCheck,
      Map<String, int> predefinedConstants, this.stackTop, this.outputType, this.imageName)
      : super(backend, predefinedConstants: predefinedConstants) {
    backend.referenceCheck = referenceCheck;
  }

  List<String> get asm => backend.asm;

  void emit(String line, [String comment = '']) => backend.emit(line, comment);

  void emitLabel(String label) => backend.emitLabel(label);

  String newLabel([String prefix = 'L']) => backend.newLabel(prefix);

  void emitImmediate(int reg, int val) => backend.emitImmediate(reg, val);

  /// [emitImmediate] for use while R14 holds a live value.
  void emitImmediateKeepR14(int reg, int val) =>
      backend.emitImmediateKeepR14(reg, val);


  void _emitStringInit(String name, StringLitNode initExpr) {
    final rawStr = initExpr.val;
    stringLens[name] = rawStr.length;
    final lbl = newLabel('str');
    strings.add((lbl, rawStr));

    _emitLabelAddr(13, lbl, 'Load address of string literal ${pyRepr(rawStr)}');
    final offset = stackOffset - locals[name]!;
    if (offset > 0) {
      emitImmediate(14, offset);
      emit('ADD     R14, R15', "Base address of local string '$name'");
    } else {
      emit('LD      R14, R15', "Base address of local string '$name'");
    }
    final lblLoop = newLabel('str_cpy');
    final lblDone = newLabel('str_done');

    emitLabel(lblLoop);
    emit('LD8     R12, (R13)', 'Fetch literal byte');
    emit('FBRA.Z  R12, $lblDone', 'End of literal reached');
    emit('LD8     (R14), R12', 'Store byte into string buffer');
    emit('ADD     R13, 1', 'literal_ptr++');
    emit('ADD     R14, 1', 'buffer_ptr++');
    emit('JUMP    $lblLoop', 'Copy next byte');
    emitLabel(lblDone);
    emit('LD8     (R14), R12', 'Store null terminator');
  }

  void _emitStringScanLen(String? arrName, int targetReg) {
    if (boundAddrs.containsKey(arrName)) {
      _emitFixedAddr(14, boundAddrs[arrName]!);
    } else if (locals.containsKey(arrName)) {
      final offset = stackOffset - locals[arrName]!;
      if (offset > 0) {
        emitImmediate(14, offset);
        emit('ADD     R14, R15');
      } else {
        emit('LD      R14, R15');
      }
      final tInfo = typeOf(arrName);
      final isLocalFixed =
          arrayDims.containsKey(arrName) || arrayLens.containsKey(arrName);
      if (tInfo.isRef || tInfo.isPtr || !isLocalFixed) {
        emit('LD32    R14, (R14)', "Dereference param/ptr string '$arrName'");
      }
    } else if (globals.contains(arrName)) {
      _emitGlobalAddr(14, arrName!);
      if (_isHeapArrayRef(arrName)) {
        emit('LD32    R14, (R14)', "The heap string '$arrName' refers to");
        _checkGlobalRef(VarAccessNode(arrName), 14);
      }
    } else {
      emitImmediate(targetReg, 0);
      return;
    }

    _emitStringScanAt14(arrName, targetReg);
  }

  /// `.len` of the string whose address is in R14: counts bytes up to the
  /// terminator into [targetReg].
  void _emitStringScanAt14(String? arrName, int targetReg) {
    final lblScan = newLabel('str_scan');
    final lblDone = newLabel('str_scan_done');

    emit('LD      R$targetReg, 0', "Init .len scan counter for '${arrName ?? 'string'}'");
    emitLabel(lblScan);
    emit('LD8     R13, (R14)', 'Load byte from string buffer');
    emit('FBRA.Z  R13, $lblDone', 'Null terminator reached');
    emit('ADD     R$targetReg, 1', 'len++');
    emit('ADD     R14, 1', 'ptr++');
    emit('JUMP    $lblScan', 'Check next byte');
    emitLabel(lblDone);
  }



  String _escapeAsmString(String s) {
    final out = StringBuffer();
    for (final code in s.runes) {
      final ch = String.fromCharCode(code);
      if (ch == '\\') {
        out.write('\\\\');
      } else if (ch == '"') {
        out.write('\\"');
      } else if (ch == '\n') {
        out.write('\\n');
      } else if (ch == '\r') {
        out.write('\\r');
      } else if (ch == '\t') {
        out.write('\\t');
      } else if (code == 0) {
        out.write('\\0');
      } else if (32 <= code && code < 126) {
        out.write(ch);
      } else {
        // `~` too: in a label it becomes a `.` (see _label)
        out.write('\\x${code.toRadixString(16).padLeft(2, '0')}');
      }
    }
    return out.toString();
  }

  /// Checks [root] (throwing the first error) and generates the complete
  /// assembly program for it.
  /// How many registers each held result has ([_Statements._holdResult]).
  final List<int> _heldResults = [];

  /// The program uses the built-in osCall (not a function of its own), and
  /// whether its arguments are being generated (an open array goes as its
  /// address).
  bool _builtinOsCall = false;
  bool _osCallArgs = false;

  String generate(ProgramNode root) {
    _builtinOsCall =
        root.decls.any((d) => d is FuncDeclNode && d.isBuiltin && d.name == builtinOsCall);
    asm.add(
        '; ==============================================================================');
    asm.add('; Compiled from Action source by action');
    asm.add('; Target Architecture: Particle 32-bit RISC');
    asm.add(
        '; ==============================================================================\n');
    asm.add('.include "lib/common.inc"\n');
    if (_fixedImage || _pic) asm.add('.include "lib/particleman/abi/abi.inc"\n');
    // A program's or an OS's zeroed globals: defined here, once known
    final bssDefinesAt = asm.length;

    // Check the whole program first; then put the program-level state
    // back as it was before the functions were checked, since code
    // generation walks them again in the same order
    _prepareProgram(root);
    final scope = _ScopeSnapshot(this);
    _checkProgramBody();
    scope.restore(this);
    final funcDecls = _funcDecls;
    // A dynamic library's globals are in the library, not here
    final dataDecls = [for (final d in _dataDecls) if (_libraryOf(d.name) == null) d];
    final hasMain = _funcDecls.any((f) => f.name == 'main');
    if (dynamicLibraries.isNotEmpty && _osMode) {
      throw CompileError('--type os: an OS has no dynamic imports yet (nothing loads its libraries)');
    }
    if (dynamicLibraries.isNotEmpty && !_programMode && !_pic) {
      throw CompileError("a dynamic import needs a ParticleMan image, which the loader links: "
          '--type program, module or library');
    }
    if (_pic) _checkPic(dataDecls, hasMain);
    _placeFastGlobals(dataDecls, hasMain);

    if (_fixedImage) {
      _emitProgramImage(hasMain);
    } else if (_pic) {
      _emitPicImage();
    } else if (_hasStartCode && !hasMain) {
      throw CompileError(_noStartMessage);
    } else if (hasMain) {
      asm.add(
          '; ------------------------------------------------------------------------------');
      asm.add('; Direct Stride Vector Table & Startup Code (Auto-generated)');
      asm.add(
          '; ------------------------------------------------------------------------------');
      asm.add('.org 0x${backend.vectorBase.toRadixString(16).toUpperCase().padLeft(8, '0')}');
      // Each vector fits in 8 halfwords; the reset vector jumps to the
      // startup code after the table
      emitLabel('_vector_reset');
      if (_mboxHandlerNames.isNotEmpty) emit('DI', 'No MBOX trap before the program has its stack');
      emit('LOAD_R14_32 _start', 'Startup code');
      emit('JMP     R14, R0', 'Jump to _start (discard link)');
      emit('.align  TRAP_STRIDE_BYTES');
      asm.add('');
      // Every other vector is emitted, so no trap lands in code. A vector
      // with a handler swaps to the shadow registers and jumps to the
      // handler, which returns from the trap itself (FAST_EXIT_TRAP); one
      // without swaps back and returns.
      for (var v = 1; v < backend.vectorCount; v++) {
        emitLabel(v == 1 ? '_vector_mbox' : '_vector_$v');
        final handler = _trapHandlers[v];
        if (handler != null && _mboxHandlerNames.contains(handler)) {
          _emitMboxSlot(v);
          emit('.align  TRAP_STRIDE_BYTES');
          asm.add('');
          continue;
        }
        emit('FAST_ENTER_TRAP');
        if (handler != null) {
          emit('LOAD_R14_32 _$handler', 'Trap $v handler');
          emit('JMP     R14, R0', 'The handler returns from the trap');
        } else {
          emit('FAST_EXIT_TRAP');
        }
        emit('.align  TRAP_STRIDE_BYTES');
        asm.add('');
      }
      _emitStartup();
      _emitMboxEntries();
    }

    final functionStarts = <int>[];
    // Where a function of an imported package starts, and its label
    final imported = <int, String>{};
    // An inline method has code of its own when a table has its address
    final inTables = {for (final t in _tables.values) for (final (f, _) in t.methods) f};
    void make(FuncDeclNode f) {
      final from = asm.length;
      functionStarts.add(from);
      if (f.name.contains(packageMark) && !_isOwnSource(f.loc)) imported[from] = '_${f.name}'.replaceAll(internalNameMark, '.');
      genFunc(f);
      if (_pic) _routeAllocation(f.name, from);
    }

    final inline = <FuncDeclNode>[];
    for (final f in funcDecls) {
      if (f.inPrelude && unusedPrelude.contains(f.name)) continue;
      // A dynamic library's functions are in the library
      if (f.body == null || _libraryOf(f.name) != null) continue;
      if (f.isInline && !inTables.contains(f.name)) {
        inline.add(f);
      } else {
        make(f);
      }
    }
    // So has one that is used as a function value, or that calls itself: the
    // code of some other function, or of a global, names it
    bool isNamed(FuncDeclNode f) {
      final label = RegExp('(?<![\\w.])${RegExp.escape('_${f.name}'.replaceAll(internalNameMark, '.'))}(?![\\w.])');
      return dataDecls.any((d) => d.initExpr is VarAccessNode && (d.initExpr as VarAccessNode).name == f.name) ||
          asm.any((l) => label.hasMatch(l.split(';').first));
    }

    for (var i = 0; i < inline.length; i++) {
      if (!isNamed(inline[i])) continue;
      make(inline.removeAt(i));
      i = -1;
    }
    final functionsEnd = asm.length;
    var moved = 0; // How far the lines before the code have moved it since
    if (_exportsHost) {
      exports
        ..clear()
        ..addAll(hostExports.keys);
      _exportLabels
        ..clear()
        ..addAll({for (final name in hostExports.keys) name: 'PmHost.$name'});
    }
    _emitInterfaceTables();
    if (_libraryMode || _exportsHost) _emitDispatcher();
    if (_exportsHost) _emitHostExports();
    if (_pic && _usesHost && dynamicLibraries.isEmpty) {
      // The header said there were no imports: now there is the host
      final at = asm.length;
      _emitPicTables();
      asm[_picTablesLine!] = asm.removeLast();
      assert(asm.length == at);
    }

    // Emit global variable data section AFTER all code. A program's or an
    // OS's zeroed globals go in its BSS instead, after the image
    final dataStart = asm.length;
    final bss = <(String, int)>[];
    final emitGlobals = dataDecls
        .where((d) => !d.isConst && d.boundAddr == null && !fastAddrs.containsKey(d.name))
        .toList();
    if (emitGlobals.isNotEmpty) {
      asm.add(
          '; ------------------------------------------------------------------------------');
      asm.add('; Global Variable Allocation');
      asm.add(
          '; ------------------------------------------------------------------------------');
      emit('.align  4');
      for (final d in emitGlobals) {
        var dims = d.arrayDims;
        if ((dims == null || dims.isEmpty) && d.arrayDim != null && d.arrayDim != 0) {
          dims = [d.arrayDim!];
        }
        final zero = _fixedImage ? _zeroWords(d, dims) : null;
        if (zero != null) {
          bss.add((d.name, zero));
          continue;
        }
        if (d.isReadOnly) asm.add("; constant table '${d.name}' (read-only)");
        emitLabel('_${d.name}');
        final hasImage = d.initList != null ||
            (d.initExpr is StringLitNode && dims != null && dims.isNotEmpty);
        if (hasImage) {
          final cleanT = cleanName(d.typeName);
          var size = dims == null || dims.isEmpty
              ? structs[cleanT]!.size
              : dims.fold(_getElemSize(d.typeName, false), (a, b) => a * b);
          final funcs = <int, String>{};
          final bytes = _initImage(d, size, funcs);
          while (bytes.length % 4 != 0) {
            bytes.add(0);
          }
          for (var i = 0; i < bytes.length; i += 4) {
            final f = funcs[i];
            if (f != null) {
              emit('.word   _$f', "Function '${sourceName(f)}'");
              continue;
            }
            final w = bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16 | bytes[i + 3] << 24;
            emit('.word   0x${w.toRadixString(16).padLeft(8, '0').toUpperCase()}');
          }
          continue;
        }
        if (dims != null && dims.isNotEmpty) {
          final gT = cleanName(d.typeName);
          final elemSz = d.isRefArray
              ? backend.pointerSize
              : ['u8', 's8', 'bool', 'string'].contains(gT)
              ? 1
              : (['u16', 's16'].contains(gT)
                  ? 2
                  : _isWide(gT, d.isPtr)
                  ? 8
                  : (structs.containsKey(gT) && !d.isPtr ? structs[gT]!.size : 4));
          var totalElems = 1;
          for (final dm in dims) {
            totalElems *= dm;
          }
          final totalWords = (elemSz * totalElems + 3) ~/ 4;
          for (var i = 0; i < totalWords; i++) {
            emit('.word   0');
          }
        } else {
          final init = d.initExpr;
          final cleanT = cleanName(d.typeName);
          if (structs.containsKey(cleanT) && !d.isPtr && !_globalRefs.contains(d.name)) {
            // A record stored in place: reserve the whole record
            final words = (structs[cleanT]!.size + 3) ~/ 4;
            for (var i = 0; i < words; i++) {
              emit('.word   0');
            }
            continue;
          }
          if (_isWide(cleanT, d.isPtr)) {
            final v = (init == null ? BigInt.zero : _constExact(init).value).toUnsigned(64);
            emit('.word   0x${(v & _mask32).toRadixString(16).padLeft(8, '0').toUpperCase()}', 'The low word');
            emit('.word   0x${(v >> 32).toRadixString(16).padLeft(8, '0').toUpperCase()}', 'The high word');
          } else if (fnTypes.containsKey(cleanT) && !d.isPtr && init is VarAccessNode) {
            emit('.word   _${init.name}', "Function '${sourceName(init.name)}'");
          } else if (_f32Init(d) case final bits?) {
            emit('.word   0x${bits.toRadixString(16).padLeft(8, '0').toUpperCase()}', 'An f32');
          } else if (init is IntLitNode) {
            emit('.word   ${init.val}');
          } else if (init != null) {
            emit('.word   ${_evalConstExpr(init)}');
          } else {
            emit('.word   0');
          }
        }
      }
      asm.add('');
    }

    if (strings.isNotEmpty) {
      asm.add(
          '; ------------------------------------------------------------------------------');
      asm.add('; String Literal Table');
      asm.add(
          '; ------------------------------------------------------------------------------');
      for (final (lbl, s) in strings) {
        final escaped = _escapeAsmString(s);
        emitLabel(lbl);
        emit('.asciz  "$escaped"');
      }
      asm.add('');
    }

    // --type os: StubOS's vectors 1-15, kept by the startup code for main's
    // return to put back (PM-704), with the zeroed globals
    if (_osMode) bss.add(('PmLoaderVectors', 15 * 16 ~/ 4));
    if (_fixedImage) {
      final lines = <String>[
        '; Zeroed globals: the BSS, after the image (BssBytes in the header)',
      ];
      var off = 0;
      for (final (_, words) in bss) {
        off += words * 4;
      }
      lines.add('.define __bss_bytes $off');
      lines.add('');
      asm.insertAll(bssDefinesAt, lines);
      moved = lines.length;
    }
    if (_libraryMode || _exportsHost) _emitExportTable();
    if (dynamicLibraries.isNotEmpty || _usesHost) _emitImportTable();
    final dropped = _dropUnused(functionStarts, imported, functionsEnd, moved);
    // A module's code reaches its data with LEA, 32 KiB either way. In a big
    // one the data goes in the middle of the code, so both ends reach it.
    final codeEnd = dataStart - dropped;
    if (_moduleMode && codeEnd > _bigModuleLines) {
      emit('.align  4', 'The rest of the code');
      final data = asm.sublist(codeEnd);
      asm.removeRange(codeEnd, asm.length);
      asm.insertAll(functionStarts.lastWhere((at) => at <= codeEnd ~/ 2), data);
    }
    // What only a function that was left out calls is left out too
    bool called(String routine) => dropped == 0 || asm.any((l) => l.startsWith('    RCALL   $routine'));
    if (_uses64Routines && called('_i64_')) {
      asm.add('.include "lib/int64.asm"\n');
    }
    if (_usesFloat32Routines && called('__f')) {
      asm.add('.include "lib/float32.asm"\n');
    }
    if (!_pic) {
      asm.add(
          '; ------------------------------------------------------------------------------');
      asm.add('; Runtime Memory Allocator');
      asm.add(
          '; ------------------------------------------------------------------------------');
      asm.add('.include "lib/alloc.asm"\n');
    }
    if (_fixedImage || _pic) {
      emit('.align  4', 'The image is a whole number of words (contracts.md, Images)');
    }
    if (_fixedImage && bss.isNotEmpty) {
      asm.add('');
      asm.add('; The BSS: zeroed globals, after the image (__image_end), not in it');
      for (final (name, words) in bss) {
        asm.add('_${name.replaceAll(internalNameMark, '.')}: .reserve ${words * 4}');
      }
    }
    _debugProgram([for (final d in dataDecls) if (!d.isConst) d]);
    return asm.join('\n');
  }

  /// Gives parameter slot [slot] a home in the frame. Slots 1..4 arrive in
  /// R1..R4 and are spilled; slot 5 and up are already in the caller's
  /// stack-argument area, just above the saved return address, slot 5 at
  /// the lowest address. Their locals positions are therefore 0, -4, ...
  void _bindParamSlot(int slot, String name, String comment) {
    if (slot <= 4) {
      emit('PUSH32  R$slot', comment);
      stackOffset += 4;
      locals[name] = stackOffset;
    } else {
      locals[name] = -(slot - 5) * 4;
    }
  }

  /// Lays out [localDecls] (the locals of function [funcName]) in a frame
  /// below the current stack position, allocates it and zero-fills it.
  /// Used for functions and for each inline expansion. Returns the frame
  /// size in bytes.
  ///
  /// A block's locals come after those of the blocks around it, and blocks
  /// side by side (which never run at the same time) share the same words,
  /// so the frame is as big as the deepest set of blocks.
  int _allocateLocalFrame(String funcName, LocalScope? scopes) {
    final funcRefs = _functionRefs[funcName] ?? const <String>{};
    final base = stackOffset;
    int layout(LocalScope scope, int start) {
      var end = start;
      for (final d in scope.decls) {
        final words = (_declareLocal(funcRefs, d) + 3) ~/ 4;
        if (regLocals.containsKey(d.name)) continue; // In a register: no slot
        end += words * 4;
        locals[d.name] = base + end;
        _localBytes[d.name] = words * 4;
      }
      var deepest = end;
      for (final c in scope.children) {
        final e = layout(c, end);
        if (e > deepest) deepest = e;
      }
      return deepest;
    }

    final totalFrameWords = scopes == null ? 0 : layout(scopes, 0) ~/ 4;
    stackOffset += totalFrameWords * 4;

    if (totalFrameWords > 0) {
      final frameBytes = totalFrameWords * 4;
      emitImmediate(14, frameBytes);
      emit('SUB     R15, R14', 'Allocate local stack frame ($frameBytes bytes)');
      // Efficient zero-initialization of local frame
      if (totalFrameWords <= 4) {
        for (var wIdx = 0; wIdx < totalFrameWords; wIdx++) {
          final off = wIdx * 4;
          if (off == 0) {
            emit('ST32    (R15), R0', 'Zero-init local frame word');
          } else {
            emitImmediate(14, off);
            emit('ADD     R14, R15');
            emit('ST32    (R14), R0', 'Zero-init local frame word');
          }
        }
      } else {
        final lblClrLoop = newLabel('frame_clr');
        newLabel('frame_clr_done');
        emitImmediate(13, totalFrameWords);
        emit('LD      R14, R15', 'Base of local frame for zero-init');
        emitLabel(lblClrLoop);
        emit('ST32    (R14), R0', 'Clear frame word');
        emit('ADD     R14, 4');
        emit('SUB     R13, 1');
        emit('BBRA.NZ R13, $lblClrLoop');
      }
    }
    return totalFrameWords * 4;
  }

  /// Clears the words of local [name] (a declaration in an inner block).
  void _clearLocal(String name) {
    final r = regLocals[name];
    if (r != null) {
      emit('LD      R$r, 0', "Clear '${sourceName(name)}' (in R$r)");
      return;
    }
    final words = (_localBytes[name] ?? 4) ~/ 4;
    final offset = stackOffset - locals[name]!;
    emitImmediate(14, offset);
    emit('ADD     R14, R15', "Clear '$name'");
    if (words <= 4) {
      for (var w = 0; w < words; w++) {
        if (w > 0) emit('ADD     R14, 4');
        emit('ST32    (R14), R0');
      }
    } else {
      final lbl = newLabel('local_clr');
      emitImmediate(13, words);
      emitLabel(lbl);
      emit('ST32    (R14), R0', 'Clear word');
      emit('ADD     R14, 4');
      emit('SUB     R13, 1');
      emit('BBRA.NZ R13, $lbl');
    }
  }

  /// Zero-page addresses of the `fast` globals.
  final Map<String, int> fastAddrs = {};

  /// First and last zero-page addresses `fast` globals may use. The first
  /// word is left unused, so a null reference never points at a variable.
  static const _fastFirst = 0x0004, _fastEnd = 0x0100;

  /// The first zero-page address for `fast` globals: a program for the
  /// worker stub leaves the stub's words below PmProgramZeroPageBase.
  int get _fastStart => _programMode ? pm.PmProgramZeroPageBase : _fastFirst;

  /// Places each `fast` global in the next free word of the zero page, in
  /// declaration order. One that does not fit, or whose starting value
  /// could not be stored (a program without main has no startup code),
  /// stays in ordinary memory, with a warning.
  void _placeFastGlobals(List<VarDeclNode> dataDecls, bool hasStartup) {
    var next = _fastStart;
    for (final d in dataDecls) {
      if (!d.isFast || d.isConst) continue;
      final shown = sourceName(d.name);
      if (_fastStartingValue(d) != null && !hasStartup) {
        note(
            NoteSeverity.warning,
            "fast global '$shown' is placed in ordinary memory: its starting value is stored "
            "by the startup code, which only a program with 'main' has",
            d);
        continue;
      }
      final bytes = _isWide(d.typeName, d.isPtr) ? 8 : 4;
      if (next + bytes > _fastEnd) {
        note(
            NoteSeverity.warning,
            "fast global '$shown' is placed in ordinary memory: the zero page "
            '(0x${_fastStart.toRadixString(16).toUpperCase().padLeft(4, '0')} to 0x00FF) is full',
            d);
        continue;
      }
      fastAddrs[d.name] = next;
      next += bytes;
    }
  }

  /// What the startup code stores in `fast` global [d]: a number, the name
  /// of a function (for a function value), or null when it starts at zero.
  Object? _fastStartingValue(VarDeclNode d) {
    final init = d.initExpr;
    if (init == null) return null;
    if (fnTypes.containsKey(cleanName(d.typeName)) && !d.isPtr && init is VarAccessNode) {
      return init.name;
    }
    if (_isWide(d.typeName, d.isPtr)) {
      final v = _constExact(init).value;
      return v == BigInt.zero ? null : v;
    }
    final v = _f32Init(d) ?? (init is IntLitNode ? init.val : _evalConstExpr(init));
    return v == 0 ? null : v;
  }

  /// Stores the starting values of the `fast` globals (startup code).
  void _emitFastStartingValues() {
    for (final d in _dataDecls) {
      final at = fastAddrs[d.name];
      if (at == null) continue;
      final v = _fastStartingValue(d);
      if (v == null) continue;
      if (v is BigInt) {
        _const64(v, 1, 2);
        emitImmediate(14, at);
        emit('ST32    (R14), R1', "fast '${sourceName(d.name)}' starts at $v");
        emit('ADD     R14, 4');
        emit('ST32    (R14), R2');
        continue;
      }
      if (v is String) {
        emit('LOAD32  R1, _$v', "Function '${sourceName(v)}'");
      } else {
        emitImmediate(1, v as int);
      }
      emitImmediate(14, at);
      final width = switch (_getElemSize(d.typeName, d.isPtr)) { 1 => '8', 2 => '16', _ => '32' };
      final shown = v is int && v >= 0x80000000 ? v - 0x100000000 : v;
      emit('LD$width${' ' * (4 - width.length)}  (R14), R1', "fast '${sourceName(d.name)}' starts at $shown");
    }
  }

  /// Loads the address of global [name] into R[reg]: one instruction for
  /// a `fast` global in the zero page, otherwise its label.
  void _emitGlobalAddr(int reg, String name, [String comment = '']) {
    _noRegLocal(name);
    final at = fastAddrs[name];
    if (at != null) {
      _emitFixedAddr(reg, at, "fast '${sourceName(name)}' (zero page)");
      return;
    }
    _emitLabelAddr(reg, '_$name', comment);
  }

  /// The tables of the types that are given to interfaces (interfaces.dart).
  /// Every address in one is from the table's own, so it is right wherever a
  /// module is loaded.
  void _emitInterfaceTables() {
    final thunks = <String, (String, int)>{};
    for (final t in _tables.values) {
      final label = '_${t.name}';
      String place((String, int) f) {
        final (name, offset) = f;
        if (offset == 0 && _libraryOf(name) == null) return '_$name - $label';
        // `this` is a part of the value, or the method is in a library
        final own = '$name~at$offset';
        thunks[own] = f;
        return '_$own - $label';
      }

      asm.add('');
      asm.add("; '${sourceName(t.type)}' as the interface '${sourceName(t.interface)}'");
      emit('.align  4');
      emitLabel(label);
      emit('.word   0x${t.id.toRadixString(16).padLeft(8, '0').toUpperCase()}', 'Its type');
      emit('.word   ${t.destroy == null ? '0' : place(t.destroy!)}', 'Its own destroy');
      for (final p in t.parts) {
        emit('.word   _$p - $label');
      }
      for (final o in t.offsets) {
        emit('.word   $o', 'Where a field is');
      }
      for (final m in t.methods) {
        emit('.word   ${place(m)}');
      }
    }
    for (final e in thunks.entries) {
      final (name, offset) = e.value;
      emit('.align  2');
      emitLabel('_${e.key}');
      if (_libraryOf(name) == null) {
        // Jumps on to it, so arguments on the stack stay where they are
        emit('LD      R12, R14', 'The return address');
        emitImmediate(14, offset);
        emit('ADD     R1, R14', 'The part of the value that the method is for');
        _emitLabelAddr(13, '_$name');
        emit('LD      R14, R12');
        emit('JMP     R13, R0');
        continue;
      }
      final sig = funcSignatures[name]!;
      if (sig.params.fold(0, (n, p) => n + p.slots) > 4 || _stackResults(sig.retType) > 0) {
        throw CompileError("'${sourceName(name)}' of library '${_libraryOf(name)!.name}' takes or returns more than "
            'four words, and can not be called through an interface');
      }
      emit('PUSH32  R14');
      stackOffset += 4;
      if (offset > 0) {
        emitImmediate(14, offset);
        emit('ADD     R1, R14', 'The part of the value that the method is for');
      }
      _emitCall(name);
      emit('POP32   R14');
      stackOffset -= 4;
      emit('RRET');
    }
    if (_tables.isNotEmpty) emit('.align  4');
  }

  /// Loads the address of [label] into R[reg], leaving it in R14 too, as
  /// `LOAD32` does. A module is position-independent, so it uses `LEA`,
  /// which is relative to the PC (modules.md, 7.3); a word of data that
  /// holds an address is relocated by the loader instead.
  void _emitLabelAddr(int reg, String label, [String comment = '']) {
    final lib = label.startsWith('_') ? _libraryOf(label.substring(1)) : null;
    if (lib != null) {
      throw CompileError("'${sourceName(label.substring(1))}' belongs to library '${lib.name}', "
          "imported dynamic: only its functions are reached from outside it, by calling them");
    }
    if (!_pic) {
      emit('LOAD32  R$reg, $label', comment);
      return;
    }
    emit('LEA     R14, $label', comment);
    if (reg != 14) emit('LD      R$reg, R14');
  }

  /// Loads a known address into R[reg]. Below 0x100 (the zero page) it
  /// takes one instruction: `LD Rr, imm4` up to 15, or `LD R14, imm8`.
  void _emitFixedAddr(int reg, int addr, [String comment = '']) {
    if (reg == 14 && addr >= 16 && addr <= 0xFF) {
      emit('LD      R14, $addr', comment.isEmpty ? 'Zero-page address' : comment);
    } else {
      emitImmediate(reg, addr);
    }
  }

  /// `--type program`: the image header (the PmImage layout), then the
  /// startup code. The worker stub has set the stack pointer; the startup
  /// code gives the `fast` globals their starting values, calls main, and
  /// exits with `TRAP 0`, main's result (or 0) in R1 as the exit status.
  /// The packer (firmware/particleman/image/pm_image.py) checks the header
  /// and fills in its two checksums.
  ///
  /// `--type os` is laid out the same way, at PmBootPoint, kind PmKindOs:
  /// its startup code sets the stack pointer to the top of memory first
  /// (StubOS jumps to it with its own), and a return from main is `TRAP 0`
  /// with main's result in R1, back to StubOS through vector 0.
  void _emitProgramImage(bool hasMain) {
    final what = _osMode ? 'os' : 'program';
    final base = _osMode ? 'PmBootPoint' : 'PmWorkerProgramBase';
    if (!hasMain) {
      throw CompileError("--type $what: the ${_osMode ? 'OS' : 'program'} has no 'main'");
    }
    if (_programMode) {
      for (final v in _trapHandlers.keys) {
        if (v < pm.PmVectorFirstFree || v > pm.PmVectorLastFree) {
          throw CompileError("--type program: '${sourceName(_trapHandlers[v]!)}' is bound to vector $v; "
              'a program has vectors ${pm.PmVectorFirstFree} to ${pm.PmVectorLastFree}, '
              'and the others are the worker stub\'s');
        }
      }
    }
    final mainDecl = _funcDecls.firstWhere((f) => f.name == 'main');
    final mainReturnsNothing = cleanType(mainDecl.retType) == 'void';
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add(_osMode
        ? '; PARTICLE.OS (--type os): the header, then the startup code'
        : '; ParticleMan program image (--type program): the header, then the startup code');
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add('.org    $base');
    emitLabel('_PmImageStart');
    emit('.word   PmImageMagic', 'Magic');
    emit('BRA     _start', 'EntryBranch: a jump to the image + 4 runs it');
    emit('.half   PmImageFormatVersion, ${_osMode ? 'PmKindOs' : 'PmKindProgram'}', 'FormatVersion, Kind');
    emit('.word   0', 'CapsRequired');
    emit('.half   PmAbiVersion, 0', 'AbiVersion, Flags');
    emit('.word   __image_end - _PmImageStart', 'Size');
    emit('.word   __bss_bytes', 'BssBytes: the zeroed globals, after the image');
    emit('.word   0', _osMode
        ? 'StackBytes: not known; it takes the top of memory'
        : 'StackBytes: not known; the stub gives it the rest of memory');
    emit('.word   $base', 'LoadAddress');
    emit('.word   _start - _PmImageStart', 'Entry');
    emit('.word   _PmImageName - _PmImageStart', 'Name');
    if (dynamicLibraries.isEmpty) {
      emit('.word   0, 0, 0', 'Exports, Imports, Relocs: none');
      emit('.half   0, 0', 'LibVersionMajor, LibVersionMinor');
    } else {
      emit('.word   _PmExports - _PmImageStart, _PmImports - _PmImageStart, 0',
          'Exports: its allocator, as its libraries\' host; Imports; Relocs: none');
      emit('.half   PmHostVersionMajor, PmHostVersionMinor', 'The host interface\'s version');
    }
    emit('.word   0, 0', 'HeaderChecksum, FileChecksum: the packer fills them in');
    emitLabel('_PmImageName');
    emit('.asciz  "${_escapeAsmString(imageName)}"');
    emit('.align  4');
    asm.add('');
    if (_osMode) {
      asm.add('; Startup code: StubOS jumped here with its own stack');
      emitLabel('_start');
      emit('CPUINFO R15, CPUINFO_TCM_BYTES', 'The stack: the top of memory');
      _emitOsBssClear();
      // An mbox handler may run as soon as the vectors are in place: the
      // zero-page globals come first then
      final early = _mboxHandlerNames.isNotEmpty;
      if (early) {
        _emitFastStartingValues();
        _emitStartCall();
      }
      _emitOsVectorInstall();
      if (!early) {
        _emitFastStartingValues();
        _emitStartCall();
      }
      emit('RCALL   _main', 'Run the OS');
      if (mainReturnsNothing) emit('LD      R1, 0', 'main returns nothing: status 0');
      _emitOsVectorRestore();
      emit('TRAP    0', 'Back to StubOS, through vector 0 (in psim, the end of the run)');
      _emitOsVectorSlots();
      _emitMboxEntries();
    } else {
      asm.add('; Startup code: the worker stub has set the stack pointer');
      emitLabel('_start');
      _emitFastStartingValues();
      _emitHeapStart();
      _emitStartCall();
      if (_trapHandlers.isNotEmpty) {
        // Last: an MBOX may come as soon as the stub knows the handlers
        emit('LOAD32  R12, _PmHandlers', 'The handlers, for the worker stub');
        emit('LDI     R13, PmStubZeroPageBase + PmStubZpHandlerTableOffset');
        emit('ST32    (R13), R12');
      }
      emit('RCALL   _main', 'Run the program');
      if (mainReturnsNothing) emit('LD      R1, 0', 'main returns nothing: exit status 0');
      emit('TRAP    0', 'Exit: the worker stub reports R1 as the exit status');
      _emitProgramHandlers();
    }
    asm.add('');
  }

  /// The words of a global that starts as all zeros, which a program or an
  /// OS keeps in its BSS rather than its image; null for one with an
  /// initial value (or a read-only table).
  int? _zeroWords(VarDeclNode d, List<int>? dims) {
    if (d.isReadOnly || d.initList != null) return null;
    final init = d.initExpr;
    final cleanT = cleanName(d.typeName);
    if (dims != null && dims.isNotEmpty) {
      if (init != null) return null;
      final elemSz = d.isRefArray
          ? backend.pointerSize
          : ['u8', 's8', 'bool', 'string'].contains(cleanT)
          ? 1
          : (['u16', 's16'].contains(cleanT)
              ? 2
              : _isWide(cleanT, d.isPtr)
              ? 8
              : (structs.containsKey(cleanT) && !d.isPtr ? structs[cleanT]!.size : 4));
      var total = elemSz;
      for (final dm in dims) {
        total *= dm;
      }
      return (total + 3) ~/ 4;
    }
    if (structs.containsKey(cleanT) && !d.isPtr && !_globalRefs.contains(d.name)) {
      return init == null ? (structs[cleanT]!.size + 3) ~/ 4 : null;
    }
    if (init == null || (init is IntLitNode && init.val == 0)) return _isWide(cleanT, d.isPtr) ? 2 : 1;
    return null;
  }

  /// `--type os`: StubOS loads only the image, so the OS zeroes its own BSS.
  /// (The allocator starts the heap after it: lib/alloc.asm, __bss_bytes.)
  void _emitOsBssClear() {
    final loop = newLabel('os_bss');
    final done = newLabel('os_bss_done');
    emit('LOAD32  R13, __image_end', 'The BSS: zeroed');
    emit('LOAD32  R12, __bss_bytes / 4');
    emit('JUMP.Z  R12, $done');
    emitLabel(loop);
    emit('ST32    (R13++), R0');
    emit('SUB     R12, 1');
    emit('BRA.NZ  R12, $loop');
    emitLabel(done);
  }

  /// `--type os` (PM-632): the OS takes vectors 1-15 from StubOS. Its
  /// startup code copies the slots of [_emitOsVectorSlots] over them, with
  /// MBOX traps masked meanwhile; vector 0 stays StubOS's. StubOS's own are
  /// kept first, in `_PmLoaderVectors` (BSS), for main's return to put back
  /// (PM-704).
  void _emitOsVectorInstall() {
    final keep = newLabel('os_vectors_keep');
    final loop = newLabel('os_vectors');
    emit('DI', 'No MBOX trap while the vectors change');
    emit('LDI     R13, PmVectorTableBase + PmVectorStride', "StubOS's vector 1");
    _emitLabelAddr(12, '_PmLoaderVectors', 'Where they are kept (BSS, past the image)');
    emit('LDI     R11, 15 * PmVectorStride / 4', 'Words of vectors 1-15');
    emitLabel(keep);
    emit('LD32    R1, (R13++)');
    emit('ST32    (R12++), R1');
    emit('SUB     R11, 1');
    emit('BRA.NZ  R11, $keep');
    emit('LDI     R13, _PmOsVectors');
    emit('LDI     R12, PmVectorTableBase + PmVectorStride', 'Vector 1');
    emit('LDI     R11, 15 * PmVectorStride / 4', 'Words of vectors 1-15');
    emitLabel(loop);
    emit('LD32    R1, (R13++)');
    emit('ST32    (R12++), R1');
    emit('SUB     R11, 1');
    emit('BRA.NZ  R11, $loop');
    emit('EI');
  }

  /// `--type os` (PM-704): StubOS's vectors 1-15 again, as the startup code
  /// kept them, before main's return goes back to StubOS: a trap there (the
  /// I/O core's notify) then goes to StubOS's handler, not into the OS,
  /// which the next OS loaded overwrites. R1, the status, is kept.
  void _emitOsVectorRestore() {
    final loop = newLabel('os_vectors_back');
    emit('DI', 'No MBOX trap while the vectors change');
    _emitLabelAddr(13, '_PmLoaderVectors', "StubOS's vectors, as kept");
    emit('LDI     R12, PmVectorTableBase + PmVectorStride', 'Vector 1');
    emit('LDI     R11, 15 * PmVectorStride / 4', 'Words of vectors 1-15');
    emitLabel(loop);
    emit('LD32    R10, (R13++)');
    emit('ST32    (R12++), R10');
    emit('SUB     R11, 1');
    emit('BRA.NZ  R11, $loop');
    emit('EI');
  }

  /// `--type os`: the slots for vectors 1-15, copied into place by the
  /// startup code. As a bare program's: a vector with a handler swaps to the
  /// shadow registers and jumps to it; one without goes to
  /// `_PmOsUnexpected`, which records the trap where lib/vectors.inc's
  /// routine does and halts core 0.
  void _emitOsVectorSlots() {
    asm.add('');
    asm.add('; The OS\'s vectors 1-15 (PM-632), copied to PmVectorTableBase + 16 at startup');
    emit('.align  TRAP_STRIDE_BYTES');
    emitLabel('_PmOsVectors');
    for (var v = 1; v < backend.vectorCount; v++) {
      final handler = _trapHandlers[v];
      if (handler != null && _mboxHandlerNames.contains(handler)) {
        _emitMboxSlot(v);
        emit('.align  TRAP_STRIDE_BYTES');
        continue;
      }
      emit('FAST_ENTER_TRAP', 'Vector $v');
      if (handler != null) {
        emit('LOAD_R14_32 _$handler', 'Trap $v handler');
        emit('JMP     R14, R0', 'The handler returns from the trap');
      } else {
        emit('LD      R1, $v');
        emit('LOAD_R14_32 _PmOsUnexpected');
        emit('JMP     R14, R0');
      }
      emit('.align  TRAP_STRIDE_BYTES');
    }
    asm.add('');
    asm.add('; A trap the OS has no handler for: its return PC to 0xF4 and its vector');
    asm.add('; to 0xF8 (as lib/vectors.inc), then core 0 halts');
    emitLabel('_PmOsUnexpected');
    emit('XCHG    R14', 'R14 = the trap\'s return PC, from the shadow');
    emit('LDI     R2, 0xF4');
    emit('ST32    (R2), R14');
    emit('ADD     R2, 4');
    emit('ST32    (R2), R1');
    emit('HALT');
    asm.add('');
  }

  /// `--type program`: the heap starts where the loader says, past any
  /// libraries it put after the program (PM-620): the stub's HeapStart
  /// word, given to the allocator before main. 0 leaves the allocator to
  /// start the heap at the end of the image.
  void _emitHeapStart() {
    final done = newLabel('heap_start');
    _emitFixedAddr(14, pm.PmStubZeroPageBase + pm.PmStubZpHeapStartOffset,
        "The stub's HeapStart: where the loader says the heap starts");
    emit('LD32    R1, (R14)');
    emit('JUMP.Z  R1, $done', '0: after the image and its BSS, as the allocator does by itself');
    _emitLabelAddr(13, '_heap_ptr', "The allocator's heap break");
    emit('ST32    (R13), R1');
    emitLabel(done);
  }

  /// `--type module` and `--type library`: what position-independent code
  /// may not have. It runs inside its host, which owns the zero page, the
  /// vectors and the heap (modules.md, 7.3).
  void _checkPic(List<VarDeclNode> dataDecls, bool hasMain) {
    final what = _picKind;
    if (hasMain) {
      final instead =
          _moduleMode ? "its entry is '$moduleEntryName'" : 'it exports its pub functions';
      throw CompileError("--type $what: a $what has no 'main'; $instead");
    }
    if (_moduleMode && !_funcDecls.any((f) => f.name == moduleEntryName)) {
      throw CompileError("--type module: the module has no '$moduleEntryName'");
    }
    if (_trapHandlers.isNotEmpty) {
      throw CompileError('--type $what: a $what has no trap handlers, and no mbox handlers: the vectors belong to its host');
    }
    for (final d in dataDecls) {
      if (d.isFast && !d.isConst) {
        throw CompileError("--type $what: 'fast' global '${sourceName(d.name)}': "
            'a $what has no zero page (it belongs to its host)');
      }
    }
    if (_libraryMode) _chooseExports();
  }

  /// `--type library`: the exports, in index order. Those the `.exports`
  /// file lists keep their indices, so a program built against an older
  /// version still calls the right function; each `pub` function not yet
  /// listed is added at the end, in the order of the source. A listed
  /// export that is no longer a `pub` function is an error: taking one out
  /// is for a new major version (modules.md, 7.4).
  void _chooseExports() {
    final own = [
      for (final f in _funcDecls)
        if (f.isPub && !f.ofInterface && !f.inPrelude && f.madeFor is! GenericUse && _isOwnSource(f.loc)) f
    ];
    for (final f in own) {
      final on = (f.asWritten?.$3 ?? f.params).firstOrNull;
      if (on != null && on.name == 'this' && _isInterface(on.type)) {
        throw CompileError("--type $_picKind: '${sourceName(f.name)}' is a method of an interface with a body, which a "
                'library can\'t export: leave out its pub, or write a function that takes one')
            .at(f.loc);
      }
      if (f.isInline) {
        throw CompileError("--type $_picKind: '${sourceName(f.name)}' is inline, and an export "
                'is called through the dispatcher')
            .at(f.loc);
      }
      if (f.body == null) {
        throw CompileError("--type $_picKind: '${sourceName(f.name)}' has no body in the library's "
                'own source, so it cannot be exported')
            .at(f.loc);
      }
    }
    String exportName(FuncDeclNode f) {
      final prefix = libraryPrefix;
      return prefix != null && f.name.startsWith('$prefix$packageMark')
          ? _exportNameIn(prefix, f.name)
          : f.name;
    }

    final names = [for (final f in own) exportName(f)];
    _exportLabels
      ..clear()
      ..addEntries([for (final f in own) MapEntry(exportName(f), f.name)]);
    // A driver's exports are the driver interface's calls, in its order
    final before = _driverMode ? _checkDriver(own, exportName)
        : [for (final n in previousExports ?? const <String>[]) exportedName(n)];
    for (var i = 0; i < before.length; i++) {
      if (!names.contains(before[i])) {
        final listed = previousExports![i];
        final now = _relisted(listed, own, exportName);
        if (now != null) {
          throw CompileError(
              "--type library: '$listed' is export $i in the library's .exports file, but $now");
        }
        throw CompileError("--type library: '$listed' is export $i in the "
            "library's .exports file, but is no longer one of its pub functions: make it pub "
            'again, or raise the major version in the .exports file and take it out of the list');
      }
    }
    exports
      ..clear()
      ..addAll(before)
      ..addAll(names.where((n) => !before.contains(n)));
    final listed = {for (final f in own) exportName(f): _listedExport(f, exportName(f))};
    listedExports = [for (final n in exports) listed[n] ?? n];
    if (exports.isEmpty) {
      throw CompileError('--type library: the library has no pub functions to export');
    }
  }

  /// The name library [prefix] exports its function [name] by: without the
  /// package, also in the parameter types of an overloaded function's version.
  String _exportNameIn(String prefix, String name) {
    final own = name.substring(prefix.length + packageMark.length);
    final i = own.indexOf(overloadMark);
    if (i < 0) return own;
    final types = own.substring(i + overloadMark.length).replaceAllMapped(
        RegExp('(^|\\.|ref_)${RegExp.escape(prefix)}\\.'), (m) => m[1]!);
    return '${own.substring(0, i)}$overloadMark$types';
  }

  /// How the `.exports` file lists [f], whose export name is [name]: a version
  /// of an overloaded function with its parameter types, as the source writes
  /// them (see [exportedName]).
  String _listedExport(FuncDeclNode f, String name) {
    if (!name.contains(overloadMark)) return name;
    final own = libraryPrefix == null ? null : '$libraryPrefix$packageMark';
    final types = [
      for (final p in f.params)
        if (!(p.name == 'this' && !f.isStatic))
          '${p.isRefArray ? 'ref ' : ''}'
              '${(own == null ? cleanName(p.type) : cleanName(p.type).replaceFirst(own, '')).replaceAll(packageMark, '.')}'
              '${p.isOpenArr ? '[]' * p.openRank : ''}'
    ];
    return '${withoutOverload(name)}(${types.join(', ')})';
  }

  /// Why the listed export [listed] isn't one of the library's by its name,
  /// when the function is still there: it got another version, so each is
  /// listed with its parameter types now, or it has only one left. Null: it
  /// is gone. The file is corrected by hand, as only the author knows which
  /// version programs already call by the index.
  String? _relisted(String listed, List<FuncDeclNode> own, String Function(FuncDeclNode) exportName) {
    final plain = listed.split('(').first;
    if (plain != listed) {
      for (final f in own) {
        if (exportName(f) == plain && overloadName(plain, _paramTypes(f)) == exportedName(listed)) {
          return "that function has only one version now: write '$plain' in its place";
        }
      }
      return null;
    }
    final versions = [
      for (final f in own)
        if (withoutOverload(exportName(f)) == plain) "'${_listedExport(f, exportName(f))}'"
    ];
    if (versions.isEmpty) return null;
    return 'that function has more than one version now: write the one it was in its place, '
        '${versions.join(' or ')}, so that programs built before still call it';
  }

  /// `--type driver` (PM-622): the driver's pub functions are exactly the
  /// calls of the driver interface, each with the same signature. Returns
  /// the calls' names in index order (the interface's order).
  List<String> _checkDriver(List<FuncDeclNode> own, String Function(FuncDeclNode) exportName) {
    final mark = '$driverReference$packageMark';
    final calls = [
      for (final f in _funcDecls)
        if (f.name.startsWith(mark) && f.body == null) f
    ];
    if (calls.length != pm.PmDrvCount) {
      throw CompileError('the driver interface ($driverInterfaceShown) has ${calls.length} calls, '
          'not PmDrvCount (${pm.PmDrvCount})');
    }
    final mine = {for (final f in own) exportName(f): f};
    final names = <String>[];
    for (final call in calls) {
      final name = call.name.substring(mark.length);
      names.add(name);
      final f = mine[name];
      if (f == null) {
        throw CompileError("--type driver: the driver has no pub '$name': a driver exports every "
            'call of the driver interface ($driverInterfaceShown)');
      }
      if (_signatureKey(f) != _signatureKey(call)) {
        throw CompileError("--type driver: '$name' is ${_signatureShown(f)}, and the driver "
                "interface's is ${_signatureShown(call)}")
            .at(f.loc);
      }
    }
    for (final f in own) {
      if (!names.contains(exportName(f))) {
        throw CompileError("--type driver: '${exportName(f)}' is pub, and a driver exports only the "
                "calls of the driver interface ($driverInterfaceShown): make it not pub")
            .at(f.loc);
      }
    }
    return names;
  }

  /// Where the driver interface is, as messages show it.
  static const driverInterfaceShown = 'lib/particleman/device/driver';

  /// What a function takes and returns, for comparing two signatures.
  String _signatureKey(FuncDeclNode f) => [
        '${f.retType}${f.retPtr ? '[]' : ''}${f.retRefArray ? ' ref' : ''}',
        for (final p in f.params)
          '${p.type}${p.isPtr ? ' ref' : ''}${p.isOpenArr ? ' [${p.openRank}]' : ''}'
              '${p.isRefArray ? ' refs' : ''}',
      ].join(', ');

  /// A function's signature, as messages show it.
  String _signatureShown(FuncDeclNode f) {
    final ret = f.retType;
    final shownRet = ret is List
        ? '(${[for (final e in ret) sourceName((e as TupleElemType).$1)].join(', ')})'
        : '${sourceName(ret as String)}${f.retPtr ? '[]' : ''}';
    final params = [
      for (final p in f.params) '${sourceName(p.type)}${p.isOpenArr ? '[]' * p.openRank : ''}'
    ].join(', ');
    return '$shownRet ($params)';
  }

  /// Whether the declaration at [loc] (`file:line:col`) is in one of
  /// [exportSources].
  bool _isOwnSource(String? loc) {
    if (loc == null) return false;
    final col = loc.lastIndexOf(':');
    if (col <= 0) return false;
    final line = loc.lastIndexOf(':', col - 1);
    return line > 0 && exportSources.contains(loc.substring(0, line));
  }

  /// `--type module` and `--type library`: allocation uses the host's
  /// allocator (PM-619). Each call of the runtime's allocator in the code of
  /// [funcName] (from asm line [from]) becomes a call of the host's, through
  /// the [hostImportName] import, as a library's function is called. Any
  /// other runtime routine is an error.
  void _routeAllocation(String funcName, int from) {
    final call = RegExp(r'RCALL\s+_(rt_\w+)');
    for (var i = from; i < asm.length; i++) {
      final m = call.firstMatch(asm[i]);
      if (m == null) continue;
      final routine = m.group(1)!;
      String? export;
      for (final e in hostExports.entries) {
        if (e.value == routine) export = e.key;
      }
      if (export == null) {
        throw CompileError("--type $_picKind: '${sourceName(funcName)}' calls the runtime's "
            "'$routine', which a $_picKind has no way to reach");
      }
      _usesHost = true;
      final mark = asm.length;
      final slot = dynamicLibraries.length;
      _emitLabelAddr(13, '_PmImportSlot$slot', 'The host');
      emit('LD32    R13, (R13)', "Its allocator's dispatcher (the loader wrote it)");
      emitImmediate(12, hostExports.keys.toList().indexOf(export));
      emit('JMP     R13, R14', "The host's $export");
      final lines = asm.sublist(mark);
      asm.removeRange(mark, asm.length);
      asm.replaceRange(i, i + 1, lines);
      i += lines.length - 1;
    }
  }

  /// `--type module` and `--type library`: the image header, for an image
  /// that loads anywhere (LoadAddress 0). A mini program starts at
  /// [moduleEntryName]; a library's entry is its dispatcher, and its header
  /// gives its export table and version. The code is assembled at
  /// PmModuleBuildBase, a pasm define (PmWorkerProgramBase unless given);
  /// the packer assembles it at a second base and lists every word that
  /// differs, an address, in the relocation table
  /// (firmware/particleman/image/pm_image.py link).
  void _emitPicImage() {
    final library = _libraryMode;
    final entry = library ? '_PmDispatch' : '_$moduleEntryName';
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add(library
        ? '; ParticleMan dynamic library image (--type library): position-independent'
        : '; ParticleMan mini program image (--type module): position-independent');
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add('.ifndef PmModuleBuildBase');
    asm.add('.define PmModuleBuildBase PmWorkerProgramBase');
    asm.add('.endif');
    asm.add('.org    PmModuleBuildBase');
    emitLabel('_PmImageStart');
    emit('.word   PmImageMagic', 'Magic');
    emit('BRA     $entry', 'EntryBranch: a jump to the image + 4 runs it');
    final kind = _monitorMode
        ? 'PmKindMonitor'
        : !library
            ? 'PmKindMiniProgram'
            : _driverMode
                ? 'PmKindDriver'
                : 'PmKindLibrary';
    emit('.half   PmImageFormatVersion, $kind',
        'FormatVersion, Kind');
    emit('.word   0', 'CapsRequired');
    emit('.half   PmAbiVersion, 0', 'AbiVersion, Flags');
    emit('.word   __image_end - _PmImageStart', 'Size (the packer adds the relocation table)');
    emit('.word   0', 'BssBytes: the globals are in the image');
    emit('.word   0', 'StackBytes: the host\'s stack');
    emit('.word   0', 'LoadAddress: 0, it loads anywhere');
    emit('.word   $entry - _PmImageStart',
        library ? 'Entry: the dispatcher' : 'Entry: $moduleEntryName');
    emit('.word   _PmImageName - _PmImageStart', 'Name');
    _picTablesLine = asm.length;
    _emitPicTables();
    if (library) {
      emit('.half   ${libraryVersion.$1}, ${libraryVersion.$2}',
          'LibVersionMajor, LibVersionMinor (the .exports file)');
    } else {
      emit('.half   0, 0', 'LibVersionMajor, LibVersionMinor');
    }
    emit('.word   0, 0', 'HeaderChecksum, FileChecksum: the packer fills them in');
    emitLabel('_PmImageName');
    emit('.asciz  "${_escapeAsmString(imageName)}"');
    emit('.align  4');
    asm.add('');
  }

  @override
  bool _inDynamicLibrary(String name) =>
      _libraryOf(name) != null ||
      (driverReference != null && name.startsWith('$driverReference$packageMark'));

  /// The library imported `dynamic` that declares [name], if any.
  /// The methods of a type made from a generic type are not in it: each
  /// program has the ones it uses.
  ImportedLibrary? _libraryOf(String name) {
    if (_genericMethods.contains(name)) return null;
    for (final lib in dynamicLibraries.values) {
      if (name.startsWith('${lib.prefix}$packageMark')) return lib;
    }
    return null;
  }

  /// A call of function [name]: `RCALL`, or for a function of a library
  /// imported `dynamic`, a call of the library's dispatcher with the
  /// export's index in R12. The dispatcher's address is in the library's
  /// import slot, which the loader fills (modules.md, 7.5). The arguments
  /// are already in R1-R4 and on the stack, and a call may clobber R12-R14.
  void _emitCall(String name) {
    if (name == builtinOsCall && _builtinOsCall) {
      // The OS call (PM-646, 647): the stub or the kernel serves TRAP 1, which
      // keeps R3-R10 and R15 and clobbers no more than a call may
      emit('TRAP    1', 'osCall: R1 = the result, R2 = the error');
      return;
    }
    final lib = _libraryOf(name);
    if (lib == null) {
      emit('RCALL   _$name');
      return;
    }
    final export = _exportNameIn(lib.prefix, name);
    final index = lib.indices[export];
    if (index == null) {
      throw CompileError("'${sourceName(name)}' is not an export of library '${lib.name}' "
          '${lib.version.$1}.${lib.version.$2} (its .exports file): is it pub? Build the library '
          'again, then this');
    }
    final slot = dynamicLibraries.keys.toList().indexOf(lib.prefix);
    _emitLabelAddr(13, '_PmImportSlot$slot', "Library '${lib.name}'");
    emit('LD32    R13, (R13)', 'Its dispatcher (the loader wrote it)');
    emitImmediate(12, index);
    emit('JMP     R13, R14', "Call '${sourceName(name)}': export $index of '${lib.name}'");
  }

  /// The import table (modules.md, 7.5): the count, then for each library
  /// its slot, its name and the version this was built against; then the
  /// names, and the slots, which the loader fills with each library's
  /// dispatcher address.
  void _emitImportTable() {
    final libs = [
      for (final lib in dynamicLibraries.values) (lib.name, lib.version.$1, lib.version.$2),
      if (_usesHost) (hostImportName, pm.PmHostVersionMajor, pm.PmHostVersionMinor),
    ];
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add('; Import Table');
    asm.add(
        '; ------------------------------------------------------------------------------');
    emit('.align  4');
    emitLabel('_PmImports');
    emit('.word   ${libs.length}', 'Count');
    for (var k = 0; k < libs.length; k++) {
      emit('.word   _PmImportSlot$k - _PmImageStart, _PmImportName$k - _PmImageStart',
          "Library '${libs[k].$1}': Slot, Name");
      emit('.half   ${libs[k].$2}, ${libs[k].$3}',
          'VersionMajor, VersionMinor: the version built against');
    }
    for (var k = 0; k < libs.length; k++) {
      emitLabel('_PmImportName$k');
      emit('.asciz  "${_escapeAsmString(libs[k].$1)}"');
    }
    emit('.align  4');
    for (var k = 0; k < libs.length; k++) {
      emitLabel('_PmImportSlot$k');
      emit('.word   0', "Library '${libs[k].$1}': its dispatcher's address, which the loader writes");
    }
    asm.add('');
  }

  /// The header line of a module or library giving its Exports, Imports
  /// and Relocs offsets.
  void _emitPicTables() {
    final hasImports = dynamicLibraries.isNotEmpty || _usesHost;
    final imports = hasImports ? '_PmImports - _PmImageStart' : '0';
    if (_libraryMode) {
      emit('.word   _PmExports - _PmImageStart, $imports, 0',
          'Exports; ${hasImports ? 'Imports' : 'Imports: none'}; Relocs: the packer adds them');
    } else if (hasImports) {
      emit('.word   0, $imports, 0', 'Exports: none; Imports; Relocs: the packer adds them');
    } else {
      emit('.word   0, 0, 0', 'Exports, Imports, Relocs: the packer adds the relocations');
    }
  }

  /// `--type library`: the dispatcher (modules.md, 7.4). A call puts the
  /// export's index in R12 and calls it like a function, so R1-R4, the
  /// stack (with a fifth argument and up) and R14 are the function's own;
  /// the dispatcher uses only R11-R13, which a call may clobber. An index
  /// past the last export returns 0 in R1 and PmErrBadCall in R2.
  ///
  /// A library with start code (start_values.dart) runs it at its first call
  /// (AT-733), with that call's registers kept. The index PmLibEnd, past any
  /// export, runs its end if it has started (AT-734): core 0's kernel calls it
  /// before it frees a library. A library without start code answers it like
  /// any index past the last.
  void _emitDispatcher() {
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add('; Dispatcher: R12 is the index of the export to call');
    asm.add(
        '; ------------------------------------------------------------------------------');
    emitLabel('_PmDispatch');
    final starts = _libraryMode && _hasStartCode;
    if (starts) {
      emit('LEA     R11, _PmStarted', 'The start (AT-733): once, at the first call');
      emit('LD32    R11, (R11)');
      emit('JUMP.Z  R11, _PmDispatchStart');
      emitLabel('_PmDispatchGo');
    }
    emit('LD      R11, R12', 'The index');
    emitImmediate(13, exports.length);
    emit('SLT     R11, R13', 'Unsigned: 1 when the index is below the count');
    emit('JUMP.Z  R11, _PmDispatchBad', 'Past the last export: an error');
    emit('JTBL    R12, 4', 'A 2-word branch per export, in index order');
    for (var i = 0; i < exports.length; i++) {
      emit('BRA     _${_exportLabels[exports[i]]}', 'Export $i: ${exports[i]}');
    }
    emitLabel('_PmDispatchBad');
    if (starts) {
      emit('LD      R13, R12');
      emit('ADD     R13, 1', 'PmLibEnd is 0xFFFFFFFF (LOAD32 would change R14)');
      emit('JUMP.Z  R13, _PmDispatchEnd', 'The library ends (AT-734)');
      emitLabel('_PmDispatchError');
    }
    emit('LD      R1, 0');
    emitImmediate(2, pm.PmErrBadCall);
    emit('RRET', 'PmErrBadCall in R2');
    if (starts) {
      emitLabel('_PmDispatchStart');
      emit('LD      R13, R12');
      emit('ADD     R13, 1', 'PmLibEnd is 0xFFFFFFFF (LOAD32 would change R14)');
      emit('JUMP.Z  R13, _PmDispatchError', 'It ends, and never started');
      for (final r in [14, 12, 4, 3, 2, 1]) {
        emit('PUSH32  R$r', r == 14 ? 'The call, kept while the start runs' : '');
      }
      emit('LEA     R11, _PmStarted');
      emit('LD      R12, 1');
      emit('ST32    (R11), R12');
      emit('RCALL   _$_startFunc');
      for (final r in [1, 2, 3, 4, 12, 14]) {
        emit('POP32   R$r');
      }
      emit('JUMP    _PmDispatchGo');
      emitLabel('_PmDispatchEnd');
      emit('PUSH32  R14');
      emit('LEA     R11, _PmStarted');
      emit('ST32    (R11), R0', 'Not started any more');
      emit('RCALL   _$_endFunc');
      emit('LD      R1, 0');
      emit('LD      R2, 0');
      emit('POP32   R14');
      emit('RRET');
      emit('.align  4');
      emitLabel('_PmStarted');
      emit('.word   0');
    }
    asm.add('');
  }

  /// A program that is its libraries' host (PM-619): a routine for each
  /// host export, which calls the runtime's allocator routine and returns.
  /// The dispatcher branches to these, not to the allocator itself, since
  /// the allocator is in lib/alloc.asm, and a branch to a label outside the
  /// file is an error to pasm_lint (a call is not).
  void _emitHostExports() {
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add("; The host's exports: its allocator, for its libraries");
    asm.add(
        '; ------------------------------------------------------------------------------');
    for (final e in hostExports.entries) {
      emitLabel('_PmHost.${e.key}');
      emit('PUSH32  R14', 'Preserve return address link');
      emit('RCALL   _${e.value}');
      emit('POP32   R14', 'Restore return address link');
      emit('RRET');
    }
    asm.add('');
  }

  /// `--type library`: the export table (the PmExports layout): the count
  /// and the dispatcher's offset, then the offset of each export's name.
  void _emitExportTable() {
    asm.add(
        '; ------------------------------------------------------------------------------');
    asm.add('; Export Table');
    asm.add(
        '; ------------------------------------------------------------------------------');
    emit('.align  4');
    emitLabel('_PmExports');
    emit('.word   ${exports.length}', 'Count');
    emit('.word   _PmDispatch - _PmImageStart', 'Dispatcher');
    for (var i = 0; i < exports.length; i++) {
      emit('.word   _PmExportName$i - _PmImageStart', 'Export $i');
    }
    for (var i = 0; i < exports.length; i++) {
      emitLabel('_PmExportName$i');
      emit('.asciz  "${_escapeAsmString(exports[i])}"');
    }
    asm.add('');
  }

  /// The startup code the reset vector jumps to: sets the stack pointer,
  /// gives the `fast` globals their starting values, and jumps to main
  /// (whose epilogue halts if it returns).
  void _emitStartup() {
    asm.add('; Startup code');
    emitLabel('_start');
    emitImmediate(15, stackTop);
    emit('; Stack pointer set to 0x${stackTop.toRadixString(16).toUpperCase().padLeft(8, '0')} (--stack-top)');
    _emitFastStartingValues();
    _emitStartCall();
    if (_mboxHandlerNames.isNotEmpty) emit('EI', 'MBOX traps from here on');
    emit('JUMP    _main', 'Run the program');
    asm.add('');
  }

  /// The slot of vector [v], which has an mbox handler: a jump to its entry
  /// code. An `MBOX` trap leaves R14 alone (the return PC is in EPC), so R14
  /// goes on the stack before the jump uses it.
  void _emitMboxSlot(int v) {
    emit('PUSH32  R14', "The interrupted code's R14");
    emit('LOAD_R14_32 _mbox_entry_$v', "The entry code of '${sourceName(_trapHandlers[v]!)}'");
    emit('JMP     R14, R0', 'It returns with RETI');
  }

  /// A program's handlers, for the worker stub (`HandlerTable`): 16 words by
  /// vector, each the entry code's address or 0. The stub jumps there with
  /// every register as the trap left it but R14, which it leaves on the stack.
  void _emitProgramHandlers() {
    if (_trapHandlers.isEmpty) return;
    asm.add('');
    for (final v in _trapHandlers.keys.toList()..sort()) {
      final handler = _trapHandlers[v]!;
      if (_mboxHandlerNames.contains(handler)) continue;
      emitLabel('_trap_entry_$v');
      emit('POP32   R14', "The TRAP's return address");
      emit('FAST_ENTER_TRAP');
      emit('LOAD_R14_32 _$handler', 'Trap $v handler');
      emit('JMP     R14, R0', 'The handler returns from the trap');
    }
    _emitMboxEntries();
    emit('.align  4');
    emitLabel('_PmHandlers');
    for (var v = 0; v < 16; v++) {
      final handler = _trapHandlers[v];
      emit(handler == null
          ? '.word   0'
          : '.word   ${_mboxHandlerNames.contains(handler) ? '_mbox_entry_$v' : '_trap_entry_$v'}');
    }
  }

  /// The entry code of each mbox handler. It keeps on the stack every
  /// register a call may change, calls the handler as an ordinary function
  /// (which keeps R5-R10 itself) and returns with `RETI`. Not in the shadow
  /// registers: an `MBOX` may come while a trap handler is using them.
  void _emitMboxEntries() {
    for (final v in _trapHandlers.keys.toList()..sort()) {
      final handler = _trapHandlers[v]!;
      if (!_mboxHandlerNames.contains(handler)) continue;
      const kept = [1, 2, 3, 4, 11, 12, 13];
      asm.add("; Vector $v: an MBOX for '${sourceName(handler)}'");
      emitLabel('_mbox_entry_$v');
      for (final r in kept) {
        emit('PUSH32  R$r');
      }
      if (hardFloat) {
        // An f32 operation of the interrupted code may be half done
        for (final f in _floatScratch) {
          emit('FMV.X.W R1, F$f');
          emit('PUSH32  R1');
        }
      }
      emit('LDIS    R1, NI_MBOX_VALUE');
      emit('LD32    R1, (R1)', 'The value');
      emit('LDIS    R2, NI_MBOX_SOURCE');
      emit('LD32    R2, (R2)');
      emit('LDI     R3, 0xFF');
      emit('AND     R2, R3', 'The core that sent it');
      emit('RCALL   _$handler');
      if (hardFloat) {
        for (final f in _floatScratch.reversed) {
          emit('POP32   R1');
          emit('FMV.W.X F$f, R1');
        }
      }
      for (final r in kept.reversed) {
        emit('POP32   R$r');
      }
      emit('POP32   R14', 'As the vector kept it');
      emit('RETI', 'To the interrupted code, MBOX traps on again');
      asm.add('');
    }
  }

  void genFunc(FuncDeclNode func) {
    // Every function starts from the program's global scope
    _globalScope?.restore(this);
    currentFuncName = func.name;
    currentFuncRet = (cleanType(func.retType), func.retPtr);
    asm.add(
        '; ------------------------------------------------------------------------------');
    final funcStart = asm.length;
    asm.add('; Function: ${func.name}');
    asm.add(
        '; ------------------------------------------------------------------------------');
    emitLabel('_${func.name}');
    _debugFunction(func);

    locals = {};
    stackOffset = 0;
    regLocals = {};
    savedRegs = [];

    // An mbox handler is an ordinary function: _emitMboxEntries calls it
    final isHandler = func.trapExpr != null && !func.isMbox;
    if (func.name == 'main') {
      // The startup code (_start) has set the stack pointer
      if (_fixedImage) {
        // Called by the startup code, which exits with main's result
        emit('PUSH32  R14', 'Preserve return address link');
        stackOffset = 4;
      }
      if (func.params.isNotEmpty) {
        // There is no command line: 'args' is empty
        emit('LD      R1, 0', 'args: no strings');
        emit('LD      R2, 0', 'args.len = 0');
      }
      _debugFrame(caller: _fixedImage);
    } else if (isHandler) {
      // Entered by a jump from its vector: there is no return address to
      // keep (the trap's is in the shadow R14, restored by FAST_EXIT_TRAP)
      _debugFrame(caller: false);
    } else {
      emit('PUSH32  R14', 'Preserve return address link');
      stackOffset = 4;
      _debugFrame(caller: true);
    }

    // Locals in registers (reg_locals.dart): R5-R10 are the caller's, so
    // those used are kept first (a bare main never returns: none kept)
    regLocals = _pickRegLocals(func);
    idxFacts = [];
    lengthAliases = _lengthAliases(func);
    volatileNames = {for (final d in _dataDecls) if (d.isVolatile) d.name};
    if (func.body != null) {
      rewriteTree(func.body!, (x) {
        if (x is VarDeclNode && x.isVolatile) volatileNames.add(x.name);
        return x;
      }, intoLambdas: true);
    }
    if (regLocals.isNotEmpty && !(func.name == 'main' && !_fixedImage)) {
      savedRegs = regLocals.values.toList()..sort();
      for (final r in savedRegs) {
        emit('PUSH32  R$r', 'Keep the caller\'s R$r (a local lives in it)');
        stackOffset += 4;
      }
    }

    openArrays.clear();
    dynamicArrays.clear();
    borrowedParams.clear();
    openRanks.clear();
    affineState = {};
    var rIdx = 1;
    for (final p in func.params) {
      final pType = p.type;
      final pPtr = p.isPtr;
      final pName = p.name;
      final isOpenArr = p.isOpenArr;
      final cleanPt = cleanName(pType);
      final isRef = (structs.containsKey(cleanPt) && !pPtr) || isOpenArr;
      types[pName] = TypeInfo(pType, pPtr, isRef, p.isRefArray);
      // The parameter hides a global array (or a bound one) of its name:
      // its lengths and its address are the global's, not the parameter's
      arrayLens.remove(pName);
      arrayDims.remove(pName);
      boundAddrs.remove(pName);
      borrowedParams.add(pName);
      if (isOpenArr && regLocals.containsKey(pName)) {
        // Its address and length in registers (step 1b)
        openArrays.add(pName);
        emit('LD      R${regLocals[pName]}, R$rIdx', "Open array '$pName' in R${regLocals[pName]}");
        rIdx++;
        emit('LD      R${regLocals[lenName(pName)]}, R$rIdx',
            "Its length in R${regLocals[lenName(pName)]}");
        rIdx++;
      } else if (isOpenArr) {
        openArrays.add(pName);
        _bindParamSlot(rIdx, pName, "Spill open array ptr '$pName'");
        rIdx++;
        _bindParamSlot(rIdx, lenName(pName), "Spill open array len '$pName'");
        rIdx++;
        if (p.openRank > 1) openRanks[pName] = p.openRank;
        for (var k = 1; k < p.openRank; k++) {
          _bindParamSlot(rIdx, lenName(pName, k), "Spill open array len $k of '$pName'");
          rIdx++;
        }
      } else if (regLocals.containsKey(pName)) {
        emit('LD      R${regLocals[pName]}, R$rIdx', "Param '$pName' in R${regLocals[pName]}");
        rIdx++;
      } else if (_isWide(pType, pPtr)) {
        _bindParam64(rIdx, pName);
        rIdx += 2;
      } else {
        _bindParamSlot(rIdx, pName, "Spill param '$pName'");
        rIdx++;
      }
    }

    // Local constants may size local arrays: work the dimensions out first
    _enterFunctionScope(func);

    // Allocate the function's local stack frame
    _allocateLocalFrame(func.name, func.scopes);
    // The locals in registers start as 0, as the frame's words do
    final paramNames = {
      for (final p in func.params) ...[p.name, if (p.isOpenArr) lenName(p.name)]
    };
    for (final e in regLocals.entries) {
      if (!paramNames.contains(e.key)) emit('LD      R${e.value}, 0', "'${sourceName(e.key)}' in R${e.value}");
    }

    final coroSteps = <(int, AstNode)>[];
    if (func.body != null) {
      _collectCoroutineSteps(func.body!, coroSteps);
    }

    // A task dispatches on its state's continuation counter
    currentFuncIsTask = func.isTask;
    if (func.isTask) {
      emit('; Coroutine entry continuation dispatch');
      final taskRef = VarAccessNode(func.params.first.name);
      _emitLvalueAddr(taskRef, 14);
      emit('LD16     R1, (R14)', 'Read continuation counter');
      final lblEntry0 = '._step_${func.name}_0';
      final lblSkip0 = newLabel('coro_skip');
      emit('LD       R3, R1', 'Copy lc for check');
      emit('SEQ      R3, R0', 'Check if initial entry (lc == 0)');
      emit('FBRA.Z   R3, $lblSkip0', 'Hop if not lc == 0');
      emit('JUMP    $lblEntry0', 'Wide branch to initial entry');
      emitLabel(lblSkip0);
      final seen = <int>{};
      for (final (sVal, _) in coroSteps) {
        if (seen.add(sVal)) {
          final lblS = '._step_${func.name}_$sVal';
          final lblSkipS = newLabel('coro_skip');
          emitImmediate(2, sVal);
          emit('LD       R3, R1', 'Copy lc for check');
          emit('SEQ      R3, R2', 'Check step $sVal');
          emit('FBRA.Z   R3, $lblSkipS', 'Hop if not matched');
          emit('JUMP    $lblS', 'Wide branch to step $sVal');
          emitLabel(lblSkipS);
        }
      }
      emitLabel(lblEntry0);
    }

    _debugParams(func);
    genBlock(func.body!);

    if (func.isTask) {
      // Falling off the end, or 'return;', ends the task
      emitLabel('._task_end_${func.name}');
      emit('; Coroutine fallthrough completion (PK_ENDED)');
      final taskRef = VarAccessNode(func.params.first.name);
      _emitLvalueAddr(taskRef, 14);
      emit('LD16     (R14), R0', 'Reset continuation counter (lc = 0)');
      final ended = _pkStatus('PK_ENDED');
      emitImmediate(1, ended);
    }

    emitLabel('._epilogue_${func.name}');
    if (func.name == 'main' && !_fixedImage) {
      if (stackOffset > 0) {
        emitImmediate(14, stackOffset);
        emit('ADD     R15, R14', 'Deallocate stack frame');
      }
      final spinLbl = '._halt_${func.name}';
      emitLabel(spinLbl);
      emit('JUMP    $spinLbl', 'Halt loop upon main completion');
    } else if (isHandler) {
      if (stackOffset > 0) {
        emitImmediate(14, stackOffset);
        emit('ADD     R15, R14', 'Deallocate stack frame');
      }
      emit('FAST_EXIT_TRAP', 'Return from the trap');
    } else {
      final frameLocals = stackOffset - 4 - savedRegs.length * 4;
      if (frameLocals > 0) {
        emitImmediate(14, frameLocals);
        emit('ADD     R15, R14', 'Deallocate locals and spilled params');
      }
      for (final r in savedRegs.reversed) {
        emit('POP32   R$r', 'The caller\'s R$r');
      }
      _debugNote('leave');
      emit('POP32   R14', 'Restore return address link');
      emit('RRET', 'Return to caller');
    }
    _debugNote('end');
    // The peephole pass (step 7), but never over inline assembly
    var hasAsm = false;
    rewriteTree(func.body!, (x) {
      if (x is AsmNode) hasAsm = true;
      return x;
    }, intoLambdas: true);
    if (optimize && !hasAsm) _peephole(funcStart);
    asm.add('');
  }

  void genBlock(BlockNode block) {
    _enterBlock();
    _debugOpen(block);
    for (final stmt in block.stmts) {
      _factsBefore(stmt);
      genStmt(stmt);
      _debugDeclares(stmt);
    }
    _debugNote('close');
    _leaveBlock();
  }



  void _collectSwitchLabels(AstNode node, List<(int, String)> cases,
      List<String?> defaultHolder, List<String> ordered) {
    if (node is CaseLabelNode) {
      final e = node.expr;
      if (e is IntLitNode) {
        node.val = e.val;
      } else {
        node.val = _evalConstExpr(e);
      }
      node.label = newLabel('case_${node.val! < 0 ? _bits32(BigInt.from(node.val!)) : node.val}');
      _caseValues[node.label!] = _constExact(e).value;
      cases.add((node.val!, node.label!));
      ordered.add(node.label!);
    } else if (node is DefaultLabelNode) {
      node.label = newLabel('default');
      defaultHolder[0] = node.label;
      ordered.add(node.label!);
    } else if (node is BlockNode) {
      for (final s in node.stmts) {
        _collectSwitchLabels(s, cases, defaultHolder, ordered);
      }
    } else if (node is IfNode) {
      _collectSwitchLabels(node.thenBody, cases, defaultHolder, ordered);
      if (node.elseBody != null) {
        _collectSwitchLabels(node.elseBody!, cases, defaultHolder, ordered);
      }
    } else if (node is WhileNode) {
      _collectSwitchLabels(node.body, cases, defaultHolder, ordered);
    }
  }
}

/// Python `repr()` of a string, used in assembly comments.
String pyRepr(String s) {
  final quote = (s.contains("'") && !s.contains('"')) ? '"' : "'";
  final out = StringBuffer(quote);
  for (final code in s.runes) {
    final ch = String.fromCharCode(code);
    if (ch == '\\') {
      out.write('\\\\');
    } else if (ch == quote) {
      out.write('\\$quote');
    } else if (ch == '\n') {
      out.write('\\n');
    } else if (ch == '\r') {
      out.write('\\r');
    } else if (ch == '\t') {
      out.write('\\t');
    } else if (code < 0x20 || (code >= 0x7f && code <= 0xa0) || code == 0xad) {
      out.write('\\x${code.toRadixString(16).padLeft(2, '0')}');
    } else {
      out.write(ch);
    }
  }
  out.write(quote);
  return out.toString();
}

/// Python list repr of strings, used in diagnostics: `['u32', 'u32']`.
String pyListRepr(List<String> items) =>
    '[${items.map((s) => "'$s'").join(', ')}]';

/// A library a program imports `dynamic` (modules.md, 7.5), as its
/// `.exports` file gives it.
class ImportedLibrary {
  /// Its package's prefix, which its functions' internal names start with.
  final String prefix;

  /// Its name: its package's, which the loader looks for.
  final String name;

  /// The version the program is built against.
  final (int, int) version;

  /// Each export's index, by name.
  final Map<String, int> indices;

  ImportedLibrary(this.prefix, this.name, this.version, this.indices);
}
