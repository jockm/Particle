// =============================================================================
// File: apps/tools/psim/lib/debug_info.dart
// Project: Particle RISC Architecture
// Description: A program's debug information (pasm --debug-info; the layouts
// are in Documentation/ParticleMan/contracts.md, "The debug section"), and
// what p4db works out from it: the line at an address, the addresses of a
// line, and the calls that led to where a core is.
// =============================================================================

import "dart:convert";
import "dart:io";
import "dart:typed_data";

/// One function: its addresses in memory. From [body] to [leave], R10 points
/// to its frame.
class DebugFunction {
  final String name;
  final String? file;
  final int line, at, body, leave, end;
  DebugFunction(this.name, this.file, this.line, this.at, this.body, this.leave, this.end);
}

/// Code from [at] on is of [line]; [again] when the line only goes on there,
/// [inline] when it is an inline function's, in place of its call.
class DebugLine {
  final int at, line;
  final String? file;
  final bool again, inline;
  DebugLine(this.at, this.file, this.line, this.again, this.inline);
}

class DebugInfoError implements Exception {
  final String message;
  DebugInfoError(this.message);
}

/// The debug information of one program, for where it is in memory.
class DebugInfo {
  static const magic = 0x62446D50; // "PmDb"
  static const version = 1;

  final functions = <DebugFunction>[];
  final lines = <DebugLine>[];
  final files = <String>[];
  late final int codeBytes, codeSum;

  /// Reads [data], for a program loaded at [loaded].
  DebugInfo(Uint8List data, int loaded) {
    final d = ByteData.sublistView(data);
    int u32(int at) => d.getUint32(at, Endian.little);
    int u16(int at) => d.getUint16(at, Endian.little);
    if (data.length < 44 || u32(0) != magic) throw DebugInfoError("it is no debug information");
    if (u16(4) != version) {
      throw DebugInfoError("it is of version ${u16(4)}, and p4db knows $version: build the program again");
    }
    String text(int at) {
      final end = data.indexOf(0, at);
      return utf8.decode(data.sublist(at, end), allowMalformed: true);
    }

    codeBytes = u32(12);
    codeSum = u32(16);
    for (var i = 0; i < u32(20); i++) {
      files.add(text(u32(u32(24) + 4 * i)));
    }
    String? file(int n) => n < files.length ? files[n] : null;
    for (var i = 0; i < u32(28); i++) {
      final at = u32(32) + 28 * i;
      functions.add(DebugFunction(text(u32(at + 16)), file(u16(at + 20)), u32(at + 24), loaded + u32(at),
          loaded + u32(at + 4), loaded + u32(at + 8), loaded + u32(at + 12)));
    }
    for (var i = 0; i < u32(36); i++) {
      final at = u32(40) + 8 * i;
      final f = u16(at + 4);
      lines.add(DebugLine(loaded + u32(at), file(f & 0x3FFF), u16(at + 6), (f & 0x8000) != 0, (f & 0x4000) != 0));
    }
  }

  /// The debug file beside [binary] (NAME.dbg for NAME.bin), for the program
  /// loaded at [loaded]; null when there is none. [code] is the binary: one
  /// built after the debug file has another sum, and [warn] is told.
  static DebugInfo? beside(String binary, Uint8List code, int loaded, void Function(String) warn) {
    final dot = binary.lastIndexOf(".");
    final path = "${dot > binary.lastIndexOf("/") ? binary.substring(0, dot) : binary}.dbg";
    final f = File(path);
    if (!f.existsSync()) return null;
    try {
      final info = DebugInfo(f.readAsBytesSync(), loaded);
      if (info.codeBytes != code.length || info.codeSum != _sum(code)) {
        warn("$path is of another build of $binary, so it is not used");
        return null;
      }
      return info;
    } on DebugInfoError catch (e) {
      warn("$path: ${e.message}");
    } on RangeError {
      warn("$path is damaged");
    }
    return null;
  }

  static int _sum(Uint8List code) {
    var sum = 0;
    for (var i = 0; i < code.length; i++) {
      sum = (sum + (code[i] << (8 * (i & 3)))) & 0xFFFFFFFF;
    }
    return sum;
  }

  DebugFunction? functionAt(int pc) {
    var low = 0, high = functions.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (functions[mid].at <= pc) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low > 0 && pc < functions[low - 1].end ? functions[low - 1] : null;
  }

  /// The last entry at or before [pc], in the same function.
  DebugLine? lineAt(int pc) {
    final f = functionAt(pc);
    if (f == null) return null;
    var low = 0, high = lines.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (lines[mid].at <= pc) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low > 0 && lines[low - 1].at >= f.at ? lines[low - 1] : null;
  }

  late final Map<int, DebugLine> _starts = {for (final l in lines) l.at: l};

  /// The entry that starts at exactly [pc].
  DebugLine? startAt(int pc) => _starts[pc];

  /// The files that [name] can mean: the path, or its end from a '/' on.
  Iterable<String> filesNamed(String name) =>
      files.contains(name) ? [name] : files.where((f) => f.endsWith("/$name"));

  /// Where a breakpoint at [line] of [file] goes: the addresses, and the line,
  /// which is the next one with code when [line] has none.
  (List<int>, int) placesOf(String file, int line) {
    int? found;
    for (final l in lines) {
      if (l.file == file && !l.again && l.line >= line && (found == null || l.line < found)) found = l.line;
    }
    if (found == null) return (const [], line);
    final at = <int>[];
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (l.file != file || l.line != found || l.again) continue;
      // Several statements in one line: only the first
      final before = i > 0 ? lines[i - 1] : null;
      if (before != null && before.file == file && before.line == found && functionAt(before.at) == functionAt(l.at)) {
        continue;
      }
      at.add(l.at);
    }
    return (at, found);
  }

  /// Where a breakpoint at a function goes: its first statement.
  List<int> placesOfFunction(String name) => [
        for (final f in functions)
          if (f.name == name) lines.where((l) => l.at >= f.body && l.at < f.end).map((l) => l.at).firstOrNull ?? f.body
      ];
}

/// One call, from the innermost out: where it is.
class Frame {
  final DebugFunction function;
  final DebugLine? line;

  /// Its frame (what R10 points to in it); 0 when it has none yet.
  final int frame;

  /// Where it returns to, and its caller's frame.
  final int returnTo, callerFrame;
  Frame(this.function, this.line, this.frame, this.returnTo, this.callerFrame);
}
