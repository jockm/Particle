import 'package:action/action.dart';
import 'package:test/test.dart';

void main() {
  group('command line', () {
    test('options and sources', () {
      final a = parseArgs(['-o', 'out.asm', '-DX=1', '-D', 'Y', '-Ilib', '--include-dir=inc',
          '-fno-bounds-check', 'a.act', 'b.act']);
      expect(a.output, 'out.asm');
      expect(a.defines, ['X=1', 'Y']);
      expect(a.includeDirs, ['lib', 'inc']);
      expect(a.boundsCheck, isFalse);
      expect(a.sources, ['a.act', 'b.act']);
    });

    test('bounds checking is on by default', () {
      expect(parseArgs(['a.act']).boundsCheck, isTrue);
    });

    test('reference checking is on by default and can be turned off', () {
      expect(parseArgs(['a.act']).referenceCheck, isTrue);
      expect(parseArgs(['-fno-reference-check', 'a.act']).referenceCheck, isFalse);
      expect(parseArgs(['-fno-reference-check', '-freference-check', 'a.act']).referenceCheck,
          isTrue);
    });

    test('-h needs no sources', () {
      expect(parseArgs(['-h']).help, isTrue);
    });

    test('missing sources and unknown options are usage errors', () {
      expect(() => parseArgs([]), throwsA(isA<UsageError>()));
      expect(() => parseArgs(['--bogus', 'a.act']), throwsA(isA<UsageError>()));
      expect(() => parseArgs(['a.act', '-o']), throwsA(isA<UsageError>()));
    });

    test('--type chooses what is made: bare (the default), program, module, monitor, library, driver or os', () {
      expect(parseArgs(['a.act']).type, isNull);
      expect(outputTypes.first, 'bare');
      expect(parseArgs(['--type', 'program', 'a.act']).type, 'program');
      expect(parseArgs(['--type', 'module', 'a.act']).type, 'module');
      expect(parseArgs(['--type', 'monitor', 'a.act']).type, 'monitor');
      expect(parseArgs(['--type', 'library', 'a.act']).type, 'library');
      expect(parseArgs(['--type', 'driver', 'a.act']).type, 'driver');
      expect(parseArgs(['--type', 'os', 'a.act']).type, 'os');
      // An OS sets its stack pointer to the top of memory
      expect(
          () => parseArgs(['--type', 'os', '--stack-top', '0x2000', 'a.act']),
          throwsA(isA<UsageError>()
              .having((e) => e.message, 'message', contains('the top of memory'))));
      // A module runs on its host's stack
      expect(() => parseArgs(['--type', 'module', '--stack-top', '0x2000', 'a.act']),
          throwsA(isA<UsageError>()));
      expect(parseArgs(['--type=bare', 'a.act']).type, 'bare');
      expect(() => parseArgs(['--type', 'bogus', 'a.act']), throwsA(isA<UsageError>()));
      // The worker stub sets a program's stack pointer
      expect(() => parseArgs(['--type', 'program', '--stack-top', '0x2000', 'a.act']),
          throwsA(isA<UsageError>()));
      // action_llvm has no --type
      expect(() => parseArgs(['--type', 'program', 'a.act'], llvm: true),
          throwsA(isA<UsageError>()));
    });

    test('the tool is called action', () {
      expect(toolName, 'action');
      expect(helpText, startsWith('usage: action'));
    });
  });
}
