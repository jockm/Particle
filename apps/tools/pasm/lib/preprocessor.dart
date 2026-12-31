// =============================================================================
// File: apps/tools/pasm/lib/preprocessor.dart
// Project: Particle RISC Architecture
// Description: Two-stage macro preprocessor supporting:
//   - File inclusion (.include) with cyclic dependency tracking
//   - Conditional assembly (.ifdef, .ifndef, .if, .else, .endif)
//   - Parametric macros (.macro / .endmacro) with unique label scoping (.%)
//   - Symbol definitions (.define)
//   - Arithmetic expression evaluation with operator precedence
//
// Matches exact behavior of tools/pasm.py:Preprocessor & Macro
// =============================================================================

import "dart:io";
import "isa.dart";
import "source_text.dart";

/// Encapsulates a macro definition declared via .macro <name> <params...>.
class Macro {
  final String name;
  final List<String> params;
  final List<String> lines;
  final String filename;
  final int lineno;

  /// The line in [filename] of each of [lines].
  final List<int> lineNumbers;

  Macro(this.name, this.params, this.lines, this.filename, this.lineno, [this.lineNumbers = const []]);
}

/// A line ready for assembly: its file, its line there (for a line a macro
/// expands to, the line of the call), its text, and the macros it came from
/// (innermost first; empty outside a macro).
typedef SourceLine = (String, int, String, List<MacroFrame>);

/// Preprocessor engine handling source transformation before assembly passes.
class Preprocessor {
  /// Directory paths searched in order for .include directives.
  final List<String> includeDirs;

  /// Global symbol defines registered via -D flags or .define directives.
  final Map<String, int> defines;

  /// Macro registry mapping uppercase macro names to their definitions.
  final Map<String, Macro> macros = {};

  /// How many macro calls inside each other are too many: one that calls
  /// itself would never end.
  static const maxMacroDepth = 100;
  int _macroDepth = 0;

  /// Monotonically increasing counter for unique macro-local label generation (.%).
  int macroCounter = 0;

  /// Optional in-memory file overlays (canonical path -> lines) used by pasm_lsp
  /// to preprocess unsaved editor buffers without writing to disk.
  final Map<String, List<String>> fileOverlays;

  Preprocessor({
    List<String>? includeDirs,
    Map<String, int>? defines,
    Map<String, List<String>>? fileOverlays,
  })  : includeDirs = includeDirs ?? ["."],
        defines = defines ?? {},
        fileOverlays = fileOverlays ?? {};

  /// Safely resolves a file path to its canonical path if it exists on disk,
  /// or returns its absolute normalized path for in-memory overlay files.
  String canonicalPath(String path) {
    final f = File(path);
    if (f.existsSync()) {
      return f.resolveSymbolicLinksSync();
    }
    return f.absolute.path;
  }

  /// Resolves an include path against:
  /// 1. Directory of current file
  /// 2. Raw relative path
  /// 3. Configured include directories
  /// 4. Basename inside include directories
  String resolveInclude(String currentFile, String incPath) {
    final candidates = <String>[
      "${File(currentFile).parent.path}/$incPath",
      incPath,
    ];
    for (final idir in includeDirs) {
      candidates.add("$idir/$incPath");
      final base = incPath.split("/").last.split(r"\\").last;
      candidates.add("$idir/$base");
    }

    for (final c in candidates) {
      final f = File(c);
      if (f.existsSync()) {
        return f.resolveSymbolicLinksSync();
      }
      final absCand = f.absolute.path;
      if (fileOverlays.containsKey(absCand)) {
        return absCand;
      }
    }
    throw AssemblerError("Include file not found: $incPath", null, null, "include");
  }

  /// Parses and evaluates an arithmetic expression supporting symbols, defines,
  /// register aliases, bitwise operations, shifts, and standard precedence.
  int parseExpr(String exprStr, Map<String, int> symbols) {
    final expr = exprStr.trim();
    if (expr.isEmpty) throw AssemblerError("Empty expression", null, null, "expression");

    // A register anywhere is reported first, then the first symbol that isn't
    // defined, then a mistake in the form
    String? undefined;
    for (final m in _token.allMatches(expr)) {
      final tok = m[0]!;
      if (regMap.containsKey(tok.toLowerCase())) {
        throw AssemblerError("'$tok' is a register; a value is expected here", null, null, "register");
      }
      if (_valueOf(tok, symbols) == null) undefined ??= tok;
    }
    if (undefined != null) {
      throw AssemblerError("undefined symbol '$undefined'", null, null, "undefined-symbol", const [], undefined);
    }

    try {
      return _Expression(expr, (tok) => _valueOf(tok, symbols)!).value();
    } catch (e) {
      throw AssemblerError("Invalid expression '$expr'", null, null, "expression");
    }
  }

  static final _token = RegExp(r"[A-Za-z0-9_\.]+");

  /// The value of a name or a number, or null.
  int? _valueOf(String tok, Map<String, int> symbols) => symbols[tok] ?? defines[tok] ?? _parseLiteral(tok);

  /// Parses a single token integer literal (0x hex, 0b binary, decimal).
  int? _parseLiteral(String s) {
    if (s.startsWith("0x") || s.startsWith("0X")) return int.tryParse(s.substring(2), radix: 16);
    if (s.startsWith("0b") || s.startsWith("0B")) return int.tryParse(s.substring(2), radix: 2);
    return int.tryParse(s);
  }

  /// Runs [f], giving an error that has no place the place [file]:[lno].
  T _located<T>(String file, int lno, T Function() f) {
    try {
      return f();
    } on AssemblerError catch (e) {
      if (e.lineno == null) throw e.at(file, lno);
      rethrow;
    }
  }

  /// Processes source lines recursively, expanding macros and resolving includes.
  /// Matches exact recursion semantics of tools/pasm.py:Preprocessor.process.
  List<SourceLine> process(String filename, [List<String>? lines, Set<String>? visited]) {
    visited ??= <String>{};
    final absPath = canonicalPath(filename);

    List<String> rawLines;
    if (lines == null) {
      if (visited.contains(absPath)) return [];
      visited.add(absPath);
      if (fileOverlays.containsKey(absPath)) {
        rawLines = fileOverlays[absPath]!;
      } else if (fileOverlays.containsKey(filename)) {
        rawLines = fileOverlays[filename]!;
      } else {
        rawLines = File(absPath).readAsLinesSync();
      }
    } else {
      rawLines = lines;
    }

    final expanded = <SourceLine>[];
    final condStack = <bool>[];
    // The line of each open .if, .ifdef or .ifndef
    final condLines = <int>[];
    bool inMacro = false;
    String macroName = "";
    List<String> macroParams = [];
    final macroBody = <String>[];
    final macroLines = <int>[];
    int macroStartLine = 0;

    for (int lno = 1; lno <= rawLines.length; lno++) {
      final raw = rawLines[lno - 1];
      // Strip comments (semicolon to end of line, not in a string)
      final line = stripComment(raw).trim();
      if (line.isEmpty) continue;

      // Evaluate active condition status from conditional stack
      final active = condStack.isEmpty ? true : condStack.every((c) => c);

      // Inside a macro definition every line up to .endmacro is kept as it
      // is, conditionals and .define included, so they take effect each time
      // the macro is expanded (with its arguments substituted)
      if (inMacro && line.split(RegExp(r"\s+"))[0].toLowerCase() != ".endmacro") {
        macroBody.add(raw);
        macroLines.add(lno);
        continue;
      }

      // Preprocessor directive handling
      if (line.startsWith(".")) {
        final parts = line.split(RegExp(r"\s+"));
        final directive = parts[0].toLowerCase();
        final arg = parts.length > 1 ? line.substring(parts[0].length).trim() : "";

        if (directive == ".ifdef") {
          condStack.add(defines.containsKey(arg));
          condLines.add(lno);
          continue;
        } else if (directive == ".ifndef") {
          condStack.add(!defines.containsKey(arg));
          condLines.add(lno);
          continue;
        } else if (directive == ".if") {
          final val = _located(absPath, lno, () => parseExpr(arg, defines));
          condStack.add(val != 0);
          condLines.add(lno);
          continue;
        } else if (directive == ".else") {
          if (condStack.isEmpty) {
            throw AssemblerError("'.else' without '.if'", absPath, lno);
          }
          condStack[condStack.length - 1] = !condStack.last;
          continue;
        } else if (directive == ".endif") {
          if (condStack.isEmpty) {
            throw AssemblerError("'.endif' without '.if'", absPath, lno);
          }
          condStack.removeLast();
          condLines.removeLast();
          continue;
        }

        if (!active) continue;

        if (directive == ".macro") {
          final mParts = arg.split(RegExp(r"\s+"));
          macroName = mParts[0];
          macroParams = mParts.length > 1
              ? arg.substring(mParts[0].length).split(",").map((p) => p.trim()).where((p) => p.isNotEmpty).toList()
              : [];
          inMacro = true;
          macroBody.clear();
          macroLines.clear();
          macroStartLine = lno;
          continue;
        } else if (directive == ".endmacro") {
          if (!inMacro) {
            throw AssemblerError("'.endmacro' without '.macro'", absPath, lno);
          }
          macros[macroName] = Macro(macroName, macroParams, List.from(macroBody), absPath, macroStartLine, List.from(macroLines));
          inMacro = false;
          continue;
        } else if (directive == ".include") {
          var incFile = arg.trim();
          final quoted = incFile.startsWith('"') || incFile.startsWith("'");
          if (quoted && (incFile.length < 2 || !incFile.endsWith(incFile[0]))) {
            // A name with its opening quote only (as while typing it)
            throw AssemblerError(
                ".include file name has no closing quote: $incFile", absPath, lno, "syntax");
          }
          if (quoted) incFile = incFile.substring(1, incFile.length - 1);
          final fullInc = _located(absPath, lno, () => resolveInclude(absPath, incFile));
          expanded.addAll(process(fullInc, null, visited));
          continue;
        } else if (directive == ".define") {
          final defParts = arg.split(RegExp(r"\s+"));
          if (regMap.containsKey(defParts[0].toLowerCase())) {
            throw AssemblerError("'${defParts[0]}' is a register name and cannot be defined", absPath, lno, "reserved-name");
          }
          if (defines.containsKey(defParts[0])) {
            throw AssemblerError("'${defParts[0]}' is already defined", absPath, lno, "duplicate-symbol");
          }
          final val = defParts.length > 1
              ? _located(absPath, lno, () => parseExpr(arg.substring(defParts[0].length).trim(), defines))
              : 1;
          defines[defParts[0]] = val;
          continue;
        }
      }

      if (!active) continue;

      // Check for macro invocation
      final firstWord = line.split(RegExp(r"\s+"))[0];
      if (macros.containsKey(firstWord)) {
        final m = macros[firstWord]!;
        final argStr = line.substring(firstWord.length).trim();
        final args = argStr.isNotEmpty
            ? argStr.split(",").map((a) => a.trim()).toList()
            : <String>[];
        if (args.length != m.params.length) {
          final want = m.params.length == 1 ? "1 argument" : "${m.params.length} arguments";
          throw AssemblerError("macro ${m.name} expects $want, got ${args.length}", absPath, lno);
        }
        if (_macroDepth == maxMacroDepth) {
          throw AssemblerError("macro ${m.name} calls itself, or macros are more than $maxMacroDepth deep", absPath, lno);
        }
        macroCounter++;
        final uniqueSuffix = "_$macroCounter";

        // Expand macro body: replace %param with values, and replace .% with unique suffix
        final mLines = <String>[];
        for (final ml in m.lines) {
          var subL = ml;
          for (int p = 0; p < m.params.length && p < args.length; p++) {
            subL = subL.replaceAll("%${m.params[p]}", args[p]);
          }
          subL = subL.replaceAll(".%", uniqueSuffix);
          mLines.add(subL);
        }
        // Recurse into expanded macro lines. Every line the macro expands
        // to takes the line number of the call, so errors point at it.
        // Each also records the macro and the line of its definition.
        MacroFrame frame(int bodyLine) => (
              m.name,
              m.filename,
              bodyLine >= 1 && bodyLine <= m.lineNumbers.length ? m.lineNumbers[bodyLine - 1] : m.lineno
            );
        final List<SourceLine> inner;
        _macroDepth++;
        try {
          inner = process(absPath, mLines, visited);
        } on AssemblerError catch (e) {
          if (e.filename == null || e.filename == absPath) {
            throw e.at(absPath, lno, [...e.trace, frame(e.lineno ?? 0)]);
          }
          rethrow;
        } finally {
          _macroDepth--;
        }
        for (final x in inner) {
          expanded.add(x.$1 == absPath ? (absPath, lno, x.$3, [...x.$4, frame(x.$2)]) : x);
        }
        continue;
      }

      // Standard preprocessed source line
      expanded.add((absPath, lno, line, const <MacroFrame>[]));
    }

    if (inMacro) {
      throw AssemblerError("'.macro $macroName' has no '.endmacro'", absPath, macroStartLine);
    }
    if (condLines.isNotEmpty) {
      throw AssemblerError("this conditional has no '.endif'", absPath, condLines.last);
    }
    return expanded;
  }
}

/// Works out an expression, with C's precedence and its operators from left to
/// right: `( )`, then unary `-` `+` `~`, `* / %`, `+ -`, `<< >>`, `&`, `^`, `|`.
class _Expression {
  final String _text;
  final int Function(String token) _valueOf;
  int _at = 0;

  _Expression(this._text, this._valueOf);

  int value() {
    final v = _binary(0);
    if (_at < _text.length) throw FormatException("Unexpected '${_text[_at]}'");
    return v;
  }

  static const _levels = [
    ["|"], ["^"], ["&"], ["<<", ">>"], ["+", "-"], ["*", "/", "%"], //
  ];

  /// The operator of [level] that comes next, taken, or null.
  String? _operator(int level) {
    _skipSpaces();
    for (final op in _levels[level]) {
      if (_text.startsWith(op, _at)) {
        _at += op.length;
        return op;
      }
    }
    return null;
  }

  int _binary(int level) {
    if (level == _levels.length) return _unary();
    var v = _binary(level + 1);
    for (var op = _operator(level); op != null; op = _operator(level)) {
      final right = _binary(level + 1);
      v = switch (op) {
        "|" => v | right,
        "^" => v ^ right,
        "&" => v & right,
        "<<" => v << right,
        ">>" => v >> right,
        "+" => v + right,
        "-" => v - right,
        "*" => v * right,
        "/" => v ~/ right,
        _ => v % right,
      };
    }
    return v;
  }

  int _unary() {
    _skipSpaces();
    final m = Preprocessor._token.matchAsPrefix(_text, _at);
    if (m != null) {
      _at = m.end;
      return _valueOf(m[0]!);
    }
    final c = _at < _text.length ? _text[_at++] : "";
    switch (c) {
      case "-":
        return -_unary();
      case "+":
        return _unary();
      case "~":
        return ~_unary();
      case "(":
        final v = _binary(0);
        _skipSpaces();
        if (_at == _text.length || _text[_at] != ")") throw FormatException("No ')'");
        _at++;
        return v;
    }
    throw FormatException("Unexpected '$c'");
  }

  void _skipSpaces() {
    while (_at < _text.length && _text[_at].trim().isEmpty) {
      _at++;
    }
  }
}
