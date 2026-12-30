// ------------------------------------------------------------------------------
// The tests of a package: `action test` (AT-720; road_to_action_tools.md, 8.2)
// ------------------------------------------------------------------------------
//
// A test is a function `void testName(testing.T t)` in a file ending
// `_test.act`, in the package it tests. A normal build leaves those files
// out. `action test` builds a program of the package with its tests, and a
// `main` that it writes itself.
//
// A failure is shown with its file and line. Action has no way for a function
// to know who calls it, so the calls in the test files are changed before they
// are parsed: `t.expect(...)` becomes `t.expectAt(17, ...)`, where 17 stands
// for the place of the call (lib/std/testing/testing.act).

import 'dart:io';

import 'errors.dart';
import 'lexer.dart';
import 'packages.dart';
import 'paths.dart' as p;

const testSuffix = '_test.act';

/// The package with the tests' `T`, in the module of the compiler itself.
const testingPackage = 'github.com/jockm/Particle/lib/std/testing';

/// The program's own file, which isn't on the disk, in the package's folder.
const testMainFile = 'action_test_main.act';

const _placed = {'expect', 'equal', 'fail', 'log', 'stop', 'golden'};

/// What the `main` of the package under test is called, when it has one.
const _otherMain = 'mainOfTheProgram';

final _testName = RegExp(r'^test([A-Z0-9_]\w*)?$');

/// One build of the tests of the package in [folder].
class TestBuild {
  /// The package's folder, with symbolic links resolved.
  final String folder;

  /// Whether calls get their place. Without it, a mistake in a test is
  /// reported as the test is written.
  final bool withPlaces;

  /// The tests, in the order they were found, and where each one is.
  final Map<String, String> tests = {};

  /// `file:line` of each place, from place 1.
  final List<String> places = [];
  final Map<String, int> _placeOf = {};

  TestBuild(this.folder, {this.withPlaces = true});

  /// `file:line` for the number of a place; null for 0, or one not known.
  String? place(int n) => n > 0 && n <= places.length ? places[n - 1] : null;

  /// Finds the tests of the file [path].
  void read(String path) => _changeTests(tokenize(File(path).readAsStringSync(), fname: path));

  /// The tokens of the file [path] of the program, changed where it is one of
  /// this package's.
  List<Token> change(String path, List<Token> tokens) {
    if (p.dirname(path) != folder || p.basename(path) == testMainFile) return tokens;
    return path.endsWith(testSuffix) ? _changeTests(tokens) : _changeMain(tokens);
  }

  /// A `main` in the package is not the program's: the tests have their own.
  static List<Token> _changeMain(List<Token> tokens) {
    if (scanPackage(tokens)?.$1 != 'main') return tokens;
    var depth = 0;
    for (var i = 0; i + 1 < tokens.length; i++) {
      final t = tokens[i];
      if (t.val == '{') depth++;
      if (t.val == '}') depth--;
      if (depth == 0 && t.type == 'IDENT' && t.val == 'main' && tokens[i + 1].val == '(') t.val = _otherMain;
    }
    return tokens;
  }

  List<Token> _changeTests(List<Token> tokens) {
    final aliases = {
      for (final (path, alias, _, _) in scanImports(tokens))
        if (path == testingPackage) alias ?? 'testing'
    };
    String at(int i) => i < tokens.length ? tokens[i].val : '';
    // The variables that are a T: `testing.T name`
    bool isT(int i) => aliases.contains(at(i)) && at(i + 1) == '.' && at(i + 2) == 'T';
    final ts = {for (var i = 0; i < tokens.length; i++) if (isT(i)) at(i + 3)};

    final out = <Token>[];
    Token like(Token t, String type, String val) => Token(type, val, t.lineno, t.col, t.fname);
    // After the `)` of a t.stop(...), by its index
    final stops = <int, Token>{};
    var depth = 0, inTest = false, function = '';
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if (t.type == 'PUNCT' && t.val == '{') depth++;
      if (t.type == 'PUNCT' && t.val == '}') depth--;
      if (depth == 0 && t.type == 'IDENT' && at(i + 1) == '(') {
        function = t.val;
        inTest = _testName.hasMatch(t.val);
        if (inTest) {
          final isPub = i > 1 && at(i - 2) == 'pub';
          final static = i > 0 && at(i - 1) == '.';
          if (static) {
            inTest = false;
          } else {
            if (i == 0 || at(i - 1) != 'void' || !isT(i + 2) || at(i + 6) != ')') {
              throw CompileError("${t.loc}: '${t.val}' starts with 'test', so it must be a test: "
                  "'void ${t.val}(testing.T t)'${aliases.isEmpty ? ', with import "$testingPackage";' : ''}");
            }
            final before = tests[t.val];
            if (before != null && before != t.loc) {
              throw CompileError("${t.loc}: there is a test '${t.val}' already, at $before");
            }
            tests[t.val] = t.loc;
            // The tests' main is in another package
            if (!isPub) out.insert(out.length - 1, like(t, 'KEYWORD', 'pub'));
          }
        }
      }
      final method = at(i + 2);
      if (t.type == 'IDENT' &&
          ts.contains(t.val) &&
          at(i + 1) == '.' &&
          _placed.contains(method) &&
          at(i + 3) == '(' &&
          (i == 0 || at(i - 1) != '.')) {
        if (method == 'stop') {
          final end = _closing(tokens, i + 3);
          if (!inTest) {
            throw CompileError("${t.loc}: '${t.val}.stop' ends the test, so it is only for the test function "
                "itself, not for '$function': use '${t.val}.fail', and return");
          }
          if (at(end + 1) != ';') {
            throw CompileError("${t.loc}: '${t.val}.stop(...)' is a statement of its own");
          }
          stops[end + 1] = t;
          out.add(like(t, 'PUNCT', '{'));
        }
        final name = tokens[i + 2];
        out
          ..add(t)
          ..add(tokens[i + 1])
          ..add(withPlaces ? like(name, 'IDENT', '${method}At') : name)
          ..add(tokens[i + 3]);
        if (withPlaces) {
          out.add(like(name, 'INT', '${_place(t)}'));
          if (at(i + 4) != ')') out.add(like(name, 'PUNCT', ','));
        }
        i += 3;
        continue;
      }
      out.add(t);
      final stop = stops[i];
      if (stop != null) {
        out
          ..add(like(stop, 'KEYWORD', 'return'))
          ..add(like(stop, 'PUNCT', ';'))
          ..add(like(stop, 'PUNCT', '}'));
      }
    }
    return out;
  }

  int _place(Token t) => _placeOf.putIfAbsent(t.loc, () {
        places.add('${t.fname}:${t.lineno}');
        return places.length;
      });

  static int _closing(List<Token> tokens, int open) {
    var depth = 0;
    for (var i = open; i < tokens.length; i++) {
      if (tokens[i].type != 'PUNCT') continue;
      if (tokens[i].val == '(') depth++;
      if (tokens[i].val == ')' && --depth == 0) return i;
    }
    return tokens.length;
  }

  /// The text of the program that runs the tests of the package [importPath].
  String mainText(String importPath) {
    final text = StringBuffer('package main;\n\n// Written by action test.\n\n'
        'import "$importPath" as tested;\nimport "$testingPackage";\n\nvoid main() {\n    testing.T t;\n');
    for (final name in tests.keys) {
      text.write('    t.begin("$name");\n    tested.$name(t);\n    t.end();\n');
    }
    text.write('    testing.finish();\n}\n');
    return text.toString();
  }
}
