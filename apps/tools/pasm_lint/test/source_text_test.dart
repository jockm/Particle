// The comment of a pasm source line: `;` outside a double-quoted string
// (apps/tools/pasm/lib/source_text.dart), which pasm, pasm_lint and pasm_lsp
// share.

import "package:pasm/source_text.dart";
import "package:test/test.dart";

void main() {
  test("a comment starts at the first ';'", () {
    expect(stripComment("    LD      R1, 2   ; two"), "    LD      R1, 2   ");
    expect(stripComment("; a whole line"), "");
    expect(stripComment("    NOP"), "    NOP");
  });

  test("a ';' in a string isn't a comment", () {
    expect(stripComment('    .asciz "a;b"   ; the string'), '    .asciz "a;b"   ');
    expect(stripComment('    .asciz "a;b;c"'), '    .asciz "a;b;c"');
  });

  test("an escaped quote doesn't end the string", () {
    expect(stripComment(r'    .asciz "say \"a;b\" ok" ; c'), r'    .asciz "say \"a;b\" ok" ');
    expect(stripComment(r'    .asciz "a\\" ; c'), r'    .asciz "a\\" ');
  });

  test("commentStart is the line's length with no comment", () {
    expect(commentStart('    .asciz ";"'), 14);
    expect(commentStart("x ; y"), 2);
  });
}
