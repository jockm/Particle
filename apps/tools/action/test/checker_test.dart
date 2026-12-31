// The checker on its own: it finds the errors code generation used to find,
// emits nothing, and records the type of each expression.

import 'dart:io';

import 'package:action/action.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Parses [source] (as `main.act` in a temporary directory) and checks it
/// with a fresh checker, which is returned.
Checker checkSource(String source, {Target? target}) {
  final dir = Directory.systemTemp.createTempSync('action_check_');
  try {
    final main = File('${dir.path}/main.act')..writeAsStringSync(source);
    final options = CompileOptions(includeDirs: [dir.path]);
    final program = loadProgram([main.path], options);
    return Checker(target ?? ParticleAsmBackend())..check(program);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// The message of the error checking [source] throws, without the file
/// name, or null if it passes.
String? checkErrorOf(String source) {
  try {
    checkSource(source);
    return null;
  } on CompileError catch (e) {
    return e.message.replaceFirst(RegExp(r'^.*?main\.act:'), '');
  }
}

void main() {
  group('errors', () {
    const programs = {
      'undefined name in a body': 'void main() { u32 v = zz; }',
      'break outside a loop': 'void main() { break; }',
      'constant out of range': 'void main() { u8 x = 1; x = 300; }',
      'undeclared function': 'void main() { nope(1); }',
      'string too long': 'void main() { string s[2] = "abc"; }',
      'global initializer': 'u32 v = 3;\nu32 g = v + 1;\nvoid main() { }',
      'inline argument': 'inline u8 f(u8 a) { return a; }\nvoid main() { u32 v = f(300); }',
    };
    for (final e in programs.entries) {
      test('${e.key}: same message and place as compiling', () {
        final checked = checkErrorOf(e.value);
        expect(checked, isNot(isNull));
        String? compiled;
        try {
          compileSource(e.value);
        } on CompileError catch (err) {
          compiled = err.message.replaceFirst(RegExp(r'^.*?main\.act:'), '');
        }
        expect(checked, compiled);
      });
    }

    test('a method that does not exist is an error, on both compilers', () {
      const cases = {
        'void f(u32 xs[]) { u32 n = xs.len(); }\nvoid main() { }':
            "'len' is not a method: the length is 'xs.len', without parentheses",
        'void main() { string a[8] = "hi"; u32 n = a.len(); }':
            "'len' is not a method: the length is 'a.len', without parentheses",
        'void main() { u32 a[4]; a.sort(); }': "arrays have no method 'sort'",
        'void main() { string a[8] = "hi"; a.shout(); }':
            "string method 'shout' is not declared; the string methods are in lib/string.act "
                '(import "string.act"), or declare one as \'T string.shout(...)\'',
        'type Point { u32 x; }\nvoid main() { Point p; p.nothing(); }':
            "method 'nothing' of 'Point' is not declared; a method is declared as 'T Point.nothing(...)'",
        'void main() { u32 x = 3; x.foo(); }': "a 'u32' value has no methods",
      };
      for (final c in cases.entries) {
        expect(checkErrorOf(c.key), contains(c.value));
        expect(() => checkSource(c.key, target: LlvmTarget()),
            throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(c.value))));
      }
    });

    test('a global of function type starts with a function, of the right type', () {
      const op = 'type Op = fn(u32) -> u32;\nu32 dbl(u32 x) { return x * 2; }\n';
      expect(checkErrorOf('${op}Op g = dbl;\nOp t[2] = { dbl };\nvoid main() { }'), isNull);
      expect(checkErrorOf('${op}u8 f(u8 x) { return x; }\nOp g = f;\nvoid main() { }'),
          contains("Function signature mismatch: cannot assign 'f' (fn(u8) -> u8) to type 'Op'"));
      expect(checkErrorOf('${op}Op g = 3;\nvoid main() { }'),
          contains("global 'g' is a function value; a global starts with the name of a function"));
      expect(checkErrorOf('${op}Op t[2] = { nothere };\nvoid main() { }'),
          contains("'t[0]' is a function value"));
      expect(checkErrorOf('${op}Op g = fn(u32 x) -> u32 { return x; };\nvoid main() { }'),
          contains("a lambda cannot be a global's starting value"));
    });

    test('a string variable without a size is an error that says so', () {
      expect(checkErrorOf('void main() { string msg = "hi"; }'),
          contains("string 'msg' needs a size, for example 'string msg[32] = ...'; "
              "for text that never changes use 'const string msg = ...'"));
    });

    test('a branch left out by a constant condition is not checked', () {
      expect(checkErrorOf('void main() { if (0) { u32 v = zz; } }'), isNull);
      expect(checkErrorOf('void main() { if (1) { u32 v = zz; } }'),
          contains("undefined identifier 'zz'"));
    });
  });

  test('checking emits nothing', () {
    final backend = ParticleAsmBackend();
    checkSource('u32 f(u32 a) { return a + 1; }\nvoid main() { u32 v = f(2); }',
        target: backend);
    expect(backend.asm, isEmpty);
  });

  test('the type of each expression is recorded', () {
    final c = checkSource('''
type P { s16 x; };
u16 f(u8 a) { return a; }
void main() {
    P p = P.create();
    s8 a = -1;
    u32 v = f(2);
    u32 w = a + v;
    s16 y = p.x;
}
''');
    String typeOf(bool Function(AstNode) which) {
      final e = c.exprTypes.entries.lastWhere((e) => which(e.key));
      return '${e.value.$1}${e.value.$2 ? '*' : ''}';
    }

    expect(typeOf((n) => n is CallNode && n.name == 'f'), 'u16');
    expect(typeOf((n) => n is VarAccessNode && n.name == 'a'), 's8');
    expect(typeOf((n) => n is MemberAccessNode && n.member == 'x'), 's16');
    expect(typeOf((n) => n is HeapAllocNode), 'P*');
  });

  group('scopes', () {
    test('a local constant ends with its block', () {
      expect(checkErrorOf('void main() { { const u32 K = 1; } u32 v = K; }'),
          contains("undefined identifier 'K'"));
      expect(checkErrorOf('void main() { u32 v = K; const u32 K = 1; }'),
          contains("undefined identifier 'K'"));
      expect(checkErrorOf('void main() { { const u32 K = 1; } { const u32 K = 2; } }'), isNull);
    });

    test("a function's constants are not seen by the next one", () {
      expect(checkErrorOf('void f() { const u32 N = 1; }\nvoid main() { u32 v = N; }'),
          contains("undefined identifier 'N'"));
    });

    test('a local constant cannot reuse a name in scope', () {
      expect(checkErrorOf('const u32 G = 2;\nvoid main() { const u32 G = 3; }'),
          contains("local constant 'G' has the same name as a global constant"));
      expect(checkErrorOf('u32 g;\nvoid main() { const u32 g = 3; }'),
          contains('the same name as a global variable'));
      expect(checkErrorOf('void main() { const u32 K = 1; const u32 K = 2; }'),
          contains("constant 'K' is already declared in this block"));
      expect(checkErrorOf('void f(u32 n) { const u32 n = 2; }\nvoid main() { }'),
          contains("constant 'n' has the name of a parameter of 'f'"));
    });

    test("a local's type does not replace a global's in later functions", () {
      final asm = compileSource(
          'u8 count;\nvoid a() { u32 count = 1; }\nvoid main() { count = 255; }');
      expect(functionBody(asm, 'main'), contains('ST8'));
    });

    test("an inner block's constant hides an outer block's until the block ends", () {
      final asm = compileSource('void main() {\n'
          '    const u32 K = 1;\n'
          '    u32 a = K;\n'
          '    { const u32 K = 2; a = K; }\n'
          '    a = K + 4;\n'
          '}\n');
      final body = functionBody(asm, 'main');
      expect(body, contains('LD      R1, 2'));
      expect(body, contains('LD      R1, 5'));
    });

    test("an inline function's body cannot use the caller's constants or variables", () {
      expect(checkErrorOf('inline u32 f() { return N; }\nvoid main() { const u32 N = 1; u32 v = f(); }'),
          contains("'N' belongs to 'main', which inline function 'f' is expanded into"));
      expect(checkErrorOf('inline u32 f() { return i + 1; }\nvoid main() { u32 i = 1; u32 v = f(); }'),
          contains("'i' belongs to 'main', which inline function 'f' is expanded into"));
      expect(checkErrorOf('inline void f() { i = 2; }\nvoid main() { u32 i = 1; f(); }'),
          contains("'i' belongs to 'main'"));
    });

    test("an inline function's body sees the global a caller's local hides", () {
      final asm = compileSource('u8 g;\n'
          'inline void f() { g = 7; }\n'
          'void main() { u32 g = 1; f(); }\n');
      final body = functionBody(asm, 'main');
      expect(body, contains('LOAD32  R14, _g'));
    });

    test("an inline function's arguments are evaluated in the caller's scope", () {
      // The second argument is the caller's x, not the parameter x
      final asm = compileSource('inline u32 f(u32 x, u32 y) { return x + y; }\n'
          'void main() { u32 x = 5; u32 v = f(1, x); }\n');
      expect(asm, contains('_main:'));
      expect(checkErrorOf('inline u32 f(u32 x, u32 y) { return x + y; }\n'
          'void main() { u32 v = f(1, x); }'), contains("undefined identifier 'x'"));
    });
  });

  group('inline functions', () {
    test('may be declared after their callers', () {
      final asm = compileSource('void main() { u32 v = f(2); }\ninline u32 f(u32 a) { return a + 1; }');
      expect(asm, isNot(contains('RCALL   _f')));
    });

    test('cannot be recursive', () {
      expect(checkErrorOf('inline u32 f(u32 a) { return f(a); }\nvoid main() { u32 v = f(1); }'),
          contains("'f' is inline and calls itself; inline functions cannot be recursive"));
      expect(
          checkErrorOf('inline u32 f(u32 a) { return g(a); }\n'
              'inline u32 g(u32 a) { return f(a); }\nvoid main() { u32 v = f(1); }'),
          contains("'f' is inline and calls itself (through 'g')"));
    });
  });

  group('sizeof', () {
    test('of a name that is not declared is an error', () {
      expect(checkErrorOf('void main() { u32 v = sizeof(zz); }'),
          contains("1:22: undefined identifier 'zz'"));
      expect(checkErrorOf('void main() { u32 v = sizeof(q[1]); }'), contains("undefined identifier 'q'"));
    });

    test('of a constant is the size of its type', () {
      expect(checkErrorOf('const u8 K = 1;\nverify(sizeof(K) == 1, "u8");\nvoid main() { }'), isNull);
    });
  });

  group('locations', () {
    test('errors found while classifying references have a place', () {
      expect(checkErrorOf('type P { u32 x; };\nvoid main() { u32 v = P.nope; }'),
          startsWith("2:23: Type 'P' has no method 'nope'"));
    });

    test('an unknown field type, and types that contain each other', () {
      expect(checkErrorOf('type S {\n    Point;\n};\nvoid main() { }'),
          startsWith("2:4: type 'Point' is not declared; declare it with 'type Point { ... }', "
              "or import the file that does (in field 'Point' of type 'S')"));
      expect(checkErrorOf('void main() { Foo v; v.x = 1; }'),
          startsWith("1:14: type 'Foo' is not declared"));
      expect(checkErrorOf('type F = fn(Foo) -> u32;\nvoid main() { }'),
          startsWith("1:0: type 'Foo' is not declared"));
      expect(checkErrorOf('type A { B b; };\ntype B { A a; };\nvoid main() { }'),
          startsWith("1:0: types 'A', 'B' contain each other"));
    });

    test('an unsupported return type', () {
      expect(checkErrorOf('f64 f() { return 1; }\nvoid main() { }'), startsWith('1:0: floating-point'));
    });
  });

  group('memory built-ins', () {
    test('peek32, poke32, poke16 and callAddr', () {
      final asm = compileSource('void main() {\n'
          '    u32 a = 0x9000;\n'
          '    poke32(a, 7);\n'
          '    poke16(a + 4, 3);\n'
          '    u32 v = peek32(a);\n'
          '    u32 r = callAddr(a);\n'
          '}\n');
      final body = functionBody(asm, 'main');
      expect(body, contains('ST32    (R1), R2'));
      expect(body, contains('ST16    (R1), R2'));
      expect(body, contains('LD32    R1, (R1)'));
      expect(body, contains('JMP     R13, R14'));
    });

    test('take a fixed number of arguments that fit', () {
      expect(checkErrorOf('void main() { poke32(1); }'),
          contains('poke32 takes 2 arguments (address, value), got 1'));
      expect(checkErrorOf('void main() { u32 v = peek32(); }'),
          contains('peek32 takes 1 argument (address), got 0'));
      expect(checkErrorOf('void main() { poke16(0x9000, 0x10000); }'),
          contains('value of poke16: the constant 65536 does not fit in u16'));
    });

    test('a function of the same name is used instead', () {
      // -O0: peek32 is small, and would be inlined (step 6)
      final asm = compileSource('u32 peek32(u32 a) { return a; }\nvoid main() { u32 v = peek32(3); }', optimize: false);
      expect(asm, contains('RCALL   _peek32'));
    });
  });

  group('strings and arrays of references', () {
    test('a fixed array of strings', () {
      expect(checkErrorOf('void main() { string n[3][8]; n[0] = "abc"; u32 a = n.len; u32 b = n[0].len; u32 c = n[1].capacity; }'),
          isNull);
    });

    test('copying into a string buffer', () {
      expect(checkErrorOf('void main() { string s[4]; s = "abcd"; }'),
          contains("String literal length (4) does not fit in 's', which holds 3 characters and the terminator"));
      expect(checkErrorOf('void main() { string s[4]; u32 n = 5; s = n; }'),
          contains("cannot assign a 'u32' to 's'; only a string can be copied into it"));
      expect(checkErrorOf('void main() { string s[3] = "abc"; }'),
          contains('it holds 2 characters and the terminator'));
    });

    test('arrays of references', () {
      expect(checkErrorOf('void main() { ref u32 xs[4]; }'),
          contains("an array of references needs a user-defined type or 'string', not 'u32'"));
      expect(checkErrorOf('type N { u32 v; };\ntype M { u32 w; };\nvoid main() { ref N ns[2]; ns[0] = M.create(); }'),
          contains("Cannot assign instance of type 'M' to an element of 'ns', a reference to 'N'"));
      expect(checkErrorOf('type N { u32 v; };\nvoid main() { ref N ns[2]; N n; ns[0] = n; }'),
          contains("cannot assign 'n', a 'N' stored on the stack, to an element of 'ns'"));
      expect(checkErrorOf('type N { u32 v; };\nu32 t(ref N xs[]) { return xs.len; }\nvoid main() { N plain[2]; u32 v = t(plain); }'),
          contains('an array of references'));
    });

    test("main's command line is read-only", () {
      expect(checkErrorOf('u32 main(ref string args[]) { args[1][0] = 65; return 0; }'),
          contains("'args' is read-only"));
      expect(checkErrorOf('void main(u32 a) { }'),
          contains("'main' takes no parameters, or the command line as 'ref string args[]'"));
      expect(checkErrorOf('u32 main(ref string args[]) { string s[64] = args[0]; return s.len; }'), isNull);
    });
  });

  group('heap arrays of references', () {
    test('createArray makes the kind the target needs', () {
      expect(checkErrorOf('type N { u32 v; };\nvoid main() { ref N xs[] = N.createArray(2); xs[0] = N.create(); u32 n = xs.len; }'),
          isNull);
      expect(checkErrorOf('type N { u32 v; };\nvoid main() { N plain[] = N.createArray(2); ref N refs[] = plain; }'),
          contains("Array type mismatch: 'plain' is an array of values, and 'refs' an array of references"));
    });

    test('fields that are arrays of references', () {
      expect(checkErrorOf('type N { u32 v; ref N kids[2]; ref N more[]; };\n'
          'void main() { N n = N.create(); n.kids[0] = N.create(); n.more = N.createArray(3); }'), isNull);
      expect(checkErrorOf('type T { ref u32 kids[2]; };\nvoid main() { }'),
          contains("an array of references needs a user-defined type or 'string', not 'u32'"));
    });

    test("the command line's strings have no capacity", () {
      expect(checkErrorOf('u32 main(ref string args[]) { return args[0].capacity; }'),
          contains("the command line's strings have no capacity"));
      expect(checkErrorOf('void main() { ref string w[2]; w[0] = "a"; u32 c = w[0].capacity; }'), isNull);
    });
  });

  group('block-scoped variables', () {
    test('a name declared twice in one block', () {
      expect(checkErrorOf('void main() { u32 x = 1; u32 x = 2; }'),
          contains("variable 'x' is already declared in this block (at "));
      expect(checkErrorOf('void main() { u32 x = 1; { u8 x = 2; } { u16 x = 3; } }'), isNull);
    });

    test('a variable is not seen outside its block', () {
      expect(checkErrorOf('void main() { { u32 t = 1; } u32 y = t; }'),
          contains("undefined identifier 't'; the 't' declared at "));
      expect(checkErrorOf('void main() { for (u32 i : 0..2) { } u32 y = i; }'),
          contains("undefined identifier 'i'"));
      expect(checkErrorOf('void main() { u32 y = t; u32 t = 1; }'),
          contains("undefined identifier 't'"));
    });

    test("a parameter's name in the outermost block", () {
      expect(checkErrorOf('u32 f(u32 n) { u32 n = 2; return n; }\nvoid main() { }'),
          contains("variable 'n' has the name of a parameter of 'f'"));
      expect(checkErrorOf('u32 f(u32 n) { if (n > 0) { u32 n = 2; return n; } return n; }\nvoid main() { }'),
          isNull);
    });

    test('a local may hide a global variable, a constant may not', () {
      expect(checkErrorOf('u32 g;\nvoid main() { u32 g = 1; g += 1; }'), isNull);
      expect(checkErrorOf('u32 g;\nvoid main() { { u32 g = 1; } g = 2; }'), isNull);
      expect(checkErrorOf('u32 g;\nvoid main() { const u32 g = 3; }'),
          contains('the same name as a global variable'));
    });

    test('each switch case is a block', () {
      expect(checkErrorOf('void main() { u32 c = 1; switch (c) { case 0: u32 v = 1; break; case 1: u32 v = 2; } }'),
          isNull);
      expect(checkErrorOf('void main() { u32 c = 1; switch (c) { case 0: u32 v = 1; break; case 1: c = v; } }'),
          contains("undefined identifier 'v'"));
    });

    test('messages use the names in the source', () {
      final m = checkErrorOf('void main() { u32 x = 1; { u8 x = 300; } }');
      expect(m, contains("variable 'x': the constant 300"));
      expect(m!.contains('~'), isFalse);
    });
  });

  group('comparisons and references', () {
    const n = 'type N { u32 v; ref N next; };\n';
    test('strings, arrays and records are not compared with ==', () {
      expect(checkErrorOf('void main() { string a[4] = "ab"; string b[4] = "ab"; if (a == b) trap(1); }'),
          contains('use a.equals(b) or a.compare(b)'));
      expect(checkErrorOf('u32 f(string x) { return x != "a"; }\nvoid main() { }'),
          contains("strings cannot be compared with '!='"));
      expect(checkErrorOf('void main() { u32 a[2]; u32 b[2]; if (a == b) trap(1); }'),
          contains("arrays cannot be compared with '=='; compare their elements"));
      expect(checkErrorOf('${n}void main() { N a; N b; u32 c = a == b; }'),
          contains('values of user-defined types cannot be compared'));
    });

    test('references are compared with sameAs', () {
      expect(checkErrorOf('${n}void main() { N a = N.create(); N b = N.create(); bool s = a == b; a.destroy(); b.destroy(); }'),
          contains('references are compared with a.sameAs(b)'));
      expect(checkErrorOf('${n}void main() { N a = N.create(); bool s = a.sameAs(a); a.destroy(); }'), isNull);
      expect(checkErrorOf('${n}void main() { N a; N b; bool s = a.sameAs(b); }'),
          contains("the 'N' value 'a' is not a reference"));
      expect(checkErrorOf('${n}void main() { ref N r; if (r != 0) trap(1); }'),
          contains('use r.exists()'));
    });

    test('0 is not a reference', () {
      expect(checkErrorOf('${n}void main() { N p = 0; }'),
          contains("declare one that starts empty as 'ref N p;'"));
      expect(checkErrorOf('${n}void main() { N p = N.create(); p.next = 0; p.destroy(); }'),
          contains("empty it with p.next.unset()"));
      expect(checkErrorOf('${n}N f() { return 0; }\nvoid main() { }'),
          contains("the result of 'f' is a reference, so it cannot be 0"));
      expect(checkErrorOf('void main() { u32 a[] = 0; }'), contains("starts empty: 'u32 a[];'"));
    });

    test('ref T name; and unset()', () {
      expect(checkErrorOf('${n}ref N g;\nvoid main() { ref N r; r = N.create(); r.next = N.create(); '
          'r.next.destroy(); r.next.unset(); g = r; }'), isNull);
      expect(checkErrorOf('void main() { ref u32 x; }'),
          contains("a reference needs a user-defined type"));
      expect(checkErrorOf('${n}void main() { N p = N.create(); p.unset(); }'),
          contains("'p' still owns its value"));
      expect(checkErrorOf('void main() { u32 x; x.unset(); }'),
          contains('unset() empties a reference'));
      expect(checkErrorOf('${n}void main() { ref N r; u32 v = r.unset(); }'),
          contains('unset() is a statement'));
    });

    test('arrays are not assigned', () {
      expect(checkErrorOf('void main() { u32 a[2]; u32 b[2]; b = a; }'),
          contains("arrays cannot be assigned; 'b' is an array, so copy its elements"));
    });
  });

  group('calls and returns', () {
    test('the number of arguments', () {
      expect(checkErrorOf('u32 one(u32 a) { return a; }\nvoid main() { u32 v = one(1, 2); }'),
          contains("'one' takes 1 argument, not 2"));
      expect(checkErrorOf('u32 two(u32 a, u32 b) { return a; }\nvoid main() { u32 v = two(1); }'),
          contains("'two' takes 2 arguments, not 1"));
    });

    test('a function that returns nothing has no value', () {
      expect(checkErrorOf('void f() { }\nvoid main() { u32 v = f(); }'),
          contains("'f' returns nothing, so its call has no value to use"));
      expect(checkErrorOf('void f() { }\nvoid main() { f(); }'), isNull);
    });

    test('a slice of a string is not a string', () {
      expect(checkErrorOf('u32 l(string s) { return s.len; }\nvoid main() { string a[8] = "abc"; u32 v = l(a[1..2]); }'),
          contains('a slice of a string is an array of u8 characters'));
    });

    test('a missing return', () {
      expect(checkErrorOf('u32 f(u32 x) { if (x > 1) { return 1; } }\nvoid main() { }'),
          contains("missing return at the end of 'f'"));
      expect(checkErrorOf('u32 f(u32 x) { trap(15); }\nvoid main() { }'),
          contains("missing return at the end of 'f'"));
      for (final body in [
        'if (x > 1) { return 1; } else { return 2; }',
        'while (1) { if (x > 3) return x; x += 1; }',
        'switch (x) { case 1: return 1; default: return 2; }',
        'trap(0);',
      ]) {
        expect(checkErrorOf('u32 f(u32 x) { $body }\nvoid main() { }'), isNull, reason: body);
      }
      expect(checkErrorOf('u32 f(u32 x) { switch (x) { case 1: return 1; } }\nvoid main() { }'),
          contains('missing return'));
      expect(checkErrorOf('u32 f(u32 x) { while (1) { if (x > 3) break; x += 1; } }\nvoid main() { }'),
          contains('missing return'));
    });
  });

  group('conversions and literals', () {
    test('T(x) converts numbers', () {
      expect(checkErrorOf('void main() { u32 x = 300; u8 a = u8(x); s32 b = s32(x); bool c = bool(x); }'), isNull);
      expect(checkErrorOf('void main() { u8 a = u8(300); }'),
          contains('u8(...): the constant 300 does not fit in u8'));
      expect(checkErrorOf('void main() { string s[4] = "a"; u32 v = u32(s); }'),
          contains("u32(...) converts a number, not the string 's'"));
      expect(checkErrorOf('type Byte = u8;\nvoid main() { u32 x = 9; Byte b = Byte(x); }'), isNull);
    });

    test('binary literals and digit separators', () {
      expect(checkErrorOf('void main() { u32 a = 0b1010_0101; u32 b = 1_000_000; u32 c = 0xFF_FF; }'), isNull);
      expect(checkErrorOf('void main() { u32 a = 0b102; }'),
          contains("invalid number '0b102': a binary number has the digits 0 and 1"));
      expect(checkErrorOf('void main() { u32 a = 1_; }'), contains("invalid number '1_'"));
    });

    test('byte and halfword memory access', () {
      expect(checkErrorOf('void main() { poke8(256, 1); u8 b = peek8(256); u16 h = peek16(256); }'), isNull);
      expect(checkErrorOf('void main() { poke8(256, 300); }'),
          contains('value of poke8: the constant 300 does not fit in u8'));
    });
  });

  group('initializers and constants', () {
    test('brace initializers', () {
      expect(checkErrorOf('u16 g[3] = {1, 2};\nvoid main() { u32 a[3] = {g[0], 2}; u8 m[2][2] = {{1}, {2, 3}}; }'), isNull);
      expect(checkErrorOf('void main() { u32 a[2] = {1, 2, 3}; }'),
          contains("'a' has 2 elements, but 3 values are given"));
      expect(checkErrorOf('u32 g = 1;\nu32 t[2] = {g, 1};\nvoid main() { }'),
          contains("'t[0]': the values of a global are constants"));
      expect(checkErrorOf('void main() { u32 c = 1; if (c) u32 a[2] = {1}; }'),
          contains('must be declared inside'));
      expect(checkErrorOf('void main() { u32 a[] = {1}; }'), contains('a reference to a heap array'));
      expect(checkErrorOf('type P { u32 x; };\nvoid main() { P p = {y: 1}; }'),
          contains("type 'P' has no field 'y'"));
      expect(checkErrorOf('u8 t[2] = {1, 300};\nvoid main() { }'),
          contains("'t[1]': the constant 300 does not fit in u8"));
    });

    test('constant tables and string constants', () {
      expect(checkErrorOf('const u32 T[2] = {1, 2};\nconst string S = "ab";\nu8 b[S.len];\n'
          'void main() { const u8 L[2] = {3, 4}; u32 v = T[1] + L[0] + S.len; }'), isNull);
      expect(checkErrorOf('const u32 T[2] = {1, 2};\nvoid main() { T[0] = 3; }'),
          contains("'T' is a constant; its values cannot be changed"));
      expect(checkErrorOf('const u32 T[3];\nvoid main() { }'), contains("needs its values"));
      expect(checkErrorOf('const string G = 5;\nvoid main() { }'),
          contains("string constant 'G' is given a string literal"));
    });

    test('values that must not change are not passed to parameters that are written', () {
      const fns = 'void zero(u32 xs[]) { xs[0] = 0; }\nvoid viaZero(u32 ys[]) { zero(ys); }\n'
          'u32 sum(u32 xs[]) { return xs[0]; }\nvoid up(string s) { s[0] = 88; }\n';
      expect(checkErrorOf('const u32 T[2] = {1, 2};\n${fns}void main() { u32 v = sum(T); }'), isNull);
      expect(checkErrorOf('const u32 T[2] = {1, 2};\n${fns}void main() { viaZero(T); }'),
          contains("constant 'T' cannot be passed to 'viaZero': it changes its parameter 'ys'"));
      expect(checkErrorOf('${fns}void main() { up("ab"); }'),
          contains("a string literal cannot be passed to 'up'"));
    });
  });

  group('record values and function fields', () {
    const types = 'type Q { u8 a; };\ntype P { u32 x; Q q; };\ntype N { u32 v; ref N next; };\n';
    test('T.create(field: value)', () {
      expect(checkErrorOf('${types}void main() { P p = P.create(x: 1, q: {a: 2}); p.destroy(); }'), isNull);
      expect(checkErrorOf('${types}void main() { P p = P.create(1); p.destroy(); }'),
          contains('P.create() gives fields their values by name'));
      expect(checkErrorOf('${types}void main() { P p = P.create(z: 1); p.destroy(); }'),
          contains("type 'P' has no field 'z'"));
      expect(checkErrorOf('${types}void main() { N n = N.create(next: 0); n.destroy(); }'),
          contains("'next' is a reference, so it cannot be 0"));
    });

    test('copyFrom', () {
      expect(checkErrorOf('${types}void main() { P a; P b = P.create(); a.copyFrom(b); b.destroy(); }'), isNull);
      expect(checkErrorOf('${types}void main() { N a = N.create(); N b = N.create(); a.copyFrom(b); a.destroy(); b.destroy(); }'),
          contains("a 'N' holds references, so it cannot be copied"));
      expect(checkErrorOf('${types}void main() { P a; Q b; a.copyFrom(b); }'),
          contains("copyFrom() copies a 'P' from a 'P', not from a 'Q'"));
      expect(checkErrorOf('${types}void main() { P a; P b; u32 v = a.copyFrom(b); }'),
          contains('copyFrom() is a statement'));
    });

    test('fields and elements of function type', () {
      const fns = 'type Op = fn(u32) -> u32;\ntype H { u32 n; Op f; Op t[2]; };\nu32 id(u32 x) { return x; }\n';
      expect(checkErrorOf('${fns}void main() { H h = H.create(f: id, t: {id, id}); u32 v = h.f(1) + h.t[1](2); h.destroy(); }'),
          isNull);
      expect(checkErrorOf('${fns}u32 H.f(u32 x) { return x; }\nvoid main() { }'),
          contains("type 'H' has both a field and a method named 'f'"));
      expect(checkErrorOf('void main() { u32 a[2]; u32 v = a[0](1); }'),
          contains('is not a function value, so it cannot be called'));
    });

    test('a field can\'t be named len or capacity', () {
      expect(checkErrorOf('type M { u8 path[4]; u32 len; };\nvoid main() { }'),
          contains("type 'M': a field can't be named 'len'"));
      expect(checkErrorOf('type M { u32 capacity; };\nvoid main() { }'),
          contains("a field can't be named 'capacity'"));
      expect(checkErrorOf('type M { u32 length; };\nvoid main() { }'), isNull);
    });
  });

  group('array results and open dimensions', () {
    test('functions return heap arrays and strings', () {
      expect(checkErrorOf('u32[] f(u32 n) { u32 a[] = u32.createArray(n); return a; }\n'
          'string[] g() { string s[] = string.create(4); return s; }\n'
          '(u16[], u32) h() { u16 a[] = u16.createArray(2); return (a, 2); }\n'
          'void main() { u32 a[] = f(2); a.destroyArray(); string s[] = g(); s.destroy(); '
          '(u16 b[], u32 n) = h(); b.destroyArray(); }'), isNull);
      expect(checkErrorOf('u32[] f() { u32 a[3]; return a; }\nvoid main() { }'),
          contains("the array 'a' is stored in place, so it cannot be returned"));
      expect(checkErrorOf('u32[] f(u32 xs[]) { return xs; }\nvoid main() { }'),
          contains("'xs' is borrowed from the caller"));
      expect(checkErrorOf('u32 f() { u32 a[] = u32.createArray(2); return a; }\nvoid main() { }'),
          contains("the result of 'f' is a u32, not the array 'a'"));
      expect(checkErrorOf('u32[] f() { return 0; }\nvoid main() { }'),
          contains("return a variable declared 'u32 name[];'"));
    });

    test('open array parameters of more dimensions', () {
      const t = 'u32 t(u32 m[][]) { return m.len + m[0].len + m[1][2]; }\n';
      expect(checkErrorOf('${t}void main() { u32 a[2][3]; u32 v = t(a); }'), isNull);
      expect(checkErrorOf('${t}void main() { u32 a[3]; u32 v = t(a); }'),
          contains("an array of 2 dimensions is expected here; 'a' has 1"));
      expect(checkErrorOf('${t}void main() { u8 a[2][2]; u32 v = t(a); }'),
          contains("an array of 'u32' is expected here; 'a' is an array of 'u8'"));
      expect(checkErrorOf('void f(u32 m[][][][]) { }\nvoid main() { }'),
          contains('at most 3 dimensions'));
    });
  });

  group('floating point on Particle', () {
    test('f32 is there, and f64 is for the LLVM compiler', () {
      expect(checkErrorOf('void main() { f32 x = 1.5; f32 y = x * 2 + 0.5; }'), isNull);
      expect(checkErrorOf('void main() { f64 x = 1.5; }'),
          contains("floating-point type 'f64' is not supported by target backend 'particle' yet"));
    });

    test('a constant fits an f32 version, and an f64 version better', () {
      const put = 'void put(u32 v) { }\nvoid put(f32 v) { }\n';
      expect(checkErrorOf('${put}void main() { put(1.5); put(-2.0 * 3); put(7); }'), isNull);
      expect(checkErrorOf('void put(u32 v) { }\nvoid put(string v) { }\nvoid main() { put(1.5); }'),
          contains("no version of 'put'"));
    });

    test('arithmetic on f32 values is an f32 for the choice of a version', () {
      const put = 'void put(u32 v) { }\nvoid put(f32 v) { }\n';
      expect(checkErrorOf('${put}void main() { f32 x = 1.5; put(x * 2.0); put(-x); put(x + 1); }'), isNull);
      expect(checkErrorOf('void put(bool v) { }\nvoid put(string v) { }\n'
              'void main() { f32 x = 1.5; put(x * 2.0); }'),
          contains("no version of 'put' takes (f32)"));
    });

    test('a negative constant with an f32 is an f32', () {
      expect(checkErrorOf('void main() { f32 x = 1.5; f32 y = -2 * (x + x); y = (x - y) - -3; }'), isNull);
      expect(checkErrorOf('void main() { u32 x = 1; u32 y = -2 * (x + x); }'), contains('does not fit in u32'));
    });
  });

  group('a variable named like a function', () {
    test('is the variable where it is in scope', () {
      expect(checkErrorOf('type P { u32 x; }\nu32 out(u32 a) { return a; }\n'
          'u32 f(P out) { return out.x; }\n'
          'void main() { P out = {x: 4}; u32 v = f(out) + out.x; }'), isNull);
    });

    test('in the code that errors bring', () {
      expect(checkErrorOf('error Bad { u32 at; }\nu32 out(u32 a) { return a; }\nu32 e(u32 a) { return a; }\n'
          'Err f() { return Bad.make(at: 3); }\n'
          'void main() { Err x = f(); if (x.is(Bad)) { u32 v = x.as(Bad).at + out(1) + e(1); } }'), isNull);
    });
  });

  group('lambdas', () {
    const op = 'type Op = fn(u32) -> u32;\n';
    test('a lambda is a function value', () {
      expect(checkErrorOf('${op}u32 run(Op f) { return f(2); }\n'
          'void main() { const u32 K = 3; Op f = fn(u32 x) -> u32 { return x + K; }; '
          'u32 v = run(fn sq(u32 x) -> u32 { if (x == 0) return 0; return x * x + sq(0); }); }'), isNull);
    });

    test('it cannot use the variables of the function it is written in', () {
      expect(checkErrorOf('${op}void main() { u32 k = 3; Op f = fn(u32 x) -> u32 { return x + k; }; }'),
          contains("cannot use 'k', a variable of the function it is written in"));
      expect(checkErrorOf('${op}void main() { u32 k = 3; Op f = fn(u32 k) -> u32 { return k; }; }'), isNull);
    });

    test('its name is seen only inside it', () {
      expect(checkErrorOf('${op}void main() { Op f = fn sq(u32 x) -> u32 { return x; }; u32 v = sq(2); }'),
          contains("'sq' is not declared"));
    });

    test('a lambda is a value, of the right signature', () {
      expect(checkErrorOf('void main() { fn(u32 x) -> u32 { return x; }; }'),
          contains('a lambda is a value'));
      expect(checkErrorOf('${op}void main() { Op f = fn(u32 x, u32 y) -> u32 { return x; }; }'),
          contains('Function signature mismatch: cannot assign lambda at'));
      expect(checkErrorOf('${op}void main() { Op f = fn named(u32 x) -> u32 { if (x > 1) { return x; } }; }'),
          contains("missing return at the end of lambda 'named'"));
      expect(checkErrorOf('${op}Op g = fn(u32 x) -> u32 { return x; };\nvoid main() { }'),
          contains("a lambda cannot be a global's starting value"));
    });
  });

  group('a value of a user-defined type, where another is expected', () {
    const t = 'type P { u32 x; }\ntype Q { u32 y; }\ntype S { P; u32 z; }\ntype H { ref P p; }\n'
        'u32 g(P p) { return p.x; }\nvoid all(P p[]) { }\n';
    test('arguments, fields and results', () {
      String? inMain(String body) => checkErrorOf('${t}void main() { $body }\n');
      expect(inMain('P p; S s; g(p); g(s); P a[2]; all(a); g(a[1]);'), isNull);
      expect(inMain('Q q; g(q);'), contains("a 'P' is expected here, not a 'Q'"));
      expect(inMain('u32 n = 1; g(n);'), contains("a 'P' is expected here, not the value 'n'"));
      expect(inMain('Q q[2]; all(q);'), contains("an array of 'P' is expected here; 'q' is an array of 'Q'"));
      expect(inMain('H h; Q q = Q.create(y: 1); h.p = q;'), contains("a 'P' is expected here, not a 'Q'"));
      expect(checkErrorOf('${t}P f() { return Q.create(y: 1); }\nvoid main() { }\n'),
          contains("a 'P' is expected here, not a 'Q'"));
    });
    test('one stored in the function is not returned', () {
      expect(checkErrorOf('${t}P f() { P p; return p; }\nvoid main() { }\n'),
          contains("'p' is stored in the function itself"));
      expect(checkErrorOf('${t}(P, u32) f() { P p; return (p, 1); }\nvoid main() { }\n'),
          contains("'p' is stored in the function itself"));
      expect(checkErrorOf('${t}P f(P p) { return p; }\nP h() { ref P p; return p; }\nvoid main() { }\n'), isNull);
    });
  });

  group('references that came with an error (AT-746)', () {
    const f = 'error E;\ntype P { u32 x; }\n'
        '(P, Err) mk(u32 n) { ref P a; if (n == 0) return (a, E.make()); return (P.create(x: n), Err.none); }\n'
        '(P, Err) pass(u32 n) { (P a, Err e) = mk(n); if (e.failed()) return (a, e); return (a, Err.none); }\n'
        '(P, Err) undo(Err e) { P a = P.create(x: 1); onerror a.destroy(); return (a, e); }\n'
        '(P, Err) bad() { ref P a; return (a, Err.none); }\n';
    String? inMain(String body) => checkErrorOf('${f}void main() { $body }\n');
    test('they are there when the error is none', () {
      for (final body in [
        '(P p, Err e) = mk(1); if (e.failed()) return; p.x = 1;',
        '(P p, Err e) = pass(1); if (e.ok()) p.x = 1;',
        '(P p, Err e) = undo(Err.none); if (e.is(E)) return; else if (e.failed()) return; p.x = 1;',
        '(P p, Err e) = mk(1); Err k = e; P q = p; if (k.ok() && q.x == 1) { }',
        '(P p, Err e) = mk(1); (P q, Err k) = mk(2); if (e.failed() || k.failed()) return; p.x = q.x;',
        'for (u32 i : 0..3) { (P p, Err e) = mk(i); if (e.failed()) continue; p.x = i; }',
      ]) {
        expect(inMain(body), isNull, reason: body);
      }
    });
    test('a function gives a string that stays: a literal, a constant, a row of a table (AT-783)', () {
      const names = 'const string A = "ab"; const string T[2][4] = {"x", "y"}; string g[4];\n';
      expect(checkErrorOf('$names string f(u32 i) { if (i == 0) return A; if (i == 1) return "c"; return T[i]; }\n'
          'string h() { return f(1); } void main() { string s[] = h(); s.destroy(); }'), isNull);
      for (final (body, message) in [
        ('string f() { return g; }', "not the string 'g'"),
        ('string f(string s) { return s; }', "not the string 's'"),
        ('string f() { string b[4] = "q"; return b; }', "not the string 'b'"),
        ('string f() { return 5; }', "the result of 'f' is a string, not the number 5"),
        ('string f() { return A; } void h() { f()[0] = 1; }', "the string that 'f' gives can't be changed"),
        ('string f() { return A; } void h() { f().destroy(); }', "the string that 'f' gives can't be changed"),
        ('string f() { return A; } void h() { string s = f(); s[0] = 1; }', "'s' names a string that can't be changed"),
        ('void h() { string s = T[1]; s[0] = 1; }', "'s' names a string that can't be changed"),
        ('(string, u32) f() { return (A, 1); }', "one of several results is a heap string"),
      ]) {
        expect(checkErrorOf('$names$body void main() { }'), contains(message), reason: body);
      }
    });

    test('create() takes heap strings and heap arrays (AT-784)', () {
      const type = 'type M { string text[]; u32 xs[]; ref string w[2]; }\n';
      expect(checkErrorOf('$type void main() { string s[] = "a"; M m = M.create(text: s, xs: u32.createArray(2), w: {"b"}); }'), isNull);
      for (final (value, message) in [
        ('text: 5', "'text' is a heap string, not the number 5"),
        ('xs: u8.createArray(3)', "'xs' is a heap array of 'u32', not an array of 'u8'"),
        ('xs: "abc"', "'xs' is a heap array of 'u32', not the string"),
        ('xs: c', "not on the heap"),
      ]) {
        expect(checkErrorOf('$type void main() { u32 c[2]; M m = M.create($value); }'), contains(message), reason: value);
      }
      expect(checkErrorOf('$type void main() { string s[] = "a"; M m = M.create(text: s); s[0] = 1; }'), contains("'s' was moved"));
    });

    test('a global has its own type where another function has a parameter of its name', () {
      const src = 'type B { u32 n; }\nstring[] B.take() { return string.create(4); }\n'
          'B out;\nvoid fill(string out[]) { out[0] = 0; }\n'
          'void main() { string s[] = out.take(); s[0] = 65; s.destroy(); string t[4]; fill(t); }\n';
      expect(compileSource(src), contains('_main'));
    });
    test('and may be empty otherwise', () {
      expect(inMain('(P p, Err e) = mk(1); p.x = 1;'),
          contains("'p' may be empty here; test the error that came with it first, as in 'if (e.ok())"));
      for (final body in [
        '(P p, Err e) = mk(1); if (e.failed()) p.x = 1;',
        '(P p, Err e) = mk(1); if (!e.is(E)) p.x = 1;',
        '(P p, Err e) = mk(1); if (e.failed()) { } p.x = 1;',
        '(P p, Err e) = mk(1); (_, e) = mk(2); if (e.ok()) p.x = 1;',
        '(P p, Err e) = mk(1); (P q, Err k) = mk(2); if (e.ok()) q.x = 1;',
        '(P p, Err e) = bad(); if (e.ok()) p.x = 1;',
        '(P p, _) = mk(1); p.x = 1;',
      ]) {
        expect(inMain(body), contains('may be empty here'), reason: body);
      }
    });
  });

  group('errors (AT-711, AT-740, AT-741, AT-745)', () {
    const kinds = 'error SyntaxErr { u32 line; const string TEXT = "syntax error"; }\n'
        'error ParseErr { SyntaxErr; u16 col; }\nerror Timeout;\n'
        'Err f() { return ParseErr.make(line: 1, col: 2); }\n'
        '(u32, Err) g() { return (1, Err.none); }\n'
        'void take(Err e) { }\nvoid number(u32 n) { }\n';
    String? inMain(String body) => checkErrorOf('${kinds}void main() { $body }\n');
    test('what can be done with one', () {
      for (final body in [
        'Err e = f(); (u32 n, Err e2) = g(); (n, _) = g(); _ = g(); _ = f(); defer f();',
        'Err e; e = Timeout.make(); take(e); take(f()); if (e.failed() || e.ok()) { }',
        'if (f().is(SyntaxErr)) { } Err e = f(); if (e.kind == ParseErr || Timeout != e.kind) { }',
        'ParseErr p = f().as(ParseErr); u32 n = p.line + p.col; Err e = p; n = f().as(SyntaxErr).line;',
        'string out[20]; f().message(out); Err all[3]; all[1] = f(); all[0] = all[1];',
      ]) {
        expect(inMain(body), isNull);
      }
      expect(checkErrorOf('void main() { Err e; if (e.failed()) { } }\n'), isNull);
    });
    test('an error is not dropped by accident', () {
      expect(inMain('f();'), contains("'f' returns an error, which is dropped here"));
      expect(inMain('g();'), contains("'g' returns 2 values, one of them an error, which is dropped here"));
      expect(inMain('u32 n = g();'), contains("'g' returns 2 values, which only (a, b) = ... takes"));
      expect(inMain('_ = 3;'), contains("'_ = ...' drops the results of a call"));
    });
    test('an error is a value of its own type', () {
      expect(inMain('Err e = 0;'), contains('no error is written Err.none'));
      expect(inMain('take(3);'), contains("argument 1 of 'take' is an Err, not the number 3"));
      expect(inMain('number(f());'), contains("argument 1 of 'number' is a u32, not an error"));
      expect(inMain('ParseErr p = f();'), contains('use e.as(ParseErr)'));
      expect(inMain('ParseErr p = Timeout.make();'), contains("'p' is a 'ParseErr', not a 'Timeout'"));
      expect(inMain('Err e; if (e == Err.none) { }'), contains("errors are not compared with '=='"));
      expect(inMain('Err e = Timeout.create();'), contains('not made with create()'));
      expect(inMain('ref Err e;'), contains("leave out 'ref'"));
      expect(checkErrorOf('${kinds}u32 h() { return f(); }\nvoid main() { }\n'), contains("'h' does not return an error"));
      expect(checkErrorOf('${kinds}Err e = Timeout.make();\nvoid main() { }\n'), contains('a global starts with no error'));
      expect(checkErrorOf('${kinds}Err main() { return Err.none; }\n'), contains("'main' can't return an error"));
    });
    test('its fields are given once, by name', () {
      const once = "the fields of an error can't be changed";
      expect(inMain('ParseErr p = f().as(ParseErr); p.line = 3;'), contains(once));
      expect(inMain('ParseErr p = f().as(ParseErr); p.col += 3;'), contains(once));
      expect(inMain('Err e = ParseErr.make(row: 3);'), contains("error 'ParseErr' has no field 'row'"));
      expect(inMain('Err e = ParseErr.make(col: 3, col: 3);'), contains("gives 'col' twice"));
      expect(inMain('Err e = ParseErr.make(3);'), contains('gives the fields their values by name'));
      expect(inMain('Err e = f(); if (e.is(Nothing)) { }'), contains("'Nothing' is not a kind of error"));
    });
    test('what a kind can hold', () {
      String? decl(String d) => checkErrorOf('$d\nvoid main() { }\n');
      expect(decl('error E { u32 a; u32 b; u32 c; }'), isNull);
      expect(decl('error E { u32 a; u32 b; u32 c; bool d; }'), contains('its fields take 13 bytes'));
      expect(decl('error E { string s[]; }'), contains("field 's' can't be in an error"));
      expect(decl('error E { u32 a[2]; }'), contains("field 'a' can't be in an error"));
      expect(decl('type P { u32 x; }\nerror E { P; }'), contains("'P' is not a kind of error"));
      expect(decl('error E { F; }\nerror F { E; }'), contains('embeds itself'));
      expect(decl('error E { const u32 N = 3; }'), contains('the only constant of an error is its text'));
      expect(decl('error E;\nvoid E.message() { }'), contains("'void E.message(string out[])'"));
      expect(decl('error E;\ntype Err { u32 x; }'), contains("a type of the program can't have its name"));
      expect(decl('type Err { u32 x; }'), isNull);
    });
  });

  // From apps/tools/test_tuple_diagnostics.py and
  // tools/test_method_fn_ptr_negatives.py, which these replace
  group('tuple and method reference errors', () {
    test('Bare tuple in scalar expression', () {
      expect(checkErrorOf('''void main() {
    u32 x = 1 + (2, 3);
}
'''),
          contains('Bare tuple expression not permitted in scalar expression context'));
    });
    test('Scalar function returning tuple', () {
      expect(checkErrorOf('''u32 bad_scalar() {
    return (1, 2);
}
void main() {}
'''),
          contains("has scalar return type 'u32', cannot return tuple"));
    });
    test('Tuple function returning scalar', () {
      expect(checkErrorOf('''(u32, u32) bad_tuple() {
    return 42;
}
void main() {}
'''),
          contains('declared with tuple return of arity 2, cannot return scalar or void'));
    });
    test('Tuple function returning void', () {
      expect(checkErrorOf('''(u32, u32) bad_void() {
    return;
}
void main() {}
'''),
          contains('declared with tuple return of arity 2, cannot return scalar or void'));
    });
    test('Tuple return arity mismatch (too few)', () {
      expect(checkErrorOf('''(u32, u32, u32) bad_arity() {
    return (1, 2);
}
void main() {}
'''),
          contains("Tuple return arity mismatch in 'bad_arity': expected 3, got 2"));
    });
    test('Tuple return arity mismatch (too many)', () {
      expect(checkErrorOf('''(u32, u32) bad_arity_high() {
    return (1, 2, 3);
}
void main() {}
'''),
          contains("Tuple return arity mismatch in 'bad_arity_high': expected 2, got 3"));
    });
    test('a function returns any number of values', () {
      expect(
          checkErrorOf('''(u32, u32, u32, u32, u32) f() { return (1, 2, 3, 4, 5); }
void main() { (_, _, _, _, u32 last) = f(); f(); }
'''),
          isNull);
    });
    const two = '(u32, bool) f() { return (1, true); }\n'
        'type P { u32 x; }\nu32 one() { return 1; }\n'
        '(P, string[], u32[], u32) heap() {\n'
        '  string s[] = "a"; u32 a[] = u32.createArray(2);\n'
        '  return (P.create(x: 1), s, a, 4);\n}\n'
        '(u32, u32) P.pair() { return (this.x, 2); }\n'
        'const u32 K = 1;\n';
    String? inMain(String body) => checkErrorOf('${two}void main() { $body }\n');
    test('each value needs a target of its kind', () {
      expect(inMain('(u32 a, bool b) = f(); (a, _) = f();'), isNull);
      expect(inMain('(P p, string s[], u32 a[], _) = heap(); p.destroy(); s.destroy(); a.destroyArray();'),
          isNull);
      expect(inMain('(u32 a, u32 b, u32 c) = f();'),
          contains("'f' returns 2 values, and is given 3 targets"));
      expect(inMain('(P p, _) = heap();'), contains("'heap' returns 4 values, and is given 2 targets"));
      expect(inMain('(u32 a, u32 b) = one();'), contains("'one' returns one value, and is given 2 targets"));
      expect(inMain('(u32 a, u32 b) = 5;'), contains('only a call of a function that returns several values'));
      expect(inMain('(u32 a, _, _, _) = heap();'), contains("value 1 of 'heap' is a 'P', and 'a' is a 'u32'"));
      expect(inMain('(_, _, u32 a, _) = heap();'), contains("value 3 of 'heap' is a heap array of 'u32'"));
      expect(inMain('(P p, _) = f();'), contains("value 1 of 'f' is a 'u32', and 'p' is a 'P'"));
      expect(inMain('u32 a[4]; (a, _) = f();'), contains("'a' is an array, and value 1 of 'f' is a 'u32'"));
      expect(inMain('(K, _) = f();'), contains("'K' is a constant"));
      expect(inMain('(none, _) = f();'), contains("undefined identifier 'none'"));
    });
    test('several values are not one value', () {
      for (final body in ['u32 a = f();', 'u32 a = 1 + f();', 'if (f()) { }', 'one2(f());']) {
        expect(checkErrorOf('${two}u32 one2(u32 x) { return x; }\nvoid main() { $body }\n'),
            contains("'f' returns 2 values, which only (a, b) = ... takes"));
      }
      expect(inMain('P p; u32 a = p.pair();'), contains("'pair' returns 2 values"));
    });
    test('an inline function has one value', () {
      expect(checkErrorOf('inline (u32, u32) f() { return (1, 2); }\nvoid main() { }\n'),
          contains("an inline function returns one value, or none: 'f' cannot return several"));
    });
    const calculator = '''type Calculator {
    u32 base;
};

type CalcMethod = fn(Calculator, u32) -> u32;

u32 Calculator.add(u32 val) {
    return this.base + val;
}
''';
    test('Instance method extraction rejected', () {
      expect(checkErrorOf(calculator + '''void main() {
    Calculator calc;
    calc.base = 10;
    CalcMethod op = calc.add;
}
'''),
          contains("Cannot extract unbound method reference from instance 'calc'"));
    });
    test('Signature mismatch (missing receiver) rejected', () {
      expect(checkErrorOf(calculator + '''type BadMethod = fn(u32, u32) -> u32;

void main() {
    BadMethod bad = Calculator.add;
}
'''),
          contains("Function signature mismatch: cannot assign 'Calculator.add'"));
    });
    test('Untyped u32 assignment rejected', () {
      expect(checkErrorOf(calculator + '''void main() {
    u32 raw_ptr = Calculator.add;
}
'''),
          contains("Cannot implicitly convert function reference to non-function type 'u32'"));
    });
    test('++ and -- are only for numbers', () {
      const types = 'type P { u32 v; u8 a[4]; };\n'
          'type F = fn(u32) -> u32;\n'
          'u32 same(u32 a) { return a; }\n';
      String? error(String src) => checkErrorOf(
          '${types}void f(P p, ref P r[], u8 o[]) { $src }\nvoid main() { }\n');
      for (final (src, what) in [
        ('bool b = true; b++;', "'b' is a 'bool'"),
        ('p++;', "'p' is a reference to a 'P'"),
        ('P own; own++;', "'own' is a 'P'"),
        ('r[0]--;', "an array element is a reference to a 'P'"),
        ('o++;', "'o' is an array"),
        ('p.a--;', "field 'a' is an array"),
        ('u8 w[2][3]; w[1]++;', 'an array element is an array'),
        ('F g = same; g++;', "'g' is a function"),
        ('string s[8]; s++;', "'s' is a string"),
      ]) {
        expect(error(src), contains('is only for a number, and $what'), reason: src);
      }
      expect(error('zz++;'), contains("undefined identifier 'zz'"));
      expect(error('const string s = "x"; s++;'), contains('is a constant'));
      expect(error('p.v++; p.a[1]--; r[0].v++; o[2]++; s16 n; n--;'), isNull);
    });
    group('compound assignment', () {
      const types = 'type P { u32 v; u8 a[4]; bool on; };\n'
          'type F = fn(u32) -> u32;\n'
          'u32 same(u32 a) { return a; }\n';
      const ops = ['+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>='];
      String? error(String src) => checkErrorOf(
          '${types}void f(P p, ref P r[], u8 o[]) { $src }\nvoid main() { }\n');

      test('is only for numbers, on both sides', () {
        for (final op in ops) {
          expect(error('o $op 1;'), contains("'$op' cannot be used on the array 'o'"));
          expect(error('u32 x = 1; x $op o;'), contains("'$op' cannot be used on the array 'o'"));
          expect(error('u32 x = 8; x $op 2;'), isNull);
        }
        for (final (src, what) in [
          ('p += 1;', "the reference 'p'"),
          ('P q; q += 1;', "the 'P' value 'q'"),
          ('r[0] += 1;', 'the reference'),
          ('p.a += 1;', "the array 'a'"),
          ('u8 w[2][3]; w[1] += 1;', 'the array'),
          ('string s[8]; s += 1;', "the string 's'"),
          ('F g = same; g += 1;', "the function value 'g'"),
          ('u32 x; x += "a";', 'the string'),
          ('u32 x; x += same;', "the function value 'same'"),
          ('u32 x; x += p;', "the reference 'p'"),
        ]) {
          expect(error(src), contains("'+=' cannot be used on $what"), reason: src);
        }
        expect(error('string s[8]; s[0] += 1; o[1] -= 2; r[0].v *= 3; u32 x; x += o.len;'), isNull);
      });
      test('changes only the bits of a bool (AT-724)', () {
        for (final op in ops) {
          for (final (src, name) in [('bool b; b $op 1;', "'b'"), ('p.on $op true;', "field 'on'")]) {
            expect(
                error(src),
                const ['&=', '|=', '^='].contains(op)
                    ? isNull
                    : contains("'$op' cannot be used on a bool, as $name is"),
                reason: src);
          }
        }
        expect(error('bool b = true; u32 x; x += b;'), isNull);
      });
    });
    test('an assignment needs something to store into', () {
      for (final op in ['=', '+=']) {
        for (final left in ['3', 'g()', '(x + 1)']) {
          expect(
              checkErrorOf('u32 x;\nu32 g() { return 1; }\nvoid main() { $left $op 1; }'),
              contains("'$op' needs a variable, a field or an element on its left"));
        }
      }
    });
    test('a string field has a size, or is on the heap', () {
      expect(checkErrorOf('type P { u32 a; string s; }\nvoid main() { }'),
          contains("string field 's' of 'P' needs a size"));
      expect(checkErrorOf('type P { string s[8]; string h[]; ref string t[]; }\nvoid main() { }'), isNull);
    });
    test('a field that is not there, and .len of what has none', () {
      const p = 'type P { u32 x; }\n';
      expect(checkErrorOf('${p}void main() { P p; u32 a = p.y; }'), contains("type 'P' has no field 'y'"));
      expect(checkErrorOf('${p}void main() { P p; p.y = 3; }'), contains("type 'P' has no field 'y'"));
      expect(checkErrorOf('${p}void main() { P p[2]; p[1].y += 3; }'), contains("type 'P' has no field 'y'"));
      expect(checkErrorOf('u32 f(u8 a) { return a.y; }\nvoid main() { }'),
          contains("'a' is not of a user-defined type, so it has no field 'y'"));
      expect(checkErrorOf('void main() { u32 n; n.y = 3; }'), contains("so it has no field 'y'"));
      expect(checkErrorOf('void main() { u32 n; u32 a = n.len; }'), contains("only an array or a string has '.len'"));
    });
    test('a number is not given where an array or a string belongs', () {
      expect(checkErrorOf('u32 f(u32 a[]) { return a.len; }\nvoid main() { u32 n = 5; u32 x = f(n); }'),
          contains("an array of 'u32' is expected here, not the value 'n'"));
      expect(checkErrorOf('u32 f(string s) { return s.len; }\nvoid main() { u32 x = f(5); }'),
          contains('a string is expected here, not the number 5'));
      expect(checkErrorOf('type P { u32 x; }\nvoid P.f(string s) { }\nvoid main() { P p; p.f(p.x); }'),
          contains('a string is expected here'));
      expect(checkErrorOf('u32 f(string s) { return s.len; }\nvoid main() { string h[] = "x"; string b[4]; '
          'u32 x = f("a") + f(b) + f(h); h.destroy(); }'), isNull);
    });
    test('the step of a for loop', () {
      String? of(String loop) => checkErrorOf('void main() { u32 a = 1; s32 n = 2; bool b; for ($loop) { a++; } }');
      for (final ok in ['u32 i : 0..10: 2', 'u32 i : 10..0: -2', 'u32 i : 0..10: a', 'u32 i : 10..0: -(a + 1)',
          'u32 i : 10..0: -n', 'u8 i : 0..256', 'u8 i : 256..0: -1', 's8 i : -128..128: 5', 'u8 i : 0..a', 'u32 i : 5..5: 1']) {
        expect(of(ok), isNull, reason: ok);
      }
      for (final (loop, msg) in [
        ('u32 i : 0..10: 0', 'the step of a for loop is more than 0'),
        ('u32 i : 10..0: -a + 1', "after the '-' of a step comes one value"),
        ('u32 i : 0..10: -1', 'this loop never runs: it counts down from 0 to 10'),
        ('u32 i : 10..0: 1', 'this loop never runs: it counts up from 10 to 0'),
        ('u32 i : 0..10: b', 'the step of a for loop is a whole number'),
        ('u8 i : 0..257', "257 is past what 'i', a 'u8', holds"),
        ('s8 i : -129..0', "-129 is past what 'i', a 's8', holds"),
      ]) {
        expect(of(loop), contains(msg), reason: loop);
      }
    });
    test('template functions', () {
      const max = '[T] T max(T a, T b) { if (a > b) return a; return b; }\n';
      expect(checkErrorOf('${max}type big = [T = u8] T max(T, T);\nvoid main() { u8 x = big(1, 2); }'), isNull);
      for (final (src, msg) in [
        ('void main() { u32 x = max(1, 2); }', "'max' is a template; make a function of it first, such as "
            "'type myMax = [T = u32] T max(T, T);'"),
        ('type P { u32 x; }\ntype m = [T = P] T max(T, T);\nvoid main() { }',
            "'>' cannot be used on the reference 'a' (in 'm', template 'max' with T = P"),
        ('type m = [K = u8] T max(T, T);\nvoid main() { }', "has no type parameter 'K'; it has T"),
        ('type m = [T] T max(T, T);\nvoid main() { }', "'T' needs a type, as in 'T = u32'"),
        ('type m = [T = u8] T max(T);\nvoid main() { }', "the template is 'T max(T, T)', not 'T max(T)'"),
        ('type m = [T = u8] T max(T a, T b);\nvoid main() { }', "without their names: leave out 'a'"),
        ('type m = [T = u8[]] T max(T, T);\nvoid main() { }', "'T' cannot be an array"),
        ('type m = [T = Foo] T max(T, T);\nvoid main() { }', "'Foo' is not a type"),
        ('type m = [T = u8] T other(T, T);\nvoid main() { }', "there is no template 'other'"),
        ('type m = [T = u8] T max(T, T);\nu8 m(u8 a, u8 b) { return a; }\nvoid main() { }', 'is already declared'),
        ('u32 max(u32 a) { return a; }\nvoid main() { }', "'max' is already declared, as a template"),
        ('[T] pub T other(T a) { return a; }\nvoid main() { }', "'pub' comes before the brackets"),
        ('type P { u32 x; }\nP.big = [T = u8] T max(T, T);\nvoid main() { }',
            "the first parameter of a method of 'P' is a 'P'"),
      ]) {
        expect(checkErrorOf('$max$src'), contains(msg), reason: src);
      }
    });
    test('generic types', () {
      const list = '[T] type List { ref T items[]; u32 count; }\n'
          '[T] T List.get(u32 i) { return this.items[i]; }\n'
          '[T] bool List.has(T v) { return this.items[0].equals(v); }\n'
          '[T] u32 List.sum() { u32 s = 0; for (u32 i : 0..this.count) s += this.items[i]; return s; }\n';
      for (final src in [
        'type A = [T = u8] List;\nvoid main() { A a; u32 s = a.sum(); if (a.has(3)) s = 1; }',
        // sum isn't right for a P, but nothing uses it (AT-753)
        'type P { u32 x; }\ntype A = [T = P] List;\nvoid main() { A a; P p = a.get(0); }',
        'type A = [T = u8] List;\nu8 A.first() { return this.get(0); }\nvoid main() { A a; u8 x = a.first(); }',
        'type A = [T = u8] List;\ntype B = A;\nvoid main() { B b; u8 x = b.get(0); }',
        // A result that is an array of strings
        '[T] ref T[] List.take() { ref T out[] = this.items; return out; }\ntype A = [T = string] List;\n'
            'void main() { A a; ref string all[] = a.take(); if (all.exists() && all.len == a.take().len) a.count = 1; }',
        'void main() { u32 a = 5; enum32(a.hash()); }\nvoid enum32(u32 h) { }',
      ]) {
        expect(checkErrorOf('$list$src'), isNull, reason: src);
      }
      for (final (src, msg) in [
        ('void main() { List l; }', "'List' is a generic type; make a type of it first, such as "
            "'type MyList = [T = u32] List;'"),
        ('type A = [T = List] List;\nvoid main() { }', "'List' is a generic type; give the types to it first"),
        ('type A = [K = u8] List;\nvoid main() { }', "generic type 'List' has no type parameter 'K'; it has T"),
        ('type A = [T = u8] Lst;\nvoid main() { }', "there is no generic type 'Lst'"),
        ('type P { u32 x; }\ntype A = [T = P] List;\nvoid main() { A a; u32 s = a.sum(); }',
            "'+=' cannot be used on the reference (in 'A', generic type 'List' with T = P"),
        ('type A = [T = u8] List;\ntype B = [T = string] List;\nvoid main() { A a; B b; u32 s = a.sum() + b.sum(); }',
            "(in 'B', generic type 'List' with T = string"),
        ('type P { u32 x; }\ntype A = [T = P] List;\nvoid main() { P p; A a; bool s = a.has(p); }',
            "method 'equals' of 'P' is not declared"),
        ('[K] u32 List.bad() { return 1; }\nvoid main() { }', "'List' has the type parameters [T]; write the same ones"),
        ('[T] u32 Foo.bad() { return 1; }\nvoid main() { }', "'Foo' is not a generic type"),
        ('[T] type List { u32 x; }\nvoid main() { }', "'List' is already declared, as a generic type"),
        ('type A = [T = u8] List;\ntype A = [T = u16] List;\nvoid main() { }', "'A' is already declared"),
        ('type A = [T = u8] List;\nu8 A.get(u32 i) { return 1; }\nvoid main() { }', "'A.get' is already declared"),
        ('[T] type Two { T items[]; }\ntype A = [T = string] Two;\nvoid main() { }', "write 'ref T items[]'"),
        ('inline [T] type Two { T item; }\nvoid main() { }', "a type can't be 'inline'"),
        ('void main() { List.create(); }', "'List' is a generic type; make a type of it first"),
        ('[T] task List.go() { yield; }\nvoid main() { }', "a task can't be a template"),
        ('[T] type Two { List items; }\ntype A = [T = u8] Two;\nvoid main() { }', "'List' is a generic type"),
        ('void main() { bool a = true; u32 b = a.hash(1); }', "'hash' of a 'bool' takes no arguments"),
        ('void main() { u32 a = 5; if (a.equals()) a = 1; }', "'equals' of a 'u32' takes the value to compare it with"),
      ]) {
        expect(checkErrorOf('$list$src'), contains(msg), reason: src);
      }
    });
    test('loops over containers', () {
      const p = 'type P { u32 x; }\n';
      for (final src in [
        'void main() { u32 a[3]; u32 s = 0; for (u32 x : a) s += x; for (u32 i, u32 x : a) a[i] = x; }',
        '${p}void main() { P a[3]; for (P p : a) p.x = 1; }',
        'void f(string n[][]) { for (string s : n) { for (u8 c : s) { u8 d = c; } } }\nvoid main() { }',
      ]) {
        expect(checkErrorOf(src), isNull, reason: src);
      }
      const walk = '(u32, bool) P.iterBegin() { return (0, false); }\n'
          '(u32, bool) P.iterNext(u32 at) { return (0, false); }\nu32 P.iterValue(u32 at) { return 0; }\n';
      for (final (src, msg) in [
        ('void main() { u32 a[3]; for (u32 x : a) x = 5; }', "'x' is the loop's name for the item"),
        ('void main() { u32 a[3]; for (u32 x : a) x++; }', "'x' is the loop's name for the item"),
        ('void main() { u32 a[3]; for (u32 i, u32 x : a) i += 2; }', "'i' is the loop's name for the key"),
        ('void main() { u32 a[] = u32.createArray(3); for (u32 x : a) a.resize(5); }',
            "'a' can't be resized inside the loop that walks it"),
        ('void main() { u32 a[] = u32.createArray(3); for (u32 x : a) a.destroyArray(); }',
            "'a' can't be destroyed inside the loop that walks it"),
        ('type H { u32 a[]; }\nvoid main() { H h = H.create(); for (u32 x : h.a) h.destroy(); }',
            "'h' can't be destroyed inside the loop that walks 'h.a'"),
        ('u32[] f() { return u32.createArray(2); }\nvoid main() { for (u32 x : f()) { } }',
            'give this value a name first'),
        ('void main() { u32 a = 5; for (u32 x : a) { } }', "a for loop walks an array, a string or a type with"),
        ('void main() { for (u32 x : nope) { } }', "undefined identifier 'nope'"),
        ('void main() { string n[2][4]; for (u32 x : n) { } }', "the items of 'n' are strings, not 'u32'"),
        ('void main() { u32 g[2][2]; for (u32 x : g) { } }', "'g' has rows: walk one of them"),
        ('void main() { u32 a[3]; for (u32 i, u32 x : 0..3) { } }', 'a loop over a range has one variable'),
        ('${p}void main() { P n; for (u32 x : n) { } }', "a for loop can't walk a 'P': it has no 'iterBegin' method"),
        ('$p${walk}void main() { P n; for (u32 i, u32 x : n) { } }', "a 'P' has no 'iterKey' method"),
        ('$p${walk.replaceFirst('(u32, bool) P.iterBegin() { return (0, false); }', 'u32 P.iterBegin() { return 0; }')}'
            'void main() { P n; for (u32 x : n) { } }', "'P.iterBegin()' gives the first place"),
        ('$p${walk.replaceFirst('iterNext(u32 at)', 'iterNext()')}void main() { P n; for (u32 x : n) { } }',
            "'P.iterNext()' takes a place"),
        ('${p}void main() { P a[3]; ref P k; for (P p : a) k = p; }',
            "cannot assign a 'P' stored inside another type or an array"),
        ('${p}P f() { P a[3]; for (P p : a) return p; return P.create(); }\nvoid main() { }',
            'is stored in the function itself'),
        ('${p}P f() { P a[3]; return a[1]; }\nvoid main() { }', 'is stored in the function itself'),
      ]) {
        expect(checkErrorOf(src), contains(msg), reason: src);
      }
    });
    test('interfaces: what fits one, and where a value of one can be', () {
      const one = 'interface S { u32 v(); u32 id; }\ntype A { u32 id; }\nu32 A.v() { return this.id; }\n'
          'type B { u32 x; }\nvoid f(S s) { }\nvoid all(ref S s[]) { }\n';
      const two = 'interface R { u32 read(); }\ninterface W { void write(u32 x); }\ninterface F { R; W; void close(); }\n'
          'type M { u32 x; }\nu32 M.read() { return 1; }\nvoid M.write(u32 x) { }\nvoid M.close() { }\n'
          'void r(R x) { }\nvoid both(F x) { }\n';
      for (final src in [
        '${one}void main() { A a; f(a); A b = A.create(); S s = b; s.id = s.v(); }',
        '${one}void main() { ref S list[3]; list[1] = A.create(); all(list); all(list[1..]); for (S s : list) s.id = 1; }',
        '${one}void main() { A list[3]; for (S s : list) f(s); }',
        '${one}type H { ref S one; ref S many[]; }\nvoid main() { H h = H.create(one: A.create()); h.many = S.createArray(2); }',
        '${one}S g(A a) { return a; }\nvoid main() { A a; S s = g(a); }',
        '${two}void main() { M m; r(m); both(m); }',
        '${two}void g(F x) { r(x); R y = x; y.read(); }\nvoid main() { }',
        '${two}void h(R x) { }\nvoid h(M x) { }\nvoid main() { M m; h(m); }',
        '${two}W k(F x) { return x; }\nvoid main() { M m; k(m).write(1); }',
        'interface Any { }\ntype A { u32 x; }\nvoid f(Any a) { }\nvoid main() { A a; f(a); }',
        'interface S { S next(); }\ntype A { ref S n; }\nS A.next() { return this.n; }\nvoid main() { S s = A.create(); }',
        '${one}u32 S.w() { return this.v() + this.id; }\nvoid main() { A a; f(a); S s = A.create(); u32 x = s.w(); }',
        '${two}u32 R.twice() { return this.read() * 2; }\nu32 g(F x) { return x.twice(); }\nvoid main() { }',
        'interface S { u32 a(); }\ninterface T { u32 a(); }\nvoid f(T x) { }\nvoid g(S x) { f(x); }\nvoid main() { }',
        'u32 interface = 3;\nvoid main() { interface = interface + 1; }',
      ]) {
        expect(checkErrorOf(src), isNull, reason: src);
      }
      for (final (src, msg) in [
        ('${one}void main() { B b; f(b); }',
            "'B' doesn't fit the interface 'S': it doesn't have the field 'u32 id', or the method 'u32 v()'"),
        ('${one}type C { u16 id; }\nbool C.v() { return true; }\nvoid main() { C c; f(c); }',
            "the field 'u32 id' (its 'id' has another type), or the method 'u32 v()' (its 'v' is 'bool v()')"),
        ('${one}void main() { f(5); }', "a 'S' is expected here, an interface, not the number 5"),
        ('${one}void main() { f("abc"); }', 'only values of user-defined types fit an interface'),
        ('${one}type C { S s; }\nvoid main() { }', "whose values are always references: write 'ref S s'"),
        ('${one}void main() { S s; }', "whose values are always references: write 'ref S s'"),
        ('${one}void main() { S s = S.create(); }', "'S' is an interface, which has no values of its own"),
        ('${one}void main() { u32 x = sizeof(S); }', 'an interface has no size'),
        ('${one}void main() { A a; S s = a; }', "cannot assign 'a', a 'A' stored on the stack, as a 'S'"),
        ('${one}S g() { A a; return a; }\nvoid main() { }', "cannot return 'a', a 'A' stored on the stack, as a 'S'"),
        ('${one}void main() { A a[3]; S s = a[1]; }', "cannot assign a 'A' stored inside another type or an array as a 'S'"),
        ('${one}A g;\nvoid main() { S s = g; }', "cannot assign 'g', a 'A' stored in place, as a 'S'"),
        ('${one}void main() { ref A a[3]; all(a); }', "an array of 'ref S' is expected here, not of 'A'"),
        ('${one}void g(S s) { A a = s; }\nvoid main() { }', "Cannot assign type 'S' to reference variable of type 'A'"),
        ('${one}void g(S s) { s.v(1); }\nvoid main() { }', "'S.v' takes 0 arguments, not 1"),
        ('${one}void g(S s) { s.w(); }\nvoid main() { }', "method 'w' of 'S' is not declared"),
        ('${one}void main() { ref S s; f(s); }', "'s' is empty here"),
        ('${one}void main() { S s = A.create(); s.destroy(); f(s); }', "'s' is empty here"),
        ('${one}u32 S.w();\nvoid main() { }', "'S' is an interface: a method without a body is in 'interface S { ... }'"),
        ('${one}u32 S.v() { return 1; }\nvoid main() { }', "'S.v' is a method that each type has for itself, so it can't have a body here"),
        ('${one}void S.id() { }\nvoid main() { }', "interface 'S' has a field 'id' already"),
        ('${one}void S.destroy() { }\nvoid main() { }', 'an interface has no destroy of its own'),
        ('interface S { u32 a(); u32 b(); }\ninterface T { u32 b(); u32 a(); }\nvoid f(T x) { }\nvoid g(S x) { f(x); }\nvoid main() { }',
            'which has the same methods, but in another order'),
        ('${two}void g(R x) { both(x); }\nvoid main() { }', "a 'F' is expected here; 'R' is another interface, which is not made of it"),
        ('${one}type G = fn(S) -> u32;\nvoid main() { G g = S.v; }', "'S.v' is another function for each type, so it has no address"),
        ('${one}asm void p(S s);\nvoid main() { }', "'p' is written in assembly, which can't take or return an interface"),
        ('${one}process p(@S a) { }\nvoid main() { }', 'a channel of S: a message carries values, never references'),
        ('interface S { u32 v() { return 1; } }\nvoid main() { }', 'a method of an interface has no body here'),
        ('interface S { pub u32 v(); }\nvoid main() { }', "leave out 'pub'"),
        ('interface S { static u32 v(); }\nvoid main() { }', "'static' can't be in an interface"),
        ('interface S { T; }\ninterface T { S; }\nvoid main() { }', "interface 'S' is made of itself"),
        ('type T { u32 x; }\ninterface S { T; }\nvoid main() { }', "'T' is not an interface, so 'S' can't be made of it"),
        ('interface S { u32 v(); }\ninterface T { S; bool v(); }\nvoid main() { }', "interface 'T' has 'v' twice, with other results"),
        ('interface S { u32 v; }\ninterface T { S; u32 v; }\nvoid main() { }', "interface 'T' has the field 'v' twice: 'S' has it too"),
        ('interface S { u32 v; u32 v(); }\nvoid main() { }', "has both a field and a method named 'v'"),
      ]) {
        expect(checkErrorOf(src), contains(msg), reason: src);
      }
    });
    test('what a method gives back, when that is the value it is called on', () {
      const p = 'type A { u32 x; ref A n; }\nA A.add(u32 v) { this.x += v; return this; }\n'
          'A A.twice(u32 v) { return this.add(v).add(v); }\nu32 get(A a) { return a.x; }\n';
      for (final src in [
        'void main() { A a; a.add(1).add(2); u32 x = a.add(1).x + get(a.twice(2)); }',
        'void main() { A a = A.create().add(1).twice(2); a.destroy(); }',
        'A A.three() { if (this.x > 3) return this.add(1); return this; }\nvoid main() { A a; a.three().add(1); }',
        'A A.some() { if (this.x > 3) return A.create(); return this.add(1); }\nvoid main() { }',
      ]) {
        expect(checkErrorOf('$p$src'), isNull, reason: src);
      }
      for (final (src, msg) in [
        ('void main() { A a = A.create(); A b = a.add(1); }', "cannot keep what 'A.add' gives: that is the value that it was called on, "
            "which has an owner already; use it at once, or use 'a'"),
        ('void main() { A a = A.create(); A b = A.create(); b.n = a.twice(1).add(2); }', "cannot keep what 'A.add' gives"),
        ('void main() { A a = A.create(); A b = A.create(n: a.add(1)); }', "cannot keep what 'A.add' gives"),
        ('void main() { A a = A.create(); a.add(1).destroy(); }', "cannot destroy what 'A.add' gives"),
        ('A f() { A a = A.create(); return a.twice(1); }\nvoid main() { }', "cannot return what 'A.twice' gives"),
      ]) {
        expect(checkErrorOf('$p$src'), contains(msg), reason: src);
      }
    });
    test('references are followed inside a switch', () {
      const p = 'type A { u32 x; ref A n; }\nvoid main() { u32 q = 1; ';
      for (final (src, msg) in [
        ('ref A a; switch (q) { case 1: a.x = 3; default: } }', "'a' is empty here"),
        ('A a = A.create(); switch (q) { case 1: a.destroy(); default: } a.x = 1; }', "'a' may be empty here"),
        ('A a = A.create(); switch (q) { case 1: A b = a; default: } a.x = 1; }', "'a' may have been moved to another variable"),
        ('A a = A.create(); switch (q) { case 1: a.destroy(); continue; case 2: a.x = 1; default: } }', "'a' may be empty here"),
      ]) {
        expect(checkErrorOf('$p$src'), contains(msg), reason: src);
      }
      expect(checkErrorOf('${p}A a = A.create(); switch (q) { case 1: a.destroy(); continue; case 2: case 3: a.x = 1; default: } }'),
          contains("'a' may be empty here"));
      expect(checkErrorOf('u32 f(u32 q) { switch (q) { case 1: case 2: return 1; case 3: default: return 2; } }\nvoid main() { }'), isNull);
      expect(checkErrorOf('u32 f(u32 q) { switch (q) { case 1: case 2: return 1; default: case 3: } }\nvoid main() { }'),
          contains("missing return at the end of 'f'"));
      for (final src in [
        'ref A a; switch (q) { case 1: a = A.create(); a.x = 3; default: } }',
        'A a = A.create(); switch (q) { case 1: a.destroy(); case 2: a.x = 1; default: a.x = 2; } }',
        'A a = A.create(); switch (q) { case 1: a.destroy(); return; default: } a.x = 1; }',
        'A a = A.create(); while (q < 9) { switch (q) { case 1: q = 3; default: q++; } a.x = q; } }',
      ]) {
        expect(checkErrorOf('$p$src'), isNull, reason: src);
      }
    });
    test('kinds: a switch on the type of a value or the kind of an error, and as()', () {
      const p = 'interface S { u32 id; }\ntype A { u32 id; ref S up; }\ntype B { u32 id; }\ntype C { u32 x; }\n'
          'type Box { ref S s; }\ninterface T { S; }\nvoid see(A a) { }\nerror K1 { u32 n; }\nerror K2;\n'
          'Err mk() { return K1.make(n: 1); }\nS give() { return A.create(); }\ntype U = A;\n';
      String one(String cases) => '${p}void f(S s) { switch (s.kind) { $cases default: } }\nvoid main() { }';
      String own(String cases) =>
          '${p}void f() { S s = A.create(); switch (s.kind) { $cases default: } }\nvoid main() { }';
      String box(String cases) => '${p}void f(Box b) { switch (b.s.kind) { $cases default: } }\nvoid main() { }';
      String err(String cases) => '${p}void f() { Err e = mk(); switch (e.kind) { $cases } }\nvoid main() { }';
      for (final src in [
        one('case A a: a.id++; see(a); case B: s.id = 1;'),
        one('case U u: u.id = 1;'),
        one('case A: case B: s.id = 1;'),
        one('case A a: switch (s.kind) { case A b: b.id = a.id; default: } switch (a.up.kind) { case B b: b.id++; default: }'),
        own('case A: A t = s.as(A); see(t);'),
        box('case A a: see(a); S up = a.up; a.up = B.create(); a.id++;'),
        err('case K1 k: u32 x = k.n; case K2: default: '),
        '${p}S f(S s) { switch (s.kind) { case A a: a.id = 2; return s; default: return give(); } }\nvoid main() { }',
        '${p}Err f() { Err e = mk(); switch (e.kind) { case K1 k: return k; default: return e; } }\nvoid main() { }',
        '${p}bool f(S s) { return s.kind == A && s.as(A).up.exists() || B != s.kind; }\nvoid main() { }',
        '${p}void f() { switch (give().kind) { case A: return; default: } switch (mk().kind) { case K1 k: u32 n = k.n; default: } }\nvoid main() { }',
        '${p}void f(Err l[]) { for (Err e : l) if (e.kind == K2) return; }\nvoid main() { Err l[3]; f(l); for (Err e : l) { if (e.failed()) return; } }',
      ]) {
        expect(checkErrorOf(src), isNull, reason: src);
      }
      for (final (src, msg) in [
        ('${p}void f(S s) { switch (s.kind) { case A: s.id = 1; } }\nvoid main() { }',
            "a switch on a kind needs a 'default': any type can fit 'S'"),
        (err('case K1: return;'), "needs a 'default': an Err can hold no error, or one of another kind"),
        (one('case C: s.id = 1;'), "'C' doesn't fit the interface 'S': it doesn't have the field 'u32 id', so a 'S' is never one"),
        (one('case T: s.id = 1;'), "'T' is an interface, and the kind of a value is its own type"),
        (one('case 5: s.id = 1;'), "a case here is a type, as in 'case Square:'"),
        (one('case nope: s.id = 1;'), "'nope' is not a type"),
        (one('case A: s.id = 1; case U: s.id = 2;'), "this switch has two cases for 'A'"),
        (one('case A: case B b: b.id = 1;'), "a case with a name has one type"),
        (one('case A a: case B: s.id = 1;'), "a case with a name has one type"),
        (one('case A: s.id = 1; continue; case B b: b.id = 1;'), "whose name 'b' has no value then"),
        (one('case A a: a = A.create();'), "'a' is the case's name for the value of 's', so it can't be given another value"),
        (own('case A a: a.destroy();'), "so it can't be destroyed"),
        (box('case A a: Box c = Box.create(s: a);'), "so it can't be kept; to take the value, use 'b.s.as(A)'"),
        ('${p}A f(S s) { switch (s.kind) { case A a: return a; default: return A.create(); } }\nvoid main() { }', "so it can't be returned"),
        (own('case A a: s.destroy();'), "'s' can't be destroyed in the case where 'a' is its value"),
        (own('case A a: s = B.create();'), "'s' can't be given another value in the case"),
        (own('case A a: S t = s;'), "'s' can't be moved in the case"),
        (own('case A a: A t = s.as(A);'), "'s' can't be moved in the case"),
        ('${p}void f() { switch (give().kind) { case A a: see(a); default: } }\nvoid main() { }', 'give this value a name first'),
        ('${p}void f(S s) { u32 k = s.kind; }\nvoid main() { }', 'the kind of a value is only compared with a type'),
        ('${p}void f(S s) { if (s.kind == 3) return; }\nvoid main() { }', "a kind is compared with a type, as in 'x.kind == Square'"),
        ('${p}void f(S s) { if (s.is(A)) return; }\nvoid main() { }', "use '.kind == A'"),
        ('${p}void f(S s) { u32 x = s.as(C).x; }\nvoid main() { }', "'C' doesn't fit the interface 'S'"),
        ('${p}ref S g;\nvoid f() { S s = g; A a = s.as(A); }\nvoid main() { }', "'s' may be empty here"),
        ('${p}void f() { S s = A.create(); A a = s.as(A); s.id = 1; }\nvoid main() { }', "'s' was moved to another variable"),
        ('${p}void f() { ref S s; switch (s.kind) { case A: default: } }\nvoid main() { }', "'s' is empty here"),
        ('${p}void f(A a) { switch (a.id) { case A b: default: } }\nvoid main() { }',
            'a name in a case is for a switch on the kind of a value of an interface or of an Err'),
        ('interface Z { u32 kind; }\nvoid main() { }', "a field can't be named 'kind'"),
        (err('case K1 k: k.n = 3; default: '), "the fields of an error can't be changed"),
        (err('case A: default: '), "'A' is not a kind of error"),
        (err('case Err: default: '), "'Err' is not a kind of error"),
      ]) {
        expect(checkErrorOf(src), contains(msg), reason: src);
      }
    });
    test("an array's or a string's .len and .capacity cannot be changed", () {
      for (final src in [
        'o.len = 1;', 'o.len += 1;', 'o.len++;', 'string s[8]; s.len = 0;',
        'u32 x[] = u32.createArray(4); x.len = 1;',
      ]) {
        expect(checkErrorOf('void f(u8 o[]) { $src }\nvoid main() { }'),
            contains("'.len' of an array or a string cannot be changed"), reason: src);
      }
      expect(checkErrorOf('void main() { string s[8]; s.capacity = 4; }'),
          contains("'.capacity' of an array or a string cannot be changed"));
    });
    test('A method of another type with the same name changes nothing', () {
      const types = 'type A { u32 n; }\nvoid A.put(string t) { this.n = t.len; }\n'
          'type B { u32 n; }\nvoid B.put(string t[]) { t[0] = 65; }\n'
          'type C { A a; }\nvoid C.pass(string t) { this.a.put(t); }\n';
      expect(checkErrorOf('${types}void main() { C c; c.pass("x"); A a; a.put("x"); }'), isNull);
      expect(checkErrorOf('${types}void main() { B b; b.put("x"); }'),
          contains("a string literal cannot be passed to 'B.put'"));
      expect(checkErrorOf('${types}type D { B b; }\nvoid D.pass(string t) { this.b.put(t); }\n'
          'void main() { D d; d.pass("x"); }'), contains("a string literal cannot be passed to 'D.pass'"));
    });
    test('A heap string copied into a string stored in place is not moved', () {
      const start = 'type P { string name[8]; string own[]; }\nstring g[8];\n';
      for (final to in ['g', 'l', 'p.name', 'out']) {
        final src = '${start}void f(string out[]) { P p; string l[8]; string a[] = "abc"; $to = a; a.destroy(); }\n'
            'void main() { string s[8]; f(s); }';
        expect(checkErrorOf(src), isNull, reason: to);
      }
      expect(checkErrorOf('${start}void main() { P p; string a[] = "abc"; p.own = a; a.destroy(); }'),
          contains("'a' was moved to another variable or field"));
    });
    test('Nonexistent method reference rejected', () {
      expect(checkErrorOf(calculator + '''void main() {
    CalcMethod op = Calculator.nonexistent;
}
'''),
          contains("Type 'Calculator' has no method 'nonexistent'"));
    });
  });
}
