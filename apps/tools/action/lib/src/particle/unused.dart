part of '../compiler.dart';

// Leaving out what a program doesn't use of the packages it imports.
//
// A package brings all its functions, and most programs use a few of them.
// Once the whole program is written, a function of an imported package stays
// only when something that stays names it: another function, a table, a
// global, or inline assembly. The program's own functions, and those of the
// package that is being built or tested, always stay, so a program without
// packages is what it was. A string that only such functions use goes too.

final RegExp _asmName = RegExp(r'[\w.]+');

extension _Unused on CodeGen {
  /// Takes the unused functions out of [asm]. [starts] says where each
  /// function starts, [imported] has the label of those of imported packages,
  /// and the last function ends at [end]; the lines have since moved by
  /// [moved]. Gives how many lines went, and corrects [starts].
  int _dropUnused(List<int> starts, Map<int, String> imported, int end, int moved) {
    if (imported.isEmpty) return 0;
    Set<String> names(int from, int to) {
      final found = <String>{};
      for (var i = from; i < to; i++) {
        for (final line in asm[i].split('\n')) {
          final code = line.split(';').first;
          for (final m in _asmName.allMatches(code)) {
            // `name:` is where it is, not a use of it
            if (m.start == 0 && m.end < code.length && code[m.end] == ':') continue;
            found.add(m[0]!);
          }
        }
      }
      return found;
    }

    final candidates = <String, (int, int)>{};
    final kept = names(0, starts.first + moved)..addAll(names(end + moved, asm.length));
    for (var i = 0; i < starts.length; i++) {
      final range = (starts[i] + moved, (i + 1 < starts.length ? starts[i + 1] : end) + moved);
      final label = imported[starts[i]];
      if (label != null) {
        candidates[label] = range;
      } else {
        kept.addAll(names(range.$1, range.$2));
      }
    }
    final toLook = [...kept];
    while (toLook.isNotEmpty) {
      final range = candidates.remove(toLook.removeLast());
      if (range == null) continue;
      for (final name in names(range.$1, range.$2)) {
        if (kept.add(name)) toLook.add(name);
      }
    }
    if (candidates.isEmpty) return 0;

    final ranges = candidates.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    final unusedStrings = <String>{
      for (final (from, to) in ranges) ...names(from, to).where((n) => !kept.contains(n))
    };
    for (final (label, _) in strings) {
      if (!unusedStrings.contains(label)) continue;
      final at = asm.lastIndexOf('$label:');
      asm.removeRange(at, at + 2);
    }
    var gone = 0;
    for (final (from, to) in ranges) {
      asm.removeRange(from, to);
      gone += to - from;
      starts.remove(from - moved);
      for (var i = 0; i < starts.length; i++) {
        if (starts[i] >= to - moved) starts[i] -= to - from;
      }
    }
    return gone;
  }
}
