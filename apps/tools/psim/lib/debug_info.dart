// =============================================================================
// File: apps/tools/psim/lib/debug_info.dart
// Project: Particle RISC Architecture
// Description: A program's debug information (pasm --debug-info; the layouts
// are in Documentation/ParticleMan/contracts.md, "The debug section"), and
// what p4db works out from it: the line at an address, the addresses of a
// line, the calls that led to where a core is, and its variables.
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

/// A field of a record, [value] bytes from its start; or a member of an enum,
/// of value [value].
class DebugField {
  final int value, type;
  final String name;
  DebugField(this.value, this.type, this.name);
}

/// A type: [of] is the number of the one it is made of.
class DebugType {
  static const unsigned = 1, signed = 2, boolean = 3, float = 4, enumeration = 5, string = 6, text = 7, record = 8,
      error = 9, reference = 10, array = 11, heap = 12, open = 13, interface = 14, function = 15;

  final int kind, bytes, of, count;
  final String name;
  final List<DebugField> fields;
  const DebugType(this.kind, this.bytes, this.of, this.count, this.name, this.fields);

  static const byte = DebugType(unsigned, 1, 0xFFFF, 0, "u8", []);
  static const word = DebugType(unsigned, 4, 0xFFFF, 0, "u32", []);
}

/// A variable, for the code from [from] to [until]. [at] is counted from where
/// R10 points for a [frame] one, and is the address of any other.
class DebugVariable {
  static const frame = 0, program = 1, fixed = 2, inline = 3;

  final int from, until, at, type, place;
  final bool hidden, everywhere;
  final String name;
  DebugVariable(this.name, this.type, this.place, this.at, this.from, this.until, this.hidden, this.everywhere);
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
  final types = <DebugType>[];
  final variables = <DebugVariable>[];

  /// The number of the type by what an Err, or a value of an interface, has
  /// the address of.
  final kinds = <int, int>{};
  late final int codeBytes, codeSum;

  static const _unknown = DebugType(0, 4, 0xFFFF, 0, "?", []);
  DebugType typeOf(int n) => n < types.length ? types[n] : _unknown;

  /// An array in place of [count] times [of], which the program has no type
  /// for by itself.
  DebugType arrayOf(DebugType of, int count) {
    var n = types.indexOf(of);
    if (n < 0) {
      n = types.length;
      types.add(of);
    }
    return DebugType(DebugType.array, of.bytes * count, n, count, "", const []);
  }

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
    if (u16(6) < 76) return; // Of before AT 6b.2: lines only
    for (var i = 0; i < u32(44); i++) {
      final at = u32(48) + 20 * i;
      final kind = u16(at), count = u32(at + 8), first = u32(at + 12);
      final hasFields = kind == DebugType.record || kind == DebugType.error || kind == DebugType.enumeration;
      types.add(DebugType(kind, u32(at + 4), u16(at + 2), hasFields ? 0 : count, text(u32(at + 16)), [
        if (hasFields)
          for (var f = u32(56) + 12 * first; f < u32(56) + 12 * (first + count); f += 12)
            DebugField(u32(f), u16(f + 4), text(u32(f + 8)))
      ]));
    }
    for (var i = 0; i < u32(60); i++) {
      final at = u32(64) + 20 * i;
      final flags = u16(at + 14), place = flags & 0xFF, until = u32(at + 4);
      final everywhere = until == 0xFFFFFFFF;
      final where = u32(at + 8);
      variables.add(DebugVariable(
          text(u32(at + 16)),
          u16(at + 12),
          place,
          switch (place) {
            DebugVariable.frame => where.toSigned(32),
            DebugVariable.program => loaded + where,
            _ => where,
          },
          everywhere ? 0 : loaded + u32(at),
          everywhere ? until : loaded + until,
          (flags & 0x8000) != 0,
          everywhere));
    }
    for (var i = 0; i < u32(68); i++) {
      final at = u32(72) + 8 * i;
      kinds[loaded + u32(at)] = u16(at + 4);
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

  /// An address in the code that it is at: for a caller, in its call.
  final int at;
  Frame(this.function, this.line, this.frame, this.returnTo, this.callerFrame, this.at);
}
