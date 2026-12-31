// The values of pasm's expressions, and what it says of those that have none.

import 'package:pasm/isa.dart';
import 'package:pasm/preprocessor.dart';
import 'package:test/test.dart';

void main() {
  final prep = Preprocessor(defines: {'Four': 4, 'Minus': -4});
  int value(String e) => prep.parseExpr(e, const {});
  String code(String e) {
    try {
      return '${value(e)}';
    } on AssemblerError catch (x) {
      return x.code;
    }
  }

  test('precedence, and from left to right', () {
    expect(value('2 + 3 * 4'), equals(14));
    expect(value('10 - 3 - 2'), equals(5));
    expect(value('1 | 6 & 3 ^ 8'), equals(11));
    expect(value('1 << 2 + 1'), equals(8));
    expect(value('((0x12345678) >> 16) & 0xFFFF'), equals(0x1234));
    expect(value('Minus % 3'), equals(2));
  });

  test('a sign after an operator, and symbols below 0', () {
    expect(value('5 + -3'), equals(2));
    expect(value('5 - -3'), equals(8));
    expect(value('10 + Minus'), equals(6));
    expect(value('-(2) * -~3'), equals(-8));
    expect(value('+Four'), equals(4));
  });

  test('errors', () {
    expect(code(''), equals('expression'));
    expect(code('5 +'), equals('expression'));
    expect(code('5 5'), equals('expression'));
    expect(code('(5'), equals('expression'));
    expect(code('1 / 0'), equals('expression'));
    expect(code('1 << -1'), equals('expression'));
    expect(code('nowhere + '), equals('undefined-symbol'));
    expect(code('nowhere + R2'), equals('register'));
  });
}
