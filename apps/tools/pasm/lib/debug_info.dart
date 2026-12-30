// =============================================================================
// File: apps/tools/pasm/lib/debug_info.dart
// Project: Particle RISC Architecture
// Description: The program's debug information, from the `.debug` lines that
// the Action compiler writes (action --debug): which addresses belong to which
// line and function. The layout is ParticleMan's debug section
// (Documentation/ParticleMan/contracts.md, "The debug section"; the numbers
// are the PmDebug... values of firmware/particleman/abi/particleman_abi.json).
// =============================================================================

import "dart:convert";
import "dart:typed_data";

class DebugFunction {
  final int file, line;
  final String name;
  final int at;
  int? body, leave, end;
  DebugFunction(this.file, this.line, this.name, this.at);
}

/// What the `.debug` lines of a program say, with their addresses.
class DebugInfo {
  static const magic = 0x62446D50; // "PmDb"
  static const version = 1;
  static const headerBytes = 44, functionBytes = 28, lineBytes = 8;
  static const lineAgain = 0x8000, lineInline = 0x4000;

  final files = <int, String>{};
  final functions = <DebugFunction>[];

  /// (address, file, line, flags), in order of address.
  final lines = <(int, int, int, int)>[];

  static final _form = RegExp(r'^(file|function|body|line|leave|end)\b\s*(.*)$');
  static final _file = RegExp(r'^(\d+)\s+"(.*)"$');
  static final _function = RegExp(r'^(\d+)\s+(\d+)\s+"(.*)"$');
  static final _line = RegExp(r'^(\d+)\s+(\d+)(\s+inline)?(\s+again)?$');

  /// Takes one `.debug` line's text, at address [pc]: false when it is not
  /// one of the known forms.
  bool add(String text, int pc) {
    final m = _form.firstMatch(text.trim());
    if (m == null) return false;
    final rest = m[2]!;
    switch (m[1]!) {
      case "file":
        final f = _file.firstMatch(rest);
        if (f == null) return false;
        files[int.parse(f[1]!)] = f[2]!;
      case "function":
        final f = _function.firstMatch(rest);
        if (f == null) return false;
        functions.add(DebugFunction(int.parse(f[1]!), int.parse(f[2]!), f[3]!, pc));
      case "line":
        final l = _line.firstMatch(rest);
        if (l == null) return false;
        final flags = (l[3] != null ? lineInline : 0) | (l[4] != null ? lineAgain : 0);
        final entry = (pc, int.parse(l[1]!), int.parse(l[2]!), flags);
        // A statement that made no code: the next one starts there instead
        if (lines.isNotEmpty && lines.last.$1 == pc) lines.removeLast();
        lines.add(entry);
      default:
        if (rest.isNotEmpty || functions.isEmpty) return false;
        final f = functions.last;
        if (m[1] == "body") f.body = pc;
        if (m[1] == "leave") f.leave = pc;
        if (m[1] == "end") f.end = pc;
    }
    return true;
  }

  /// The debug file of the program whose code is [code], at [base].
  Uint8List bytes(List<int> code, int base) {
    final names = files.keys.toList()..sort();
    final number = {for (var i = 0; i < names.length; i++) names[i]: i};
    final filesAt = headerBytes;
    final functionsAt = filesAt + 4 * names.length;
    final linesAt = functionsAt + functionBytes * functions.length;
    final textsAt = linesAt + lineBytes * lines.length;
    final texts = BytesBuilder();
    final known = <String, int>{};
    int text(String s) => known.putIfAbsent(s, () {
          final at = textsAt + texts.length;
          texts
            ..add(utf8.encode(s))
            ..addByte(0);
          return at;
        });

    final out = BytesBuilder();
    void u16(int v) => out.add([v & 0xFF, (v >> 8) & 0xFF]);
    void u32(int v) {
      u16(v);
      u16(v >> 16);
    }

    u32(magic);
    u16(version);
    u16(headerBytes);
    u32(base);
    u32(code.length);
    u32(sumOf(code));
    u32(names.length);
    u32(filesAt);
    u32(functions.length);
    u32(functionsAt);
    u32(lines.length);
    u32(linesAt);
    for (final n in names) {
      u32(text(files[n]!));
    }
    // Lines and functions in no file (0) are of the file after the last
    int fileOf(int n) => number[n] ?? names.length;
    functions.sort((a, b) => a.at - b.at);
    for (final f in functions) {
      final end = f.end ?? f.at;
      u32(f.at - base);
      u32((f.body ?? f.at) - base);
      u32((f.leave ?? end) - base);
      u32(end - base);
      u32(text(f.name));
      u16(fileOf(f.file));
      u16(0);
      u32(f.line);
    }
    lines.sort((a, b) => a.$1 - b.$1);
    for (final (at, file, line, flags) in lines) {
      u32(at - base);
      u16(fileOf(file) | flags);
      u16(line > 0xFFFF ? 0xFFFF : line);
    }
    out.add(texts.toBytes());
    while (out.length % 4 != 0) {
      out.addByte(0);
    }
    return out.toBytes();
  }

  /// The sum of [code]'s words (little-endian, the last filled with zeros).
  static int sumOf(List<int> code) {
    var sum = 0;
    for (var i = 0; i < code.length; i++) {
      sum = (sum + (code[i] << (8 * (i & 3)))) & 0xFFFFFFFF;
    }
    return sum;
  }
}
