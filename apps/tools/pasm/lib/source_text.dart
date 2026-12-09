// =============================================================================
// File: apps/tools/pasm/lib/source_text.dart
// Project: Particle RISC Architecture
// Description: A source line's comment: `;` to the end of the line, except
//              inside a double-quoted string (`.asciz "a;b"`), where a
//              backslash escapes the next character. pasm, pasm_lint and
//              pasm_lsp all use it, so they agree on where code ends.
// =============================================================================

/// Where [line]'s comment starts (its `;`), or the line's length when it
/// has none. A `;` inside a double-quoted string isn't a comment.
int commentStart(String line) {
  var inString = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (inString) {
      if (c == r'\') {
        i++; // The escaped character, a quote or a backslash included
      } else if (c == '"') {
        inString = false;
      }
    } else if (c == '"') {
      inString = true;
    } else if (c == ';') {
      return i;
    }
  }
  return line.length;
}

/// [line] without its comment (see [commentStart]).
String stripComment(String line) => line.substring(0, commentStart(line));
