// ------------------------------------------------------------------------------
// What the tests of a package say, and how `action test` shows it
// ------------------------------------------------------------------------------
//
// A test program (lib/std/testing) says what happens in lines of its output:
// a new line, the byte 1, a kind, the number of a place, a space, a text.
//
//   test 0 NAME        a test starts            end 0       it ends
//   fail PLACE TEXT    something was wrong      log PLACE TEXT
//   golden PLACE NAME LENGTH                    then LENGTH bytes and a new line
//   done 0             all tests have run
//
// Everything else is the program's own output, or the simulator's, and is
// passed on; but what psim says before the tests and after them is left out.

import 'dart:convert';
import 'dart:io';

import 'paths.dart' as p;
import 'tests.dart';

class TestReport {
  final TestBuild build;
  final void Function(String text) write;

  /// Write the golden files, instead of comparing with them.
  final bool update;

  /// This program's output has \r\n for \n (Windows).
  final bool dropReturns;

  int ok = 0, failed = 0;
  bool done = false;

  TestReport(this.build, this.write, {this.update = false, this.dropReturns = false});

  int get notRun => build.tests.length - ok - failed;

  static const _newLine = 10, _mark = 1;
  final _bytes = <int>[];
  final _before = <int>[];
  String? _test;
  var _testFailed = false;

  /// Whether the last line shown has no end yet.
  var _lineOpen = false;

  /// Whether anything was shown since the test's name.
  var _saidSomething = false;

  /// The next bytes of the program's output.
  void add(List<int> bytes) {
    _bytes.addAll(bytes);
    if (dropReturns) {
      for (var i = _bytes.length - 2; i >= 0; i--) {
        if (_bytes[i] == 13 && _bytes[i + 1] == _newLine) _bytes.removeAt(i);
      }
    }
    while (_next()) {}
  }

  /// Takes one line of the tests, or the output before it, from [_bytes].
  bool _next() {
    var at = 0;
    while (at + 1 < _bytes.length && !(_bytes[at] == _newLine && _bytes[at + 1] == _mark)) {
      at++;
    }
    if (at + 1 >= _bytes.length) {
      // The last byte may be the start of a line of the tests, or of \r\n
      var keep = 0;
      if (_bytes.isNotEmpty && (_bytes.last == _newLine || dropReturns && _bytes.last == 13)) keep = 1;
      _own(_take(_bytes.length - keep));
      return false;
    }
    final end = _bytes.indexOf(_newLine, at + 1);
    if (end < 0) {
      _own(_take(at));
      return false;
    }
    final line = utf8.decode(_bytes.sublist(at + 2, end), allowMalformed: true);
    final (kind, place, text) = _parts(line);
    if (kind == 'golden') {
      final space = text.lastIndexOf(' ');
      final length = int.parse(text.substring(space + 1));
      if (_bytes.length < end + 1 + length + 1) return false;
      _own(_take(at));
      _take(end - at + 1);
      _golden(place, text.substring(0, space), _take(length));
      _take(1);
      return true;
    }
    _own(_take(at));
    _take(end - at + 1);
    switch (kind) {
      case 'test':
        _before.clear();
        _test = text;
        _testFailed = false;
        write('$text ... ');
        _lineOpen = true;
        _saidSomething = false;
      case 'fail':
        _testFailed = true;
        _say(place, text);
      case 'log':
        _say(place, text);
      case 'end':
        _testFailed ? failed++ : ok++;
        _result(_testFailed ? 'FAILED' : 'ok');
      case 'done':
        done = true;
    }
    return true;
  }

  List<int> _take(int n) {
    final taken = _bytes.sublist(0, n);
    _bytes.removeRange(0, n);
    return taken;
  }

  static (String, int, String) _parts(String line) {
    final a = line.indexOf(' '), b = line.indexOf(' ', a + 1);
    return (line.substring(0, a), int.parse(line.substring(a + 1, b)), line.substring(b + 1));
  }

  /// Output that is not the tests'.
  void _own(List<int> bytes) {
    if (bytes.isEmpty || done) return;
    if (_test == null && ok + failed == 0) {
      _before.addAll(bytes);
      return;
    }
    // On a line of its own, not beside the test's name
    if (_test != null && !_saidSomething) _closeLine();
    _saidSomething = true;
    write(utf8.decode(bytes, allowMalformed: true));
    _lineOpen = bytes.last != _newLine;
  }

  void _closeLine() {
    if (_lineOpen) write('\n');
    _lineOpen = false;
  }

  void _say(int place, String text) {
    _closeLine();
    _saidSomething = true;
    final where = build.place(place);
    write('  ${where == null ? '' : '${_shown(where)}: '}$text\n');
  }

  void _result(String what) {
    if (_saidSomething) _closeLine();
    write(_saidSomething ? '  $what\n' : '$what\n');
    _lineOpen = false;
    _test = null;
  }

  /// The program has ended, with [status].
  void end(int status) {
    if (done) return;
    if (_test == null && ok + failed == 0) {
      // Nothing of the tests was seen: all of it may say why
      write(utf8.decode([..._before, ..._bytes], allowMalformed: true));
      write('The program ended before the first test (status $status).\n');
      return;
    }
    _own(_take(_bytes.length));
    if (_test != null) {
      _closeLine();
      _saidSomething = true;
      failed++;
      _result('FAILED: the program ended in this test (status $status)');
    }
  }

  void _golden(int place, String name, List<int> got) {
    void fail(String text) {
      _testFailed = true;
      _say(place, text);
    }

    if (name.isEmpty || name.startsWith('/') || name.contains('\\') || name.split('/').contains('..')) {
      return fail("golden: '$name' is not the name of a file in testdata");
    }
    final shown = 'testdata/$name', file = File(p.join(build.folder, shown));
    final wanted = file.existsSync() ? file.readAsBytesSync() : null;
    if (wanted != null && _same(got, wanted)) return;
    if (update) {
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(got);
      return _say(place, 'wrote $shown');
    }
    if (wanted == null) return fail("there is no $shown: action test --update writes it");
    final a = utf8.decode(got, allowMalformed: true).split('\n');
    final b = utf8.decode(wanted, allowMalformed: true).split('\n');
    var line = 0;
    while (line < a.length && line < b.length && a[line] == b[line]) {
      line++;
    }
    String of(List<String> lines) => line < lines.length ? "'${lines[line]}'" : 'the end';
    fail('$shown, line ${line + 1}: got ${of(a)}, wanted ${of(b)}');
  }

  /// [path] as it is seen from the current folder.
  static String _shown(String path) {
    final here = '${p.realPath('.')}/';
    return path.startsWith(here) ? path.substring(here.length) : path;
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
