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
      expect(action(['build', '-O2', 'a.act']).$2, contains('-O2 is for --target llvm'));
      expect(action(['build', '--debug', 'a.act']).$2, contains("--debug is for 'action run'"));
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
}
