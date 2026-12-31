import 'package:action/action.dart';
import 'package:test/test.dart';

List<String> kinds(String src) =>
    [for (final t in tokenize(src)) if (t.type != 'EOF') t.type];

List<String> values(String src) =>
    [for (final t in tokenize(src)) if (t.type != 'EOF') t.val];

void main() {
  group('lexer', () {
    test('keywords, identifiers and numbers', () {
      expect(values('u32 x = 0x1F;'), ['u32', 'x', '=', '0x1F', ';']);
      expect(kinds('while foo'), ['KEYWORD', 'IDENT']);
    });

    test('yield and waitUntil are identifiers, not keywords', () {
      expect(kinds('yield waitUntil pkExit'), ['IDENT', 'IDENT', 'IDENT']);
    });

    test('continue is a keyword', () {
      expect(kinds('continue'), ['KEYWORD']);
    });

    test('compound assignment operators are single tokens', () {
      expect(values('a <<= b >>= c += d'), ['a', '<<=', 'b', '>>=', 'c', '+=', 'd']);
    });

    test('character literals, including \\x escapes', () {
      expect(values(r"'a' '\n' '\x41' '\''"), [r"'a'", r"'\n'", r"'\x41'", r"'\''"]);
      expect(kinds(r"'\x41'"), ['CHAR']);
    });

    test('an unexpected character is an error with its location', () {
      expect(
          () => tokenize('u32 x;\n#define A 1', fname: 'f.act'),
          throwsA(isA<CompileError>().having(
              (e) => e.message, 'message', contains("f.act:2:0: Unexpected character '#'"))));
      expect(() => tokenize('u32 \$x;'), throwsA(isA<CompileError>()));
    });

    test('comments and whitespace are skipped', () {
      expect(values('a // line\n/* block\n */ b'), ['a', 'b']);
    });
  });

  test('\$"...": its texts, and the tokens of what is in { }', () {
    final toks = tokenize(r'x = $"a{{ {n + 1:x8}\n{t["b:}"]}";', fname: 'f.act');
    expect([for (final t in toks) t.type], [
      'IDENT', 'OP', 'INTERP', 'INTERP_TEXT', 'INTERP_EXPR', 'IDENT', 'OP', 'INT', 'INTERP_FORMAT', 'INTERP_TEXT', //
      'INTERP_EXPR', 'IDENT', 'PUNCT', 'STRING', 'PUNCT', 'INTERP_FORMAT', 'INTERP_END', 'PUNCT', 'EOF',
    ]);
    expect([for (final t in toks.skip(3).take(7)) t.val], ['a{ ', '', 'n', '+', '1', 'x8', r'\n']);
    // Each token has its own place, for messages and the editor
    expect([for (final t in toks.skip(5).take(3)) t.col], [11, 13, 15]);
    for (final (src, msg) in [
      (r'$"a {x"', "isn't closed: each '{' needs its '}'"),
      (r'$"a x}"', "a '}' without its '{'"),
      (r'$"{}"', "'{}' has no value"),
    ]) {
      expect(() => tokenize(src), throwsA(isA<CompileError>().having((e) => e.message, 'message', contains(msg))),
          reason: src);
    }
  });

  test('columns after a comment spanning lines count from that line', () {
    final toks = tokenize('/* one\n two */ x');
    expect(toks.first.val, equals('x'));
    expect(toks.first.lineno, equals(2));
    expect(toks.first.col, equals(8));
  });
}
