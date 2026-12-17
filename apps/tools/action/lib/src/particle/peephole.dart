part of '../compiler.dart';

// The peephole pass (Road to fast Action, step 7).
//
// A last look over a function's instructions, once it is generated. Most
// of the waste the earlier steps found is now avoided where the code is
// made (an assignment's value that nothing reads, an index copied before
// use); this pass takes out what is left that can't change what the code
// does:
//
// * `JUMP L` straight before `L:` (with only labels between): the jump
//   goes where the code would go anyway. Most are a `return` at the end of
//   a function, just before its epilogue.
// * A register copy `LD Ra, Rb` straight after the same copy, or a copy of
//   a register to itself.
//
// "Straight after" means no label between, so nothing jumps in between.
// A function with inline assembly is left exactly as written.

final RegExp _jumpLine = RegExp(r'^    JUMP\s+([._A-Za-z0-9]+)\s*(;.*)?$');
final RegExp _regCopyLine = RegExp(r'^    LD\s+(R\d+),\s*(R\d+)\s*(;.*)?$');

extension _Peephole on CodeGen {
  /// Runs the pass over the lines of [asm] from [from] (one function's).
  void _peephole(int from) {
    final lines = asm;
    bool isLabel(String l) => !l.startsWith(' ') && l.trimRight().endsWith(':');
    bool isSkippable(String l) => l.trim().isEmpty || l.trimLeft().startsWith(';');
    String code(String l) => l.split(';').first.trim().replaceAll(RegExp(r'\s+'), ' ');

    final drop = <int>{};
    String? lastCopy;
    for (var i = from; i < lines.length; i++) {
      final l = lines[i];
      if (isSkippable(l)) continue;
      if (isLabel(l)) {
        lastCopy = null;
        continue;
      }
      final j = _jumpLine.firstMatch(l);
      if (j != null) {
        final target = j.group(1)!;
        for (var k = i + 1; k < lines.length; k++) {
          final n = lines[k];
          if (isSkippable(n)) continue;
          if (!isLabel(n)) break;
          if (n.trimRight() == '$target:') {
            drop.add(i);
            break;
          }
        }
        lastCopy = null;
        continue;
      }
      final c = _regCopyLine.firstMatch(l);
      if (c != null) {
        final here = code(l);
        if (c.group(1) == c.group(2) || here == lastCopy) {
          drop.add(i);
          continue;
        }
        lastCopy = here;
        continue;
      }
      lastCopy = null;
    }
    if (drop.isEmpty) return;
    final kept = <String>[];
    for (var i = from; i < lines.length; i++) {
      if (!drop.contains(i)) kept.add(lines[i]);
    }
    lines.removeRange(from, lines.length);
    lines.addAll(kept);
  }
}
