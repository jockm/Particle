import 'dart:io';

import 'package:action/action.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('imports', () {
    test('a module is loaded once; repeated and circular imports are ignored', () {
      final asm = compileSource('''
        import "mod/helper.act";
        import "mod/helper.act";
        void main() { u32 v = triple(2); }
      ''', extraFiles: {
        'mod/helper.act': '''
          import "../main.act";
          u32 triple(u32 v) { return v * 3; }
        ''',
      });
      expect('\n_triple:'.allMatches(asm).length, 1);
    });

    test('imports are found through the include directories', () {
      expect(
          compileErrorOf('import "lib/k.act";\nvoid main() { u32 v = K; }'),
          isNot(isNull)); // not written: missing
      final asm = compileSource('import "lib/k.act";\nvoid main() { u32 v = K; }',
          extraFiles: {'lib/k.act': 'const u32 K = 9;'});
      expect(asm, contains('LD      R1, 9'));
    });

    test('a function defined twice is an error', () {
      expect(
          () => compileSource('import "a.act";\nu32 f() { return 1; }\nvoid main() { }',
              extraFiles: {'a.act': 'u32 f() { return 2; }'}),
          throwsA(isA<CompileError>()));
    });
  });

  group('build directive', () {
    BuildDirective? read(String src) => readBuildDirective(src, 'f.act');
    String errorOf(String src) {
      try {
        read(src);
        return '';
      } on CompileError catch (e) {
        return e.message;
      }
    }

    test('reads the expression, with !, && and || and parentheses', () {
      expect(read('void main() { }\n'), isNull);
      final d = read('// header\n\n//act:build llvm && (macos || linux)\nvoid main() { }\n')!;
      expect(d.line, 3);
      expect(d.builds, [('llvm', 'macos'), ('llvm', 'linux')]);
      expect(read('//act:build !llvm\n')!.builds, [('particle', 'none'), ('particle', 'particleman')]);
      expect(read('//act:build particle && particleman\n')!.builds, [('particle', 'particleman')]);
      expect(read('//act:build particle || llvm && !linux\n')!.builds,
          [('particle', 'none'), ('particle', 'particleman'), ('llvm', 'macos'), ('llvm', 'windows')]);
      expect(read('/* a\n   b */\n//act:build linux\n')!.builds, [('llvm', 'linux')]);
      expect(read('//act:build windows\n')!.builds, [('llvm', 'windows')]);
      expect(read('//act:build llvm && !windows\n')!.builds, [('llvm', 'macos'), ('llvm', 'linux')]);
    });

    test('"// act:build" with a space is an ordinary comment', () {
      expect(read('// act:build llvm\nvoid main() { }\n'), isNull);
    });

    test('a misplaced, repeated, malformed or never-true directive is an error', () {
      expect(errorOf('void main() { }\n//act:build llvm\n'),
          contains('f.act:2:1: //act:build must come before the first import or declaration'));
      expect(errorOf('//act:build llvm\n//act:build llvm\n'),
          contains('only one //act:build line is allowed; the first is on line 1'));
      expect(errorOf('//act:build\n'), contains('needs an expression'));
      expect(errorOf('//act:build llmv\n'), contains("unknown name 'llmv'"));
      expect(errorOf('//act:build llvm &&\n'), contains('ends too soon'));
      expect(errorOf('//act:build (llvm\n'), contains("a '(' is not closed"));
      expect(errorOf('//act:build llvm)\n'), contains("unexpected ')'"));
      expect(errorOf('//act:build particle && macos\n'), contains('can never be true'));
      expect(errorOf('//act:build particle && windows\n'), contains('can never be true'));
      expect(errorOf('//act:build llmv\n'), contains('none, particleman, macos, linux and windows'));
    });

    test('a file left out is not parsed; an import of one adds nothing', () {
      final asm = compileSource('''
        import "out_llvm.act";
        import "in_particle.act";
        void main() { u32 v = K; }
      ''', extraFiles: {
        'out_llvm.act': '//act:build llvm\nthis is not Action at all\n',
        'in_particle.act': '//act:build particle\nconst u32 K = 9;\n',
      });
      expect(asm, contains('LD      R1, 9'));
    });

    test('the LLVM compiler takes the other file', () {
      final dir = Directory.systemTemp.createTempSync('action_build_');
      try {
        File('${dir.path}/k_llvm.act').writeAsStringSync('//act:build llvm\nconst u32 K = 5;\n');
        File('${dir.path}/k_particle.act').writeAsStringSync('//act:build particle\nconst u32 K = 9;\n');
        final main = File('${dir.path}/main.act')..writeAsStringSync(
            'import "k_llvm.act";\nimport "k_particle.act";\nu32 g = K;\nvoid main() { }\n');
        expect(compileLlvm([main.path]), contains('i32 5'));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('it is an error when every file named is left out', () {
      expect(compileErrorOf('//act:build llvm\nvoid main() { }\n'),
          contains('no source files are built for particle'));
    });
  });

  group('-D', () {
    test('parses NAME and NAME=VALUE', () {
      expect(parseDefines(['A', 'B=7', 'C=0x10']), {'A': 1, 'B': 7, 'C': 16});
    });

    test('rejects values that are not integers', () {
      expect(() => parseDefines(['A=hello']), throwsA(isA<CompileError>()));
    });
  });

  group('analyze', () {
    test('gives the error with its location, and the program info', () {
      final dir = Directory.systemTemp.createTempSync('action_analyze_');
      try {
        final main = File('${dir.path}/main.act')
          ..writeAsStringSync('const u8 K = 7;\nvoid main() {\n    u8 b = 300;\n}\n');
        final r = analyze([main.path]);
        expect(r.program == null, isFalse);
        expect(r.error!.line, equals(3));
        expect(r.error!.column, equals(11));
        expect(r.error!.message, contains('does not fit in u8'));
        expect(r.info!.constants['K'], equals(7));
        expect(r.info!.constType('K'), equals('u8'));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('unsaved text replaces the file on disk', () {
      final dir = Directory.systemTemp.createTempSync('action_analyze_');
      try {
        final main = File('${dir.path}/main.act')..writeAsStringSync('void main() { }\n');
        final real = main.resolveSymbolicLinksSync();
        final r = analyze([main.path],
            options: CompileOptions(overlays: {real: 'void main() { u32 x = nope; }\n'}));
        expect(r.error!.message, contains("undefined identifier 'nope'"));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('a syntax error leaves no program', () {
      final dir = Directory.systemTemp.createTempSync('action_analyze_');
      try {
        final main = File('${dir.path}/main.act')..writeAsStringSync('void main() {\n');
        final r = analyze([main.path]);
        expect(r.program, isNull);
        expect(r.error == null, isFalse);
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('packages', () {
    late Directory dir;
    final libDir = '${Directory.current.path}/../../../lib';

    void write(String rel, String text) => File('${dir.path}/$rel')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    setUp(() {
      dir = Directory.systemTemp.createTempSync('action_pkg_');
      File('${dir.path}/action.json')
          .writeAsStringSync('{ "action": { "module": { "name": "example.com/m" } } }');
      write('geo/geo.act', '''
package geo;

pub type Point {
    u32 x;
    u32 y;
};

pub enum Kind { A, B = 5 }

pub const u32 UNIT = 1;

u32 hidden;

pub void init(Point p, u32 x) {
    p.x = x * UNIT;
    hidden = hidden + 1;
}

pub u32 Point.sum() {
    return this.x + this.y;
}
''');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String build(String main, {List<CompileNote>? notes, List<String> defines = const []}) {
      write('main.act', main);
      return compile(['${dir.path}/main.act'],
          options: CompileOptions(includeDirs: [libDir], defines: defines), notes: notes);
    }

    String? errorOf(String main) {
      try {
        build(main);
        return null;
      } on CompileError catch (e) {
        return e.message.replaceAll('${dir.path}/', '');
      }
    }

    const head = 'package main;\nimport "example.com/m/geo";\n';

    test('declarations get internal names from the package folder; the program keeps its own', () {
      final asm = build('${head}u32 total;\nvoid main() { geo.Point p; geo.init(p, 3); total = p.sum(); }\n');
      expect(asm, contains('_geo..init:'));
      expect(asm, contains('_geo..Point.sum:'));
      expect(asm, contains('_geo..hidden:'));
      expect(asm, contains('RCALL   _geo..init'));
      expect(asm, contains('_total:'));
      expect(asm, contains('_main:'));
    });

    test('an import can be renamed, and enum members and constants are qualified', () {
      expect(
          errorOf('package main;\nimport "example.com/m/geo" as g;\n'
              'void main() { g.Point p; u32 k = g.B + g.UNIT; }\n'),
          isNull);
    });

    test('-D sets a constant declared in a package', () {
      final asm = build('${head}void main() { u32 u = geo.UNIT; }\n', defines: ['UNIT=7']);
      expect(asm, contains('Imm4 load (7)'));
    });

    test('messages name package declarations as package.name', () {
      expect(errorOf('${head}void main() { geo.Point p; u32 x = p; }\n'), contains("'geo.Point'"));
    });

    test('errors about packages', () {
      expect(errorOf('${head}void main() { u32 c = geo.hidden; }\n'),
          contains("main.act:3:26: 'hidden' is not pub in package 'geo'"));
      expect(errorOf('${head}void main() { u32 c = geo.nothing; }\n'),
          contains("package 'geo' has no 'nothing'"));
      expect(errorOf('${head}void main() { u32 geo = 1; }\n'),
          contains("'geo' is the name of an imported package; use its declarations as 'geo.name'"));
      expect(errorOf('${head}import "example.com/m/geo";\nvoid main() { geo.Point p; }\n'),
          contains("'geo' already names another import of this file"));
      expect(errorOf('package main;\nimport "example.com/m/geo" as trap;\nvoid main() { }\n'),
          contains("the import name 'trap' is a built-in name"));
      expect(errorOf('package geo;\nvoid main() { }\n'),
          contains("the program's files must say 'package main;', not 'package geo;'"));
      expect(errorOf('${head}void geo.Point.bad() { }\nvoid main() { }\n'),
          contains("a method of 'geo.Point' must be declared in package 'geo'"));
      expect(errorOf('package main;\nimport "example.org/other/x";\nvoid main() { }\n'),
          contains("no required module provides the package 'example.org/other/x'; add its module to \"requires\""));
      expect(errorOf('package main;\nimport "example.com/m/my_pkg";\nvoid main() { }\n'),
          contains("folder 'my_pkg' must be letters and digits"));
      expect(errorOf('package main;\nimport "example.com/m/none";\nvoid main() { }\n'),
          contains("package 'example.com/m/none' not found"));
      expect(errorOf('import "example.com/m/geo";\nvoid main() { }\n'),
          contains("'example.com/m/geo' is a package: a program that imports packages starts"));
      expect(errorOf('import "geo/geo.act";\nvoid main() { }\n'),
          contains("'geo.act' is a file of package 'geo'"));
      expect(errorOf('package main;\npub void main() { }\n'), contains("'main' cannot be 'pub'"));
      expect(errorOf('package main;\npub trap(3) h() { }\nvoid main() { }\n'),
          contains("a trap handler cannot be 'pub'"));
      expect(errorOf('package main;\nvoid main() { }\npackage x;\n'),
          contains("'package' must come first in the file"));
      expect(errorOf('package main;\nvoid main() { pub u32 x; }\n'),
          contains("main.act:2:14: 'pub' can be used only outside functions"));
    });

    test('interfaces across packages', () {
      write('draw/draw.act', '''
package draw;

pub interface Shape { u32 area(); u32 id; }
interface Hidden { u32 area(); }
type Box { u32 id; }
u32 Box.area() { return 9; }
pub Shape box() { return Box.create(id: 7); }
pub u32 total(ref Shape shapes[]) { u32 t = 0; for (Shape s : shapes) t += s.area(); return t; }
u32 mine(Hidden h) { return h.area(); }
pub type Secret { u32 id; }
u32 Secret.area() { return 1; }
pub void Secret.poke() { }
pub u32 own() { Secret s; return total1(s) + mine(s); }
u32 total1(Shape s) { return s.area() + s.id; }
''');
      const both = 'package main;\nimport "example.com/m/geo";\nimport "example.com/m/draw";\n';
      expect(errorOf('${both}type Square { u32 side; u32 id; }\n'
          'u32 Square.area() { return this.side * this.side; }\n'
          'void main() { ref draw.Shape list[2]; list[0] = draw.box(); list[1] = Square.create(side: 2);\n'
          '    draw.Shape s = draw.box(); u32 t = draw.total(list) + s.area() + s.id + draw.own(); }\n'), isNull);
      expect(errorOf('${both}void main() { draw.Hidden h; }\n'), contains("'Hidden' is not pub in package 'draw'"));
      expect(errorOf('${both}u32 f(draw.Shape s) { return s.id; }\nvoid main() { geo.Point p; u32 x = f(p); }\n'),
          contains("'geo.Point' doesn't fit the interface 'draw.Shape': it doesn't have the field 'u32 id', or the "
              "method 'u32 area()'"));
      expect(errorOf('${both}u32 f(draw.Shape s) { return s.id; }\nvoid main() { draw.Secret p; u32 x = f(p); }\n'),
          contains("'draw.Secret' doesn't fit the interface 'draw.Shape' here: its 'id' is not pub"));
      expect(errorOf('${both}u32 f(draw.Shape s) { switch (s.kind) { case draw.Secret q: q.poke(); return 1; default: } '
          'if (s.kind == draw.Secret) s.as(draw.Secret).poke(); return 0; }\nvoid main() { u32 x = f(draw.box()); }\n'), isNull);
      expect(errorOf('${both}u32 f(draw.Shape s) { if (s.kind == draw.Box) return 1; return 0; }\nvoid main() { }\n'),
          contains("'Box' is not pub in package 'draw'"));
      write('bad/bad.act', 'package bad;\ntype Secret { u32 x; }\npub interface Shape { u32 area(Secret s); }\n');
      expect(errorOf('package main;\nimport "example.com/m/bad";\nvoid main() { }\n'),
          contains("pub method 'bad.Shape.area' uses 'bad.Secret', which is not pub"));
    });

    test('a package cannot import itself through another, declare main, or show a private type', () {
      write('a/a.act', 'package a;\nimport "example.com/m/b";\npub u32 f() { return b.g(); }\n');
      write('b/b.act', 'package b;\nimport "example.com/m/a";\npub u32 g() { return a.f(); }\n');
      expect(errorOf('package main;\nimport "example.com/m/a";\nvoid main() { u32 v = a.f(); }\n'),
          contains('import cycle: a -> b -> a'));
      write('c/c.act', 'package c;\nvoid main() { }\n');
      expect(errorOf('package main;\nimport "example.com/m/c";\nvoid main() { }\n'),
          contains("package 'c' cannot declare 'main'"));
      write('d/d.act', 'package d;\ntype Secret { u32 x; };\npub void f(Secret s) { }\n');
      expect(errorOf('package main;\nimport "example.com/m/d";\nvoid main() { d.f(); }\n'),
          contains("pub function 'd.f' uses 'd.Secret', which is not pub"));
      write('e/e1.act', 'package e;\npub u32 one() { return 1; }\n');
      write('e/e2.act', 'package f;\n');
      expect(errorOf('package main;\nimport "example.com/m/e";\nvoid main() { u32 v = e.one(); }\n'),
          contains("'e2.act' says 'package f;', but the other files in its folder say 'package e;'"));
    });

    test('only the prelude functions the program uses are compiled', () {
      final none = build('${head}void main() { geo.Point p; }\n');
      expect(none, isNot(contains('_Integer.')));
      expect(none, isNot(contains('_string.')));
      final some = build('${head}void main() { geo.Point p; u8 a = 1; u8 b = Integer.min(a, 2); '
          'string s[4] = "x"; u32 e = s.equals("x"); }\n');
      expect(some, contains('_Integer.min..u8.u8:'));
      expect(some, isNot(contains('_Integer.min..u16.u16:')));
      // string.equals(other) calls the static string.equals(a, b)
      expect(some, contains('_string.equals..string:'));
      expect(some, contains('_string.equals..string.string:'));
      expect(some, isNot(contains('_string.find:')));
    });

    test('an unused import is a warning', () {
      final notes = <CompileNote>[];
      build('${head}void main() { }\n', notes: notes);
      expect(notes.single.message, contains("main.act:2:7: import 'example.com/m/geo' is not used"));
    });

    test('a program without a module name cannot import a package', () {
      File('${dir.path}/action.json').writeAsStringSync('{ "action": { } }');
      expect(errorOf('${head}void main() { geo.Point p; }\n'),
          contains("importing the package 'example.com/m/geo' needs the module's name"));
    });
  });

  group('dynamic libraries (ParticleMan)', () {
    late Directory dir;
    final libDir = '${Directory.current.path}/../../../lib';

    void write(String rel, String text) => File('${dir.path}/$rel')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    setUp(() {
      dir = Directory.systemTemp.createTempSync('action_dyn_');
      File('${dir.path}/action.json')
          .writeAsStringSync('{ "action": { "module": { "name": "example.com/m" } } }');
      write('geo/geo.act', """
package geo;

pub type Point {
    u32 x;
    u32 y;
};

pub const u32 UNIT = 3;

u32 made;

pub void init(Point p, u32 x) {
    p.x = x * UNIT;
    made = made + 1;
}

pub u32 Point.sum() {
    return this.x + this.y;
}
""");
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String build(String rel, String type) => compile(['${dir.path}/$rel'],
        options: CompileOptions(includeDirs: [libDir], type: type));

    String? errorOf(String rel, String type) {
      try {
        build(rel, type);
        return null;
      } on CompileError catch (e) {
        return e.message.replaceAll('${dir.path}/', '');
      }
    }

    const head = 'package main;\nimport "example.com/m/geo" dynamic;\n';
    const prog = '${head}u32 main() { geo.Point p; geo.init(p, 2); return p.sum() + geo.UNIT; }\n';

    test('a library made of a package is named after it, its exports without the prefix', () {
      final asm = build('geo/geo.act', 'library');
      expect(asm, contains('.asciz  "geo"'));
      expect(asm, contains('BRA     _geo..init'));
      expect(asm, contains('BRA     _geo..Point.sum'));
      expect(asm, contains('.asciz  "init"'));
      expect(asm, contains('.asciz  "Point.sum"'));
      final file = File('${dir.path}/geo/geo.exports');
      expect(ExportsFile.parse(file.readAsStringSync(), file.path).names, ['init', 'Point.sum']);
    });

    test('a program calls a dynamic library through its import slot and dispatcher', () {
      write('geo/geo.exports', 'version 1.2\ninit\nPoint.sum\n');
      write('main.act', prog);
      final asm = build('main.act', 'program');
      final main = asm.substring(asm.indexOf('\n_main:'));
      expect(main, isNot(contains('RCALL   _geo..')));
      expect(main, contains('_PmImportSlot0'));
      expect(main, contains('LD32    R13, (R13)'));
      expect(main, contains('LD      R12, 0'), reason: 'init is export 0');
      expect(main, contains('LD      R12, 1'), reason: 'Point.sum is export 1');
      expect(main, contains('JMP     R13, R14'));
      // The library's code and globals are not in the program
      expect(asm, isNot(contains('_geo..init:')));
      expect(asm, isNot(contains('_geo..made:')));
      // The header gives the import table: the library's name and version, and
      // its slot; and its exports, the allocator, as the library's host (PM-619)
      expect(asm, contains('.word   _PmExports - _PmImageStart, _PmImports - _PmImageStart, 0'));
      final table = asm.substring(asm.indexOf('_PmImports:'));
      expect(table, contains('.word   1'));
      expect(table, contains('.half   1, 2'));
      expect(table, contains('.asciz  "geo"'));
      expect(table, contains('_PmImportSlot0:'));
    });

    test("a program with dynamic imports exports its allocator, as its libraries' host", () {
      write('geo/geo.exports', 'version 1.0\ninit\nPoint.sum\n');
      write('main.act', prog);
      final asm = build('main.act', 'program');
      expect(asm, contains('.word   _PmExports - _PmImageStart, _PmImports - _PmImageStart, 0'));
      expect(asm, contains('.half   PmHostVersionMajor, PmHostVersionMinor'));
      final d = asm.substring(asm.indexOf('_PmDispatch:'), asm.indexOf('_PmDispatchBad:'));
      expect(d.indexOf('BRA     _PmHost.allocZero'), lessThan(d.indexOf('BRA     _PmHost.free')));
      expect(d.indexOf('BRA     _PmHost.free'), lessThan(d.indexOf('BRA     _PmHost.realloc')));
      expect(asm.substring(asm.indexOf('_PmHost.allocZero:')), contains('RCALL   _rt_alloc_zero'));
      expect(asm, contains('.asciz  "allocZero"'));
    });

    test('a module calls a dynamic library position-independently', () {
      write('geo/geo.exports', 'version 1.0\ninit\nPoint.sum\n');
      write('main.act', '${head}u32 ModuleMain() { geo.Point p; geo.init(p, 2); return p.sum(); }\n');
      final asm = build('main.act', 'module');
      expect(asm, contains('LEA     R14, _PmImportSlot0'));
      expect(asm, contains('.word   0, _PmImports - _PmImageStart, 0'));
    });

    test('building a library writes its interface: its pub declarations, prototypes for its functions', () {
      build('geo/geo.act', 'library');
      final text = File('${dir.path}/geo/geo.interface.act').readAsStringSync();
      expect(text, contains('package geo;'));
      expect(text, contains('pub type Point {'));
      expect(text, contains('pub const u32 UNIT = 3;'));
      expect(text, contains('pub void init(Point p, u32 x);'));
      expect(text, contains('pub u32 Point.sum();'));
      expect(text, isNot(contains('made')), reason: 'a global, and not pub');
      expect(text, isNot(contains('return')), reason: 'no bodies');
    });

    test("a library's functions made from templates are called in the library", () {
      write('geo/geo.act', '${File('${dir.path}/geo/geo.act').readAsStringSync()}\n'
          'u32 hidden(u32 x) { return x; }\n'
          '[T] T same(T a) { hidden(1); return a; }\n'
          'pub [T] T first(T a, T b) { return a; }\n'
          'pub type sameByte = [T = u8] T same(T);\n');
      build('geo/geo.act', 'library');
      File('${dir.path}/geo/geo.act').deleteSync();
      write('main.act', '${head}type firstWord = [T = u32] T geo.first(T, T);\n'
          'u32 main() { return geo.sameByte(3) + firstWord(1, 2); }\n');
      final asm = build('main.act', 'program');
      expect(asm, contains("Call 'geo.sameByte': export"));
      expect(asm, contains('_firstWord:'));
      write('main.act', '${head}type mine = [T = u32] T geo.same(T);\nu32 main() { return mine(1); }\n');
      expect(errorOf('main.act', 'program'), contains("'same' is not pub in package 'geo'"));
    });

    test('generic types of a library: a program has the methods it uses', () {
      write('geo/geo.act', '${File('${dir.path}/geo/geo.act').readAsStringSync()}\n'
          'pub u32 twice(u32 x) { return x * 2; }\n'
          'pub [T] type Box { pub T item; u32 uses; }\n'
          'pub [T] T Box.take() { this.uses = twice(this.uses) + 1; return this.item; }\n'
          'pub [T] void Box.other() { }\n'
          '[T] void Box.secret() { }\n'
          'pub type Bytes = [T = u8] Box;\n'
          'pub u32 Bytes.more(u32 n) { return this.uses + n; }\n');
      build('geo/geo.act', 'library');
      final exports = File('${dir.path}/geo/geo.exports').readAsStringSync();
      expect(exports, contains('Bytes.more'));
      expect(exports, isNot(contains('Bytes.take')));
      File('${dir.path}/geo/geo.act').deleteSync();
      write('main.act', '${head}type Words = [T = u32] geo.Box;\n'
          'u32 main() { geo.Bytes b; Words w; return b.take() + w.take() + b.more(1); }\n');
      final asm = build('main.act', 'program');
      expect(asm, contains('_geo..Bytes.take:'));
      expect(asm, contains('_Words.take:'));
      expect(asm, isNot(contains('_Words.other')));
      expect(asm, contains("Call 'geo.Bytes.more': export"));
      for (final (code, msg) in [
        ('Words w; w.secret();', "'secret' of 'Words' is not pub"),
        ('Words w; w.uses = 1;', "'uses' of 'Words' is not pub"),
        ('geo.Bytes b; b.uses = 1;', "'uses' of 'geo.Bytes' is not pub"),
      ]) {
        write('main.act', '${head}type Words = [T = u32] geo.Box;\nu32 main() { $code return 0; }\n');
        expect(errorOf('main.act', 'program'), contains(msg), reason: code);
      }
      // A method that the program adds is its own, but sees no more than others
      write('main.act', '${head}type Words = [T = u32] geo.Box;\n'
          'u32 Words.mine() { return this.item; }\nu32 main() { Words w; return w.mine(); }\n');
      expect(build('main.act', 'program'), contains('_Words.mine:'));
      write('main.act', '${head}type Words = [T = u32] geo.Box;\n'
          'u32 Words.mine() { return this.uses; }\nu32 main() { Words w; return w.mine(); }\n');
      expect(errorOf('main.act', 'program'), contains("'uses' of 'Words' is not pub"));
      write('main.act', '${head}u32 geo.Box.mine() { return 1; }\nu32 main() { return 0; }\n');
      expect(errorOf('main.act', 'program'), contains('geo'));
    });

    test('a loop over a type of a package needs its iter methods to be pub', () {
      String source(String pub) => '${File('${dir.path}/geo/geo.act').readAsStringSync()}\n'
          'pub [T] type Row { pub T items[4]; }\n'
          '$pub [T] (u32, bool) Row.iterBegin() { return (0, true); }\n'
          'pub [T] (u32, bool) Row.iterNext(u32 at) { return (at + 1, at < 3); }\n'
          'pub [T] T Row.iterValue(u32 at) { return this.items[at]; }\n';
      final plain = File('${dir.path}/geo/geo.act').readAsStringSync();
      write('main.act', '${head}type Bytes = [T = u8] geo.Row;\n'
          'u32 main() { Bytes b; u32 s = 0; for (u8 x : b) s += x; return s; }\n');
      write('geo/geo.act', source('pub'));
      build('geo/geo.act', 'library');
      expect(build('main.act', 'program'), contains('_Bytes.iterNext:'));
      write('geo/geo.act', plain);
      write('geo/geo.act', source(''));
      build('geo/geo.act', 'library');
      expect(errorOf('main.act', 'program'), contains("'iterBegin' of 'Bytes' is not pub"));
    });

    test('a dynamic import builds against the interface, without the source', () {
      build('geo/geo.act', 'library');
      File('${dir.path}/geo/geo.act').deleteSync();
      write('main.act', prog);
      final asm = build('main.act', 'program');
      expect(asm, contains('LD      R12, 0'));
      expect(asm, contains('LD      R12, 1'));
      expect(asm, contains('JMP     R13, R14'));
    });

    test('a normal import reads the source, not the interface', () {
      build('geo/geo.act', 'library');
      write('main.act', 'package main;\nimport "example.com/m/geo";\n'
          'u32 main() { geo.Point p; geo.init(p, 2); return p.sum(); }\n');
      expect(build('main.act', 'bare'), contains('_geo..init:'));
    });

    test('errors about dynamic imports', () {
      write('main.act', prog);
      expect(errorOf('main.act', 'program'), contains('geo/geo.exports: build the library first'));
      write('geo/geo.exports', 'version 1.0\ninit\n');
      expect(errorOf('main.act', 'program'), contains("is not an export of library 'geo' 1.0"));
      write('geo/geo.exports', 'version 1.0\ninit\nPoint.sum\n');
      expect(errorOf('main.act', 'bare'), contains('a dynamic import needs a ParticleMan image'));
      write('other/other.act', 'package other;\nimport "example.com/m/geo";\npub u32 f() { return geo.UNIT; }\n');
      write('main.act', '${head}import "example.com/m/other";\nu32 main() { return other.f(); }\n');
      expect(errorOf('main.act', 'program'), contains('a library everywhere in a program, or nowhere'));
      write('main.act', 'import "lib/x.act" dynamic;\nvoid main() { }\n');
      expect(errorOf('main.act', 'bare'), contains("'dynamic' is for packages"));
    });
  });


  group('drivers (ParticleMan)', () {
    // A driver imports the device package by its path in this repository, so
    // the drivers are built in a folder of it (build/ is not checked in)
    final root = Directory('${Directory.current.path}/../../..').absolute.path;
    late Directory dir;
    final calls = <String, String>{
      'describe': 'pub u32 describe(device.DeviceDescription d) { d.isPublic = true; return abi.DeviceErrNone; }',
      'open': 'pub (device.DeviceHandle, u32) open(string name, u32 flags, u32 entryType, u32 now) { return (0, abi.DeviceErrUnsupported); }',
      'close': 'pub u32 close(device.DeviceHandle h) { return abi.DeviceErrUnsupported; }',
      'read': 'pub (u32, u32) read(device.DeviceHandle h, u8 buffer[]) { return (0, abi.DeviceErrUnsupported); }',
      'write': 'pub (u32, u32) write(device.DeviceHandle h, u8 buffer[], u32 now) { return (0, abi.DeviceErrUnsupported); }',
      'position': 'pub (u32, u32) position(device.DeviceHandle h) { return (0, abi.DeviceErrUnsupported); }',
      'relocate': 'pub (u32, u32) relocate(device.DeviceHandle h, u32 to) { return (0, abi.DeviceErrUnsupported); }',
      'readEntry': 'pub (u32, u32) readEntry(device.DeviceHandle h, device.DeviceContainerEntry entry) { return (0, abi.DeviceErrUnsupported); }',
      'delete': 'pub u32 delete(string name) { return abi.DeviceErrUnsupported; }',
      'rename': 'pub u32 rename(string name, string newName, bool replace) { return abi.DeviceErrUnsupported; }',
      'meta': 'pub u32 meta(string name, device.DeviceMetadata m) { return abi.DeviceErrUnsupported; }',
      'metaOf': 'pub u32 metaOf(device.DeviceHandle h, device.DeviceMetadata m) { return abi.DeviceErrUnsupported; }',
      'setMeta': 'pub u32 setMeta(string name, device.DeviceMetadata m) { return abi.DeviceErrUnsupported; }',
      'special': 'pub (u32, u32) special(device.DeviceSpecialArgs args) { return (0, abi.DeviceErrUnsupported); }',
      'unload': 'pub u32 unload() { return abi.DeviceErrNone; }',
    };

    setUp(() {
      dir = Directory('$root/build/drvtest${DateTime.now().microsecondsSinceEpoch}')
        ..createSync(recursive: true);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String build(Map<String, String> functions) {
      final src = File('${dir.path}/testdrv/testdrv.act')..createSync(recursive: true);
      src.writeAsStringSync([
        'package testdrv;',
        'import "github.com/jockm/Particle/lib/particleman/abi";',
        'import "github.com/jockm/Particle/lib/particleman/device";',
        ...functions.values,
      ].join('\n'));
      return compile([src.path], options: CompileOptions(includeDirs: ['$root/lib'], type: 'driver'));
    }

    String? errorOf(Map<String, String> functions) {
      try {
        build(functions);
        return null;
      } on CompileError catch (e) {
        return e.message;
      }
    }

    test('a driver with every call builds as a Driver, its calls in the driver order', () {
      // In another order in the source: the interface gives the order
      final asm = build(Map.fromEntries(calls.entries.toList().reversed));
      expect(asm, contains('.half   PmImageFormatVersion, PmKindDriver'));
      expect(asm, contains('.word   15'));
      final names = asm.substring(asm.indexOf('_PmExports:'));
      expect(names.indexOf('"describe"'), lessThan(names.indexOf('"open"')));
      expect(names.indexOf('"meta"'), lessThan(names.indexOf('"metaOf"')));
      expect(names.indexOf('"setMeta"'), lessThan(names.indexOf('"special"')));
    });

    test('a driver is checked against the driver interface', () {
      expect(errorOf({...calls}..remove('close')), contains("the driver has no pub 'close'"));
      expect(errorOf({...calls, 'extra': 'pub u32 extra() { return 0; }'}),
          contains("'extra' is pub, and a driver exports only the calls"));
      expect(
          errorOf({
            ...calls,
            'read': 'pub (u32, u32) read(device.DeviceHandle h, u32 count) { return (0, 0); }'
          }),
          allOf(contains("'read' is"), contains("and the driver interface's is"), contains('u8[]')));
    });
  });
}
