// The subcommands of `action` (lib/src/commands.dart), run as a user runs them:
// the built program, in a folder of its own. `make compiler-tests` builds the
// tools first; without them these tests are skipped.

import 'dart:io';

import 'package:action/action.dart';
import 'package:test/test.dart';

final _tools = Directory('../../../build/tools').absolute.path;
final _exe = Platform.isWindows ? '.exe' : '';

bool get _built => ['action', 'pasm', 'pasm_lint', 'psim'].every((t) => File('$_tools/$t$_exe').existsSync());

bool get _haveClang {
  try {
    return Process.runSync(Platform.environment['CLANG'] ?? 'clang', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('action_commands'));
  tearDown(() => dir.deleteSync(recursive: true));

  void write(String name, String text) {
    final f = File('${dir.path}/$name');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(text);
  }

  bool exists(String name) => File('${dir.path}/$name').existsSync();

  (int, String) action(List<String> args) {
    final r = Process.runSync('$_tools/action$_exe', args, workingDirectory: dir.path);
    return (r.exitCode, '${r.stdout}${r.stderr}');
  }

  group('subcommands', () {
    test('a command is a word, and not a file or an option', () {
      expect(isCommand(['build', 'x.act']), isTrue);
      expect(isCommand(['bild']), isTrue);
      expect(isCommand(['x.act']), isFalse);
      expect(isCommand(['--fetch']), isFalse);
      expect(isCommand([]), isFalse);
    });

    test('tests and interfaces are no part of a normal build', () {
      expect(isProgramFile('a/trim.act'), isTrue);
      expect(isProgramFile('a/trim_test.act'), isFalse);
      expect(isProgramFile('a/calc.interface.act'), isFalse);
    });

    test('the target is the one that action.json names, if it names one', () {
      write('main.act', '');
      write('sub/main.act', '');
      String? target(String json) {
        write('action.json', json);
        return projectTarget('${dir.path}/sub/main.act');
      }

      expect(target('{ "action": { "target": "llvm" } }'), 'llvm');
      expect(target('{ "action": { "target": ["llvm"] } }'), 'llvm');
      expect(target('{ "action": { "target": ["particle", "llvm"] } }'), isNull);
      expect(target('{ "action": { } }'), isNull);
      expect(() => target('{ "action": '), throwsA(isA<CompileError>()));
    });

    test('help, version, and a command that there is not', () {
      if (!_built) return;
      expect(action(['help']).$2, contains('action <command>'));
      expect(action(['help', 'run']).$2, contains('--target TARGET'));
      expect(action(['build', '--help']).$1, 0);
      expect(action(['version']), (0, 'action $actionVersion\n'));
      final (code, said) = action(['bild']);
      expect(code, 2);
      expect(said, contains("there is no command 'bild'"));
      expect(action(['asm', '--help']).$2, contains('usage: pasm'));
    });

    test('run: a folder, from another folder than the tools\', with its status', () {
      if (!_built) return;
      write('prog/main.act', 'import "more.act";\nvoid main() { if (seven() != 7) trap(15); trap(0); }');
      write('prog/more.act', 'u32 seven() { return 7; }');
      write('prog/more_test.act', 'this is not Action');
      write('bad.act', 'void main() { trap(15); }');
      expect(action(['run', 'prog']).$1, 0);
      expect(exists('build/prog.bin'), isTrue);
      expect(action(['run', 'bad.act']).$1, 15);
      expect(action(['build', '--format=hex', '-o', 'out/x.hex', 'bad.act']).$1, 0);
      expect(exists('out/x.hex'), isTrue);
    });

    test('without a command, it only compiles, as before', () {
      if (!_built) return;
      write('a.act', 'void main() { trap(0); }');
      expect(action(['a.act', '-o', 'a.asm']), (0, ''));
      expect(exists('a.asm'), isTrue);
    });

    test('a mistake in the program is shown once, and nothing is built', () {
      if (!_built) return;
      write('a.act', 'void main() { x = 1; }');
      final (code, said) = action(['build', 'a.act']);
      expect(code, 1);
      expect(RegExp('error').allMatches(said).length, 1);
      expect(exists('build/a.bin'), isFalse);
    });

    test('options for the other target, or for run', () {
      if (!_built) return;
      write('a.act', 'void main() { }');
      expect(action(['build', '--target', 'llvm', '--type', 'program', 'a.act']).$2,
          contains('--type is for --target particle'));
      expect(action(['build', '--target', 'llvm', '--float', 'hard', 'a.act']).$2,
          contains('--float is for --target particle'));
      expect(action(['build', '--float', 'x', 'a.act']).$2, contains("invalid choice: 'x'"));
      expect(action(['build', '-O2', 'a.act']).$2, contains('-O2 is for --target llvm'));
      expect(action(['build', '--base', '0x200', 'a.act']).$2, contains("--base is for 'action run'"));
      expect(action(['run', 'a.act', '--', 'x']).$2, contains('takes no arguments'));
      expect(action(['build', '--target', 'arm', 'a.act']).$1, 2);
      expect(action(['build', '--type', 'x', 'a.act']).$2, contains("invalid choice: 'x'"));
      expect(action(['build', 'none.act']), (1, "action: error: there is no file 'none.act'\n"));
    });

    test('run --target llvm: this computer, with arguments', () {
      if (!_built || !_haveClang) return;
      write('a.act', 'u32 main(ref string args[]) { return args.len; }');
      final none = action(['run', '--target', 'llvm', 'a.act']).$1;
      expect(action(['run', '--target', 'llvm', 'a.act', '--', 'x', 'y']).$1, none + 2);
      expect(action(['build', '--target', 'llvm', '--emit-llvm', '-o', 'b.ll', 'a.act']).$1, 0);
      expect(exists('b.ll'), isTrue);
    });
  });

  group('action test', () {
    // A module of its own that has the testing package, as this repository
    void module() {
      write('action.json', '{ "action": { "module": { "name": "github.com/jockm/Particle" } } }');
      for (final f in Directory('../../../lib/std/testing').listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (!name.startsWith('._')) write('lib/std/testing/$name', f.readAsStringSync());
      }
      write('lib/particleman/abi/abi.act', File('../../../lib/particleman/abi/abi.act').readAsStringSync());
    }

    void package(String tests, {String name = 'pack'}) {
      write('$name/$name.act', 'package $name;\nu32 twice(u32 x) { return x * 2; }\n');
      write('$name/${name}_test.act', 'package $name;\nimport "github.com/jockm/Particle/lib/std/testing";\n$tests\n');
    }

    final targets = ['particle', if (_haveClang) 'llvm'];

    test('what passes and what fails, with its place, on both targets', () {
      if (!_built) return;
      module();
      package("""
void testRight(testing.T t) { t.equal(twice(2), 4, "twice"); }
void check(testing.T t, u32 x) {
    if (x > 2) t.fail("too big");
}
void testWrong(testing.T t) {
    t.log("a log");
    t.expect(twice(1) == 3, "twice(1) is 3");
    t.equal("a", "b", "letters");
    s64 far = -9000000000;
    t.equal(far, 1, "far");
    u8 small = 200;
    t.equal(small, 7, "small");
    check(t, 3);
    if (small == 200) t.stop("enough"); else t.log("not this");
    t.fail("not reached");
}
void testLast(testing.T t) { }""");
      for (final target in targets) {
        final (code, said) = action(['test', '--target', target, 'pack']);
        expect(code, 1);
        expect(said, """
testRight ... ok
testWrong ... 
  pack/pack_test.act:8: a log
  pack/pack_test.act:9: twice(1) is 3
  pack/pack_test.act:10: letters: got 'a', wanted 'b'
  pack/pack_test.act:12: far: got -9000000000, wanted 1
  pack/pack_test.act:14: small: got 200, wanted 7
  pack/pack_test.act:5: too big
  pack/pack_test.act:16: enough
  FAILED
testLast ... ok
3 tests: 2 ok, 1 failed
""");
      }
    });

    test('a test that ends the program', () {
      if (!_built) return;
      module();
      package("""
void testBounds(testing.T t) { u32 a[2]; u32 i = twice(2); a[i] = 1; }
void testNever(testing.T t) { }""");
      for (final target in targets) {
        final (code, said) = action(['test', '--target', target, 'pack']);
        expect(code, 1);
        expect(said, contains('FAILED: the program ended in this test (status 15)'));
        expect(said, endsWith('1 test: 0 ok, 1 failed, 1 not run\n'));
      }
    });

    test('--exec runs the tests, and --type program builds them for ParticleMan', () {
      if (!_built) return;
      module();
      package('void testA(testing.T t) { t.equal(twice(1), 2, "x"); }');
      if (!Platform.isWindows) {
        write('sim.sh', 'exec "$_tools/psim$_exe" "\$1" --mem-size 2097152\n');
        final (code, said) = action(['test', '--exec', 'sh sim.sh', 'pack']);
        expect(said, 'testA ... ok\n1 test: 1 ok, 0 failed\n');
        expect(code, 0);
        if (_haveClang) {
          write('here.sh', 'exec "\$1"\n');
          expect(action(['test', '--target', 'llvm', '--exec', 'sh here.sh', 'pack']).$2, endsWith('1 ok, 0 failed\n'));
        }
        final (failed, shown) = action(['test', '--type', 'program', '--exec', 'echo', 'pack']);
        expect(failed, 1);
        expect(shown, contains('build/test/program/pack.bin\n'));
        expect(shown, contains('The program ended before the first test (status 0).'));
      }
      expect(action(['test', '--type', 'program', 'pack']).$2, contains('--type program needs --exec'));
      expect(action(['test', '--type', 'module', '--exec', 'x', 'pack']).$2, contains("can't be a module"));
    });

    test('golden files', () {
      if (!_built) return;
      module();
      package('void testTable(testing.T t) { t.golden("a/table.txt", "1\\n2\\n"); }');
      for (final target in targets) {
        final data = Directory('${dir.path}/pack/testdata');
        if (data.existsSync()) data.deleteSync(recursive: true);
        final run = ['test', '--target', target, 'pack'];
        expect(action(run).$2, contains('there is no testdata/a/table.txt'));
        expect(action([...run, '--update']).$1, 0);
        expect(File('${dir.path}/pack/testdata/a/table.txt').readAsStringSync(), '1\n2\n');
        expect(action(run).$1, 0);
        write('pack/testdata/a/table.txt', '1\n3\n');
        final (code, said) = action(run);
        expect(code, 1);
        expect(said, contains("testdata/a/table.txt, line 2: got '2', wanted '3'"));
      }
    });

    test('a program has tests too, and every package below a folder', () {
      if (!_built) return;
      module();
      package('void testA(testing.T t) { t.equal(twice(1), 2, "x"); }');
      write('prog/main.act', 'package main;\nu32 three() { return 3; }\nvoid main() { }');
      write('prog/main_test.act', 'package main;\nimport "github.com/jockm/Particle/lib/std/testing" as te;\n'
          'void testThree(te.T x) { x.equal(three(), 4, "three"); }');
      final (code, said) = action(['test', './...']);
      expect(code, 1);
      expect(said, contains('pack:\ntestA ... ok\nprog:\ntestThree ... \n'));
      expect(said, contains('2 tests: 1 ok, 1 failed'));
      expect(action(['build', 'prog']).$1, 0);
    });

    test('a package brings its C file, and only where it is for', () {
      if (!_built || !_haveClang) return;
      module();
      write('withc/withc.act', '//act:build llvm\npackage withc;\nextern u32 c_seven();\npub u32 seven() { return c_seven(); }\n');
      write('withc/withc.c', '//act:build llvm\nunsigned c_seven(void) { return 7; }\n');
      write('withc/other.c', '//act:build particle\nthis is not C\n');
      write('uses/main.act', 'package main;\nimport "github.com/jockm/Particle/withc";\nu32 main() { return withc.seven(); }\n');
      expect(action(['run', '--target', 'llvm', 'uses']).$1, 7);
    });

    test('mistakes are told as the test is written', () {
      if (!_built) return;
      module();
      String said(String tests) {
        package(tests);
        final (code, text) = action(['test', 'pack']);
        expect(code, 1);
        return text;
      }

      expect(said('void testA(testing.T t) { t.equal(1); }'), contains("'testing.T.equal' takes (constant 1)"));
      expect(said('u32 testA() { return 1; }'), contains("must be a test: 'void testA(testing.T t)'"));
      expect(said('void h(testing.T t) { t.stop("x"); }\nvoid testA(testing.T t) { h(t); }'),
          contains("'t.stop' ends the test"));
      expect(said(''), contains('there are no tests'));
      expect(action(['test', '-o', 'x', 'pack']).$2, contains("-o is not for 'action test'"));
      expect(action(['test', 'none']).$2, contains("there is no folder 'none'"));
      expect(action(['build', '--update', 'pack']).$2, contains("--update is for 'action test'"));
    });
  });
}
