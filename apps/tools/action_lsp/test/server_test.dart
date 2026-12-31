import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support.dart';

const mainAct = '''import "shapes.act";

const u32 LIMIT = 40;
enum Mode { IDLE, RUNNING, STOPPED = 10 }

// Counts how many points are past the limit.
u32 count(Point pts[]) {
    u32 n = 0;
    for (u32 i : 0..pts.len) {
        if (pts[i].x > LIMIT) {
            n += 1;
        }
    }
    return n;
}

void main() {
    Point p = Point.create();
    p.x = 5;
    p.move(1, 2);
    u32 total = count(0);
    trap(0);
}
''';

const shapesAct = '''// A point on the screen.
type Point {
    u32 x;
    u32 y;
    ref Point next;
}

void Point.move(u32 dx, u32 dy) {
    this.x += dx;
    this.y += dy;
}
''';

Map<String, Object?> asMap(Object? o) => o as Map<String, Object?>;

void main() {
  group('lifecycle', () {
    test('initialize reports the features', () async {
      final c = await TestClient.start({});
      final caps = asMap((await c.result('initialize', {'capabilities': {}}) as Map)['capabilities']);
      expect(caps['hoverProvider'], isTrue);
      expect(caps['definitionProvider'], isTrue);
      expect(caps['documentSymbolProvider'], isTrue);
      expect(asMap(caps['completionProvider'])['triggerCharacters'], equals(['.']));
      await c.close();
      expect(await c.exitCode, equals(0));
    });

    test('unknown requests are answered with an error', () async {
      final c = await TestClient.start({});
      final r = await c.request('textDocument/formatting', {});
      expect(asMap(r['error'])['code'], equals(-32601));
      await c.close();
    });
  });

  group('diagnostics', () {
    test('an error is shown where the compiler reports it, and cleared when fixed', () async {
      final c = await TestClient.start({'main.act': 'void main() {\n    u8 b = 300;\n}\n'});
      final d = await c.open('main.act');
      expect(d.length, equals(1));
      final first = asMap(d.first);
      expect(first['message'] as String, contains('the constant 300 does not fit in u8'));
      final range = asMap(first['range']);
      expect(asMap(range['start']), equals({'line': 1, 'character': 11}));
      expect(asMap(range['end']), equals({'line': 1, 'character': 14}));

      final fixed = await c.change('main.act', 'void main() {\n    u8 b = 30;\n}\n', 2);
      expect(fixed, isEmpty);
      await c.close();
    });

    test('x++; is accepted on a number, and a wrong use is shown at its place', () async {
      final c = await TestClient.start({'main.act': 'void main() {\n    u8 b = 3;\n    b++;\n}\n'});
      expect(await c.open('main.act'), isEmpty);
      final d = await c.change('main.act', 'void main() {\n    bool b = true;\n    b++;\n}\n', 2);
      expect(d.length, equals(1));
      final first = asMap(d.first);
      expect(first['message'] as String, contains("'++' is only for a number"));
      expect(asMap(asMap(first['range'])['start'])['line'], equals(2));
      await c.close();
    });

    test('unsaved text is what gets checked', () async {
      final c = await TestClient.start({'main.act': 'void main() { }\n'});
      expect(await c.open('main.act', 'void main() { u32 x = nope; }\n'), isNot(isEmpty));
      await c.close();
    });

    test('an error in an imported file is shown on that file', () async {
      final c = await TestClient.start({
        'main.act': 'import "lib2.act";\nvoid main() { }\n',
        'lib2.act': 'void helper() {\n    u8 b = 999;\n}\n',
      });
      final libDiags = c.nextDiagnostics('lib2.act');
      await c.open('main.act');
      final d = await libDiags;
      expect(asMap(d.first)['message'] as String, contains('999'));
      await c.close();
    });
  });

  group('project file', () {
    const mathAct = 'const u32 K = 2;\nu32 add(u32 a, u32 b) { return a + b; }\n';
    const useAct = 'void main() { u32 y = K; u32 x = add(y, 2); }\n';

    test('files in a program are checked together', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "programs": [ { "files": ["use.act", "math.act"] } ] } }',
        'use.act': useAct,
        'math.act': mathAct,
      });
      expect(await c.open('use.act'), isEmpty);
      await c.close();
    });

    test('without the project file a file is checked on its own', () async {
      final c = await TestClient.start({'use.act': useAct, 'math.act': mathAct});
      final d = await c.open('use.act');
      expect(asMap(d.first)['message'] as String, contains("undefined identifier 'K'"));
      await c.close();
    });

    test('a call to a function defined elsewhere is information when checked alone', () async {
      final c = await TestClient.start({'main.act': 'void main() { u32 x = add(1, 2); }\n'});
      final d = asMap((await c.open('main.act')).first);
      expect(d['severity'], equals(3));
      expect(d['message'] as String, contains("'add' is not declared"));
      expect(d['message'] as String, contains('checked on its own'));
      await c.close();
    });

    test('in a listed program a call to an undeclared function is an error', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "programs": [ { "files": ["use.act", "math.act"] } ] } }',
        'use.act': 'void main() { u32 x = sub(1, 2); }\n',
        'math.act': mathAct,
      });
      final d = asMap((await c.open('use.act')).first);
      expect(d['severity'], equals(1));
      expect(d['message'] as String, contains("'sub' is not declared"));
      await c.close();
    });

    test('each folder in a program folder is a program', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "programFolders": ["multi"] } }',
        'multi/one/use.act': useAct,
        'multi/one/math.act': mathAct,
        'multi/two/main.act': 'void main() { u32 x = add(1, 2); }\n',
      });
      expect(await c.open('multi/one/use.act'), isEmpty);
      // Another folder is another program: 'add' is not in it, and that is
      // an error, not information
      final d = asMap((await c.open('multi/two/main.act')).first);
      expect(d['severity'], equals(1));
      expect(d['message'] as String, contains("'add' is not declared"));
      await c.close();
    });

    test('the target decides what is allowed', () async {
      const src = 'void main() { f64 big = 1.0; }\n';
      final p = await TestClient.start({'main.act': src});
      expect(asMap((await p.open('main.act')).first)['message'] as String, contains("'f64'"));
      await p.close();
      final l = await TestClient.start({
        'action.json': '{ "action": { "target": "llvm" } }',
        'main.act': src,
      });
      expect(await l.open('main.act'), isEmpty);
      await l.close();
    });

    test('with both targets, what one of them lacks is a warning naming it', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "target": ["particle", "llvm"] } }',
        'fifo.act': 'void main() { u32 v = readFifo(0); }\n',
        'c.act': 'extern s32 puts(string s);\nvoid main() { puts("hi"); }\n',
        'bad.act': 'void main() { u32 v = zz; }\n',
      });
      final f = asMap((await c.open('fifo.act')).first);
      expect(f['severity'], equals(2));
      expect(f['message'] as String, startsWith('for llvm: '));
      final e = asMap((await c.open('c.act')).first);
      expect(e['severity'], equals(2));
      expect(e['message'] as String, startsWith('for particle: '));
      // A file that says it is for one target is checked for that one
      expect(await c.open('only.act', '//act:build particle\nvoid main() { u32 v = readFifo(0); }\n'), isEmpty);
      final b = asMap((await c.open('bad.act')).first);
      expect(b['severity'], equals(1));
      expect(b['message'] as String, startsWith("undefined identifier 'zz'"));
      await c.close();
    });

    test('a file built only for llvm is checked as llvm', () async {
      final c = await TestClient.start({
        'hello_llvm.act': '//act:build llvm\nextern s32 puts(string s);\nvoid main() { puts("hi"); }\n',
      });
      expect(await c.open('hello_llvm.act'), isEmpty);
      await c.close();
    });

    test('a file named for a target its directive does not keep it to is warned about', () async {
      final c = await TestClient.start({
        'a_llvm.act': '//act:build particle\nvoid main() { }\n',
        'b_llvm.act': 'void main() { }\n',
        'c_llvm_macos.act': '//act:build llvm && macos\nvoid main() { }\n',
        'd_status.act': 'void main() { }\n',
      });
      final a = asMap((await c.open('a_llvm.act')).first);
      expect(a['severity'], equals(2));
      expect(a['message'] as String,
          equals("'a_llvm.act' is named for llvm, but '//act:build particle' builds it for particle"));
      final b = asMap((await c.open('b_llvm.act')).first);
      expect(b['message'] as String, contains("by convention it starts with '//act:build llvm'"));
      expect(await c.open('c_llvm_macos.act'), isEmpty);
      expect(await c.open('d_status.act'), isEmpty);
      await c.close();
    });

    test('defines from the project file', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "defines": { "SIZE": 4 } } }',
        'main.act': 'u32 buf[SIZE];\nvoid main() { }\n',
      });
      expect(await c.open('main.act'), isEmpty);
      await c.close();
    });

    test('a broken project file is reported on that file', () async {
      final c = await TestClient.start({'action.json': '{\n  "action": {\n    "includeDirs": 5\n  }\n}\n'});
      expect(await c.open('main.act', 'void main() { }\n'), isEmpty);
      final d = c.lastDiagnostics('action.json')!;
      final first = asMap(d.first);
      expect(first['message'] as String, contains('"includeDirs" must be a list'));
      expect(asMap(asMap(first['range'])['start'])['line'], equals(2));
      await c.close();
    });

    test('an unknown target is reported', () async {
      final c = await TestClient.start({'action.json': '{ "action": { "target": "arm" } }'});
      expect(await c.open('main.act', 'void main() { }\n'), isEmpty);
      final d = c.lastDiagnostics('action.json')!;
      expect(asMap(d.first)['message'] as String, contains('"target" must be "particle" or "llvm", or a list of them'));
      await c.close();
    });
  });

  group('features', () {
    Future<TestClient> start() async {
      final c = await TestClient.start({'main.act': mainAct, 'shapes.act': shapesAct});
      await c.open('main.act');
      return c;
    }

    test('hover on a local shows its type', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'n += 1');
      final h = asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)));
      final v = asMap(h['contents'])['value'] as String;
      expect(v, contains('u32 n'));
      expect(v, contains('Local variable of `count`'));
      await c.close();
    });

    test("an enum's name is a type, with its members and name(v)", () async {
      const src = 'enum Mode : u8 { None, Run }\nenum Kind { None = 5, Big }\ntype M { Mode mode; }\n'
          'Mode get(Mode m) {\n    return m;\n}\nu32 main() {\n    M rec;\n    Mode now = Mode.None;\n'
          '    rec.mode = Mode.Run;\n    return get(now) + Kind.None + Mode.name(now).len;\n}\n';
      final c = await TestClient.start({'en.act': src});
      final notes = await c.open('en.act');
      expect(notes, isNotNull);
      Future<String> hoverAt(String what, [int skip = 0]) async {
        final (l, ch) = find(src, what);
        final h = asMap(await c.result('textDocument/hover', c.at('en.act', l, ch + skip)));
        return asMap(h['contents'])['value'] as String;
      }

      expect(await hoverAt('now ='), contains('Mode now'));
      expect(await hoverAt('mode = Mode.Run'), contains('Mode mode'));
      expect(await hoverAt('Mode.None;'), contains('enum Mode : u8'));
      expect(await hoverAt('Mode.None;', 5), contains('None = 0'));
      expect(await hoverAt('Kind.None +', 5), contains('None = 5'));
      expect(await hoverAt('get(now)'), contains('Mode get(Mode m)'));
      expect(await hoverAt('Mode.name(', 5), contains('empty string'));
      final (l, ch) = find(src, 'Kind.None +');
      final r = await c.result('textDocument/completion', c.at('en.act', l, ch + 5));
      final items = r is List ? r : asMap(r)['items'] as List;
      expect([for (final i in items) asMap(i)['label']], equals(['None', 'Big', 'name']));
      final d = await c.result('textDocument/definition', c.at('en.act', l, ch + 5));
      final target = asMap(d is List ? d.first : d);
      expect(asMap(asMap(target['range'])['start']), equals({'line': 1, 'character': 12}));
      await c.close();
    });

    test("a global's starting value names a string constant", () async {
      const src = 'const string NAME = "ab";\nstring g[] = NAME;\nref string w[2] = {"x", NAME};\n'
          'void main() {\n    g.destroy();\n}\n';
      final c = await TestClient.start({'gs.act': src});
      expect(await c.open('gs.act'), isNotNull);
      final (l, ch) = find(src, 'NAME =');
      final refs = await c.result('textDocument/references', {
        ...c.at('gs.act', l, ch),
        'context': {'includeDeclaration': true}
      });
      expect((refs as List).length, equals(3));
      final syms = await c.result('textDocument/documentSymbol', {
        'textDocument': {'uri': c.uri('gs.act')}
      });
      expect([for (final s in syms as List) asMap(s)['name']], equals(['NAME', 'g', 'w', 'main']));
      await c.close();
    });

    test('a channel end is shown as it is written, with its methods', () async {
      const src = 'type Job { u32 id; }\nu32 one(@u32 from, Job@ to) {\n    Job j;\n    to @= j;\n'
          '    return @from;\n}\nu32 main() {\n    Job@ jobs = chan.output(1);\n    @u32 back = chan.input(2);\n'
          '    if (back.ready()) return 1;\n    if (jobs.ready()) return 2;\n    return one(back, jobs);\n}\n';
      final c = await TestClient.start({'chan.act': src});
      await c.open('chan.act');
      Future<String> hoverAt(String what) async {
        final (l, ch) = find(src, what);
        final h = asMap(await c.result('textDocument/hover', c.at('chan.act', l, ch)));
        return asMap(h['contents'])['value'] as String;
      }

      Future<List<Object?>> labelsAfter(String what) async {
        final (l, ch) = find(src, what);
        final r = await c.result('textDocument/completion', c.at('chan.act', l, ch + what.indexOf('.') + 1));
        final items = r is List ? r : asMap(r)['items'] as List;
        return [for (final i in items) asMap(i)['label']];
      }

      expect(await hoverAt('jobs = '), contains('Job@ jobs'));
      expect(await hoverAt('back = '), contains('@u32 back'));
      expect(await hoverAt('from;'), contains('@u32 from'));
      expect(await hoverAt('one(back'), contains('u32 one(@u32 from, Job@ to)'));
      expect(await hoverAt('ready()) return 1'), contains('a message is waiting'));
      expect(await labelsAfter('back.ready'), equals(['tryRecv', 'count', 'ready']));
      expect(await labelsAfter('jobs.ready'), equals(['trySend', 'ready']));
      await c.close();
    });

    test('hover inside and after a lambda', () async {
      const src = 'type Op = fn(u8) -> u8;\nvoid main() {\n    u32 total = 1;\n'
          '    Op f = fn(u8 val) -> u8 { return val + 1; };\n    total += 2;\n}\n';
      final c = await TestClient.start({'lam.act': src});
      await c.open('lam.act');
      Future<String> hoverAt(String what) async {
        final (l, ch) = find(src, what);
        final h = asMap(await c.result('textDocument/hover', c.at('lam.act', l, ch)));
        return asMap(h['contents'])['value'] as String;
      }

      expect(await hoverAt('val + 1'), contains('u8 val'));
      expect(await hoverAt('total += 2'), contains('u32 total'));
      final syms = await c.result('textDocument/documentSymbol', {
        'textDocument': {'uri': c.uri('lam.act')}
      });
      expect('$syms', isNot(contains('lambda')));
      await c.close();
    });

    test('hover on a fast global shows fast', () async {
      const src = 'fast u32 ticks;\nvoid main() {\n    ticks += 1;\n}\n';
      final c = await TestClient.start({'fast.act': src});
      expect(await c.open('fast.act'), isEmpty);
      final (l, ch) = find(src, 'ticks += 1');
      final h = asMap(await c.result('textDocument/hover', c.at('fast.act', l, ch)));
      expect(asMap(h['contents'])['value'] as String, contains('fast u32 ticks'));
      await c.close();
    });

    test('hover follows block scopes', () async {
      const src = 'void main() {\n    u32 x = 1;\n    {\n        u8 x = 2;\n        x += 1;\n    }\n    x += 5;\n}\n';
      final c = await TestClient.start({'scoped.act': src});
      await c.open('scoped.act');
      Future<String> hoverAt(String what) async {
        final (l, ch) = find(src, what);
        final h = asMap(await c.result('textDocument/hover', c.at('scoped.act', l, ch)));
        return asMap(h['contents'])['value'] as String;
      }

      expect(await hoverAt('x += 1'), contains('u8 x'));
      expect(await hoverAt('x += 5'), contains('u32 x'));
      await c.close();
    });

    test('hover on a constant shows its value', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'LIMIT)', 1);
      final v = asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
      expect(v, contains('const u32 LIMIT = 40'));
      await c.close();
    });

    test('hover on a type shows its layout and comment', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'Point p', 1);
      final v = asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
      expect(v, contains('type Point {'));
      expect(v, contains('ref Point next;'));
      expect(v, contains('offset 4'));
      expect(v, contains('Size 12 bytes'));
      expect(v, contains('A point on the screen.'));
      await c.close();
    });

    test('hover on a field and a method through a variable', () async {
      final c = await start();
      var (l, ch) = find(mainAct, 'p.x = 5', 2);
      var v = asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
      expect(v, contains('Field of `Point`, at offset 0, 4 bytes'));
      (l, ch) = find(mainAct, 'p.move', 3);
      v = asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
      expect(v, contains('void Point.move(u32 dx, u32 dy)'));
      await c.close();
    });

    test('hover on an element of an array parameter', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'pts[i].x', 7);
      final v = asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
      expect(v, contains('Field of `Point`'));
      await c.close();
    });

    test('go to definition across an import', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'p.move', 3);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      expect(loc['uri'], equals(c.uri('shapes.act')));
      final (dl, dc) = find(shapesAct, 'move(');
      expect(asMap(asMap(loc['range'])['start']), equals({'line': dl, 'character': dc}));
      await c.close();
    });

    test('go to definition of a local and of an import', () async {
      final c = await start();
      var (l, ch) = find(mainAct, 'return n', 7);
      var loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      final (dl, dc) = find(mainAct, 'n = 0');
      expect(asMap(asMap(loc['range'])['start']), equals({'line': dl, 'character': dc}));
      (l, ch) = find(mainAct, 'shapes.act', 2);
      loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      expect(loc['uri'], equals(c.uri('shapes.act')));
      await c.close();
    });

    test('completion after a dot lists fields and methods', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'p.x = 5', 2);
      final r = asMap(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      final labels = [for (final i in r['items'] as List) asMap(i)['label']];
      expect(labels, containsAll(['x', 'y', 'next', 'move', 'exists', 'destroy']));
      expect(labels, isNot(contains('main')));
      await c.close();
    });

    test('completion elsewhere lists names in scope and keywords', () async {
      final c = await start();
      final (l, ch) = find(mainAct, 'n += 1');
      final r = asMap(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      final labels = [for (final i in r['items'] as List) asMap(i)['label']];
      expect(labels, containsAll(['n', 'pts', 'i', 'LIMIT', 'RUNNING', 'Point', 'count', 'while', 'u32', 'true']));
      expect(labels, isNot(contains('total')));
      await c.close();
    });

    test('outline of a file', () async {
      final c = await start();
      final syms = await c.result('textDocument/documentSymbol', {
        'textDocument': {'uri': c.uri('main.act')}
      }) as List;
      final names = [for (final s in syms) asMap(s)['name']];
      expect(names, equals(['LIMIT', 'Mode', 'count', 'main']));
      final mode = asMap(syms[1]);
      expect([for (final m in mode['children'] as List) asMap(m)['name']],
          equals(['IDLE', 'RUNNING', 'STOPPED']));
      await c.close();
    });

    test('features keep working while the text does not parse', () async {
      final c = await start();
      final broken = mainAct.replaceFirst('trap(0);', 'trap(0');
      final d = await c.change('main.act', broken, 2);
      expect(d, isNot(isEmpty));
      final (l, ch) = find(broken, 'p.x = 5', 2);
      final r = asMap(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      expect([for (final i in r['items'] as List) asMap(i)['label']], contains('x'));
      await c.close();
    });
  });

  group('packages', () {
    const geoAct = '''package geo;

// A point of the geometry package.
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
''';

    const pkgMain = '''package main;
import "example.com/m/geo";

void main() {
    geo.Point p;
    geo.init(p, geo.UNIT);
    u32 s = p.sum();
    u32 k = geo.B;
}
''';

    final prelude = File('${Directory.current.path}/../../../lib/string.act').readAsStringSync();
    final integerPrelude = File('${Directory.current.path}/../../../lib/integer.act').readAsStringSync();

    Future<TestClient> start([Map<String, String> more = const {}]) async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "module": { "name": "example.com/m" } } }',
        'lib/string.act': prelude,
        'lib/integer.act': integerPrelude,
        'geo/geo.act': geoAct,
        'main.act': pkgMain,
        ...more,
      });
      return c;
    }

    Future<String> hover(TestClient c, String rel, String text, String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      final h = await c.result('textDocument/hover', c.at(rel, l, ch));
      return h == null ? '' : asMap(asMap(h)['contents'])['value'] as String;
    }

    test('a program made of packages checks cleanly', () async {
      final c = await start();
      expect(await c.open('main.act'), isEmpty);
      await c.close();
    });

    test('hover on alias.name shows the declaration and its package', () async {
      final c = await start();
      await c.open('main.act');
      final v = await hover(c, 'main.act', pkgMain, 'geo.Point', 4);
      expect(v, contains('type Point {'));
      expect(v, contains('In package `geo` (example.com/m/geo).'));
      expect(v, contains('A point of the geometry package.'));
      expect(await hover(c, 'main.act', pkgMain, 'geo.UNIT', 4), contains('const u32 UNIT = 1'));
      expect(await hover(c, 'main.act', pkgMain, 'geo.B', 4), contains('B = 5'));
      expect(await hover(c, 'main.act', pkgMain, 'p.sum', 2), contains('u32 Point.sum()'));
      expect(await hover(c, 'main.act', pkgMain, 'geo.init', 1), contains('import "example.com/m/geo"'));
      expect(await hover(c, 'main.act', pkgMain, 'geo.Point p', 10), contains('geo.Point p'));
      await c.close();
    });

    test('go to definition of alias.name and of a package import', () async {
      final c = await start();
      await c.open('main.act');
      var (l, ch) = find(pkgMain, 'geo.init', 5);
      var loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      expect(loc['uri'], equals(c.uri('geo/geo.act')));
      final (dl, dc) = find(geoAct, 'init(');
      expect(asMap(asMap(loc['range'])['start']), equals({'line': dl, 'character': dc}));
      (l, ch) = find(pkgMain, 'example.com', 3);
      loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      expect(loc['uri'], equals(c.uri('geo/geo.act')));
      await c.close();
    });

    test('completion after alias. lists the pub names; elsewhere the import names', () async {
      final c = await start();
      await c.open('main.act');
      var (l, ch) = find(pkgMain, 'geo.UNIT', 4);
      var r = asMap(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      var labels = [for (final i in r['items'] as List) asMap(i)['label']];
      expect(labels, containsAll(['Point', 'init', 'UNIT', 'A', 'B']));
      expect(labels, isNot(contains('hidden')));
      (l, ch) = find(pkgMain, 'u32 s');
      r = asMap(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      labels = [for (final i in r['items'] as List) asMap(i)['label']];
      expect(labels, containsAll(['geo', 'p', 'main']));
      expect(labels, isNot(contains('hidden')));
      expect(labels, isNot(contains('Point')));
      await c.close();
    });

    test("a package's file is checked with its folder, as that package", () async {
      final c = await start({'geo/more.act': 'package geo;\npub u32 twice(Point p) { return p.sum() * 2; }\n'});
      expect(await c.open('geo/more.act'), isEmpty);
      expect(await hover(c, 'geo/geo.act', geoAct, 'hidden = hidden', 0), contains('u32 hidden'));
      final syms = await c.result('textDocument/documentSymbol', {
        'textDocument': {'uri': c.uri('geo/geo.act')}
      }) as List;
      expect([for (final s in syms) asMap(s)['name']],
          equals(['Point', 'Kind', 'UNIT', 'hidden', 'init', 'Point.sum']));
      await c.close();
    });

    test('a test file is checked with the files of its folder', () async {
      final c = await start({
        'geo/geo_test.act': 'package geo;\nvoid check() { Point p; p.x = 1; p.sum(); }\n',
        'prog/main.act': 'package main;\nu32 three() { return 3; }\nvoid main() { }\n',
        'prog/main_test.act': 'package main;\nu32 four() { return three() + 1; }\n',
      });
      expect(await c.open('geo/geo_test.act'), isEmpty);
      expect(await c.open('prog/main_test.act'), isEmpty);
      await c.close();
    });

    test('an unused import and a folder named differently are warnings', () async {
      final c = await start({
        'shapes2/s.act': 'package shapes;\npub u32 one() { return 1; }\n',
        'other.act': 'package main;\nimport "example.com/m/shapes2";\nvoid main() { }\n',
      });
      final d = await c.open('other.act');
      expect(d.map((e) => asMap(e)['message']),
          contains("import 'example.com/m/shapes2' is not used"));
      final w = await c.open('shapes2/s.act');
      expect(w.map((e) => asMap(e)['message']),
          contains("package 'shapes' is in the folder 'shapes2'; by convention a package's folder has its name"));
      await c.close();
    });

    test('a module entry that is not an object is reported', () async {
      final c = await TestClient.start({'action.json': '{ "action": { "module": "x" } }'});
      expect(await c.open('main.act', 'void main() { }\n'), isEmpty);
      final d = c.lastDiagnostics('action.json')!;
      expect(asMap(d.first)['message'] as String, contains('"module" must be an object such as'));
      await c.close();
    });
  });

  test('templates: hover, definition and symbols', () async {
    const text = '''// The larger one.
[T] T larger(T left, T right) {
    T out = left;
    if (right > out) out = right;
    return out;
}

type Port { u16 id; }
[Self] u32 idOf(Self p) { return p.id; }

// Of bytes.
type largerByte = [T = u8] T larger(T, T);
Port.number = [Self] u32 idOf(Self);

void main() {
    Port p;
    u32 x = largerByte(1, 2) + p.number();
}
''';
    final c = await TestClient.start({});
    expect(await c.open('main.act', text), isEmpty);
    Future<String> hover(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      return asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
    }

    final call = await hover('largerByte(1');
    expect(call, contains('u8 largerByte(u8 left, u8 right)'));
    expect(call, contains('Made from template `larger`, with `T = u8`.'));
    expect(call, contains('Of bytes.'));
    expect(await hover('p.number', 2), contains('u32 Port.number()'));
    expect(await hover('larger(T, T)'), contains('[T] T larger(T left, T right)'));
    expect(await hover('out = right'), contains('T out'));
    Future<int> definition(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      return asMap(asMap(loc['range'])['start'])['line'] as int;
    }

    expect(await definition('largerByte(1'), equals(11));
    expect(await definition('larger(T, T)'), equals(1));
    expect(await definition('p.number', 2), equals(12));
    await c.close();
  });

  test('generic types: hover, definition, completion and symbols', () async {
    const text = '''// Values in a row.
[T] type List {
    ref T items[];
    u32 count;
}
// The value at i.
[T] T List.get(u32 i) { return this.items[i]; }
[T] void List.drop() { this.count = 0; }
static [T] List List.empty() { return List.create(); }

// Some bytes.
type Bytes = [T = u8] List;

void main() {
    Bytes b = Bytes.empty();
    u32 x = b.get(1);
    b.count = 2;
}
''';
    final c = await TestClient.start({});
    expect(await c.open('main.act', text), isEmpty);
    Future<String> hover(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      return asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
    }

    Future<int> definition(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      return asMap(asMap(loc['range'])['start'])['line'] as int;
    }

    final type = await hover('Bytes b');
    expect(type, contains('type Bytes {'));
    expect(type, contains('u8 items[];'));
    expect(type, contains('Made from generic type `List`, with `T = u8`.'));
    expect(type, contains('Some bytes.'));
    final get = await hover('b.get', 2);
    expect(get, contains('u8 Bytes.get(u32 i)'));
    expect(get, contains('Made from generic type `List`'));
    expect(get, contains('The value at i.'));
    expect(await hover('List;'), contains('[T] type List {'));
    expect(await hover('List.drop', 5), contains('[T] void List.drop()'));
    expect(await definition('Bytes b'), equals(11));
    expect(await definition('b.get', 2), equals(6));
    expect(await definition('b.count', 2), equals(3));
    expect(await definition('List;'), equals(1));
    final (l, ch) = find(text, 'b.get', 2);
    final got = await c.result('textDocument/completion', c.at('main.act', l, ch));
    final labels = [for (final i in (got is List ? got : asMap(got)['items'] as List)) asMap(i)['label']];
    expect(labels, containsAll(['get', 'drop', 'items', 'count']));
    final syms = await c.result('textDocument/documentSymbol', {
      'textDocument': {'uri': c.uri('main.act')}
    }) as List;
    expect([for (final s in syms) asMap(s)['name']],
        equals(['List', 'List.get', 'List.drop', 'List.empty', 'Bytes', 'main']));
    await c.close();
  });

  test('loops over containers: hover, definition and completion', () async {
    const text = '''type Bag { u32 items[4]; u32 count; }
(u32, bool) Bag.iterBegin() { return (0, this.count > 0); }
(u32, bool) Bag.iterNext(u32 at) { return (at + 1, at + 1 < this.count); }
u32 Bag.iterValue(u32 at) { return this.items[at]; }

void main() {
    Bag bag;
    u32 list[3] = {1, 2, 3};
    string names[2][8] = {"a", "b"};
    u32 total = 0;
    for (u32 value : bag) total += value;
    for (u32 index, u32 item : list) { total += item * index; }
    for (string word : names) { total += word.len; }
}
''';
    final c = await TestClient.start({});
    expect(await c.open('main.act', text), isEmpty);
    Future<String> hover(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      return asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
    }

    Future<int> definition(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      return asMap(asMap(loc['range'])['start'])['line'] as int;
    }

    expect(await hover('value;'), contains('u32 value'));
    expect(await hover('item * index'), contains('u32 item'));
    expect(await hover('index; }'), contains('u32 index'));
    expect(await hover('word.len'), contains('string word'));
    expect(await definition('value;'), equals(10));
    expect(await definition('item * index'), equals(11));
    expect(await definition('word.len'), equals(12));
    final (l, ch) = find(text, 'item * index');
    final got = await c.result('textDocument/completion', c.at('main.act', l, ch));
    final labels = [for (final i in (got is List ? got : asMap(got)['items'] as List)) asMap(i)['label'] as String];
    expect(labels, containsAll(['item', 'index', 'total']));
    expect(labels.where((x) => x.contains('~')), isEmpty);
    await c.close();
  });

  test('interfaces: hover, definition, completion and symbols', () async {
    const text = '''// What can be drawn.
interface Shape {
    // Its size.
    u32 area();
    u32 id;
}
interface Named {
    Shape;
    string label(u32 most);
}
type Square { u32 side; u32 id; }
u32 Square.area() { return this.side * this.side; }
type Row { ref Shape first; ref Shape all[4]; }
ref Shape global[3];

Shape bigger(Shape a, Shape b) { if (a.area() > b.area()) return a; return b; }

void main() {
    Square s = {side: 2};
    Row row;
    Shape shape = bigger(s, s);
    row.all[1] = Square.create(side: 3);
    global[2] = Square.create(side: 4);
    u32 x = shape.area() + shape.id;
    row.first = shape;
}
''';
    final c = await TestClient.start({});
    expect(await c.open('main.act', text), isEmpty);
    Future<String> hover(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      return asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
    }

    Future<int> definition(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      return asMap(asMap(loc['range'])['start'])['line'] as int;
    }

    Future<List<String>> complete(String needle, int offset) async {
      final (l, ch) = find(text, needle, offset);
      final got = await c.result('textDocument/completion', c.at('main.act', l, ch));
      return [for (final i in (got is List ? got : asMap(got)['items'] as List)) asMap(i)['label'] as String];
    }

    final shown = {
      for (final (n, o) in [
        ('Shape shape', 0), ('Named {', 0), ('shape.area', 6), ('shape.id', 6), ('shape;', 0), ('row.first', 4),
        ('row.all', 4), ('global[2]', 0), ('Row row', 0), ('bigger(s', 0),
      ])
        n: await hover(n, o)
    };
    expect(shown['Shape shape'], contains('interface Shape {\n    u32 area();\n    u32 id;\n}'));
    expect(shown['Shape shape'], contains('What can be drawn.'));
    expect(shown['Named {'], contains('interface Named {\n    Shape;\n    string label(u32 most);\n}'));
    expect(shown['shape.area'], contains('u32 Shape.area()'));
    expect(shown['shape.area'], contains('Its size.'));
    expect(shown['shape.id'], contains('u32 id'));
    expect(shown['shape;'], contains('Shape shape'));
    expect(shown['row.first'], contains('ref Shape first'));
    expect(shown['row.all'], contains('ref Shape all'));
    expect(shown['global[2]'], contains('ref Shape global[3]'));
    expect(shown['Row row'], contains('ref Shape first;'));
    expect(shown['bigger(s'], contains('Shape bigger(Shape a, Shape b)'));
    for (final e in shown.entries) {
      expect(e.value, isNot(contains('~')), reason: e.key);
    }
    expect(await definition('Shape shape'), equals(1));
    expect(await definition('shape.area', 6), equals(3));
    expect(await definition('shape.id', 6), equals(4));
    final labels = await complete('shape.area', 6);
    expect(labels, containsAll(['area', 'id']));
    expect(labels.where((x) => x.contains('~') ), isEmpty);
    expect((await complete('bigger(s', 0)).where((x) => x.contains('~') || x.startsWith('__')), isEmpty);
    final syms = await c.result('textDocument/documentSymbol', {
      'textDocument': {'uri': c.uri('main.act')}
    }) as List;
    expect([for (final s in syms) asMap(s)['name']],
        equals(['Shape', 'Named', 'Square', 'Square.area', 'Row', 'global', 'bigger', 'main']));
    expect([for (final s in asMap(syms.first)['children'] as List) asMap(s)['name']], equals(['area', 'id']));
    await c.close();
  });

  test('a switch on a kind: hover, definition and completion of the name in a case', () async {
    const text = '''interface Shape { u32 id; }
type Square { u32 id; u32 side; }
type Dot { u32 id; }
error Late { u32 by; }

u32 size(Shape shape, Err e) {
    switch (shape.kind) {
        case Square square: return square.side;
        case Dot: return 1;
        default:
    }
    switch (e.kind) { case Late late: return late.by; default: }
    if (shape.kind == Square) return shape.as(Square).side;
    return 0;
}
void main() { }
''';
    final c = await TestClient.start({});
    expect(await c.open('main.act', text), isEmpty);
    Future<String> hover(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      return asMap(asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)))['contents'])['value'] as String;
    }

    Future<int> definition(String needle, [int offset = 0]) async {
      final (l, ch) = find(text, needle, offset);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      return asMap(asMap(loc['range'])['start'])['line'] as int;
    }

    Future<List<String>> complete(String needle, int offset) async {
      final (l, ch) = find(text, needle, offset);
      final got = await c.result('textDocument/completion', c.at('main.act', l, ch));
      return [for (final i in (got is List ? got : asMap(got)['items'] as List)) asMap(i)['label'] as String];
    }

    expect(await hover('square.side'), contains('Square square'));
    expect(await hover('Square square'), contains('type Square {'));
    expect(await hover('Dot:'), contains('type Dot {'));
    expect(await hover('late.by'), contains('Late late'));
    expect(await hover('shape.kind', 6), contains('The type of the value of an interface'));
    expect(await hover('.as(Square)', 1), contains('The value as its own type'));
    expect(await definition('square.side'), equals(7));
    expect(await definition('square.side', 7), equals(1));
    expect(await definition('Dot:'), equals(2));
    expect(await complete('square.side', 7), containsAll(['side', 'id']));
    expect(await complete('shape.kind', 6), containsAll(['kind', 'as', 'id']));
    expect((await complete('return 0', 0)).where((x) => x.contains('~')), isEmpty);
    await c.close();
  });

  group('modules', () {
    final prelude = File('${Directory.current.path}/../../../lib/string.act').readAsStringSync();
    final integerPrelude = File('${Directory.current.path}/../../../lib/integer.act').readAsStringSync();
    const appMain = '''package main;
import "example.com/me/plib/console";

void main() {
    u32 v = console.twice(2);
}
''';

    test('a required module that is not fetched is an error on its entry', () async {
      final c = await TestClient.start({
        'action.json': '{\n  "action": {\n    "module": { "name": "example.com/me/app" },\n'
            '    "requires": {\n      "example.com/me/plib": { "version": "v1.0.0" }\n    }\n  }\n}\n',
        'lib/string.act': prelude,
        'lib/integer.act': integerPrelude,
      });
      final d = await c.open('main.act', appMain);
      expect(asMap(d.first)['message'] as String,
          contains("module example.com/me/plib v1.0.0 is not fetched; run 'action --fetch' (in Particle: make deps)"));
      final p = asMap(c.lastDiagnostics('action.json')!.first);
      expect(p['message'] as String, contains('is not fetched'));
      expect(asMap(asMap(p['range'])['start'])['line'], equals(4));
      await c.close();
    });

    test('hover and go to definition reach into another module', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "module": { "name": "example.com/me/app" }, '
            '"requires": { "example.com/me/plib": { "path": "libs/plib" } } } }',
        'lib/string.act': prelude,
        'lib/integer.act': integerPrelude,
        'libs/plib/action.json': '{ "action": { "module": { "name": "example.com/me/plib" } } }',
        'libs/plib/console/console.act':
            'package console;\n\n// Doubles x.\npub u32 twice(u32 x) {\n    return x * 2;\n}\n',
      });
      expect(await c.open('main.act', appMain), isEmpty);
      final (l, ch) = find(appMain, 'twice(2)', 1);
      final h = asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)));
      final v = asMap(h['contents'])['value'] as String;
      expect(v, contains('u32 twice(u32 x)'));
      expect(v, contains('In package `console` (example.com/me/plib/console).'));
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      expect(loc['uri'], equals(c.uri('libs/plib/console/console.act')));
      expect(c.lastDiagnostics('action.json') ?? const [], isEmpty);
      await c.close();
    });

    test('a malformed requirement is reported on action.json', () async {
      final c = await TestClient.start({
        'action.json': '{\n  "action": {\n    "module": { "name": "example.com/me/app" },\n'
            '    "requires": {\n      "example.com/me/plib": { "version": "1.0" }\n    }\n  }\n}\n',
      });
      await c.open('main.act', 'void main() { }\n');
      final p = asMap(c.lastDiagnostics('action.json')!.first);
      expect(p['message'] as String, contains("'1.0' is not a version: write a git tag such as v1.2.0"));
      expect(asMap(asMap(p['range'])['start'])['line'], equals(4));
      await c.close();
    });
  });

  group('types: constants, static functions and overloads', () {
    final integer = File('${Directory.current.path}/../../../lib/integer.act').readAsStringSync();
    final strings = File('${Directory.current.path}/../../../lib/string.act').readAsStringSync();
    const prog = '''import "integer.act";
import "string.act";

u32 twice(u32 x) { return x * 2; }
u32 twice(u8 x) { return x * 3; }

void main() {
    u8 a = 3;
    u8 r = Integer.min(a, Integer.MAX_U8);
    u32 t = twice(a);
    string s[8] = "abc";
    s32 i = s.find(98);
    u32 e = string.equals(s, "abc");
}
''';

    Future<TestClient> start() =>
        TestClient.start({'lib/integer.act': integer, 'lib/string.act': strings});

    Future<String> hover(TestClient c, String needle, [int offset = 0]) async {
      final (l, ch) = find(prog, needle, offset);
      final h = await c.result('textDocument/hover', c.at('main.act', l, ch));
      return h == null ? '' : asMap(asMap(h)['contents'])['value'] as String;
    }

    test('the program checks cleanly', () async {
      final c = await start();
      expect(await c.open('main.act', prog), isEmpty);
      await c.close();
    });

    test('hover shows a type constant, every version of an overloaded function, and string methods', () async {
      final c = await start();
      await c.open('main.act', prog);
      expect(await hover(c, 'Integer.MAX_U8', 8), contains('const u8 Integer.MAX_U8 = 255'));
      final min = await hover(c, 'Integer.min', 8);
      expect(min, contains('u8 Integer.min(u8 a, u8 b)'));
      expect(min, contains('s32 Integer.min(s32 a, s32 b)'));
      expect(min, contains('6 versions.'));
      final tw = await hover(c, 'twice(a)');
      expect(tw, contains('u32 twice(u32 x)'));
      expect(tw, contains('u32 twice(u8 x)'));
      expect(await hover(c, 's.find', 2), contains('s32 string.find(u8 ch)'));
      expect(await hover(c, 'string.equals', 7), contains('u32 string.equals(string s1, string s2)'));
      await c.close();
    });

    test('completion after a type lists its constants and static functions; go to definition finds them',
        () async {
      final c = await start();
      await c.open('main.act', prog);
      var (l, ch) = find(prog, 'Integer.min', 8);
      final r = asMap(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      final labels = [for (final i in r['items'] as List) asMap(i)['label']];
      expect(labels, containsAll(['MIN_U8', 'MAX_S32', 'min', 'max', 'abs', 'sign', 'neg']));
      (l, ch) = find(prog, 'Integer.MAX_U8', 8);
      final loc = asMap(await c.result('textDocument/definition', c.at('main.act', l, ch)));
      expect(loc['uri'], equals(c.uri('lib/integer.act')));
      await c.close();
    });
  });

  group('references and rename', () {
    const prog = '''type Point {
    u32 x;
    u32 y;
};

u32 twice(u32 v);

u32 Point.sum() {
    return this.x + this.y;
}

u32 twice(u32 v) {
    return v * 2;
}

u32 twice(u8 v) {
    return v * 3;
}

u32 total;

void main() {
    Point p;
    p.x = 1;
    u32 count = p.sum();
    count = count + twice(p.x) + twice(u8(1));
    total = count;
}
''';

    List<String> refs(TestClient c, Object? r) => [
          for (final l in r as List)
            '${asMap(asMap(asMap(l)['range'])['start'])['line']}:${asMap(asMap(asMap(l)['range'])['start'])['character']}'
        ];

    Future<List<String>> references(TestClient c, String needle, [int offset = 0, bool decl = true]) async {
      final (l, ch) = find(prog, needle, offset);
      final r = await c.result('textDocument/references', {
        ...c.at('main.act', l, ch),
        'context': {'includeDeclaration': decl}
      });
      return refs(c, r);
    }

    test('references of a local, a field, a method, a type and every version of a function', () async {
      final c = await TestClient.start({});
      await c.open('main.act', prog);
      expect(await references(c, 'count = p.sum'), equals(['24:8', '25:4', '25:12', '26:12']));
      expect(await references(c, 'x;'), equals(['1:8', '8:16', '23:6', '25:28']));
      expect(await references(c, 'sum()', 0), equals(['7:10', '24:18']));
      expect(await references(c, 'Point {'), equals(['0:5', '7:4', '22:4']));
      // twice: the prototype, both definitions and both calls
      expect(await references(c, 'twice(p.x)'), equals(['5:4', '11:4', '15:4', '25:20', '25:33']));
      expect(await references(c, 'twice(p.x)', 0, false), equals(['25:20', '25:33']));
      await c.close();
    });

    test('the values in a \$"..." are code: hover, definition and rename', () async {
      const src = 'package main;\nimport "example.com/m/lib/std/fmt";\ntype W { u32 n; }\nvoid W.write(u32 x) { }\n'
          'void main() {\n    W w;\n    u32 total = 3;\n    w.put(\$"total {{total}} {total + 1:x8} \\"{(total):4}\\"");\n}\n';
      String prelude(String name) => File('${Directory.current.path}/../../../lib/$name').readAsStringSync();
      final c = await TestClient.start({
        'action.json': '{ "action": { "module": { "name": "example.com/m" } } }',
        'lib/string.act': prelude('string.act'),
        'lib/integer.act': prelude('integer.act'),
        'lib/std/fmt/fmt.act': 'package fmt;\npub interface Out { void write(u32 x); }\npub Out to(Out w) { return w; }\n'
            'pub Out Out.put(string s) { return this; }\npub Out Out.put(u32 v, u32 width) { return this; }\n'
            'pub Out Out.hexLower(u32 v, u32 width) { return this; }\n',
      });
      await c.open('main.act', src);
      final (l, ch) = find(src, 'total + 1');
      final h = asMap(await c.result('textDocument/hover', c.at('main.act', l, ch)));
      expect(asMap(h['contents'])['value'] as String, contains('u32 total'));
      final r = asMap(await c.result('textDocument/rename', {...c.at('main.act', l, ch), 'newName': 'sum2'}));
      final edits = asMap(r['changes'])[c.uri('main.act')] as List;
      expect(edits.length, equals(3));
      await c.close();
    });

    test('rename replaces every reference; a bad name or nothing to rename is refused', () async {
      final c = await TestClient.start({});
      await c.open('main.act', prog);
      var (l, ch) = find(prog, 'total = count');
      final r = asMap(await c.result('textDocument/rename', {...c.at('main.act', l, ch), 'newName': 'sum2'}));
      final edits = asMap(r['changes'])[c.uri('main.act')] as List;
      expect(edits.length, equals(2));
      expect(asMap(edits.first)['newText'], equals('sum2'));
      final bad = await c.request('textDocument/rename', {...c.at('main.act', l, ch), 'newName': 'while'});
      expect(asMap(bad['error'])['message'], equals("'while' is a keyword"));
      (l, ch) = find(prog, 'return v * 2');
      final none = await c.request('textDocument/prepareRename', c.at('main.act', l, ch));
      expect(asMap(none['error'])['message'], equals('there is nothing here to rename'));
      (l, ch) = find(prog, 'twice(u8');
      final prep = asMap(await c.result('textDocument/prepareRename', c.at('main.act', l, ch)));
      expect(prep['placeholder'], equals('twice'));
      await c.close();
    });
  });

  group('code actions and signature help', () {
    final integer = File('${Directory.current.path}/../../../lib/integer.act').readAsStringSync();
    final strings = File('${Directory.current.path}/../../../lib/string.act').readAsStringSync();

    /// [text] with the TextEdits [edits] applied.
    String apply(String text, List edits) {
      final ls = text.split('\n');
      int offset(Map pos) {
        var o = 0;
        for (var l = 0; l < (pos['line'] as int); l++) {
          o += ls[l].length + 1;
        }
        return o + (pos['character'] as int);
      }

      final sorted = [for (final e in edits) asMap(e)]
        ..sort((a, b) => offset(asMap(asMap(b['range'])['start'])).compareTo(offset(asMap(asMap(a['range'])['start']))));
      var out = text;
      for (final e in sorted) {
        final r = asMap(e['range']);
        out = out.replaceRange(offset(asMap(r['start'])), offset(asMap(r['end'])), e['newText'] as String);
      }
      return out;
    }

    /// The code actions for [diag] (or for the range [l]:[c]-[l2]:[c2]).
    Future<List<Map<String, Object?>>> actions(TestClient c, String file,
        {Object? diag, int l = 0, int ch = 0, int? l2, int? ch2, List<String>? only}) async {
      final range = diag != null
          ? asMap(diag)['range']
          : {
              'start': {'line': l, 'character': ch},
              'end': {'line': l2 ?? l, 'character': ch2 ?? ch}
            };
      final r = await c.result('textDocument/codeAction', {
        'textDocument': {'uri': c.uri(file)},
        'range': range,
        'context': {
          'diagnostics': [if (diag != null) diag],
          if (only != null || diag != null) 'only': only ?? ['quickfix'],
        },
      }) as List;
      return [for (final a in r) asMap(a)];
    }

    String applied(TestClient c, String file, String text, Map<String, Object?> action) =>
        apply(text, asMap(asMap(action['edit'])['changes'])[c.uri(file)] as List);

    test('quick fixes: unused and missing imports, string ==, exists() and versions', () async {
      final c = await TestClient.start({'lib/integer.act': integer, 'lib/string.act': strings, 'helpers.act': 'u32 helper(u32 x) { return x; }\n'});
      // A missing import of integer.act, and of the file declaring helper
      var src = 'void main() {\n    u32 a = Integer.max(1, 2);\n}\n';
      var d = await c.open('main.act', src);
      var a = await actions(c, 'main.act', diag: d.first);
      expect(a.single['title'], equals('Import "integer.act"'));
      expect(applied(c, 'main.act', src, a.single), startsWith('import "integer.act";\nvoid main() {'));
      src = 'void main() {\n    u32 a = helper(1);\n}\n';
      d = await c.change('main.act', src, 2);
      a = await actions(c, 'main.act', diag: d.first);
      expect(a.single['title'], equals('Import "helpers.act"'));
      // Strings compared with == and !=
      src = 'import "string.act";\nvoid main() {\n    string a[4] = "x";\n    u32 e = 0;\n    if (a != "y") { e = 1; }\n}\n';
      d = await c.change('main.act', src, 3);
      a = await actions(c, 'main.act', diag: d.first);
      expect(applied(c, 'main.act', src, a.single), contains('if (!a.equals("y")) { e = 1; }'));
      // A reference that may be empty
      src = 'type N { u32 v; };\nN find(u32 id) { if (id == 0) { ref N none; return none; } N n = N.create(); return n; }\n'
          'void main() {\n    N a = find(1);\n    a.v = 2;\n}\n';
      d = await c.change('main.act', src, 4);
      a = await actions(c, 'main.act', diag: d.first);
      expect(applied(c, 'main.act', src, a.single), contains('    if (a.exists()) {\n        a.v = 2;\n    }'));
      // One that came with an error
      src = 'error E;\ntype N { u32 v; };\n(N, Err) find(u32 id) { ref N n; if (id == 0) return (n, E.make()); '
          'return (N.create(), Err.none); }\nvoid main() {\n    (N a, Err e) = find(1);\n    a.v = 2;\n}\n';
      d = await c.change('main.act', src, 40);
      a = await actions(c, 'main.act', diag: d.first);
      expect(applied(c, 'main.act', src, a.single), contains('    if (e.ok()) {\n        a.v = 2;\n    }'));
      // An ambiguous call: one fix per version
      src = 'u8 f(u8 x, u8 y) { return 1; }\nu16 f(u16 x, u16 y) { return 2; }\nvoid main() {\n    u8 a = 1;\n    u16 b = 2;\n    u32 r = f(a, b);\n}\n';
      d = await c.change('main.act', src, 45);
      a = await actions(c, 'main.act', diag: d.first);
      expect([for (final x in a) x['title']], equals(['Call f(u8, u8)', 'Call f(u16, u16)']));
      expect(applied(c, 'main.act', src, a.first), contains('u32 r = f(a, u8(b));'));
      expect(applied(c, 'main.act', src, a.last), contains('u32 r = f(u16(a), b);'));
      await c.close();
    });

    test('quick fixes: pub, the package name, an unused import and a method stub', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "module": { "name": "example.com/m" } } }',
        'lib/integer.act': integer,
        'lib/string.act': strings,
        'geo/geo.act': 'package geo;\n\npub type Point {\n    pub u32 x;\n    u32 hidden;\n};\n',
        'other/o.act': 'package o;\npub u32 one() { return 1; }\n',
      });
      var src = 'package main;\nimport "example.com/m/geo";\nimport "example.com/m/other";\nvoid main() {\n    geo.Point p;\n    u32 h = p.hidden;\n}\n';
      var d = await c.open('main.act', src);
      final notPub = d.firstWhere((x) => '${asMap(x)['message']}'.contains('is not pub'));
      var a = await actions(c, 'main.act', diag: notPub);
      expect(a.single['title'], equals("Make 'hidden' pub"));
      final geoEdits = asMap(asMap(a.single['edit'])['changes'])[c.uri('geo/geo.act')] as List;
      expect(apply('package geo;\n\npub type Point {\n    pub u32 x;\n    u32 hidden;\n};\n', geoEdits), contains('    pub u32 hidden;'));
      // The unused import, once the error is gone
      src = 'package main;\nimport "example.com/m/geo";\nimport "example.com/m/other";\nvoid main() {\n    geo.Point p;\n}\n';
      d = await c.change('main.act', src, 6);
      final unused = d.firstWhere((x) => '${asMap(x)['message']}'.contains('is not used'));
      a = await actions(c, 'main.act', diag: unused);
      expect(applied(c, 'main.act', src, a.single), isNot(contains('example.com/m/other')));
      // A method that is not declared: a stub after the type
      src = 'package main;\nimport "example.com/m/geo";\nvoid main() {\n    geo.Point p;\n    u32 n = 3;\n    u32 r = p.scale(n, 2);\n}\n';
      d = await c.change('main.act', src, 7);
      a = await actions(c, 'main.act', diag: d.first);
      final stub = asMap(asMap(a.single['edit'])['changes'])[c.uri('geo/geo.act')] as List;
      expect(apply('package geo;\n\npub type Point {\n    pub u32 x;\n    u32 hidden;\n};\n', stub),
          contains('};\n\nu32 Point.scale(u32 n, u32 b) {\n    return 0;\n}\n'));
      await c.close();
    });

    test('organize imports: files then packages, alphabetical; unused and duplicates removed', () async {
      final c = await TestClient.start({
        'action.json': '{ "action": { "module": { "name": "example.com/m" } } }',
        'lib/integer.act': integer,
        'lib/string.act': strings,
        'b.act': 'u32 bee() { return 1; }\n',
        'a.act': 'u32 ay() { return 1; }\n',
        'zed/z.act': 'package zed;\npub u32 z() { return 1; }\n',
        'geo/g.act': 'package geo;\npub u32 g() { return 1; }\n',
        'other/o.act': 'package other;\npub u32 o() { return 1; }\n',
      });
      const src = 'package main;\n// zed first\nimport "example.com/m/zed";\nimport "b.act";\nimport "example.com/m/other";\n'
          'import "example.com/m/geo";\nimport "a.act";\nimport "b.act";\n\nvoid main() { u32 v = zed.z() + geo.g() + ay() + bee(); }\n';
      await c.open('main.act', src);
      final a = await actions(c, 'main.act', only: ['source.organizeImports']);
      expect(applied(c, 'main.act', src, a.single),
          startsWith('package main;\nimport "a.act";\nimport "b.act";\n\nimport "example.com/m/geo";\n'
              '// zed first\nimport "example.com/m/zed";\n\nvoid main()'));
      await c.close();
    });

    test('extract a constant (with a rename on it) and inline one', () async {
      final c = await TestClient.start({});
      const src = 'const u32 LIMIT = 40;\n\nvoid main() {\n    u8 w = 20 + 2;\n    u32 x = LIMIT * 2;\n    u32 y = LIMIT;\n}\n';
      await c.open('main.act', src);
      // Select "20 + 2"
      var a = await actions(c, 'main.act', l: 3, ch: 11, ch2: 17, only: ['refactor.extract']);
      expect([for (final x in a) x['title']], equals(['Extract to a constant', 'Extract to a file constant']));
      expect(applied(c, 'main.act', src, a.first), contains('    const u8 NEW_CONSTANT = 20 + 2;\n    u8 w = NEW_CONSTANT;'));
      expect(asMap(a.first['command'])['command'], equals('action.renameAt'));
      expect(asMap(a.first['command'])['arguments'], equals([c.uri('main.act'), 4, 11]));
      expect(applied(c, 'main.act', src, a.last), startsWith('const u8 NEW_CONSTANT = 20 + 2;\n\nconst u32 LIMIT = 40;'));
      // Inline LIMIT here, and everywhere
      a = await actions(c, 'main.act', l: 4, ch: 13, only: ['refactor.inline']);
      expect([for (final x in a) x['title']],
          equals(["Inline 'LIMIT' here", "Inline every use of 'LIMIT' and remove it"]));
      expect(applied(c, 'main.act', src, a.first), contains('u32 x = 40 * 2;\n    u32 y = LIMIT;'));
      expect(applied(c, 'main.act', src, a.last), equals('\nvoid main() {\n    u8 w = 20 + 2;\n    u32 x = 40 * 2;\n    u32 y = 40;\n}\n'));
      await c.close();
    });

    test('signature help shows every version, with the one the compiler chose active', () async {
      final c = await TestClient.start({'lib/integer.act': integer});
      const src = 'import "integer.act";\nvoid main() {\n    s16 a = 1;\n    s16 m = Integer.max(a, 2);\n}\n';
      await c.open('main.act', src);
      final (l, ch) = find(src, ', 2)', 1);
      final h = asMap(await c.result('textDocument/signatureHelp', c.at('main.act', l, ch)));
      final sigs = [for (final s in h['signatures'] as List) asMap(s)['label']];
      expect(sigs.length, equals(6));
      expect(sigs[h['activeSignature'] as int], equals('s16 Integer.max(s16 a, s16 b)'));
      expect(h['activeParameter'], equals(1));
      await c.close();
    });

    test('errors: a function as written, the fields of a kind, and what the compiler makes stays hidden', () async {
      final c = await TestClient.start({});
      const src = 'error SyntaxErr { u32 line; }\nerror ParseErr { SyntaxErr; u16 col; }\n\n'
          '// Reads it\n(u32, Err) parse(u32 n) {\n    return (n, ParseErr.make(line: 3));\n}\n\n'
          'void main() {\n    (u32 v, Err e) = parse(4);\n    ParseErr p = e.as(ParseErr);\n'
          '    u32 l = p.line;\n    p.line;\n}\n';
      await c.open('main.act', src);
      Future<String> hover(String at, [int plus = 0]) async {
        final (l, ch) = find(src, at, plus);
        return jsonEncode(await c.result('textDocument/hover', c.at('main.act', l, ch)));
      }

      expect(await hover('parse(4)'), contains('(u32, Err) parse(u32 n)'));
      expect(await hover('p.line;', 2), contains('u32 line'));
      final symbols = jsonEncode(await c.result('textDocument/documentSymbol', {
        'textDocument': {'uri': c.uri('main.act')}
      }));
      expect(symbols, contains('ParseErr'));
      expect(symbols, isNot(contains('__')));
      expect(symbols, isNot(contains('~')));
      final (l, ch) = find(src, 'p.line;\n}', 2);
      final items = jsonEncode(await c.result('textDocument/completion', c.at('main.act', l, ch)));
      for (final name in ['line', 'col', 'failed', 'message']) {
        expect(items, contains('"$name"'));
      }
      expect(items, isNot(contains('__')));
      await c.close();
    });
  });
}
