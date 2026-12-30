// The LLVM generator: the IR it writes, and (when clang is installed) what
// the programs do when built and run on this computer.

import 'dart:io';

import 'package:action/action.dart';
import 'package:test/test.dart';

import 'support.dart';

/// LLVM IR for [source] (written to a temporary `main.act`), for [os] or
/// this computer's operating system.
String llvmOf(String source, {bool debugInfo = true, String? os}) {
  final dir = Directory.systemTemp.createTempSync('action_llvm_');
  try {
    final main = File('${dir.path}/main.act')..writeAsStringSync(source);
    return compileLlvm([main.path],
        options: CompileOptions(includeDirs: [dir.path], os: os), debugInfo: debugInfo);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// The error compiling [source] for LLVM gives, without the file name.
String? llvmErrorOf(String source) {
  try {
    llvmOf(source);
    return null;
  } on CompileError catch (e) {
    return e.message.replaceFirst(RegExp(r'^.*main\.act:'), '');
  }
}

final bool haveClang = () {
  try {
    return Process.runSync(Platform.environment['CLANG'] ?? 'clang', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

/// Builds [source] with clang and runs it: (exit status, stderr).
(int, String) run(String source) {
  final dir = Directory.systemTemp.createTempSync('action_llvm_run_');
  try {
    File('${dir.path}/p.ll').writeAsStringSync(llvmOf(source));
    final exe = '${dir.path}/${Platform.isWindows ? 'p.exe' : 'p'}';
    final cc = Process.runSync(Platform.environment['CLANG'] ?? 'clang',
        ['-w', '-g', '${dir.path}/p.ll', '-o', exe]);
    if (cc.exitCode != 0) throw StateError('clang failed: ${cc.stderr}');
    final r = Process.runSync(exe, []);
    return (r.exitCode, r.stderr as String);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// Runs [body] as main's body: it must not reach trap(15).
void expectPasses(String body, {String decls = ''}) {
  if (!haveClang) return;
  final (code, err) = run('$decls\nvoid main() {\n$body\n    trap(0);\n}\n');
  expect(code, 0, reason: err);
}

void main() {
  group('IR', () {
    test('Action functions are prefixed, main and C functions are not', () {
      final ir = llvmOf('extern s32 puts(string s);\n'
          'u32 twice(u32 a) { return a + a; }\n'
          'void main() { u32 v = twice(2); puts("hi"); }\n');
      expect(ir, contains('define i32 @main()'));
      expect(ir, contains('define internal i32 @"act.twice"(i32 %a.a)'));
      expect(ir, contains('declare i32 @puts(ptr)'));
      expect(ir, contains('call i32 @puts('));
    });

    test('a variadic C function is called with its full type', () {
      final ir = llvmOf('extern s32 printf(string f, ...);\nvoid main() { u8 b = 2; printf("%d", b); }\n');
      expect(ir, contains('declare i32 @printf(ptr, ...)'));
      expect(ir, contains('call i32 (ptr, ...) @printf(ptr @.str.0, i32 '));
    });

    test('fixed addresses are volatile', () {
      final ir = llvmOf('u32 R @ 0x1000;\nvoid main() { R = 1; u32 v = R; }\n');
      expect(ir, contains('store volatile i32 1'));
      expect(ir, contains('load volatile i32'));
    });

    test('debug information can be left out', () {
      expect(llvmOf('void main() { }\n'), contains('!llvm.dbg.cu'));
      expect(llvmOf('void main() { }\n', debugInfo: false), isNot(contains('!dbg')));
    });

    test("types have Action's names in the debug information", () {
      final ir = llvmOf('enum Mode : u8 { IDLE, STOP = 7 }\nerror Lost { u32 at; }\n'
          'Err f(u32 a[], Mode m, u8 g[][]) { return Lost.make(at: a.len + g.len); }\n'
          'void main() { u32 h[] = u32.createArray(2); u8 g[2][3]; Err e = f(h, STOP, g); h.destroy(); }\n');
      for (final t in [
        'DW_TAG_typedef, name: "u32"', 'DW_TAG_typedef, name: "u32[]"', 'DW_TAG_typedef, name: "open array"',
        'DW_TAG_enumeration_type, name: "Mode"', '!DIEnumerator(name: "STOP", value: 7, isUnsigned: true)',
        'DW_TAG_structure_type, name: "u8[][]"', 'DW_TAG_structure_type, name: "Lost"',
        '!DILocalVariable(name: "a.len", ', '!DILocalVariable(name: "g.len1", ',
      ]) {
        expect(ir, contains(t));
      }
      expect(ir, isNot(contains('DIGlobalVariable(name: "__')));
    });

    test('on Windows, run-time messages go to fprintf(stderr), not dprintf', () {
      const src = 'u32 a[4];\nvoid main() { u32 i = 5; a[i] = 1; }\n';
      final win = llvmOf(src, os: 'windows');
      expect(win, contains('declare ptr @__acrt_iob_func(i32)'));
      expect(win, contains('declare i32 @fprintf(ptr, ptr, ...)'));
      expect(win, contains('%err = call ptr @__acrt_iob_func(i32 2)'));
      expect(win, contains('call i32 (ptr, ptr, ...) @fprintf(ptr %err, ptr '));
      expect(win, isNot(contains('dprintf')));
      for (final os in ['macos', 'linux']) {
        final ir = llvmOf(src, os: os);
        expect(ir, contains('declare i32 @dprintf(i32, ptr, ...)'));
        expect(ir, contains('call i32 (i32, ptr, ...) @dprintf(i32 2, ptr '));
        expect(ir, isNot(contains('__acrt_iob_func')));
      }
    });

    test('a Windows build takes the files built for windows', () {
      final dir = Directory.systemTemp.createTempSync('action_build_');
      try {
        File('${dir.path}/k_windows.act').writeAsStringSync('//act:build windows\nconst u32 K = 7;\n');
        File('${dir.path}/k_other.act').writeAsStringSync('//act:build !windows\nconst u32 K = 3;\n');
        final main = File('${dir.path}/main.act')..writeAsStringSync(
            'import "k_windows.act";\nimport "k_other.act";\nu32 g = K;\nvoid main() { }\n');
        expect(compileLlvm([main.path], options: const CompileOptions(os: 'windows')), contains('i32 7'));
        expect(compileLlvm([main.path], options: const CompileOptions(os: 'linux')), contains('i32 3'));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('references are 8 bytes', () {
      expect(llvmErrorOf('type N { u32 v; ref N next; };\nverify(sizeof(N) == 16, "x");\nvoid main() { }'),
          isNull);
    });
  });

  group('errors for LLVM', () {
    test('Particle hardware and assembly', () {
      expect(llvmErrorOf('void main() { asm("NOP"); }'), contains('inline assembly is Particle assembly'));
      expect(llvmErrorOf('void main() { u32 v = readFifo(0); }'), contains('FIFOs are Particle hardware'));
      expect(llvmErrorOf('trap(3) h() { }\nvoid main() { }'), contains('trap handlers are Particle hardware'));
      expect(llvmErrorOf('asm u32 f();\nvoid main() { }'), contains("declare a C function with 'extern' instead"));
    });

    test('C functions', () {
      expect(llvmErrorOf('extern void g(u32 a[]);\nvoid main() { }'),
          contains("parameter 'a' is an open array, which a C function cannot take"));
      expect(llvmErrorOf('u32 f(u32 a, ...);\nvoid main() { }'),
          contains("only a C function declared 'extern' can take '...'"));
    });

    test('extern needs the LLVM compiler', () {
      String? err;
      try {
        compileSource('extern s32 puts(string s);\nvoid main() { }');
      } on CompileError catch (e) {
        err = e.message;
      }
      expect(err, contains("C functions need the LLVM compiler (action_llvm)"));
    });
  });

  group('running', () {
    test('division follows RISC-V', () {
      expectPasses('''
    u32 a = 7;
    u32 z = 0;
    if (a / z != 0xFFFFFFFF) trap(15);
    if (a % z != 7) trap(15);
    s32 m = -2147483647 - 1;
    s32 n = -1;
    if (m / n != m) trap(15);
    if (m % n != 0) trap(15);
    s32 q = -7;
    if (q / 2 != -3) trap(15);
    if (q % 2 != -1) trap(15);''');
    });

    test('shift counts are masked to 5 bits (6 for 64-bit values)', () {
      expectPasses('''
    u32 one = 1;
    u32 c = 33;
    if (one << c != 2) trap(15);
    u64 w = 1;
    u32 c65 = 65;
    if (w << c65 != 2) trap(15);
    s32 neg = -16;
    u32 two = 2;
    if (neg >> two != -4) trap(15);''');
    });

    test('64-bit values: the widest operand decides, signed if either is', () {
      expectPasses('''
    u32 a = 0xFFFFFFFF;
    u64 b = 1;
    if (a + b != 0x100000000) trap(15);
    s32 s = -1;
    s64 w = s;
    if (w != -1) trap(15);
    u64 big = 0x123456789;
    u32 low = big;
    if (low != 0x23456789) trap(15);''');
    });

    test('a failed check prints where and exits with 15', () {
      if (!haveClang) return;
      final (code, err) = run('void main() {\n    u32 a[3];\n    u32 i = 3;\n    a[i] = 1;\n}\n');
      expect(code, 15);
      expect(err, contains("action: index 3 is out of range for 'a' (length 3) at main.act:4:"));
    });

    test('a 64-bit index is checked with all its bits', () {
      if (!haveClang) return;
      final (code, err) = run('void main() {\n    u32 a[3];\n    u64 i = 0x100000001;\n    a[i] = 1;\n}\n');
      expect(code, 15);
      expect(err, contains("is out of range for 'a' (length 3) at main.act:4:"));
    });

    test('a 64-bit value as a bool counts all its bits', () {
      if (!haveClang) return;
      expect(run('bool any(u64 v) { return v; }\nvoid main() { if (!any(0x100000000)) trap(3); trap(4); }').$1, 4);
    });

    test('trap(N) exits with N, main returns its result', () {
      if (!haveClang) return;
      expect(run('void main() { trap(9); }').$1, 9);
      expect(run('u32 main() { return 4; }').$1, 4);
    });
  });

  group('strings and arrays of references', () {
    test('string buffers copy, and stop at their capacity', () {
      expectPasses('''
    string names[3][8];
    names[0] = "alpha";
    if (names[0].len != 5) trap(15);
    string longer[16] = "abcdefghijk";
    names[1] = longer;
    if (names[1].len != 7) trap(15);
    if (names.len != 3) trap(15);''');
    });

    test('arrays of references', () {
      expectPasses('''
    ref Node ns[3];
    if (ns[1].exists()) trap(15);
    ns[1] = Node.create();
    ns[1].v = 4;
    if (ns[1].v != 4) trap(15);
    ns[1].destroy();
    if (ns[1].exists()) trap(15);
    ref string w[2];
    w[0] = "abc";
    if (w[0].len != 3) trap(15);
    if (w[0][1] != 98) trap(15);''', decls: 'type Node { u32 v; };');
    });

    test('a null element is a run-time error', () {
      if (!haveClang) return;
      final (code, err) = run('type Node { u32 v; };\nvoid main() {\n    ref Node ns[2];\n    ns[0].v = 1;\n}\n');
      expect(code, 15);
      expect(err, contains("action: null reference in an element of 'ns' at main.act:4:"));
    });
  });

  group('heap arrays of references', () {
    test('grow with null references, and own their strings', () {
      expectPasses('''
    ref Node xs[] = Node.createArray(2);
    xs[1] = Node.create();
    xs.resize(4);
    if (xs.len != 4 || xs[3].exists() || !xs[1].exists()) trap(15);
    xs[1].destroy();
    xs.destroyArray();
    ref string ws[] = string.createArray(2);
    string buf[8] = "abc";
    ws[0] = buf;
    buf[0] = 88;
    if (ws[0][0] != 97 || ws[0].capacity != 4) trap(15);
    ws[0].destroy();
    ws.destroyArray();''', decls: 'type Node { u32 v; };');
    });
  });

  group('block scopes', () {
    test('inner blocks have their own variables, cleared when declared', () {
      expectPasses('''
    u32 x = 1;
    { u8 x = 7; x += 1; if (x != 8) trap(15); }
    if (x != 1) trap(15);
    u32 s = 0;
    for (u32 i : 0..3) { u32 t; t += 1; s += t; }
    if (s != 3) trap(15);''');
    });
  });

  group('references', () {
    test('sameAs, unset and ref declarations', () {
      expectPasses('''
    ref Node a;
    if (a.exists()) trap(15);
    Node b = Node.create();
    a = b;
    ref Node c;
    c = Node.create();
    if (a.sameAs(c) || !a.sameAs(a)) trap(15);
    c.destroy();
    a.destroy();
    a.unset();''', decls: 'type Node { u32 v; };');
    });
  });

  group('floating point', () {
    test('f32 and f64 arithmetic, conversions and constants', () {
      expectPasses('''
    f64 a = 1.0 / 4.0;
    f32 b = 0.5;
    f32 c = b * 3;
    if (a != 0.25 || c != 1.5 || -c >= 0.0) trap(15);
    if (s32(-2.9) != -2 || f64(u32(7)) != 7.0 || u8(c) != 1) trap(15);
    if (HALF * 4.0 != 2.0) trap(15);
    f32 xs[2] = {1.25, 2.5};
    if (xs[0] + xs[1] != 3.75) trap(15);''', decls: 'const f64 HALF = 0.5;');
    });

    test('mixing and misuse are errors', () {
      expect(llvmErrorOf('void main() { f32 a = 1.5; u32 b = 2; f32 c = a + b; }'),
          contains('an f32 value and a u32 value do not mix'));
      expect(llvmErrorOf('void main() { f32 a = 1.5; f64 b = 2.0; f64 c = a + b; }'),
          contains('f32 and f64 values do not mix'));
      expect(llvmErrorOf('void main() { f64 a = 1.5; f64 b = a % 2.0; }'),
          contains("'%' is for integers, not f64 values"));
      expect(llvmErrorOf('void main() { f64 a = 1.5; if (a) { } }'),
          contains('a condition is an integer or bool'));
      expect(llvmErrorOf('void main() { u32 x = 1.5; }'), contains('1.5 is not an integer'));
    });
  });

  group('lambdas', () {
    test('called through variables, arrays and arguments', () {
      expectPasses('''
    BinOp add = fn(u32 a, u32 b) -> u32 { return a + b; };
    BinOp ops[2] = {add, fn(u32 a, u32 b) -> u32 { return a * b; }};
    BinOp pw = fn p(u32 b, u32 e) -> u32 { if (e == 0) return 1; return b * p(b, e - 1); };
    if (add(2, 3) != 5 || ops[1](4, 5) != 20 || pw(2, 10) != 1024) trap(15);''',
          decls: 'type BinOp = fn(u32, u32) -> u32;');
    });
  });
}
