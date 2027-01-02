// Code generation checks for the changes made in the port. Behaviour is
// tested end to end by the apps/act/test/test_*.act programs; these tests pin
// the generated instructions and the compile-time errors.

import 'dart:io';

import 'package:action/action.dart';
import 'package:action/src/particleman_abi.dart' show PmProgramZeroPageBase;
import 'package:test/test.dart';

import 'support.dart';

String wrapMain(String body) => 'void main() {\n$body\n}\n';

void main() {
  group('arithmetic', () {
    test('signed operands use signed instructions', () {
      final asm = compileSource(wrapMain('''
        s32 a = -7;
        s32 b = 2;
        s32 q = a / b;
        s32 r = a % b;
        s32 s = a >> 1;
        s32 d = (a - b) / 2;
        a /= b;
        a >>= 1;
      '''));
      final ops = mnemonics(asm);
      expect(ops.where((o) => o == 'SDIV').length, 3);
      expect(ops, contains('SMOD'));
      expect(ops.where((o) => o == 'ASHIFTR').length, 2);
      expect(ops, isNot(contains('DIV')));
      expect(ops, isNot(contains('SHIFTR')));
    });

    test('unsigned operands keep unsigned instructions', () {
      final ops = mnemonics(compileSource(wrapMain('''
        u32 a = 7;
        u32 q = a / 2;
        u32 r = a % 2;
        u32 s = a >> 1;
      ''')));
      expect(ops, containsAll(['DIV', 'MOD', 'SHIFTR']));
      expect(ops, isNot(contains('SDIV')));
    });

    test('a for loop over a signed variable compares signed', () {
      expect(mnemonics(compileSource(wrapMain('for (s32 i : -3..3) { }'))), contains('SSLT'));
      expect(mnemonics(compileSource(wrapMain('for (u32 i : 0..3) { }'))),
          isNot(contains('SSLT')));
    });

    test('multiplication is MULL; MUL is not a Particle mnemonic', () {
      final asm = compileSource('''
        type Big { u32 a; u32 b; u32 c; };
        void main() {
          u32 n = 3;
          Big xs[] = Big.createArray(n);
          u32 m = n * n;
          xs.destroyArray();
        }
      ''');
      expect(mnemonics(asm), isNot(contains('MUL')));
      expect(mnemonics(asm), contains('MULL'));
    });
  });

  group('switch and continue', () {
    const src = '''
      u32 f(u32 v) {
        u32 x = 0;
        switch (v) {
          case 1:
            x = 1;
            continue;
          case 2:
            x += 2;
          default:
            x = 9;
        }
        return x;
      }
      void main() { }
    ''';

    test('each case ends with an implicit break', () {
      final body = functionBody(compileSource(src), 'f');
      expect('Implicit break at end of case'.allMatches(body).length, 2);
    });

    test('continue in a case falls through to the next case', () {
      expect(functionBody(compileSource(src), 'f'),
          contains('Continue: fall through to next case'));
    });

    test('continue in loops goes to the next iteration', () {
      final asm = compileSource(wrapMain('''
        u32 i = 0;
        while (i < 3) { i += 1; if (i == 1) { continue; } i += 2; }
        for (u32 j : 0..3) { if (j == 1) { continue; } i += j; }
      '''));
      // A while loop's test is below its body (Road to fast Action, step 3):
      // continue goes to it; a for loop's continue goes to its step. (A
      // continue that ends the body is a jump to the next line: the
      // peephole pass of step 7 takes it out.)
      expect(asm, matches(r'JUMP    \._while_test_\d+ +; Continue: next loop iteration'));
      expect(asm, matches(r'JUMP    \._for_step_\d+ +; Continue: next loop iteration'));
      // Without the optimisations, as before
      final plain = compileSource(wrapMain('''
        u32 i = 0;
        while (i < 3) { i += 1; continue; }
      '''), optimize: false);
      expect(plain, contains('JUMP    ._while_start'));
    });

    test('continue outside a loop or switch is an error', () {
      expect(compileErrorOf(wrapMain('continue;')), contains("'continue' outside"));
    });
  });

  group('calls', () {
    test('arguments past the fourth go on the stack', () {
      final asm = compileSource('''
        u32 six(u32 a, u32 b, u32 c, u32 d, u32 e, u32 f) { u32 s = e + f; return s; }
        void main() { u32 r = six(1, 2, 3, 4, 5, 6); }
      ''');
      expect(asm, contains('Reserve 8 bytes for stack arguments'));
      expect(asm, contains('Stack argument slot 5'));
      expect(asm, contains('Stack argument slot 6'));
      expect(asm, contains('Release stack arguments'));
      // The callee keeps R1..R4 and reads e and f from the caller's area
      expect('Spill param'.allMatches(functionBody(asm, 'six')).length, 4);
    });

    test('simple arguments still load straight into registers', () {
      final asm = compileSource('''
        u32 add(u32 a, u32 b) { return a + b; }
        void main() { u32 x = 1; u32 r = add(x, 2); }
      ''');
      expect(asm, isNot(contains('Hold argument slot')));
    });

    test('computed arguments are held until all are evaluated', () {
      final asm = compileSource('''
        u32 add(u32 a, u32 b) { return a + b; }
        void main() { u32 x = 1; u32 r = add(x + 1, add(x, 2)); }
      ''');
      expect(asm, contains('Hold argument slot 1'));
      expect(asm, contains('POP32   R1               ; Argument slot 1'));
    });
  });

  group('R14 and LOAD macros', () {
    test('field offsets of 16 or more keep a base address held in R14', () {
      final asm = compileSource('''
        type Big { u32 pad[5]; u32 a; };
        void main() { Big b; b.a += 1; }
      ''');
      expect(asm, contains('PUSH32  R14              ; Keep R14 across LOAD macro'));
    });

    test('small offsets need no save', () {
      final asm = compileSource('''
        type P { u32 x; u32 y; };
        void main() { P p; p.y += 1; }
      ''');
      expect(asm, isNot(contains('Keep R14')));
    });
  });

  group('tasks', () {
    const kernel = {
      'lib/protokernel.act': '''
        const u16 PK_WAITING = 0;
        const u16 PK_YIELDED = 1;
        const u16 PK_EXITED  = 2;
        const u16 PK_ENDED   = 3;
        type pt { u16 lc; };
        u16 yield(type pt p);
        u16 waitUntil(type pt p, u32 cond);
        u16 pkExit(type pt p);
      '''
    };

    String? taskError(String src) {
      try {
        compileSource('import "lib/protokernel.act";\n$src', extraFiles: kernel);
        return null;
      } on Object catch (e) {
        return e.toString();
      }
    }

    test('pauses are generated in place and numbered automatically', () {
      final asm = compileSource('''
        import "lib/protokernel.act";
        task worker(pt p) {
          yield(p);
          waitUntil(p, 1);
          pkExit(p);
        }
        void main() { }
      ''', extraFiles: kernel);
      expect(asm, isNot(contains('RCALL   _yield')));
      expect(asm, isNot(contains('RCALL   _pk_exit')));
      expect(asm, contains('._step_worker_1:'));
      expect(asm, contains('._step_worker_2:'));
      expect(asm, contains('Exit coroutine'));
      expect(asm, contains('._task_end_worker:'));
    });

    test('resume points inside while and switch bodies are dispatched', () {
      final asm = compileSource('''
        import "lib/protokernel.act";
        task worker(pt p) {
          while (1) { yield(p); }
          switch (p.lc) { case 0: yield(p); }
        }
        void main() { }
      ''', extraFiles: kernel);
      expect(asm, contains('Wide branch to step 1'));
      expect(asm, contains('Wide branch to step 2'));
    });

    test('a task returns its status and can be a function value', () {
      expect(taskError('''
        type Job = fn(pt, u32) -> u16;
        task run(pt p, u32 n) { yield(p); }
        void main() { pt t; u16 s = run(t, 2); Job j = run; s = j(t, 3); }
      '''), isNull);
    });

    test('x.as(T) stops the program when the value has another type', () {
      final asm = compileSource('interface S { u32 id; }\ntype A { u32 id; }\n'
          'u32 f(S s) { return s.as(A).id; }\nvoid main() { A a; f(a); }');
      expect(asm, contains('x.as(...): the value has another type'));
    });

    test('a task can use interfaces, and a value of one is kept in its state', () {
      const one = 'interface S { u32 v(); }\ntype A { u32 x; }\nu32 A.v() { return this.x; }\n'
          'type Work { pt; ref S from; u32 sum; }\n';
      expect(taskError('${one}task run(Work w) { while (w.sum < 9) { w.sum += w.from.v(); yield(w); } }\n'
          'void main() { Work w = Work.create(from: A.create(x: 2)); run(w); }'), isNull);
      expect(taskError('${one}task run(Work w, S s) { w.sum += s.v(); yield(w); w.sum += s.v(); }\n'
          'void main() { Work w; A a; run(w, a); }'), isNull);
      expect(taskError('${one}task run(Work w) { switch (w.from.kind) { case A a: w.sum = a.x; yield(w); default: } }\n'
          'void main() { }'), isNull);
      expect(taskError('${one}task run(Work w) { switch (w.from.kind) { case A a: yield(w); w.sum = a.x; default: } }\n'
          'void main() { }'), contains("'a' is read after a pause"));
    });

    test('task rules', () {
      expect(taskError('u16 f(pt t) { yield(t); }\nvoid main() { }'),
          contains("can only be used in a task function"));
      expect(taskError('task f() { }\nvoid main() { }'),
          contains('needs its state as the first parameter'));
      expect(taskError('type S { u32 a; u16 lc; };\ntask f(S s) { yield(s); }\nvoid main() { }'),
          contains('first field is a u16'));
      expect(taskError('type S { u16 lc; };\ntask f(S s, S o) { yield(o); }\nvoid main() { }'),
          contains("must name the task's state 's'"));
      expect(taskError('task f(pt t) { return 3; }\nvoid main() { }'),
          contains('cannot return a value'));
      expect(taskError('task f(pt t) { yield(t, 1); }\nvoid main() { }'),
          contains("'yield' takes 1 argument"));
      expect(taskError('task f(pt t) { u16 r = yield(t); }\nvoid main() { }'),
          contains('use it as a statement'));
    });

    test('locals do not survive a pause', () {
      expect(taskError('task f(pt t) { for (u32 i : 0..3) { yield(t); } }\nvoid main() { }'),
          contains("the 'for' loop over 'i' pauses"));
      expect(taskError('task f(pt t, u32 a[]) { for (u32 x : a) { yield(t); } }\nvoid main() { }'),
          contains("the 'for' loop over 'x' pauses"));
      expect(taskError('task f(pt t) { u32 x = 5; yield(t); u32 y = x; }\nvoid main() { }'),
          contains("'x' is read after a pause"));
      expect(taskError('u32 g = 0;\ntask f(pt t) { u32 x; if (g == 1) { x = 1; } yield(t); g = x; }\nvoid main() { }'),
          contains("'x' is read after a pause"));
      expect(taskError('task f(pt t) { u32 n = 3; waitUntil(t, n == 3); }\nvoid main() { }'),
          contains("'n' is read after a pause"));
      // Set again after the pause, or never set: fine
      expect(taskError('task f(pt t) { u32 x = 5; yield(t); x = 6; u32 y = x; }\nvoid main() { }'),
          isNull);
      expect(taskError('u32 g = 0;\ntask f(pt t) { u32 x; yield(t); g = x; }\nvoid main() { }'),
          isNull);
    });

    test('without the prototypes, yield is an ordinary call', () {
      final asm = compileSource('''
        u16 yield(u32 a, u32 b) { return a; }
        void main() { yield(1, 2); }
      ''', optimize: false); // Small, so inlined at -O1 (step 6)
      expect(asm, contains('RCALL   _yield'));
    });
  });

  group('tryReadFifo', () {
    test('reads into the variable through FIFO.TRYR with a register channel', () {
      final asm = compileSource(wrapMain('''
        u32 x = 0;
        u32 got = tryReadFifo(2, x);
      '''));
      expect(asm, contains('FIFO.TRYR R1, R2'));
      expect(asm, contains('tryReadFifo status'));
    });

    test('channels may be consts but must be constant', () {
      expect(compileErrorOf('const u32 C = 1;\n${wrapMain('u32 v = readFifo(C);')}'), isNull);
      expect(compileErrorOf(wrapMain('u32 c = 1; u32 v = readFifo(c);')),
          contains('must be a constant'));
    });
  });

  group('records', () {
    test('assigning to a record stored on the stack is an error', () {
      expect(
          compileErrorOf('''
            type P { u32 x; };
            void main() { P a; P b; a = b; }
          '''),
          contains('stored on the stack'));
    });

    test('a record from create() is a reference', () {
      expect(
          compileErrorOf('''
            type P { u32 x; };
            void main() { P a = P.create(); a.x = 1; a.destroy(); }
          '''),
          isNull);
    });

    test('a fixed array cannot take createArray', () {
      expect(compileErrorOf(wrapMain('u32 a[4] = u32.createArray(4);')),
          contains('fixed-size array'));
    });

    test('a dynamic array of records is fine', () {
      expect(
          compileErrorOf('''
            type P { u32 x; };
            void main() { P ps[] = P.createArray(2); ps[1].x = 3; ps.destroyArray(); }
          '''),
          isNull);
    });
  });

  group('names and constants', () {
    test('an undefined identifier is an error', () {
      expect(compileErrorOf(wrapMain('u32 a = nope + 1;')),
          contains("undefined identifier 'nope'"));
      expect(compileErrorOf(wrapMain('nope = 1;')), contains("undefined identifier 'nope'"));
    });

    test('-D defines a const, NAME alone is 1, and overrides the source', () {
      final asm = compileSource('''
        const u32 SIZE = 2;
        u32 g[SIZE];
        void main() { u32 f = FLAG; }
      ''', defines: ['SIZE=0x10', 'FLAG']);
      final data = asm.substring(asm.indexOf('\n_g:'));
      expect(RegExp(r'^\s+\.word +0$', multiLine: true).allMatches(data).length, 16);
      expect(asm, contains('LD      R1, 1'));
    });

    test('a const is usable as an array size and @ address', () {
      expect(compileErrorOf('''
        const u32 N = 3;
        const u32 BASE = 0x8000;
        u32 buf[N + 1];
        u32 reg @ BASE + 4;
        void main() { u32 local[N]; }
      '''), isNull);
    });

    test('a global initializer must be constant', () {
      expect(compileErrorOf('u32 a = 1; u32 b = a + 1; void main() { }'),
          contains('must be a constant expression'));
      expect(compileErrorOf('const u32 K = 4; u32 b = K * 2; void main() { }'), isNull);
    });
  });

  group('strings', () {
    test('string elements are bytes', () {
      final asm = compileSource(wrapMain('''
        string s[8] = "hi";
        u8 c = s[1];
        s[0] = 'H';
      '''));
      final elemLoads = RegExp(r'LD8 +R1, \(R14\)').allMatches(asm).length;
      expect(elemLoads, greaterThan(0));
      expect(asm, contains('ST8      (R14), R1'));
    });
  });

  group('record layout', () {
    test('fields are aligned to their size and records padded', () {
      final asm = compileSource('''
        type Mixed { u8 b; u16 w; u32 g; };
        type Task { u16 lc; u32 count; };
        type Tail { u32 a; u8 b; };
        void main() {
          Mixed m;
          m.w = 1;
          m.g = 2;
          Task t;
          t.count = 3;
          u32 s = sizeof(Tail);
          u32 sm = sizeof(Mixed);
        }
      ''');
      expect(asm, contains("Offset 2 for field 'w'"));
      expect(asm, contains("Offset 4 for field 'g'"));
      expect(asm, contains("Offset 4 for field 'count'"));
      // sizeof(Tail) is 5 bytes of fields padded to 8; sizeof(Mixed) is 8
      expect(RegExp(r'LD      R1, 8 ').allMatches(asm).length, 2);
    });

    test('a nested record is aligned to its own alignment', () {
      final asm = compileSource('''
        type In { u32 a; };
        type Out { u8 head[17]; In inner; };
        void main() { Out o; o.inner.a = 1; u32 s = sizeof(Out); }
      ''');
      expect(asm, contains("Offset 20 for field 'inner'"));
      expect(asm, contains('(24)'));
    });

    test('a global array of records reserves the whole records', () {
      final asm = compileSource('''
        type Big { u32 a; u32 b; u32 c; };
        Big g[3];
        void main() { g[2].c = 1; }
      ''');
      final data = asm.substring(asm.indexOf('\n_g:'));
      final words = RegExp(r'^\s+\.word +0$', multiLine: true).allMatches(data).length;
      expect(words, 9);
    });
  });

  group('trap vectors', () {
    test('every vector is emitted, with the same shape', () {
      final asm = compileSource('void main() { }');
      expect(asm, contains('_vector_reset:'));
      expect(asm, contains('_vector_mbox:'));
      for (var v = 2; v < 16; v++) {
        expect(asm, contains('_vector_$v:'));
      }
      expect('FAST_ENTER_TRAP'.allMatches(asm).length, 15);
      expect('FAST_EXIT_TRAP'.allMatches(asm).length, 15);
    });

    test('a trap(N) handler is called from vector N', () {
      final asm = compileSource('''
        const u32 SERIAL = 3;
        u32 hits = 0;
        trap(SERIAL) on_serial() { hits += 1; }
        trap(15) on_fault() { hits = 99; }
        void main() { trap(3); }
      ''');
      final v3 = asm.substring(asm.indexOf('_vector_3:'), asm.indexOf('_vector_4:'));
      expect(v3, contains('LOAD_R14_32 _on_serial'));
      expect(v3, contains('JMP     R14, R0'));
      expect(v3, isNot(contains('FAST_EXIT_TRAP')));
      final v15 = asm.substring(asm.indexOf('_vector_15:'));
      expect(v15.substring(0, v15.indexOf('.align')), contains('LOAD_R14_32 _on_fault'));
      final v4 = asm.substring(asm.indexOf('_vector_4:'), asm.indexOf('_vector_5:'));
      expect(v4, isNot(contains('LOAD_R14_32')));
      expect(v4, contains('FAST_EXIT_TRAP'));
      // The handler returns from the trap itself, and keeps no return address
      final h = functionBody(asm, 'on_serial');
      expect(h, contains('FAST_EXIT_TRAP'));
      expect(h, isNot(contains('PUSH32  R14')));
      expect(h, isNot(contains('RRET')));
    });

    test('every vector fits in 8 halfwords, aligned with TRAP_STRIDE_BYTES', () {
      final asm = compileSource('''
        trap(5) h() { }
        void main() { }
      ''');
      int halfwords(String vector) {
        final start = asm.indexOf('$vector:') + vector.length + 1;
        final body = asm.substring(start, asm.indexOf('.align', start));
        var n = 0;
        for (final line in body.split('\n')) {
          final op = line.trim().split(RegExp(r'\s+')).first;
          n += switch (op) {
            '' => 0,
            'LOAD_R14_32' => 4, // LDI + 2 PUSH8
            'FAST_EXIT_TRAP' => 2, // XCHGMOST + JMP
            _ => 1,
          };
        }
        return n;
      }
      expect(halfwords('_vector_reset') <= 8, isTrue, reason: '_vector_reset');
      expect(halfwords('_vector_5') <= 8, isTrue, reason: '_vector_5');
      expect(halfwords('_vector_6') <= 8, isTrue, reason: '_vector_6');
      expect(asm, isNot(contains('.align  64')));
      expect('.align  TRAP_STRIDE_BYTES'.allMatches(asm).length, 16);
    });
  });

  group('startup code', () {
    test('the reset vector jumps to _start, which sets SP and jumps to main', () {
      final asm = compileSource('void main() { }');
      final reset = asm.substring(asm.indexOf('_vector_reset:'), asm.indexOf('_vector_mbox:'));
      expect(reset, contains('LOAD_R14_32 _start'));
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('JUMP    _main'));
      expect(start, contains('LOAD24  R15, 0x010000'));
      // main no longer sets the stack pointer itself
      expect(functionBody(asm, 'main'), isNot(contains('LD      R15, R14')));
    });

    test('--stack-top sets the starting stack pointer', () {
      final asm = compileSource('void main() { }', stackTop: 0x2000);
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('JUMP    _main'));
      expect(start, contains('LOAD16  R15, 0x2000'));
      expect(start, contains('0x00002000 (--stack-top)'));
    });
  });

  group('fast globals', () {
    test('are placed in the zero page from 0x0004, and their addresses load in one instruction', () {
      final asm = compileSource('''
        fast u32 ticks;
        fast u8 flag = 3;
        type Op = fn(u32) -> u32;
        u32 dbl(u32 x) { return x * 2; }
        fast Op op = dbl;
        u32 slow;
        void main() { ticks = 1; flag = 2; slow = ticks; }
      ''');
      final main = functionBody(asm, 'main');
      expect(main, contains("LD      R14, 4"));
      expect(main, contains("LD      R14, 8"));
      expect(main, contains('LOAD32  R14, _slow'));
      expect(asm, isNot(contains('_ticks:')));
      expect(asm, contains('_slow:'));
      // _start stores the starting values that are not zero
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('JUMP    _main'));
      expect(start, contains("LD8     (R14), R1"));
      expect(start, contains("LOAD32  R1, _dbl"));
      expect(start, contains("LD      R14, 12"));
    });

    test('a global at a fixed address below 0x100 also loads in one instruction', () {
      final asm = compileSource('u32 hot @ 0x40;\nvoid main() { hot = 1; }');
      expect(functionBody(asm, 'main'), contains('LD      R14, 64'));
    });

    test('only single values can be fast, and only globals', () {
      expect(compileErrorOf('fast u32 a[4];\nvoid main() { }'),
          contains("'a' is an array; 'fast' applies only to single values"));
      expect(compileErrorOf('fast string s[8];\nvoid main() { }'), contains("'s' is an array"));
      expect(compileErrorOf('type P { u32 x; }\nfast P p;\nvoid main() { }'),
          contains("'p' is a 'P' record"));
      expect(compileErrorOf('fast const u32 K = 1;\nvoid main() { }'),
          contains("constant 'K' cannot be 'fast'"));
      expect(compileErrorOf('fast u32 x @ 0x80;\nvoid main() { }'),
          contains("'x' has an address (@)"));
      expect(compileErrorOf('void main() { fast u32 x; }'),
          contains("'fast' applies only to global variables"));
      expect(compileErrorOf('fast void f() { }\nvoid main() { }'),
          contains("'fast' must be followed by a global variable"));
      expect(compileErrorOf('type P { u32 x; }\nfast ref P r;\nvoid main() { }'), isNull);
    });

    test('when the zero page is full, the rest go to ordinary memory with a warning', () {
      final decls = [for (var i = 0; i < 64; i++) 'fast u32 v$i;'].join('\n');
      final notes = <CompileNote>[];
      final asm = compileSource('$decls\nvoid main() { v63 = 1; }', notes: notes);
      expect(notes.single.message,
          contains("fast global 'v63' is placed in ordinary memory: the zero page (0x0004 to 0x00FF) is full"));
      expect(asm, contains('_v63:'));
      expect(asm, isNot(contains('_v62:')));
    });

    test('a program without main has no startup code to store a starting value', () {
      final notes = <CompileNote>[];
      final asm = compileSource('fast u32 a = 5;\nfast u32 b;\nu32 f() { return a + b; }', notes: notes);
      expect(notes.single.message, contains("fast global 'a' is placed in ordinary memory"));
      expect(asm, contains('_a:'));
      expect(asm, isNot(contains('_b:')));
    });
  });

  group('constants', () {
    test('small negative numbers load with LOAD16S', () {
      final asm = compileSource('void main() { s32 a = -300; s32 b = -5; }');
      expect(functionBody(asm, 'main'), contains('LOAD16S R1, -300'));
      expect(functionBody(asm, 'main'), contains('LD      R1, -5'));
    });

    test('handler errors', () {
      expect(compileErrorOf('trap(16) h() { }\nvoid main() { }'), contains('out of range'));
      expect(compileErrorOf('trap(0) h() { }\nvoid main() { }'),
          contains('trap 0 (reset) is not supported yet'));
      expect(compileErrorOf('trap(2) a() { }\ntrap(2) b() { }\nvoid main() { }'),
          contains("bound to both 'a' and 'b'"));
      expect(compileErrorOf('u32 n = 2;\ntrap(n) h() { }\nvoid main() { }'),
          contains('must be a constant'));
    });

    test('a handler runs only as a trap', () {
      expect(compileErrorOf('trap(2) h() { }\nvoid main() { h(); }'),
          contains("'h' is a trap handler"));
      expect(
          compileErrorOf('type F = fn() -> void;\ntrap(2) h() { }\nvoid main() { F f = h; }'),
          contains("'h' is a trap handler"));
    });

    test('an mbox(N) handler is a function its vector\'s entry code calls', () {
      final asm = compileSource('''
        const u32 News = 2;
        volatile u32 sum = 0;
        mbox(News) onNews(u32 value, u32 source) { sum = sum + value + source; }
        void main() { }
      ''');
      final slot = asm.substring(asm.indexOf('_vector_2:'), asm.indexOf('_vector_3:'));
      expect(slot, contains('PUSH32  R14'));
      expect(slot, contains('LOAD_R14_32 _mbox_entry_2'));
      expect(slot, isNot(contains('FAST_ENTER_TRAP')));
      final from = asm.indexOf('_mbox_entry_2:');
      final entry = asm.substring(from, asm.indexOf('    RETI', from));
      expect(entry, contains('NI_MBOX_VALUE'));
      expect(entry, contains('NI_MBOX_SOURCE'));
      expect(entry, contains('RCALL   _onNews'));
      expect(entry, isNot(contains('XCHGMOST')));
      for (final r in [1, 2, 3, 4, 11, 12, 13]) {
        expect(entry, contains('PUSH32  R$r\n'));
        expect(entry, contains('POP32   R$r\n'));
      }
      expect(functionBody(asm, 'onNews'), contains('RRET'));
      // MBOX traps are off until the program has its stack
      expect(asm.indexOf('    DI'), lessThan(asm.indexOf('_start:')));
      expect(asm.indexOf('    EI'), greaterThan(asm.indexOf('_start:')));
    });

    test('with the FPU, an mbox handler keeps the registers that f32 uses', () {
      const src = 'volatile f32 g = 1.5;\nmbox(2) h(u32 v, u32 s) { g = g * 2.0; }\nvoid main() { }';
      String entry(String asm) {
        final from = asm.indexOf('_mbox_entry_2:');
        return asm.substring(from, asm.indexOf('    RETI', from));
      }

      final hard = entry(compileSource(src, hardFloat: true));
      for (final f in [1, 2]) {
        expect(hard, contains('FMV.X.W R1, F$f'));
        expect(hard, contains('FMV.W.X F$f, R1'));
      }
      expect(entry(compileSource(src)), isNot(contains('FMV')));
    });

    test('a debug build says which code belongs to which line', () {
      const src = 'inline u32 two() {\n    return 2;\n}\n'
          'u32 f(u32 n) {\n    for (u32 i : 0..n) {\n        n += two();\n    }\n    return n;\n}\n'
          'void main() {\n    u32 a = f(3);\n}\n';
      final asm = compileSource(src, debug: true);
      final notes = [
        for (final l in asm.split('\n'))
          // What it says of variables is in the next test
          if (l.trim().startsWith('.debug') && !RegExp('open|close|variable|type|inline "').hasMatch(l)) l.trim().substring(6).trim().replaceAll(RegExp(r'"[^"]*main.act"'), 'main.act')
      ];
      expect(notes, [
        'function 1 4 "f"', 'body', 'line 1 5', 'line 1 6', 'line 1 2 inline', 'line 1 6 again', 'line 1 5 again',
        'line 1 8', 'leave', 'end',
        'function 1 10 "main"', 'body', 'line 1 11', 'end',
        'file 1 main.act',
      ]);
      // Each function's frame is where R10 points
      expect(functionBody(asm, 'f'), contains('PUSH32  R10'));
      expect(compileSource(src), isNot(contains('.debug')));
      expect(compileSource(src, optimize: false), isNot(contains('R10')));
    });

    test('a debug build says where each variable is, and its type', () {
      const src = 'enum Mode : u8 { IDLE, RUN }\n'
          'type Point { s32 x; Mode mode; ref Point next; }\n'
          'Point origin;\nfast u32 quick;\n'
          'inline u32 two(u8 by) {\n    return by;\n}\n'
          'u32 f(u32 list[], Point p) {\n    for (u32 i : 0..2) list[i] = two(3);\n    { string s[4]; }\n    return p.x;\n}\n'
          'void main() {\n    u32 a = f(u32.createArray(2), origin);\n}\n';
      final notes = [
        for (final l in compileSource(src, debug: true).split('\n'))
          if (RegExp(r'^\s*\.debug\s+(open|close|variable|type|field|global|inline "|function)').hasMatch(l))
            l.trim().substring(6).trim()
      ];
      expect(notes, [
        'function 1 8 "f"',
        'variable frame -4 2 "list"', 'variable frame -8 1 "list.len" hidden', 'variable frame -12 7 "p"',
        'open',
        'open', 'variable frame -16 1 "i"', 'inline "two"', 'variable frame -24 6 "by"', 'open', 'close', 'close', 'close',
        'open', 'variable frame -16 8 "s"', 'close',
        'close',
        'function 1 13 "main"', 'open', 'variable frame -4 1 "a"', 'close',
        'type 1 unsigned 4 0 0 "u32"',
        'type 2 open 4 1 1 ""',
        'type 4 signed 4 0 0 "s32"',
        'type 6 unsigned 1 0 0 "u8"',
        'type 5 enum 1 6 0 "Mode"', 'field 0 0 "IDLE"', 'field 1 0 "RUN"',
        'type 7 reference 4 3 0 ""',
        // A record that has a reference to itself
        'type 3 record 12 0 0 "Point"', 'field 0 4 "x"', 'field 4 5 "mode"', 'field 8 7 "next"',
        'type 8 text 4 0 0 "string"',
        'global _origin 3 "origin"', 'variable at 4 1 "quick"',
      ]);
    });

    test('a debug build has a local called err, and not the one made for an Err that is dropped', () {
      const src = 'error Bad;\n(u32, Err) f() { return (1, Bad.make()); }\n'
          'void main() {\n    { u32 err = 1; }\n    { u32 err = 2; }\n    (u32 n, _) = f();\n}\n';
      final shown = [
        for (final m in RegExp(r'\.debug\s+variable frame \S+ \d+ "([^"]*)"').allMatches(compileSource(src, debug: true))) m[1]
      ];
      expect(shown.sublist(0, 3), ['err', 'err', 'n']);        // The rest are the library's
    });

    test('an f32 constant is worked out as when the program runs', () {
      // 16777217.0 / 2.5 is 6710886.5 as an f32, and nearer to 6710887.0 as an f64
      final asm = compileSource('const f32 C = 2.5;\nf32 g = 16777217.0 / C;\n'
          'f32 f() { return 16777217.0 / C; }\nvoid main() { g = f(); }');
      expect(asm.toUpperCase(), contains('0X4ACCCCCD'));
      expect(asm, isNot(contains('__fdiv32')));
    });

    test('without an mbox handler nothing changes', () {
      final asm = compileSource('trap(2) h() { }\nvoid main() { }');
      expect(asm, isNot(contains('_mbox_entry')));
      expect(asm, isNot(contains(RegExp(r'^\s+(DI|EI|RETI)\b', multiLine: true))));
    });

    test('mbox handler errors', () {
      const main = '\nvoid main() { }';
      String? of(String decl) => compileErrorOf('$decl$main');
      expect(of('mbox(16) h(u32 v, u32 s) { }'), contains('out of range'));
      expect(of('mbox(0) h(u32 v, u32 s) { }'), contains('trap 0 (reset)'));
      expect(of('mbox(14) h(u32 v, u32 s) { }'), contains("vector 14 is a fault's"));
      expect(of('mbox(2) h() { }'), contains("written 'mbox(N) h(u32 value, u32 source)"));
      expect(of('mbox(2) h(u32 v) { }'), contains("written 'mbox(N) h(u32 value, u32 source)"));
      expect(of('mbox(2) h(u8 v, u32 s) { }'), contains("written 'mbox(N) h(u32 value, u32 source)"));
      expect(of('mbox(2) h(u32 v, u32 s);'), contains('needs a body'));
      expect(of('pub mbox(2) h(u32 v, u32 s) { }'), contains("an mbox handler cannot be 'pub'"));
      expect(of('trap(2) a() { }\nmbox(2) b(u32 v, u32 s) { }'), contains("bound to both 'a' and 'b'"));
      expect(compileErrorOf('mbox(2) h(u32 v, u32 s) { }\nvoid main() { h(1, 2); }'),
          contains("'h' is an mbox handler"));
    });

    test('mbox is still a name for a function', () {
      expect(compileErrorOf('u32 mbox(u32 v) { return v; }\nvoid main() { u32 a = mbox(3); }'), isNull);
    });

    test('trap() accepts a const trap number', () {
      final asm = compileSource('const u32 DONE = 0;\nvoid main() { trap(DONE); }');
      expect(asm, contains('TRAP    0'));
      expect(asm, isNot(contains('_trap')));
    });
  });

  group('trap numbers', () {
    test('must be 0 to 15', () {
      expect(compileErrorOf(wrapMain('trap(16);')), contains('trap number 16 is out of range'));
      expect(compileErrorOf(wrapMain('trap(-1);')), contains('trap number -1 is out of range'));
      expect(compileErrorOf('const u32 T = 20;\n${wrapMain('trap(T);')}'),
          contains('trap number 20 is out of range'));
      expect(compileErrorOf(wrapMain('trap(15);')), isNull);
    });
  });

  group('%=', () {
    test('uses MOD, or SMOD for signed operands', () {
      final ops = mnemonics(compileSource(wrapMain('''
        u32 a = 7;
        a %= 3;
        s32 b = -7;
        b %= 3;
      ''')));
      expect(ops, contains('MOD'));
      expect(ops, contains('SMOD'));
    });
  });

  group('enums that name a type (AT-714)', () {
    const two = 'enum A { None, X }\nenum B : u8 { None = 7, Y }\n';

    List<String> warningsOf(String src) {
      final notes = <CompileNote>[];
      compileSource(src, notes: notes);
      return [for (final n in notes) if (n.severity == NoteSeverity.warning) n.message];
    }

    test('a name in two enums is written with its enum', () {
      compileSource('$two${wrapMain('u32 v = A.None + B.None + A.X + Y; A a = X; B b = B.Y;')}');
      compileSource('enum A { None = 1, X = None + 1, Z }\nenum B { None = 7 }\nverify(X == 2 && Z == 3, "own");\n${wrapMain('')}');
      expect(compileErrorOf('$two${wrapMain('u32 v = None;')}'),
          contains("'None' is a member of both 'A' and 'B': write A.None or B.None"));
      expect(compileErrorOf('$two${wrapMain('u32 v = A.Y;')}'), contains("enum 'A' has no member 'Y'"));
      expect(compileErrorOf('$two${wrapMain('u32 v = A.count();')}'), contains("enum 'A' has no 'count(...)'"));
      expect(compileErrorOf('$two${wrapMain('u32 v = A.name().len;')}'), contains('takes the value whose name it gives'));
    });

    test('a local or a parameter hides a member and an enum', () {
      compileSource('type R { u32 X; }\n${two}u32 f(u32 None, R A) { return None + A.X; }\n'
          '${wrapMain('R r; u32 None = f(1, r); u32 A = None; const u32 K = 3; { u32 X = K; None = X + A; }')}');
    });

    test('a constant is declared once (AT-730)', () {
      expect(compileErrorOf('const u32 N = 1;\nconst u32 N = 1;\n${wrapMain('')}'),
          contains("constant 'N' is already declared"));
      expect(compileErrorOf('enum A { N }\nconst u32 N = 1;\n${wrapMain('')}'),
          contains("constant 'N' is already declared, as a member of enum 'A'"));
      expect(compileErrorOf('enum A { N, N }\n${wrapMain('')}'), contains("enum 'A' has two members named 'N'"));
      expect(compileErrorOf('enum A { N }\nenum A { M }\n${wrapMain('')}'), contains("enum 'A' is already declared"));
      expect(compileErrorOf('enum A { N }\nu32 A;\n${wrapMain('')}'), contains("an enum's name is a type"));
      expect(compileErrorOf('enum A { N }\ntype A { u32 x; }\n${wrapMain('')}'), contains("type 'A' is already defined"));
    });

    test('its members fit its type', () {
      expect(compileErrorOf('enum A : u8 { P = 255, Q }\n${wrapMain('')}'),
          contains("'Q' is 256, which does not fit in u8"));
      expect(compileErrorOf('enum A : bool { P }\n${wrapMain('')}'), contains("an enum's type is u8"));
      expect(compileErrorOf('$two${wrapMain('B b = 300;')}'), contains('the constant 300 does not fit in u8'));
      compileSource('enum A { N = -1 }\n${wrapMain('s32 a = N;')}');
    });

    test('the table of names is made only when it is used', () {
      expect(compileSource('$two${wrapMain('A a = X;')}'), isNot(contains('name.table')));
      final asm = compileSource('$two${wrapMain('u32 n = A.name(X).len + A.name(3).len;')}');
      expect(asm, contains('A.name.table'));
      expect(asm, isNot(contains('B.name.table')));
      expect(compileErrorOf('${two}void w(string s) { s[0] = 1; }\n${wrapMain('w(A.name(X));')}'),
          contains("a member's name cannot be passed to 'w': it changes its parameter 's'"));
    });

    test('a switch that misses members and has no default gets a warning', () {
      const e = 'enum E { P, Q, R, S = 2 }\ntype T { E e; E es[2]; u32 n; }\nE f() { return P; }\n';
      String sw(String v, String cases) => '$e${wrapMain('E x = P; T t; switch ($v) { $cases }')}';
      for (final v in ['x', 't.e', 't.es[1]', 'f()', 'E(t.n)']) {
        expect(warningsOf(sw(v, 'case P: t.n = 1;')).single,
            contains("this switch on 'E' has no case for Q and R, and no default"));
      }
      expect(warningsOf(sw('x', 'case P: case Q: case S: t.n = 1;')), isEmpty);
      expect(warningsOf(sw('x', 'case P: t.n = 1; default: t.n = 2;')), isEmpty);
      expect(warningsOf(sw('x + 1', 'case P: t.n = 1;')), isEmpty);
      expect(warningsOf(sw('t.n', 'case P: t.n = 1;')), isEmpty);
      // An inline function's, once
      expect(warningsOf('${e}inline u32 g(E v) { switch (v) { case P: return 1; } return 0; }\n'
          '${wrapMain('u32 n = g(P) + g(Q);')}').length, 1);
    });
  });

  group('channels (CSP layer 1)', () {
    const ends = 'u32@ o = chan.output(1); @Job i = chan.input(2); @u32 n = chan.input(3); Job j; ';
    String prog(String body) => 'type Job { u32 id; s32 x; }\n${wrapMain('$ends$body')}';

    test('an end is its channel number; its operations are FIFO instructions', () {
      final asm = compileSource(prog('o @= 5; j = @i; bool b = i.tryRecv(j); u32 k = i.count();'));
      expect(asm, contains('FIFO.STAT'));
      expect(asm, contains('FIFO.W  R1, R2'));
      expect(asm, contains('FIFO.R  R1, R2'));
    });

    test('a program without channels has no channel code', () {
      expect(compileSource(wrapMain('u32 x = 1;')), isNot(contains('FIFO.STAT')));
    });

    test('a number received is a value; a record goes into a variable', () {
      compileSource(prog('u32 s = @n + @n * 2; s += @n; if (@n == 3) s = 1; while (@n != 0) { } s = -@n;'));
      compileSource(prog('Job k = @i; j = @i;'));
      expect(compileErrorOf(prog('u32 s = (@i).id;')), isNotNull);
      expect(compileErrorOf('type J { u32 a; }\nu32 f(J x) { return x.a; }\n'
              'u32 main() { @J c = chan.input(1); return f(@c); }'),
          contains("a message of J goes into a variable, and can't be used inside an expression"));
      expect(compileErrorOf(prog('u32 s = 1 + @i;')), contains('a message of Job goes into a variable'));
      expect(compileErrorOf(prog('type Job k; u32 s = 0; s = @i;')), contains('x must be a Job'));
    });

    test('@c; drops a message', () {
      expect('FIFO.R '.allMatches(compileSource(prog('@n;'))).length, 1);
      final asm = compileSource(prog('@i; if (o.ready()) @i; else @i; while (i.ready()) @i; for (u32 k : 0..3) @i;'));
      expect('of 2, dropped'.allMatches(asm).length, 10);
    });

    test("'@=' and '@' share their character with addresses", () {
      compileSource('u32 REG @ 0x8000;\nu32@ gone;\n@u32 got;\n'
          '${wrapMain('gone = chan.output(1); got = chan.input(2); u32 here @ 0x8010; here = @got; gone @= here; REG = @got; gone@=REG;here=@got;')}');
    });

    test('an end given on takes its type from where it goes', () {
      compileSource('void f(u32@ o) { o @= 1; }\n${wrapMain('f(chan.output(1)); u32@ a; a = chan.output(2); u32@ b = a;')}');
      expect(compileErrorOf(wrapMain('u32 x = chan.input(1);')), contains('this is a receiving end'));
      expect(compileErrorOf(wrapMain('chan.input(1);')), contains("can't be a statement"));
      compileSource(wrapMain('u32 chan = 3; chan = chan + 1;'));
    });

    test('an end is used only as one', () {
      expect(compileErrorOf(prog('n @= 3;')), contains("'n @= x' sends, and 'n' is a receiving end (@u32)"));
      expect(compileErrorOf(prog('u32 x = @o;')), contains("'@o' receives, and 'o' is a sending end (u32@)"));
      expect(compileErrorOf(prog('u32 x = n;')), contains("a channel end can't be given to 'x', which isn't one; use 'x = @n'"));
      expect(compileErrorOf(prog('o = 3;')), contains("use 'o @= x'"));
      expect(compileErrorOf(prog('o @= n;')), contains("'n' is a receiving end (@u32)"));
      expect(compileErrorOf(prog('@n = 3;')), contains("'@n' receives; to send, write 'n @= x;'"));
      expect(compileErrorOf(prog('u32 x = 1; x @= 3;')), contains("'@=' sends on a channel end, a variable declared 'T@ c', and 'x' is not one"));
      expect(compileErrorOf(prog('u32 x = 1; x = @x;')), contains("'@' receives from a channel end, a variable declared '@T c', and 'x' is not one"));
      expect(compileErrorOf(prog('u32 x = (o @= 3);')), contains('is a statement of its own'));
      expect(compileErrorOf(prog('if (o @= 3) { }')), contains('is a statement of its own'));
      expect(compileErrorOf(prog('@u32 c = chan.output(1);')),
          contains("'c' is a receiving end (@u32), and this is a sending end (u32@)"));
      expect(compileErrorOf(prog('@u32 c = i;')),
          contains("'c' is a receiving end (@u32), and this is a receiving end (@Job)"));
      expect(compileErrorOf('void f(u32@ o) { o @= 1; }\n'
              'u32 main() { @u32 c = chan.input(1); f(c); return 0; }'),
          contains("argument 1 of 'f' is a sending end (u32@), and this is a receiving end (@u32)"));
      expect(compileErrorOf(prog('o = o + 1;')), contains("can't be an operand of '+'"));
      expect(compileErrorOf('type P { @u32 c; }\nu32 main() { return 0; }'),
          contains('a channel end can be a variable or a parameter'));
      expect(compileErrorOf(prog('@u32@ c;')), contains("receives ('@u32') or sends ('u32@'), not both"));
    });

    test('the syntax before AT-725 says what to write', () {
      expect(compileErrorOf(wrapMain('in chan<u32> c = chan<u32>.input(1);')), contains("such as '@u32 jobs'"));
      expect(compileErrorOf('void f(out chan<u32> c) { }\n${wrapMain('')}'), contains("such as 'u32@ jobs'"));
      expect(compileErrorOf(wrapMain('@u32 c = chan<u32>.input(1);')), contains("'chan' takes no '< >'"));
      expect(compileErrorOf(prog('o.send(3);')), contains("a message is sent with '@=': 'o @= x;'"));
      expect(compileErrorOf(prog('u32 x = n.recv();')), contains("a message is received with '@': 'x = @n;'"));
      expect(compileErrorOf(prog('i.recv(j);')), contains("'x = @i;'"));
      expect(compileErrorOf(prog('select { case n.recv(u32 x): }')), contains("'case x = @n:'"));
      expect(compileErrorOf(prog('select { case o.send(1): }')), contains("'case o @= v:'"));
      expect(compileErrorOf('network n { chan<u32> a; }'), contains("'chan u32 a, b;'"));
    });

    test('a type of the program may have a send and a recv of its own', () {
      compileSource('type P { u32 x; }\nvoid P.send(u32 v) { this.x = v; }\nu32 P.recv() { return this.x; }\n'
          '${wrapMain('P p; p.send(3); u32 r = p.recv();')}');
    });

    test('a message carries values only', () {
      expect(compileErrorOf('type R { u32 a; u32 b[]; }\n'
              'u32 main() { @R c = chan.input(1); return 0; }'),
          contains("a message carries values, never references, and 'R.b' is one"));
    });
  });

  group('select (CSP layer 2)', () {
    const ends = '@u32 a = chan.input(1); @u32 b = chan.input(2); '
        'u32@ o = chan.output(3); u32 n = 0; bool more = true; ';

    test('a select polls its ends and runs the chosen case', () {
      final asm = compileSource(wrapMain('${ends}select { case u32 x = @a: n = x; '
          'case n = @b if (more): more = false; break; case o @= n + 1: n = 0; }'));
      expect(asm, contains('FIFO.STAT'));
      expect(asm, contains('FIFO.R'));
      expect(asm, contains('FIFO.W'));
    });

    test('a case may drop its message, or take a record', () {
      compileSource(wrapMain('${ends}select { case @a: n = 1; case @b if (more): n = 2; }'));
      compileSource('type J { u32 a; u32 b; }\n${wrapMain('@J c = chan.input(1); J k; u32 v[2]; '
          '@u32 d = chan.input(2); select { case J j = @c: k.a = j.b; case k = @c: k.b = 1; case @c: k.b = 2; '
          'case v[1] = @d: v[0] = 1; case k.a = @d: k.b = 3; }')}');
    });

    test('a default, and a select that is an ordinary name elsewhere', () {
      compileSource(wrapMain('${ends}select { case n = @a: n = n + 1; default: n = 9; }'));
      compileSource(wrapMain('u32 select = 3; select = select + 1;'));
    });

    test('a select is checked', () {
      expect(compileErrorOf(wrapMain('${ends}select { }')), contains('a select needs at least one case'));
      expect(compileErrorOf(wrapMain('${ends}select { case a.count(): n = 1; }')),
          contains('a select case receives or sends'));
      expect(compileErrorOf(wrapMain('${ends}select { case n = 3: n = 1; }')),
          contains('a select case receives or sends'));
      expect(compileErrorOf(wrapMain('${ends}select { case a @= 1: n = 1; }')),
          contains("'a @= x' sends, and 'a' is a receiving end (@u32)"));
      expect(compileErrorOf(wrapMain('${ends}select { default: n = 1; default: n = 2; }')),
          contains('a select has one default'));
      expect(compileErrorOf(wrapMain('${ends}while (more) { select { case n = @a: continue; } }')),
          contains("continue directly in a select's case"));
    });
  });

  group('networks (CSP layer 4)', () {
    const procs = 'process w(@u32 a, u32@ b) { b @= @a; }\n'
        'process q(u32@ a, @u32 b, u32 k) { a @= k; u32 x = @b; }\n'
        'void f() { }\n';
    const net = '${procs}network n { chan u32 x, y; core 0: q(x, y, 3); core 1: w(x, y); }';

    test("a core's image is its process, called with its ends", () {
      final asm = compileSource(net, core: 1);
      expect(asm, contains('main'));
      expect(asm, contains('FIFO.R'));
      compileSource(net, core: 0);
    });

    test('a network is built a core at a time', () {
      expect(compileErrorOf(net), contains("network 'n' is built once for each core"));
      expect(compileErrorOf(net, core: 3), contains("network 'n' places nothing on core 3 (it uses 0, 1)"));
      expect(compileErrorOf('u32 main() { return 0; }', core: 0), contains('the program has no network'));
      expect(compileErrorOf('$net\nu32 main() { return 0; }', core: 0),
          contains("a program with a network has no 'main'"));
    });

    test('a network is checked', () {
      String? err(String body) => compileErrorOf('${procs}network n { $body }', core: 0);
      expect(err('chan u32 x, y; core 0: q(x, y, 3); core 0: w(x, y);'), contains("core 0 already runs 'q'"));
      expect(err('chan u32 x, y; core 0: q(x, y, 3); core 9: w(x, y);'), contains('the cluster has cores 0 to 4, not 9'));
      expect(err('chan u32 x, y; core 0: q(x, y, 3); core 1: f();'), contains("'f' is a function; a network places processes"));
      expect(err('chan u32 x, y; core 0: q(x, y); core 1: w(x, y);'), contains("process 'q' takes 3 arguments, and is given 2"));
      expect(err('chan u32 x, y; core 0: q(x, y, 3); core 1: w(y, x);'), contains("channel 'y' already has its receiver"));
      expect(err('chan u32 x, y, z; core 0: q(x, y, 3); core 1: w(x, y);'), contains("channel 'z' has no sender"));
      expect(err('chan u8 x; chan u32 y; core 0: q(x, y, 3); core 1: w(x, y);'),
          contains("channel 'x' carries u8, and parameter 'a' of 'q' is a sending end (u32@)"));
      expect(err('chan u32 x, y; core 0: q(x, y, x); core 1: w(x, y);'), contains("'x' is a channel, and parameter 'k'"));
    });

    test('a core has channels 1 to 3', () {
      expect(
          compileErrorOf('process r(@u32 a, @u32 b, @u32 c, @u32 d) { }\n'
              'process s(u32@ a, u32@ b, u32@ c) { }\n'
              'process t(u32@ a) { }\n'
              'network n { chan u32 a, b, c, d; core 0: r(a, b, c, d); core 1: s(a, b, c); core 2: t(d); }',
              core: 0),
          contains("'r' on core 0 needs more channel ends than the core has: channels 1 to 3"));
    });
  });

  group('locals in registers (Road to fast Action, step 1)', () {
    const src = '''
u32 sum(u32 n) {
    u32 t = 0;
    for (u32 i : 0..n) {
        t += i;
    }
    return t;
}
u32 main() { return sum(10); }
''';

    test('a loop\'s locals live in R5-R10, kept for the caller', () {
      final body = functionBody(compileSource(src), 'sum');
      expect(body, contains('PUSH32  R5'));
      expect(body, contains('POP32   R5'));
      expect(body, contains('ADD     R5, 1'), reason: 'the loop variable steps in its register');
      // The loop never touches the frame ('n', used once, stays there)
      final from = body.indexOf('._for_body');
      final loop = body.substring(from, body.indexOf('._for_end', from));
      expect(loop, isNot(contains('R15')));
    });

    test('-O0 keeps every local in the frame', () {
      final body = functionBody(compileSource(src, optimize: false), 'sum');
      expect(body, isNot(contains('R5')));
      expect(body, contains('ADD     R14, R15'));
    });

    test('inline assembly that names R5-R10 keeps the function\'s locals in its frame', () {
      final asm = compileSource('''
u32 f(u32 n) {
    u32 t = 0;
    for (u32 i : 0..n) { t += i; }
    asm("LD R7, 0");
    return t;
}
u32 main() { return f(3); }
''');
      expect(functionBody(asm, 'f'), isNot(contains('PUSH32  R5')));
    });

    test('an array stays in the frame; a scalar beside it needn\'t', () {
      final body = functionBody(compileSource('''
u32 f() {
    u32 a[4];
    u32 s = 0;
    for (u32 i : 0..4) { a[i] = i; s += a[i]; }
    return s;
}
u32 main() { return f(); }
'''), 'f');
      expect(body, contains('PUSH32  R5'));
      expect(body, contains('ADD     R14, R15'), reason: "the array's address is in the frame");
    });
  });

  group('open arrays in registers (Road to fast Action, step 1b)', () {
    test('an array only indexed keeps its address and length in registers', () {
      // a[i / 2]: an index no test proves, so it keeps its check (step 5)
      final body = functionBody(compileSource('''
u32 sum(u8 a[]) {
    u32 s = 0;
    for (u32 i : 0..a.len) { s += a[i / 2]; }
    return s;
}
u32 main() { u8 b[3]; return sum(b); }
'''), 'sum');
      expect(body, contains("Open array 'a' in R"));
      expect(body, contains('Its length in R'));
      expect(body, isNot(contains('Spill open array')));
      // The loop reads neither word from the frame, and still checks the index
      final from = body.indexOf('._for_body');
      final loop = body.substring(from, body.indexOf('._for_end', from));
      expect(loop, isNot(contains('R15')));
      expect(loop, contains('TRAP    15'));
    });

    test('an array passed on keeps both its words in the frame', () {
      final body = functionBody(compileSource('''
u32 first(u8 a[]) { return a[0]; }
u32 f(u8 a[]) {
    u32 s = 0;
    for (u32 i : 0..a.len) { s += a[i]; }
    return s + first(a);
}
u32 main() { u8 b[3]; return f(b); }
'''), 'f');
      expect(body, contains("Spill open array ptr 'a'"));
      expect(body, contains("Spill open array len 'a'"));
      expect(body, isNot(contains('Its length in R')));
    });

    test('-O0 keeps an open array in the frame', () {
      final body = functionBody(compileSource('''
u32 sum(u8 a[]) {
    u32 s = 0;
    for (u32 i : 0..a.len) { s += a[i]; }
    return s;
}
u32 main() { u8 b[3]; return sum(b); }
''', optimize: false), 'sum');
      expect(body, contains("Spill open array ptr 'a'"));
    });
  });

  group('small functions inline (Road to fast Action, step 6)', () {
    const src = '''
const u8 RedMan = 1;
const u8 RedKing = 2;
bool isRed(u8 p) { return p == RedMan || p == RedKing; }
bool late(u32 x, u32 k) { if (k > 3) return x > 100; return false; }
u32 next() { return 4; }
u32 f(u8 b[], u32 i) {
    u32 n = 0;
    if (isRed(b[i])) n += 1;
    if (late(b[i], i)) n += 2;
    if (isRed(u8(next()))) n += 4;
    return n;
}
u32 main() { u8 b[8]; return f(b, 2); }
''';

    test('a small function\'s body goes in place of its call', () {
      final body = functionBody(compileSource(src), 'f');
      expect(body, contains('; isRed(...) inline'));
      // isRed(b[i]) inline (b[i] may trap, but isRed reads p on every
      // path); only isRed(u8(next())) is a call
      expect(RegExp('RCALL   _isRed').allMatches(body).length, 1);
    });

    test('an argument that may trap where the parameter may not be read keeps the call', () {
      final body = functionBody(compileSource(src), 'f');
      expect(body, contains('RCALL   _late'));
    });

    test('an argument that is a call keeps the call', () {
      final body = functionBody(compileSource(src), 'f');
      // next() runs once, before isRed; its own body is a constant, inlined
      expect(body, contains('RCALL   _isRed'));
    });

    test('-O0 keeps every call', () {
      final body = functionBody(compileSource(src, optimize: false), 'f');
      expect(body, isNot(contains('inline')));
      expect(RegExp('RCALL   _isRed').allMatches(body).length, 2);
    });
  });

  group('waste left out (Road to fast Action, step 7)', () {
    test('sieve\'s inner loop: no copies, the index used in its register', () {
      final body = functionBody(compileSource('''
u32 clear(u8 a[], u32 i) {
    u32 n = a.len;
    u32 j = i + i;
    while (j < n) {
        a[j] = 0;
        j += i;
    }
    return j;
}
u32 main() { u8 b[9]; return clear(b, 2); }
'''), 'clear');
      final from = body.indexOf('._while_body');
      final loop = body.substring(from, body.indexOf('._while_end', from));
      final code = loop.split('\n').where((l) => l.startsWith('    ') && !l.trim().startsWith(';')).toList();
      // LD, ADD, ST8, ADD in the body; LD, SLT, JUMP.NZ in the test
      expect(code.length, 7, reason: loop);
      expect(loop, isNot(contains('The value of the assignment')));
    });

    test('a return at the end needs no jump to the epilogue', () {
      final body = functionBody(compileSource('''
u32 f(u32 x) { return x + 1; }
u32 main() { return f(2); }
'''), 'f');
      expect(body, isNot(contains('JUMP    ._epilogue_f')));
      final plain = functionBody(compileSource('''
u32 f(u32 x) { return x + 1; }
u32 main() { return f(2); }
''', optimize: false), 'f');
      expect(plain, contains('JUMP    ._epilogue_f'));
    });

    test('inline assembly is left exactly as written', () {
      final body = functionBody(compileSource('''
u32 f(u32 x) {
    asm("LD R1, R1");
    asm("LD R1, R1");
    return x;
}
u32 main() { return f(2); }
'''), 'f');
      expect(RegExp(r'LD R1, R1').allMatches(body).length, 2);
    });
  });

  group('bounds checks that can\'t fail (Road to fast Action, step 5)', () {
    const src = '''
u32 clear(u8 a[]) {
    u32 n = a.len;
    u32 c = 0;
    u32 j = 0;
    while (j < n) {
        a[j] = 0;
        j += 1;
        c += a[j];
    }
    return c;
}
u32 main() { u8 b[3]; return clear(b); }
''';

    test('an index tested against the length needs no check until it changes', () {
      final body = functionBody(compileSource(src), 'clear');
      expect(body, contains('; a[j] is in range: no check'));
      // a[j] after 'j += 1' keeps its check: one check left
      expect(RegExp('TRAP    15').allMatches(body).length, 1);
    });

    test('-O0 keeps every check', () {
      final body = functionBody(compileSource(src, optimize: false), 'clear');
      expect(body, isNot(contains('no check')));
      expect(RegExp('TRAP    15').allMatches(body).length, 2);
    });

    test('a for loop over a fixed array, and a constant index, need no check', () {
      final body = functionBody(compileSource('''
u32 f() {
    u32 t[5];
    for (u32 i : 0..t.len) { t[i] = i; }
    return t[4];
}
u32 main() { return f(); }
'''), 'f');
      expect(body, isNot(contains('TRAP    15')));
    });
  });

  group('branches (Road to fast Action, step 3)', () {
    test('a loop tests below its body, with one branch a pass and no hop', () {
      final body = functionBody(compileSource('''
u32 count(u32 n) {
    u32 c = 0;
    u32 i = 0;
    while (i < n) { c += 2; i += 1; }
    return c;
}
u32 main() { return count(4); }
'''), 'count');
      expect(body, contains('JUMP.NZ R1, ._while_body'));
      expect(body, isNot(contains('hop')));
    });

    test('an if on a comparison branches once, the right way round', () {
      final body = functionBody(compileSource('''
u32 f(u32 a, u32 b) {
    u32 r = 0;
    if (a >= b) { r = 1; }
    if (a < 9) { r += 2; }
    return r;
}
u32 main() { return f(3, 4); }
'''), 'f');
      expect(body, isNot(contains('hop')));
      expect(body, contains('SLT     R1, 9'));
    });
  });

  group('operands without a push (Road to fast Action, step 2)', () {
    test('a literal 0-15 uses the Imm4 form; a variable is loaded with no push', () {
      final body = functionBody(compileSource('''
u32 g;
u32 f(u32 x) { return (x + 3) * g; }
u32 main() { return f(2); }
'''), 'f');
      expect(body, contains('ADD     R1, 3'));
      expect(body, isNot(contains('Save LHS')));
    });

    test('an element given 0 is stored from R0, the address first, with no push', () {
      final body = functionBody(compileSource('''
void clear(u32 a[]) {
    for (u32 i : 0..a.len) { a[i] = 0; }
}
u32 main() { u32 b[3]; clear(b); return 0; }
'''), 'clear');
      expect(body, contains('(R14), R0'));
      expect(body, isNot(contains('Preserve RHS')));
      expect(body, isNot(contains('Save flat index')));
    });
  });

  group('--type os', () {
    test("keeps StubOS's vectors and puts them back before returning (PM-704)", () {
      final asm = compileSource('u32 main() { return 0x600D; }', type: 'os');
      expect(asm, contains('_PmLoaderVectors: .reserve 240'));
      final keep = asm.indexOf('_PmLoaderVectors');
      final install = asm.indexOf('_PmOsVectors');
      expect(keep, lessThan(install));
      final back = asm.lastIndexOf('LOAD32  R13, _PmLoaderVectors');
      final trap = asm.indexOf('TRAP    0');
      expect(back, greaterThan(asm.indexOf('_main')));
      expect(back, lessThan(trap));
    });
  });

  group('spawn (CSP layer 5)', () {
    const worker = 'process worker(@u32 jobs, u32@ answers) {\n'
        '    while (true) { u32 n = @jobs; if (n == 0) return; answers @= n * n; }\n'
        '}\n';
    String prog(String body) => '${worker}u32 main() {\n'
        '    (u32@ toW, @u32 wJobs) = chan.create();\n'
        '    (u32@ wAnswers, @u32 fromW) = chan.create();\n'
        '    $body\n'
        '    return 0;\n'
        '}\n';

    test('create and spawn are OS calls', () {
      final asm = compileSource(prog('if (!spawn worker(wJobs, wAnswers)) return 1; toW @= 7; u32 x = @fromW;'));
      expect(asm, contains('__chanCreate'));
      expect(asm, contains('__spawn'));
    });

    test('create says which end the caller keeps (PM-708)', () {
      // The out end when the in end goes to spawn (1), the in end when the
      // out end does (2), and 0 for a channel kept whole
      final asm = compileSource(prog('(u32@ a, @u32 b) = chan.create();\n'
          '    if (!spawn worker(wJobs, wAnswers)) return 1;'));
      final keeps = RegExp(r'LD\s+R1, (\d)\s+; Imm4 load \(\d\)\n\s+RCALL\s+___chanCreate')
          .allMatches(asm)
          .map((m) => m.group(1))
          .toList();
      expect(keeps, ['1', '2', '0']);
    });

    test("a process's image: its ends on channels 2 and 3", () {
      compileSource(prog('spawn worker(wJobs, wAnswers);'), process: 'worker');
      expect(compileErrorOf(prog(''), process: 'nope'), contains("the program has no process 'nope'"));
    });

    test('spawn is checked', () {
      expect(compileErrorOf(prog('spawn worker(wJobs, wAnswers); wJobs.count();')),
          contains("'wJobs' went to the child with spawn"));
      expect(compileErrorOf(prog('spawn worker(wAnswers, wJobs);')),
          contains('argument 1 of spawn worker is a receiving end (@u32), and this is a sending end (u32@)'));
      expect(compileErrorOf(prog('spawn main(wJobs, wAnswers);')),
          contains("'main' is a function; spawn starts a process"));
      expect(compileErrorOf(prog('spawn worker(wJobs);')), contains("process 'worker' takes 2 ends, and is given 1"));
      expect(compileErrorOf('process p(u32 k) { }\nu32 main() { spawn p(3); return 0; }'),
          contains('takes channel ends only'));
    });

    test('create gives a pair', () {
      expect(compileErrorOf('u32 main() { (u32@ a, u32@ b) = chan.create(); return 0; }'),
          contains('gives the two ends of one channel'));
      expect(compileErrorOf('u32 main() { u32@ a = chan.create(); return 0; }'),
          contains("gives a channel's two ends"));
    });
  });

  group('asm prototypes', () {
    test('a prototype with no definition must be marked asm', () {
      expect(compileErrorOf('u32 f(u32 a);\n${wrapMain('f(1);')}'),
          contains("'f' is declared but never defined"));
      expect(compileErrorOf('type P { u32 x; };\nu32 P.get();\nvoid main() { }'),
          contains("'P.get' is declared but never defined"));
      final asm = compileSource('asm u32 f(u32 a);\n${wrapMain('u32 r = f(1);')}');
      expect(asm, contains('RCALL   _f'));
    });

    test('a prototype defined later is fine', () {
      expect(compileErrorOf('u32 f(u32 a);\n${wrapMain('f(1);')}u32 f(u32 a) { return a; }'),
          isNull);
    });

    test('asm and an Action definition conflict', () {
      expect(compileErrorOf('asm u32 f(u32 a);\nu32 f(u32 a) { return a; }\nvoid main() { }'),
          contains("declared 'asm' but is also defined"));
    });

    test('an asm routine may return a tuple', () {
      final asm = compileSource('asm (u32, u32) f(u32 a);\n'
          '${wrapMain('(u32 x, u32 y) = f(1);')}');
      expect(asm, contains('RCALL   _f'));
    });

    test('asm must be followed by a prototype', () {
      expect(compileErrorOf('asm u32 x;\nvoid main() { }'),
          contains("'asm' must be followed by a function prototype"));
      expect(compileErrorOf('asm u32 f() { return 1; }\nvoid main() { }'),
          contains("'asm' must be followed by a function prototype"));
    });
  });

  group('several return values', () {
    test('up to four come back in R1-R4, and more on the stack', () {
      final four = compileSource('(u32, u32, u32, u32) f() { return (1, 2, 3, 4); }\n'
          '${wrapMain('(u32 a, u32 b, u32 c, u32 d) = f();')}');
      expect(four, isNot(contains('stack results')));
      final five = compileSource('(u32, u32, u32, u32, u32) f() { return (1, 2, 3, 4, 5); }\n'
          '${wrapMain('(u32 a, u32 b, u32 c, u32 d, u32 e) = f();')}');
      expect(five, contains('It goes back on the stack'));
      expect(five, contains('Value 5, from the stack'));
      expect('Release stack results'.allMatches(five).length, 1);
    });

    test('a record comes back as a reference', () {
      final asm = compileSource('type P { u32 x; u32 y; }\n'
          '(P, u32) f() { return (P.create(x: 1), 2); }\n'
          'P g;\n'
          '${wrapMain('(P p, _) = f(); (g, _) = f(); u32 n = p.x + g.y; p.destroy(); g.destroy();')}');
      expect(asm, contains('RCALL   _f'));
    });

    test('a number kept as a bool becomes 0 or 1', () {
      const store = 'Store as a bool: 0 or 1';
      expect(
          compileSource('(u32, u32) f(u32 x) { return (x, 2); }\nbool g;\n${wrapMain('(g, _) = f(1);')}'),
          contains(store));
      expect(
          compileSource('(bool, u32) f(u32 x) { return (x, 2); }\n${wrapMain('(bool g, _) = f(1);')}'),
          contains(store));
      expect(
          compileSource('(bool, u32) f(u32 x) { return (x == 1, 2); }\n${wrapMain('(bool g, _) = f(1);')}'),
          isNot(contains(store)));
    });
  });

  group('small results and strings given to a caller', () {
    test('a small result keeps its low bits, where it may not fit (AT-744)', () {
      String body(String f) {
        final asm = compileSource('$f\n${wrapMain('u32 n = f(256);')}', optimize: false);
        return asm.substring(asm.indexOf('_f:'), asm.indexOf('_main:'));
      }

      expect(body('u8 f(u32 x) { return x; }'), contains('u8(...): keep the low byte'));
      expect(body('s16 f(u32 x) { return x + 1; }'), contains('s16(...): sign-extend'));
      for (final f in [
        'u8 f(u32 x) { return 7; }',
        'u8 f(u32 x) { return x & 15; }',
        'u8 f(u32 x) { u8 a = 3; return a; }',
        'u16 f(u32 x) { u8 a = 3; return a; }',
        'u8 f(u32 x) { return x == 3; }',
        'u32 f(u32 x) { return x; }',
      ]) {
        expect(body(f), isNot(contains('(...):')));
      }
    });

    test('a string given to a string out[] is copied into the caller\'s', () {
      final asm = compileSource('void f(string out[]) { out = "abc"; }\n'
          '${wrapMain('string s[8]; f(s);')}');
      expect(asm, contains('Copy next byte'));
      expect(compileErrorOf('void f(string out[]) { out = "abc"; }\n${wrapMain('f("x");')}'),
          contains("it changes its parameter 'out'"));
    });

    test('an inline function has a result of its own', () {
      expect(
          compileErrorOf('inline u32 one(u32 x) { return x + 1; }\n'
              '(u32, u32) f() { u32 a = one(3); return (a, 2); }\n${wrapMain('(u32 a, _) = f();')}'),
          isNull);
    });
  });

  group('onerror (AT 2.4)', () {
    const e = 'error Bad;\nu32 n;\nvoid f(u32 a) { n = a; }\n';
    String body(String code) {
      final asm = compileSource('$e(u32, Err) g(Err given) { $code }\n${wrapMain('_ = g(Err.none);')}',
          optimize: false);
      return asm.substring(asm.indexOf('_g:'), asm.indexOf('._epilogue_g:'));
    }

    int calls(String code) => 'RCALL   _f'.allMatches(body(code)).length;
    int tests(String code) => 'FBRA'.allMatches(body(code)).length;

    test('it runs when an error is returned, and is tested only when that is not known', () {
      expect(calls('onerror f(1); return (1, Err.none);'), 0);
      expect(calls('onerror f(1); return (1, Bad.make());'), 1);
      expect(tests('onerror f(1); return (1, Bad.make());'), 0);
      expect(calls('onerror f(1); return (1, given);'), 1);
      expect(tests('onerror f(1); return (1, given);'), greaterThan(0));
    });

    test('several in a row have one test', () {
      expect(tests('onerror f(1); onerror f(2); return (1, given);'), tests('onerror f(1); return (1, given);'));
      expect(calls('onerror f(1); onerror f(2); return (1, given);'), 2);
    });

    test('the end of its block, break and continue leave it out', () {
      expect(
          calls('while (n < 3) { onerror f(1); if (n == 1) break; if (n == 2) return (1, Bad.make()); n += 1; } '
              'return (1, Err.none);'),
          1);
    });

    test('where it may be', () {
      const w = {
        '(Err, u32) g() { onerror f(1); return (Err.none, 1); }': 'whose last result is an Err',
        'u32 g() { onerror f(1); return 1; }': 'whose last result is an Err',
        'Err g() { { onerror f(1); } return Err.none; }': "no 'return' after it leaves its block",
        'Err g() { onerror { defer f(1); } return Err.none; }': "cannot contain another 'defer'",
        '(u32[], Err) g(Err x) { u32 a[] = u32.createArray(2); onerror a.destroyArray(); defer a[0] = 1; '
            'return (a, x); }': "uses it after that, when it is the caller's",
      };
      w.forEach((g, msg) => expect(compileErrorOf('$e$g\n${wrapMain('n = 1;')}'), contains(msg), reason: g));
    });
  });

  group('type aliases', () {
    test('an alias is interchangeable with its type', () {
      expect(
          compileErrorOf('''
            type size_t = u32;
            type Pos = Point;
            type Point { s32 x; }
            type Op = fn(u32) -> u32;
            type F = Op;
            u32 inc(u32 v) { return v + 1; }
            size_t g(u32 v) { return v; }
            void Pos.zero() { this.x = 0; }
            void main() {
              size_t n = g(3);
              u32 m = n;
              Pos p;
              p.zero();
              F f = inc;
              Pos h = Pos.create();
              h.destroy();
              size_t a[] = size_t.createArray(2);
              a.destroyArray();
              verify(sizeof(size_t) == 4, "size");
              verify(sizeof(Pos) == 4, "size");
            }
          '''),
          isNull);
    });

    test('a signed alias is signed', () {
      final ops = mnemonics(compileSource('type delta = s32;\n${wrapMain('delta d = -8; d = d / 2;')}'));
      expect(ops, contains('SDIV'));
    });

    test('alias errors', () {
      expect(compileErrorOf('type B = u8[4];\nvoid main() { }'), contains('cannot alias an array'));
      expect(compileErrorOf('type A = B;\ntype B = A;\nvoid main() { }'), contains('refers to itself'));
      expect(compileErrorOf('type A = Nope;\nvoid main() { }'), contains("unknown type 'Nope'"));
      expect(compileErrorOf('type A = u8;\ntype A = u16;\nvoid main() { }'), contains('already defined'));
      expect(compileErrorOf('type P { u32 x; };\ntype P = u32;\nvoid main() { }'),
          contains("type 'P' is already defined"));
    });
  });

  group('constants (Go rules)', () {
    test('an untyped constant must fit the type it is used as', () {
      expect(compileErrorOf(wrapMain('u32 m = ~0;')),
          contains('the constant -1 does not fit in u32'));
      expect(compileErrorOf(wrapMain('u8 b = 300;')),
          contains('the constant 300 does not fit in u8'));
      expect(compileErrorOf(wrapMain('u8 b = 1; b = 256;')), contains("assignment to 'b'"));
      expect(compileErrorOf(wrapMain('u8 b = 1; b += 300;')), contains("'+=' on 'b'"));
      expect(compileErrorOf(wrapMain('u32 x = 1; if (x < -1) { x = 2; }')),
          contains("operand of '<'"));
      expect(compileErrorOf('void f(u8 a) { }\n${wrapMain('f(256);')}'),
          contains('argument 1'));
      expect(compileErrorOf('u8 f() { return 256; }\n${wrapMain('f();')}'),
          contains("return value of 'f'"));
      expect(compileErrorOf(wrapMain('u8 b = 1; switch (b) { case 300: break; }')),
          contains('case label'));
      expect(compileErrorOf('u8 g = 256;\n${wrapMain('')}'),
          contains("global variable 'g'"));
    });

    test('values that fit are accepted', () {
      expect(
          compileErrorOf(wrapMain(
              'u32 m = 0xFFFFFFFF; s32 n = -1; u8 b = 255; s8 c = -128; s32 x = 1; if (x < -1) { x = 2; }')),
          isNull);
      expect(compileErrorOf(wrapMain('u32 x = (1 << 40) >> 20;')), isNull);
    });

    test('a const has its declared type and must fit it', () {
      expect(compileErrorOf('const u32 X = -1;\n${wrapMain('')}'),
          contains("constant 'X': the value -1 does not fit in u32"));
      expect(compileErrorOf('const u8 A = 200;\n${wrapMain('u32 x = A + A;')}'),
          contains('overflows u8'));
      expect(compileErrorOf('const s32 N = -5;\n${wrapMain('s32 x = N * 2;')}'), isNull);
    });

    test('constant operations are folded exactly', () {
      final asm = compileSource(wrapMain('u32 r = 0; if (-1 < 0) { r = 1; } else { r = 2; }'));
      expect(mnemonics(asm), isNot(contains('SLE')));
      expect(asm, isNot(contains('LD      R1, 2')));
      expect(compileErrorOf(wrapMain('u32 x = 5 / 0;')),
          contains('division by zero in constant expression'));
      expect(compileErrorOf(wrapMain('u32 y = 3; u32 x = y / 0;')), contains('division by zero'));
    });
  });

  group('reference flow analysis', () {
    const point = 'type P { u32 x; };\n';
    String prog(String body, [String before = '']) => '$point$before${wrapMain(body)}';

    test('a destroyed or unset reference is empty', () {
      expect(compileErrorOf(prog('P p = P.create(); p.destroy(); p.x = 1;')),
          contains("'p' is empty here"));
      expect(compileErrorOf(prog('u32 a[]; a[0] = 1;')), contains("'a' is empty here"));
      expect(compileErrorOf(prog('ref P p; p.x = 1;')), contains("'p' is empty here"));
      expect(compileErrorOf(prog('P p = P.create(); ref P q; q = p; q.destroy(); q.unset(); q.x = 1;')),
          contains("'q' is empty here"));
    });

    test('moves are followed through branches', () {
      expect(
          compileErrorOf(
              prog('P p = P.create(); ref P q; u32 c = 1; if (c == 1) { q = p; } p.x = 1;')),
          contains("'p' may have been moved"));
      expect(
          compileErrorOf(prog(
              'P p = P.create(); ref P q; u32 c = 1; if (c == 1) { q = p; } else { p.x = 1; }')),
          isNull);
      expect(compileErrorOf(prog('u32 a[] = u32.createArray(3); u32 b[] = a; a[0] = 1;')),
          contains("'a' was moved"));
    });

    test('exists() narrows a reference', () {
      const find = 'P find(u32 k) { if (k == 0) { ref P none; return none; } return P.create(); }\n';
      expect(compileErrorOf(prog('P p = find(1); p.x = 1;', find)),
          contains("'p' may be empty here; check it with 'p.exists()' first"));
      expect(compileErrorOf(prog('P p = find(1); if (p.exists()) { p.x = 1; }', find)), isNull);
      expect(compileErrorOf(prog('P p = find(1); if (!p.exists()) { return; } p.x = 1;', find)),
          isNull);
      expect(compileErrorOf(prog('ref P p; if (!p.exists()) { p = P.create(); } p.x = 1;')), isNull);
      expect(compileErrorOf(prog('P p = find(1); if (p.exists() && p.x == 0) { p.x = 2; }', find)),
          isNull);
    });

    test('a function whose every return is valid gives valid references', () {
      expect(compileErrorOf(prog('P p = make(); p.x = 1;', 'P make() { return P.create(); }\n')),
          isNull);
      expect(
          compileErrorOf(prog('P p = make(3); p.x = 1;',
              'P make(u32 n) { if (n == 0) { return P.create(); } return make(n - 1); }\n')),
          isNull);
    });

    test('loops are followed to a fixed point', () {
      expect(
          compileErrorOf(prog(
              'u32 a[] = u32.createArray(3); u32 i = 0; while (i < 3) { a[i] = i; if (i == 1) { a.destroyArray(); } i += 1; }')),
          contains("'a' may be empty here"));
    });

    test('references from globals may be empty', () {
      expect(compileErrorOf('u32 g[];\n${wrapMain('u32 d[] = g; d[0] = 1;')}'),
          contains("'d' may be empty here"));
    });

    test('0 for a record parameter is an error', () {
      expect(compileErrorOf(prog('use(0);', 'void use(P a) { a.x = 1; }\n')),
          contains("argument 1 of 'use' is 0"));
    });
  });

  group('run-time reference checks', () {
    const prog = 'type P { u32 x; };\nref P g;\nu32 arr[];\n'
        'void main() { g.x = 1; arr[0] = 2; u32 n = arr.len; }\n';

    test('references in globals are checked before use', () {
      final asm = compileSource(prog);
      expect(asm, contains("Null reference trap (global 'g')"));
      expect(asm, contains("Null reference trap (global 'arr')"));
    });

    test('allocation failure traps', () {
      final asm = compileSource(wrapMain('u32 a[] = u32.createArray(4); a.destroyArray();'));
      expect(asm, contains('Null reference trap (allocation failed)'));
    });

    test('-fno-reference-check removes the checks', () {
      final asm = compileSource(prog, referenceCheck: false);
      expect(asm, isNot(contains('Null reference trap')));
    });
  });

  group('error locations', () {
    test('code generation errors name file, line and column', () {
      final err = compileErrorOf('void main() {\n    u8 b = 300;\n}\n')!;
      expect(err, matches(r'main\.act:2:\d+: variable .b.: the constant 300'));
      final flow = compileErrorOf('type P { u32 x; };\nvoid main() {\n'
          '    P p = P.create();\n    p.destroy();\n    p.x = 1;\n}\n')!;
      expect(flow, matches(r'main\.act:5:\d+: '));
      expect(compileErrorOf('u32 f(u32 a);\nvoid main() { }\n'),
          matches(r'main\.act:1:\d+: .f. is declared but never defined'));
    });
  });

  group('bool, true and false', () {
    test('true and false are 1 and 0', () {
      expect(compileErrorOf(wrapMain('u32 n = true + true; bool z = false;')), isNull);
      expect(compileErrorOf(wrapMain('u32 true = 2;')), contains('true'));
    });

    test('a bool constant must be 0 or 1', () {
      expect(compileErrorOf(wrapMain('bool b = 2;')),
          contains('the constant 2 does not fit in bool'));
      expect(compileErrorOf(wrapMain('bool b = true; if (b == 2) { }')), contains('bool'));
    });

    test('other values are stored as 0 or 1', () {
      final asm = compileSource(wrapMain('u32 x = 7; bool b = x; bool c = x > 3;'));
      expect('Store as a bool'.allMatches(asm).length, 1);
    });

    test('-D cannot redefine true or false', () {
      expect(compileErrorOf(wrapMain(''), defines: ['true=0']), contains('cannot be redefined'));
    });
  });

  group('reference fields', () {
    const node = 'type N { u32 v; ref N next; u32 d[]; };\n';

    test('layout: a reference field is one pointer', () {
      expect(compileErrorOf('${node}verify(sizeof(N) == 12, "size");\n${wrapMain('')}'), isNull);
    });

    test('ref needs a user-defined type', () {
      expect(compileErrorOf('type N { ref u32 x; };\n${wrapMain('')}'),
          contains("'ref' needs a user-defined type"));
    });

    test('a value stored on the stack cannot go in a reference field', () {
      expect(compileErrorOf('$node${wrapMain('N a = N.create(); N s; a.next = s;')}'),
          contains("to reference field 'next'"));
    });

    test('storing a variable in a field moves it', () {
      expect(compileErrorOf('$node${wrapMain('N a = N.create(); N b = N.create(); a.next = b; b.v = 1;')}'),
          contains("'b' was moved"));
    });

    test('uses through a field are checked at run time', () {
      final asm = compileSource('$node${wrapMain('N a = N.create(); a.next.v = 1; a.d[0] = 2;')}');
      expect(asm, contains("Null reference trap (field 'next')"));
      expect(asm, contains("Null reference trap (field 'd')"));
      expect(asm, contains('Dynamic heap out-of-bounds trap (d)'));
    });
  });

  group('allocation', () {
    test('allocations are zeroed', () {
      final asm = compileSource(wrapMain('u32 a[] = u32.createArray(4); a.destroyArray();'));
      expect(asm, contains('_rt_alloc_zero'));
    });
  });

  group('++ and --', () {
    const program = """
type P { u8 a; u16 row[3]; };
fast u32 ticks;
u32 bound @ 0x8000;
u8 grid[2][3];
void main() {
    u32 x = 3;
    P p;
    x++;
    p.a--;
    p.row[x]++;
    ticks++;
    bound--;
    grid[1][2]++;
}
""";
    test('give the code of += 1 and -= 1', () {
      final long = program.replaceAll('++;', ' += 1;').replaceAll('--;', ' -= 1;');
      for (final optimize in [true, false]) {
        expect(mnemonics(compileSource(program, optimize: optimize)),
            mnemonics(compileSource(long, optimize: optimize)));
      }
    });
  });

  test('a compound assignment keeps the flat index of two dimensions in R2', () {
    // Each index is read into R3
    final body = functionBody(
        compileSource('u8 g[2][3];\nvoid main() { g[1][2] += 4; }'), 'main');
    expect(body, contains('ADD     R2, R3'));
    expect(body, isNot(contains('POP32   R3')));
  });

  group('undeclared functions', () {
    test('a call to a function nothing declares is an error', () {
      expect(compileErrorOf(wrapMain('u32 x = add(1, 2);')),
          contains("'add' is not declared; import the file that defines it"));
    });

    test('an asm prototype promises the routine', () {
      expect(compileErrorOf('asm u32 add(u32 a, u32 b);\n${wrapMain('u32 x = add(1, 2);')}'), isNull);
    });
  });

  group('warnings and information', () {
    test('notes carry their location and severity', () {
      final cg = CodeGen();
      cg.note(NoteSeverity.info, 'just so you know', VarAccessNode('x')..loc = 'a.act:3:4');
      expect(cg.notes.single.format('action'), equals('action: info: a.act:3:4: just so you know'));
      final d = Diagnostic.fromNote(cg.notes.single);
      expect(d.severity, equals(DiagnosticSeverity.info));
      expect(d.line, equals(3));
      expect(d.message, equals('just so you know'));
    });
  });

  group('--type program (ParticleMan)', () {
    test('writes the image header at the program base, and no vector table', () {
      final asm = compileSource('u32 main() { return 7; }', type: 'program');
      expect(asm, contains('.include "lib/particleman/abi/abi.inc"'));
      expect(asm, contains('.org    PmWorkerProgramBase'));
      expect(asm, contains('_PmImageStart:'));
      expect(asm, contains('.word   PmImageMagic'));
      expect(asm, contains('BRA     _start'));
      expect(asm, contains('.half   PmImageFormatVersion, PmKindProgram'));
      expect(asm, contains('.word   __image_end - _PmImageStart'));
      // The image is named after its first source file (main.act here)
      expect(asm, contains('.asciz  "main"'));
      expect(asm, isNot(contains('_vector_reset')));
      expect(asm, isNot(contains('TRAP_STRIDE_BYTES')));
      // The image ends on a whole word
      final lastLine = asm.trimRight().split('\n').last;
      expect(lastLine, contains('.align  4'));
      expect(lastLine, contains('whole number of words'));
    });

    test('the startup code calls main and exits with its result', () {
      final asm = compileSource('u32 main() { return 7; }', type: 'program');
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('TRAP    0'));
      expect(start, contains('RCALL   _main'));
      expect(start, isNot(contains('LD      R1, 0')));
      expect(start, isNot(contains('R15')), reason: 'the worker stub sets the stack pointer');
      final main = functionBody(asm, 'main');
      expect(main, contains('PUSH32  R14'));
      expect(main, contains('RRET'));
      expect(main, isNot(contains('._halt_main')));
    });

    test('a main that returns nothing exits with status 0', () {
      final asm = compileSource('void main() { }', type: 'program');
      final start = asm.substring(asm.indexOf('_start:'));
      expect(start, contains('LD      R1, 0'));
      expect(start.indexOf('LD      R1, 0'), lessThan(start.indexOf('TRAP    0')));
    });

    test('fast globals start above the worker stub\'s zero-page words', () {
      final asm = compileSource('''
        fast u32 first;
        fast u32 second;
        void main() { first = 1; second = 2; }
      ''', type: 'program');
      final main = functionBody(asm, 'main');
      expect(main, contains('LD      R14, $PmProgramZeroPageBase'));
      expect(main, contains('LD      R14, ${PmProgramZeroPageBase + 4}'));
    });

    test('a program needs main, and its handlers are on vectors 5 to 13', () {
      expect(() => compileSource('u32 f() { return 1; }', type: 'program'),
          throwsA(isA<CompileError>()));
      for (final bad in ['trap(3) h() { }', 'mbox(4) h(u32 v, u32 s) { }', 'trap(14) h() { }']) {
        expect(
            () => compileSource('$bad void main() { }', type: 'program'),
            throwsA(isA<CompileError>()
                .having((e) => e.message, 'message', contains('a program has vectors 5 to 13'))));
      }
    });

    test('a program gives the worker stub the table of its handlers', () {
      final asm = compileSource(
          'trap(5) t() { }\nmbox(9) m(u32 v, u32 s) { }\nvoid main() { }', type: 'program');
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('RCALL   _main'));
      expect(start, contains('LOAD32  R12, _PmHandlers'));
      expect(start, contains('PmStubZpHandlerTableOffset'));
      final table = asm.substring(asm.indexOf('_PmHandlers:'));
      final words = RegExp(r'\.word   (\S+)').allMatches(table).take(16).map((m) => m[1]).toList();
      expect(words[5], '_trap_entry_5');
      expect(words[9], '_mbox_entry_9');
      expect(words.where((w) => w == '0').length, 14);
      expect(asm, contains('_trap_entry_5:\n    POP32   R14'));
    });

    test('the startup code gives the allocator the heap start the loader wrote', () {
      final asm = compileSource('u32 main() { return 7; }', type: 'program');
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('RCALL   _main'));
      expect(start, contains('LD      R14, 20'), reason: "the stub's HeapStart word");
      expect(start, contains('LOAD32  R13, _heap_ptr'));
      expect(start, contains('ST32    (R13), R1'));
    });

    test('zeroed globals go in the BSS after the image, the others stay in it', () {
      final asm = compileSource('''
        u32 count;
        u8 buf[5];
        u32 seven = 7;
        u32 zero = 0;
        void main() { count = seven; buf[0] = 1; zero = 2; }
      ''', type: 'program');
      expect(asm, contains('.define __bss_bytes 16'));
      expect(asm, contains('.word   __bss_bytes      ; BssBytes'));
      expect(asm, contains('_count: .reserve 4'));
      expect(asm, contains('_buf: .reserve 8'), reason: 'rounded up to a word');
      expect(asm, contains('_zero: .reserve 4'));
      expect(asm, contains('_seven:'));
      expect(asm, isNot(contains('_seven: .reserve')));
      // The image still ends on a whole word, before the BSS
      final lines = asm.trimRight().split('\n');
      final align = lines.lastIndexWhere((l) => l.contains('whole number of words'));
      expect(lines.sublist(align + 1).where((l) => l.trim().isNotEmpty && !l.startsWith(';')),
          everyElement(contains('.reserve')));
    });

    test('a program with no zeroed globals has an empty BSS', () {
      final asm = compileSource('u32 seven = 7; u32 main() { return seven; }', type: 'program');
      expect(asm, contains('.define __bss_bytes 0'));
      expect(asm, isNot(contains('.reserve')));
    });

    test('the default output is unchanged: a vector table and no image header', () {
      final asm = compileSource('void main() { }');
      expect(asm, contains('_vector_reset'));
      expect(asm, isNot(contains('PmImageStart')));
      expect(asm, isNot(contains('abi.inc')));
      expect(functionBody(asm, 'main'), contains('._halt_main'));
    });

    test('the default output keeps zeroed globals in the image', () {
      final asm = compileSource('u32 count; void main() { count = 1; }');
      expect(asm, contains('_count:'));
      expect(asm, isNot(contains('.reserve')));
      expect(asm, isNot(contains('__bss_bytes')));
    });
  });

  group('--type os (ParticleMan)', () {
    test('writes the image header at the boot point, kind OS, and no vector table', () {
      final asm = compileSource('u32 main() { return 7; }', type: 'os');
      expect(asm, contains('.include "lib/particleman/abi/abi.inc"'));
      expect(asm, contains('.org    PmBootPoint'));
      expect(asm, contains('.word   PmImageMagic'));
      expect(asm, contains('BRA     _start'));
      expect(asm, contains('.half   PmImageFormatVersion, PmKindOs'));
      expect(asm, contains('.word   PmBootPoint'));
      expect(asm, isNot(contains('PmWorkerProgramBase')));
      expect(asm, isNot(contains('_vector_reset')));
      // The image ends on a whole word; the BSS (.reserve, after the image)
      // follows it: StubOS's vectors, kept (PM-704)
      final lines = asm.trimRight().split('\n');
      final image = lines.lastWhere((l) => l.trim().isNotEmpty &&
          !l.contains('.reserve') && !l.trimLeft().startsWith(';'));
      expect(image, contains('.align  4'));
      expect(lines.last, contains('_PmLoaderVectors: .reserve 240'));
    });

    test('the startup code sets the stack, calls main and returns to StubOS with TRAP 0', () {
      final asm = compileSource('u32 main() { return 7; }', type: 'os');
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('TRAP    0'));
      expect(start, contains('CPUINFO R15, CPUINFO_TCM_BYTES'));
      expect(start.indexOf('CPUINFO R15'), lessThan(start.indexOf('RCALL   _main')));
      expect(start, isNot(contains('LD      R14, 20')), reason: 'no worker stub, so no HeapStart word');
      final main = functionBody(asm, 'main');
      expect(main, contains('RRET'));
      expect(main, isNot(contains('._halt_main')));
    });

    test('the startup code zeroes the BSS before main: StubOS loads only the image', () {
      final asm = compileSource('u32 table[10]; void main() { table[1] = 1; }', type: 'os');
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('RCALL   _main'));
      expect(start, contains('LOAD32  R13, __image_end'));
      expect(start, contains('LOAD32  R12, __bss_bytes / 4'));
      expect(start, contains('ST32    (R13++), R0'));
      expect(start, isNot(contains('_heap_ptr')), reason: 'the allocator starts after the BSS by itself');
      expect(asm, contains('_table: .reserve 40'));
    });

    test('a main that returns nothing gives status 0', () {
      final asm = compileSource('void main() { }', type: 'os');
      final start = asm.substring(asm.indexOf('_start:'));
      expect(start.indexOf('LD      R1, 0'), lessThan(start.indexOf('TRAP    0')));
    });

    test('fast globals start at the bottom of the zero page: the OS owns it', () {
      final asm = compileSource('''
        fast u32 first;
        void main() { first = 1; }
      ''', type: 'os');
      expect(functionBody(asm, 'main'), contains('LD      R14, 4'));
    });

    test('an OS needs main, and may not handle vector 0 (it stays StubOS\'s)', () {
      expect(() => compileSource('u32 f() { return 1; }', type: 'os'),
          throwsA(isA<CompileError>().having((e) => e.message, 'message', contains("the OS has no 'main'"))));
      expect(
          () => compileSource('trap(0) onReset() { } void main() { }', type: 'os'),
          throwsA(isA<CompileError>().having((e) => e.message, 'message', contains('trap 0'))));
    });

    test('the startup code installs vectors 1-15 from the image (PM-632)', () {
      final asm = compileSource('trap(5) onFive() { } void main() { }', type: 'os');
      final start = asm.substring(asm.indexOf('_start:'), asm.indexOf('RCALL   _main'));
      expect(start, contains('DI'));
      expect(start, contains('LDI     R13, _PmOsVectors'));
      expect(start, contains('LDI     R12, PmVectorTableBase + PmVectorStride'));
      expect(start, contains('EI'));
      final slots = asm.substring(asm.indexOf('_PmOsVectors:'), asm.indexOf('_PmOsUnexpected:'));
      expect(slots, contains('LOAD_R14_32 _onFive'));
      expect('FAST_ENTER_TRAP'.allMatches(slots).length, 15);
      expect('LOAD_R14_32 _PmOsUnexpected'.allMatches(slots).length, 14);
      expect(asm, contains('_PmOsUnexpected:'));
      expect(asm, isNot(contains('_vector_reset')));
    });

    test("an unexpected trap records the trap's return PC (PM-632)", () {
      // LOAD_R14_32 has put the routine's own address in R14, so the trap's
      // return PC is the shadow's: XCHG brings it back, as lib/vectors.inc does
      final asm = compileSource('u32 main() { return 0; }', type: 'os');
      final routine = asm.substring(asm.indexOf('_PmOsUnexpected:'));
      expect(routine, contains('XCHG    R14'));
      expect(routine.indexOf('XCHG    R14'), lessThan(routine.indexOf('ST32    (R2), R14')));
      expect(routine, contains('HALT'));
    });
  });

  group('--type module (ParticleMan)', () {
    const mini = '''
      type Op = fn(u32) -> u32;
      u32 inc(u32 v) { return v + 1; }
      const Op ops[1] = {inc};
      u32 count = 3;
      u32 ModuleMain() {
        Op f = inc;
        string s[8] = "hi";
        u32 i = 0;
        count = ops[i](count) + f(s.len);
        return count;
      }
    ''';

    test('writes a header that loads anywhere and starts at ModuleMain', () {
      final asm = compileSource(mini, type: 'module');
      expect(asm, contains('.include "lib/particleman/abi/abi.inc"'));
      expect(asm, contains('.ifndef PmModuleBuildBase'));
      expect(asm, contains('.org    PmModuleBuildBase'));
      expect(asm, contains('BRA     _ModuleMain'));
      expect(asm, contains('.half   PmImageFormatVersion, PmKindMiniProgram'));
      expect(asm, contains('.word   _ModuleMain - _PmImageStart'));
      expect(asm, isNot(contains('_vector_reset')));
      expect(asm, isNot(contains('_start:')));
      expect(asm, isNot(contains('lib/alloc.asm')), reason: 'the allocator is its host\'s');
      final lastLine = asm.trimRight().split('\n').last;
      expect(lastLine, contains('.align  4'));
    });

    test('addresses are PC-relative (LEA), never LOAD32 of a label', () {
      final asm = compileSource(mini, type: 'module');
      final body = functionBody(asm, 'ModuleMain');
      expect(body, contains('LEA     R14, _count'));
      expect(body, contains('LEA     R14, _inc'));
      expect(body, contains('LEA     R14, _ops'));
      expect(RegExp(r'LEA     R14, \._str_').hasMatch(body), isTrue, reason: 'the string literal');
      expect(RegExp(r'LOAD32 +R\d+, [_.]').hasMatch(asm), isFalse);
      // A table of function values holds addresses: the packer relocates them
      expect(asm, contains('.word   _inc'));
    });

    test('the same source is unchanged without --type module', () {
      final asm = compileSource(mini.replaceAll('ModuleMain', 'main'));
      expect(functionBody(asm, 'main'), contains('LOAD32  R14, _count'));
      expect(asm, isNot(contains('LEA     R14')));
    });

    test('a module has ModuleMain, and no main, fast globals or trap handlers', () {
      Matcher error(String text) =>
          throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(text)));
      expect(() => compileSource('u32 f() { return 1; }', type: 'module'), error("no 'ModuleMain'"));
      expect(() => compileSource('void main() { } void ModuleMain() { }', type: 'module'),
          error("has no 'main'"));
      expect(() => compileSource('fast u32 t;\nvoid ModuleMain() { t = 1; }', type: 'module'),
          error('no zero page'));
      expect(() => compileSource('trap(3) onTick() { } void ModuleMain() { }', type: 'module'),
          error('trap handlers'));
    });

    test("a module allocates with its host's allocator, through the host import", () {
      final asm = compileSource('''
        type P { u32 x; };
        u32 ModuleMain() { P a = P.create(); a.x = 1; a.destroy(); return 0; }
      ''', type: 'module');
      expect(asm, isNot(contains('RCALL   _rt_')));
      final body = functionBody(asm, 'ModuleMain');
      expect(body, contains('LEA     R14, _PmImportSlot0'));
      expect(body, contains('LD      R12, 0'), reason: 'allocZero');
      expect(body, contains('LD      R12, 1'), reason: 'free');
      expect(asm, contains('.word   0, _PmImports - _PmImageStart, 0'),
          reason: 'the header, written again once the host was needed');
      final table = asm.substring(asm.indexOf('_PmImports:'));
      expect(table, contains('.asciz  "host"'));
      expect(table, contains('.half   1, 0'), reason: 'the host interface 1.0');
    });

    test('a module that does not allocate has no imports', () {
      final asm = compileSource('u32 ModuleMain() { return 1; }', type: 'module');
      expect(asm, contains('.word   0, 0, 0'));
      expect(asm, isNot(contains('_PmImports')));
    });
  });

  group('global strings with starting values (AT 1.3)', () {
    const n = 'const string N = "abc";\n';
    String start(String asm) =>
        asm.substring(asm.indexOf('_program.start.code:'), asm.indexOf('._epilogue_program.start.code:'));

    test('a const string is a starting value, by its name', () {
      final named = compileSource('${n}const string K = N;\nstring c[8] = K;\n${wrapMain('u32 a = K.len;')}');
      final plain = compileSource('${n}const string K = "abc";\nstring c[8] = "abc";\n${wrapMain('u32 a = K.len;')}');
      expect(named, equals(plain));
      expect(compileErrorOf('${n}string c[3] = N;\n${wrapMain('')}'), contains("does not fit in 'c'"));
      expect(compileErrorOf('const string A = B;\nconst string B = A;\n${wrapMain('')}'),
          contains('is given its own value'));
      expect(compileErrorOf('const u32 A = 1;\nconst string B = A;\n${wrapMain('')}'),
          contains('is given a string literal or another string constant'));
    });

    test('heap strings are made before main, and only when a program has some', () {
      final asm = compileSource('${n}string g[] = "hi";\nref string w[3] = {"a", N};\n${wrapMain('')}');
      expect(asm.indexOf('RCALL   _program.start.code'), lessThan(asm.indexOf('JUMP    _main')));
      expect(start(asm), contains('_g'));
      expect(start(asm), contains('_w'));
      expect(asm, isNot(contains('program.end.code')), reason: 'only a library ends');
      expect(compileSource('string g[];\n${wrapMain('')}'), isNot(contains('program.start.code')));
    });

    test('their values are constant strings that fit the dimensions', () {
      const c = 'starts as a string literal or a string constant';
      expect(compileErrorOf('string b[4];\nstring g[] = b;\n${wrapMain('')}'), contains(c));
      expect(compileErrorOf('string g[] = 5;\n${wrapMain('')}'), contains(c));
      expect(compileErrorOf('ref string w[1] = {"a", "b"};\n${wrapMain('')}'), contains("'w' has 1 element"));
      expect(compileErrorOf(wrapMain('ref string w[1] = {"a", "b"};')), contains("'w' has 1 element"));
      expect(compileErrorOf('string g[] = "a";\nu32 f() { return 1; }'), contains("has no 'main'"));
    });

    test('a string that is not on the heap is copied; an array is not (AT-731)', () {
      const t = 'type R { string s[]; u32 a[]; }\nstring b[8] = "abc";\nu32 v[3];\nstring g[];\nu32 h[];\n';
      for (final s in ['g = "x";', 'g = b;', 'string s[] = b; s.destroy();', 'R r = R.create(); r.s = "x";']) {
        expect(compileSource('$t${wrapMain(s)}'), contains('str_dup'), reason: s);
      }
      expect(compileSource('$t${wrapMain('string s[] = string.create(4); g = s;')}'), isNot(contains('str_dup')));
      compileSource('$t${wrapMain('string s[] = string.createArray(4); g = string.createArray(4);')}');
      expect(compileErrorOf('$t${wrapMain('g = 5;')}'), contains("'g' is a heap string, not the number 5"));
      for (final s in ['h = v;', 'u32 a[] = v;', 'R r = R.create(); r.a = v;']) {
        expect(compileErrorOf('$t${wrapMain(s)}'), contains('is not on the heap; make a new one'), reason: s);
      }
    });

    test('a size is a number', () {
      expect(compileErrorOf(wrapMain('string s[] = string.create("abc");')), contains('takes a size, a number'));
      expect(compileErrorOf(wrapMain('u32 s[] = u32.createArray("abc");')), contains('takes a size, a number'));
    });

    test('.len of a global heap string reads the string', () {
      final asm = compileSource('string g[];\n${wrapMain('g = string.create(4); u32 n = g.len;')}');
      expect(asm, contains("The heap string 'g' refers to"));
    });

    test('a library starts at its first call, and has an end (AT-733, AT-734)', () {
      const lib = 'string g[] = "hi";\npub u32 f() { return g.len; }\n';
      final asm = compileSource(lib, type: 'library');
      final d = asm.substring(asm.indexOf('_PmDispatch:'), asm.indexOf('_PmDispatchBad:'));
      expect(d, contains('JUMP.Z  R11, _PmDispatchStart'));
      expect(d, isNot(contains('R14')), reason: "R14 is the caller's return address");
      expect(asm, contains('RCALL   _program.start.code'));
      expect(asm, contains('RCALL   _program.end.code'));
      expect(asm, isNot(contains('LOAD32  R13')), reason: 'LOAD32 goes through R14');
      final module = compileSource('string g[] = "hi";\nu32 ModuleMain() { return g.len; }', type: 'module');
      expect(module.indexOf('RCALL   _program.start.code'), greaterThan(module.indexOf('_ModuleMain:')));
      expect(module, isNot(contains('program.end.code')));
    });
  });

  group("a package's init and teardown (AT 1.4)", () {
    String part(String asm, String f) =>
        asm.substring(asm.indexOf('_$f:'), asm.indexOf('._epilogue_$f:'));
    const main = 'void main() { }';
    String libraryError(String source) {
      try {
        compileSource(source, type: 'library');
      } on CompileError catch (e) {
        return e.message;
      }
      return '';
    }

    test('init runs before main, after the global strings are made', () {
      final asm = compileSource('string g[] = "a";\nvoid init() { g[0] = 1; }\n$main');
      expect(asm.indexOf('RCALL   _program.start.code'), lessThan(asm.indexOf('JUMP    _main')));
      final start = part(asm, 'program.start.code');
      expect(start.indexOf('_g'), lessThan(start.indexOf('RCALL   _init')));
      expect(compileSource(main), isNot(contains('program.start.code')));
    });

    test('nothing else calls them (AT-735)', () {
      for (final n in ['init', 'teardown']) {
        expect(compileErrorOf('void $n() { }\nvoid f() { $n(); }\n$main'), contains('cannot be called'));
        expect(compileErrorOf('pub void $n() { }\n$main'), contains("cannot be 'pub'"));
        expect(compileErrorOf('inline void $n() { }\n$main'), contains('is an ordinary function'));
      }
      expect(compileErrorOf('void init() { }\nu32 f() { return 1; }'), contains("has no 'main'"));
    });

    test('with parameters or a result they are ordinary functions', () {
      final asm = compileSource('u32 n;\nvoid init(u32 a) { n = a; }\nu32 teardown() { return n; }\n'
          'void main() { init(3); u32 a = teardown(); }');
      expect(asm, isNot(contains('program.start.code')));
      final both = compileSource('u32 n;\nvoid init() { n = 1; }\nvoid init(u32 a) { n = a; }\nvoid main() { init(3); }');
      expect(RegExp('RCALL').allMatches(part(both, 'program.start.code')).length, equals(1));
    });

    test('teardown runs when a mini program returns, not in a program (AT-737)', () {
      final p = compileSource('void teardown() { }\n$main');
      expect(p, isNot(contains('RCALL   _teardown')));
      for (final m in ['u32 ModuleMain() { return 3; }', 'void ModuleMain() { }']) {
        final asm = compileSource('void init() { }\nvoid teardown() { }\n$m', type: 'module');
        final entry = part(asm, 'ModuleMain');
        // The program's own may be expanded in place
        final at = [for (final f in ['start', 'body', 'end']) entry.indexOf('program.$f.code')];
        expect(at[0], greaterThan(0));
        expect(at[1], greaterThan(at[0]));
        expect(at[2], greaterThan(at[1]));
      }
      expect(compileSource('void init() { }\nu32 ModuleMain() { return 3; }', type: 'module'),
          isNot(contains('program.body.code')));
    });

    test("a library's call no OS, also through other functions (AT-736)", () {
      const f = 'pub u32 f() { return 1; }\n';
      for (final n in ['init', 'teardown']) {
        final asm = compileSource('${f}void $n() { }', type: 'library');
        expect(part(asm, n == 'init' ? 'program.start.code' : 'program.end.code'), contains('RCALL   _$n'));
        expect(asm, contains('_PmDispatchStart'));
        expect(libraryError('${f}void $n() { osCall(1, 2, 3, 4); }'),
            contains("a library's '$n' cannot call the OS"));
      }
      const deep = 'type T { u32 x; }\nvoid T.go() { osCall(1, 2, 3, 4); }\nvoid mid() { T t = {x: 1}; t.go(); }\n';
      expect(libraryError('$f${deep}void init() { mid(); }'), contains('mid calls T.go'));
      compileSource('$f${deep}void init() { }\nvoid other() { mid(); }', type: 'library');
      compileSource('${deep}void init() { mid(); }\nu32 ModuleMain() { return 1; }', type: 'module');
    });
  });

  group('the order of evaluation (AT 2.1)', () {
    const t = 'u32 total;\nu32 a[4];\nu32 f(u32 n) { total = n; return 0; }\nu32 g() { total = 9; return 0; }\n';

    test('the left side of an assignment first', () {
      for (final s in ['a[f(1)] = g();', 'a[f(1)] += g();', 'a[f(1)] = a[g()];']) {
        for (final optimize in [true, false]) {
          final asm = compileSource('$t${wrapMain(s)}', optimize: optimize);
          final main = asm.substring(asm.indexOf('_main:'));
          expect(main.indexOf('RCALL   _f'), lessThan(main.indexOf('RCALL   _g')), reason: s);
          expect('RCALL   _f'.allMatches(main).length, equals(1), reason: s);
        }
      }
    });

    test('a value the right side can change is kept', () {
      expect(compileSource('$t${wrapMain('a[total] = g();')}'), contains('Kept: worked out before'));
      expect(compileSource('$t${wrapMain('total += g();')}'), contains('The value before'));
    });

    test('nothing is kept when the order cannot be seen', () {
      for (final s in ['u32 i = 1; a[i] = g();', 'a[2] = g();', 'u32 n = 1; n += g();', 'a[total] = 5;']) {
        final asm = compileSource('$t${wrapMain(s)}');
        expect(asm, isNot(contains('Kept: worked out before')), reason: s);
        expect(asm, isNot(contains('The value before')), reason: s);
      }
    });
  });

  group("a type's own destroy (AT 1.5b)", () {
    const t = 'u32 n;\ntype Bar { u32 id; }\ntype Foo { Bar b; ref Bar r; Bar a[2]; string s[4]; }\n'
        'type Out { u32 z; ref Bar one; ref Bar many[2]; }\n';
    const own = '${t}void Bar.destroy() { n += this.id; }\n';

    test('runs first, and then the memory is freed', () {
      final asm = compileSource('${own}void main() { Bar b = Bar.create(); b.destroy(); }');
      final main = asm.substring(asm.indexOf('_main:'));
      final call = main.indexOf('RCALL   _Bar.destroy');
      expect(call, greaterThan(0));
      expect(main.indexOf('free', call), greaterThan(call));
      final without = compileSource('${t}void main() { Bar b = Bar.create(); b.destroy(); }');
      expect(without, isNot(contains('_Bar.destroy')));
    });

    test('a value stored in place: only its own, and an error without one', () {
      const uses = {
        'Bar q; q.destroy();': "it is a 'Bar' stored on the stack",
        'Foo f; f.b.destroy();': "cannot destroy 'f.b': it is stored inside its 'Foo'",
        'Foo f; f.a[1].destroy();': "cannot destroy 'f.a[...]': it is stored in its array",
        'Bar q[2]; q[1].destroy();': "cannot destroy 'q[...]': it is stored in its array",
      };
      for (final e in uses.entries) {
        expect(compileErrorOf('$t${wrapMain(e.key)}'), contains(e.value), reason: e.key);
        final asm = compileSource('$own${wrapMain(e.key)}');
        expect(asm, contains('RCALL   _Bar.destroy'), reason: e.key);
      }
    });

    test('what is not on the heap is not destroyed', () {
      const bad = {
        'Foo f; f.s.destroy();': "cannot destroy 'f.s': it is not on the heap",
        'u32 a[2]; a.destroyArray();': "cannot destroy 'a': it is not on the heap",
        'Foo f; f.b.id.destroy();': 'only values on the heap are destroyed',
      };
      for (final e in bad.entries) {
        expect(compileErrorOf('$t${wrapMain(e.key)}'), contains(e.value), reason: e.key);
      }
    });

    test('how it is declared', () {
      const form = "a type's own destroy is an ordinary method without parameters or a result: void Bar.destroy()";
      expect(compileErrorOf('${t}void Bar.destroy(u32 x) { }\nvoid main() { }'), contains(form));
      expect(compileErrorOf('${t}u32 Bar.destroy() { return 1; }\nvoid main() { }'), contains(form));
      expect(compileErrorOf('${t}void Bar.destroy() { this.destroy(); }\nvoid main() { }'),
          contains("cannot destroy borrowed reference parameter 'this'"));
      expect(compileErrorOf('${t}void Bar.destroyArray() { }\nvoid main() { }'),
          contains("'destroyArray' is built in for every type"));
    });

    test('an index with a call in it is worked out once', () {
      const f = '${t}u32 next() { n += 1; return n - 1; }\ntype H { u32 more[]; }\n';
      for (final s in [
        'ref Bar r[2]; r[next()].destroy();',
        'H h[2]; h[next()].more.destroyArray();',
        'H h[2]; h[next()].more.resize(4);',
        'H h[2]; h[next()].more[1] = 2;',
        'H h[2]; h[next()].more[1] += 2;',
      ]) {
        final asm = compileSource('$f${wrapMain(s)}', optimize: false);
        expect('RCALL   _next'.allMatches(asm).length, equals(1), reason: s);
      }
    });

    test('a compound assignment through a stored reference changes the field', () {
      for (final s in ['Out o; o.one.id += 1;', 'Out o; o.many[1].id += 1;']) {
        expect(compileSource('$t${wrapMain(s)}'), contains('Dereference pointer base'), reason: s);
      }
    });
  });

  group('defer (AT 1.5)', () {
    const d = 'u32 n;\nvoid f(u32 a) { n += a; n ^= 3; n += a; n ^= 5; n += a; }\n';
    int calls(String body, [String ret = 'void']) {
      final asm = compileSource('$d$ret g(u32 x) { $body }\nvoid main() { g(n); }');
      final g = asm.substring(asm.indexOf('_g:'), asm.indexOf('._epilogue_g:'));
      return RegExp('RCALL   _f').allMatches(g).length;
    }

    test('a copy at each way out, and none where control never goes', () {
      expect(calls('defer f(1);'), equals(1));
      expect(calls('defer f(1); if (x == 1) return; n = 2;'), equals(2));
      expect(calls('defer f(1); if (x == 1) return 1; return 2;', 'u32'), equals(2));
      expect(calls('defer f(1); if (x == 1) { return 1; } else { return 2; }', 'u32'), equals(2));
      expect(calls('while (x < 9) { defer f(1); x += 1; if (x == 3) continue; if (x == 5) break; n = 1; }'),
          equals(3));
      // A break leaves the loop, not the function
      expect(calls('defer f(1); while (true) { if (x == 3) break; x += 1; }'), equals(1));
    });

    test('a return works out its value first', () {
      final asm = compileSource('${d}u32 g() { defer f(1); return n; }\nvoid main() { g(); }');
      final g = asm.substring(asm.indexOf('_g:'), asm.indexOf('._epilogue_g:'));
      expect(g.indexOf('PUSH32  R1'), lessThan(g.indexOf('RCALL   _f')));
      expect(g.lastIndexOf('POP32   R1'), greaterThan(g.indexOf('RCALL   _f')));
    });

    test('what deferred code may not do', () {
      const w = {
        'defer { return; }': "cannot leave its block with 'return'",
        'while (true) { defer break; }': "cannot leave its block with 'break'",
        'while (true) { defer { if (n == 1) continue; } }': "cannot leave its block with 'continue'",
        'defer { defer f(1); }': "cannot contain another 'defer'",
        'if (n == 1) defer f(1);': 'write it in the block',
        'defer u32 a = 1;': 'would be gone at once',
        'onerror f(1);': 'never runs: no',
        'onerror f(1); return;': 'only for a function whose last result is an Err',
      };
      w.forEach((code, msg) => expect(compileErrorOf('$d${wrapMain(code)}'), contains(msg), reason: code));
      compileSource('$d${wrapMain('defer { while (true) { if (n == 1) break; n -= 1; } }')}');
    });

    test('a value it destroys is not moved, destroyed or returned before', () {
      const s = 'string g[];\nvoid main() { string s[] = "a"; defer s.destroy();';
      expect(compileErrorOf('$s g = s; }'), contains('was moved'));
      expect(compileErrorOf('$s s.destroy(); }'), contains('run when its block is left at 2:'));
      expect(compileErrorOf('string[] f() { string s[] = "a"; defer s.destroy(); return s; }\nvoid main() { }'),
          contains("'s' is returned here, but the 'defer' at 1:"));
      compileSource('u32 f() { string s[] = "a"; defer s.destroy(); return s.len; }\nvoid main() { }');
    });

    test('its names are those seen where it is written', () {
      const f = 'u32 g;\nvoid main() { u32 a = 1; defer g = a; { u32 a = 2; g += a; return; } }';
      const plain = 'u32 g;\nvoid main() { u32 a = 1; { u32 b = 2; g += b; { g = a; } return; } }';
      expect(mnemonics(compileSource(f)), equals(mnemonics(compileSource(plain))));
    });
  });

  group('--type library (ParticleMan)', () {
    const calc = '''
      u32 calls = 0;
      u32 helper(u32 x) { return x + 1; }
      pub u32 add(u32 a, u32 b) { return helper(a) + b - 1; }
      pub u32 count() { calls = calls + 1; return calls; }
    ''';

    test('writes a library header: its entry is the dispatcher, with exports and a version', () {
      final asm = compileSource(calc, type: 'library');
      expect(asm, contains('BRA     _PmDispatch'));
      expect(asm, contains('.half   PmImageFormatVersion, PmKindLibrary'));
      expect(asm, contains('.word   _PmDispatch - _PmImageStart'));
      expect(asm, contains('.word   _PmExports - _PmImageStart, 0, 0'));
      expect(asm, contains('.half   1, 0'), reason: 'a new library is version 1.0');
      expect(asm, isNot(contains('lib/alloc.asm')));
      expect(RegExp(r'LOAD32 +R\d+, [_.]').hasMatch(asm), isFalse, reason: 'position-independent');
    });

    test('the dispatcher checks the index, then branches to each pub function in order', () {
      final asm = compileSource(calc, type: 'library');
      final d = asm.substring(asm.indexOf('_PmDispatch:'), asm.indexOf('_PmDispatchBad:'));
      expect(d, contains('LD      R13, 2'), reason: 'two exports');
      expect(d, contains('SLT     R11, R13'));
      expect(d, contains('JUMP.Z  R11, _PmDispatchBad'));
      expect(d, contains('JTBL    R12, 4'));
      expect(d.indexOf('BRA     _add'), lessThan(d.indexOf('BRA     _count')));
      expect(d, isNot(contains('_helper')), reason: 'helper is not pub');
      expect(d, isNot(contains('R14')), reason: 'R14 is the caller\'s return address');
      final bad = asm.substring(asm.indexOf('_PmDispatchBad:'));
      expect(bad, contains('LD      R1, 0'));
      expect(bad, contains('RRET'));
    });

    test('the export table gives the count, the dispatcher and each name', () {
      final asm = compileSource(calc, type: 'library');
      final t = asm.substring(asm.indexOf('_PmExports:'));
      expect(t, contains('.word   2'));
      expect(t, contains('.word   _PmExportName0 - _PmImageStart'));
      expect(t, contains('.asciz  "add"'));
      expect(t, contains('.asciz  "count"'));
    });

    test('the .exports file keeps indices and gives the version', () {
      final asm = compileSource(calc,
          type: 'library', extraFiles: {'main.exports': 'version 2.3\ncount\n'});
      final d = asm.substring(asm.indexOf('_PmDispatch:'), asm.indexOf('_PmDispatchBad:'));
      expect(d.indexOf('BRA     _count'), lessThan(d.indexOf('BRA     _add')),
          reason: 'count keeps index 0; add, new, comes after it');
      expect(asm, contains('.half   2, 3'));
    });

    test('the compiler writes the .exports file, adding new exports at the end', () {
      final dir = Directory.systemTemp.createTempSync('action_lib_');
      try {
        final src = File('${dir.path}/calc.act')..writeAsStringSync(calc);
        final opts = CompileOptions(includeDirs: [dir.path], type: 'library');
        compile([src.path], options: opts);
        final file = File('${dir.path}/calc.exports');
        expect(file.existsSync(), isTrue);
        expect(ExportsFile.parse(file.readAsStringSync(), file.path).names, ['add', 'count']);
        src.writeAsStringSync('pub u32 first() { return 1; }\n$calc');
        compile([src.path], options: opts);
        final again = ExportsFile.parse(file.readAsStringSync(), file.path);
        expect(again.names, ['add', 'count', 'first']);
        expect(again.version, (1, 0));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    group('an overloaded function', () {
      const one = 'pub u32 put(u32 a) { return a; }\n';
      const two = '${one}pub u32 put(u32 a, u8 b[]) { return a + b[0]; }\n';
      String build(String src, [String? exports]) => compileSource(src,
          type: 'library', extraFiles: {if (exports != null) 'main.exports': exports});
      Matcher error(String text) =>
          throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(text)));

      test('exports each version, and the .exports file is read back (AT 1.1c)', () {
        final dir = Directory.systemTemp.createTempSync('action_lib_');
        try {
          final src = File('${dir.path}/io.act')..writeAsStringSync(two);
          final opts = CompileOptions(includeDirs: [dir.path], type: 'library');
          final first = compile([src.path], options: opts);
          final file = File('${dir.path}/io.exports');
          expect(ExportsFile.parse(file.readAsStringSync(), file.path).names,
              ['put(u32)', 'put(u32, u8[])']);
          expect(compile([src.path], options: opts), first);
        } finally {
          dir.deleteSync(recursive: true);
        }
      });
      test('a listed function that gets another version is named by hand', () {
        expect(() => build(two, 'version 1.0\nput\n'),
            error("write the one it was in its place, 'put(u32)' or 'put(u32, u8[])'"));
        final asm = build(two, 'version 1.0\nput(u32, u8[])\n');
        final d = asm.substring(asm.indexOf('_PmDispatch:'), asm.indexOf('_PmDispatchBad:'));
        expect(d.indexOf('BRA     _put..u32.u8_a'), lessThan(d.indexOf('BRA     _put..u32 ')));
      });
      test('a version that is gone is an error, and the last one left gets its plain name', () {
        expect(() => build(one, 'version 2.0\nput(u32)\n'), error("write 'put' in its place"));
        expect(() => build(one, 'version 1.0\nput\nput(u32, u8[])\n'),
            error("'put(u32, u8[])' is export 1 in the library's .exports file, but is no longer"));
      });
    });

    test('a library has pub functions, keeps its listed exports, and has no main', () {
      Matcher error(String text) =>
          throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(text)));
      expect(() => compileSource('u32 f() { return 1; }', type: 'library'),
          error('no pub functions'));
      expect(() => compileSource('pub u32 f() { return 1; }\nvoid main() { }', type: 'library'),
          error("has no 'main'"));
      expect(() => compileSource('pub inline u32 f(u32 a) { return a; }', type: 'library'),
          error('is inline'));
      expect(
          () => compileSource('pub u32 f() { return 1; }',
              type: 'library', extraFiles: {'main.exports': 'version 1.0\ngone\nf\n'}),
          error("'gone' is export 0"));
      expect(
          () => compileSource('pub u32 f() { return 1; }',
              type: 'library', extraFiles: {'main.exports': 'f\n'}),
          error('no version line'));
    });
  });

  group('64-bit integers (AT 3.5)', () {
    Matcher error(String text) =>
        throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(text)));

    test('lib/int64.asm is in a program only when something calls it', () {
      final add = compileSource('u64 g; void main() { g += 5; g = g * g << 3; trap(0); }');
      expect(add, isNot(contains('int64.asm')));
      final div = compileSource('u64 g; void main() { g /= 5; trap(0); }');
      expect(div, contains('RCALL   _i64_div'));
      expect('.include "lib/int64.asm"'.allMatches(div).length, 1);
      expect(compileSource('u32 g; void main() { g /= 5; trap(0); }'), isNot(contains('_i64_')));
    });

    test('two slots for an argument, the low word first, and a result in R1 and R2', () {
      final asm = compileSource('u64 f(u32 a, u64 b, u32 c) { return b; }\n'
          'void main() { u64 x = f(1, 0x200000003, 4); trap(0); }');
      expect(asm, matches(RegExp(r'LD      R1, 1 .*\n\s+LD      R2, 3 .*\n\s+LD      R3, 2 .*\n\s+LD      R4, 4 ')));
    });

    test('a global is two words, the low one first', () {
      final asm = compileSource('u64 g = 0x100000002; u64 z; u64 t[2] = {3, 0x400000005};\n'
          'void main() { g = z + t[0]; trap(0); }');
      String data(String name) => asm
          .substring(asm.indexOf('\n_$name:'))
          .split('\n')
          .skip(2)
          .takeWhile((l) => l.contains('.word'))
          .map((l) => l.split('0x')[1].substring(0, 8))
          .join(' ');
      expect(data('g'), '00000002 00000001');
      expect(data('z'), '00000000 00000000');
      expect(data('t'), '00000003 00000000 00000005 00000004');
    });

    test('an index past 32 bits is stopped by the check of its bounds', () {
      const source = 'u32 a[4]; void main() { u64 i = 1; a[i] = 1; a[0x100000001] = 1; trap(0); }';
      final checks = '; Past the end of any array'.allMatches(compileSource(source)).length;
      expect(checks, 2);
    });

    test('numbers up to the largest u64', () {
      expect(compileSource('const u64 M = 0xFFFFFFFFFFFFFFFF; u64 g; void main() { g = M; trap(0); }'),
          matches(RegExp(r'LD      R1, -1 .*\n\s+LD      R2, -1 ')));
      expect(() => compileSource('void main() { u64 x = 0x10000000000000000; }'), error('does not fit in 64 bits'));
      expect(() => compileSource('void main() { u32 x = 0x100000000; }'), error('does not fit in u32'));
      expect(() => compileSource('void main() { u64 x; switch (x + 1) { case -1: x = 0; } }'),
          error('case label: the constant -1 does not fit in u64'));
    });

    test('what is 32 bits only', () {
      expect(() => compileSource('void main() { u64 x; tryReadFifo(1, x); }'), error("can't be a u64"));
      expect(() => compileSource('void f(@u64 b) { u64 x = @b; } void main() { }'), error('a channel of u64'));
    });

    test('~ keeps the sign of its operand, as with LLVM', () {
      expect(compileSource('s32 g; void main() { g = ~g / 3; trap(0); }'), contains('SDIV'));
    });

    test('exists() is not for an error', () {
      expect(() => compileSource('Err e; void main() { if (e.exists()) trap(1); }'), error('use e.failed()'));
    });
  });

  group('AT 3.6', () {
    Matcher error(String text) =>
        throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(text)));
    const size = 'type S { u32 w; }\n';

    test('an inline method is put in place of its call', () {
      final asm = compileSource('${size}inline u32 S.twice() { return this.w * 2; }\n'
          'void main() { S s = {w: 1}; u32 x = s.twice(); trap(0); }');
      expect(asm, isNot(contains('RCALL   _S.twice')));
      expect(asm, isNot(contains('\n_S.twice:')));
    });

    test('one that calls itself, or is a function value, has code of its own', () {
      final asm = compileSource('${size}type F = fn(u32) -> u32;\n'
          'inline u32 S.down(u32 n) { if (n == 0) return 0; return this.down(n - 1); }\n'
          'inline u32 dbl(u32 k) { return k * 2; }\n'
          'void main() { S s; s.down(3); F f = dbl; f(1); trap(0); }');
      expect('\n_S.down:'.allMatches(asm).length, 1);
      expect('\n_dbl:'.allMatches(asm).length, 1);
    });

    test('an inline function is checked when nothing calls it', () {
      expect(() => compileSource('inline u32 f() { return nothing; }\nvoid main() { }'),
          error("undefined identifier 'nothing'"));
    });

    test('a global variable has a name of its own', () {
      expect(() => compileSource('u32 a[3];\nu32 a() { return 1; }\nvoid main() { }'),
          error("'a' is already declared, as a global variable"));
      expect(() => compileSource('u32 a() { return 1; }\nu32 a;\nvoid main() { }'),
          error("'a' is already declared, as a function"));
      expect(() => compileSource('const u32 K = 1;\nu32 K;\nvoid main() { }'),
          error("'K' is already declared, as a constant"));
      expect(() => compileSource('u32 x;\nu8 x;\nvoid main() { }'),
          error("'x' is already declared, as a global variable"));
      compileSource('u32 f();\nu32 f() { return 1; }\nu32 f(u32 a) { return a; }\nvoid main() { f(); }');
    });

    test('a string written in place', () {
      expect(() => compileSource('void string.cut() { this[0] = 0; }\nvoid main() { "abc".cut(); }'),
          error("a string literal cannot be passed to 'string.cut'"));
      expect(() => compileSource('void main() { "abc"[0] = 1; }'), error("can't be changed"));
      final asm = compileSource('u32 g; void main() { g = "abc".len + "abc".capacity; trap(0); }');
      expect(asm, contains('LD      R1, 7'));
    });
  });
}
