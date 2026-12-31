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

/// A type: its kind (a PmDebugKind... value), its size, the type it is made of
/// (0: none), a count, its name, and its fields: (offset or value, type, name).
class DebugType {
  final int kind, bytes, of, count;
  final String name;
  final fields = <(int, int, String)>[];
  DebugType(this.kind, this.bytes, this.of, this.count, this.name);
}

/// Where a variable is, from [from] to [until]. [place] is one of the
/// PmDebugPlace... values, and [at] the distance from R10, or the address.
class DebugVariable {
  final int place, at, type;
  final bool hidden;
  final String name;
  final int from;
  int until;
  DebugVariable(this.place, this.at, this.type, this.name, this.hidden, this.from, this.until);
}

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
  static const headerBytes = 76, functionBytes = 28, lineBytes = 8;
  static const typeBytes = 20, fieldBytes = 12, variableBytes = 20, kindBytes = 8;

  /// PmDebugKind..., from 1.
  static const kinds = [
    'unsigned', 'signed', 'bool', 'float', 'enum', 'string', 'text', 'record', //
    'error', 'reference', 'array', 'heap', 'open', 'interface', 'function',
  ];

  /// PmDebugPlace...
  static const placeFrame = 0, placeProgram = 1, placeFixed = 2, placeInline = 3, hidden = 0x8000;
  static const lineAgain = 0x8000, lineInline = 0x4000;

  final files = <int, String>{};
  final functions = <DebugFunction>[];

  /// (address, file, line, flags), in order of address.
  final lines = <(int, int, int, int)>[];

  final types = <int, DebugType>{};
  final variables = <DebugVariable>[];

  /// (label, type): what a value of an interface, or an Err, has the address
  /// of. And (label, type, name, hidden): the globals.
  final ofLabels = <(String, int)>[];
  final globals = <(String, int, String, bool)>[];

  /// The variables of the blocks that haven't ended yet.
  final _open = <List<DebugVariable>>[[]];
  DebugType? _lastType;

  static final _form = RegExp(
      r'^(file|function|body|line|leave|end|type|field|variable|global|kind|open|inline|close)\b\s*(.*)$');
  static final _type = RegExp(r'^(\d+)\s+(\w+)\s+(\d+)\s+(\d+)\s+(\d+)\s+"(.*)"$');
  static final _field = RegExp(r'^(-?\d+)\s+(\d+)\s+"(.*)"$');
  static final _variable = RegExp(r'^(frame|at)\s+(-?\d+)\s+(\d+)\s+"(.*)"(\s+hidden)?$');
  static final _global = RegExp(r'^(\S+)\s+(\d+)\s+"(.*)"(\s+hidden)?$');
  static final _kind = RegExp(r'^(\S+)\s+(\d+)$');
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
      case "type":
        final t = _type.firstMatch(rest);
        if (t == null || !kinds.contains(t[2]!)) return false;
        types[int.parse(t[1]!)] = _lastType = DebugType(kinds.indexOf(t[2]!) + 1, int.parse(t[3]!), int.parse(t[4]!),
            int.parse(t[5]!), t[6]!);
      case "field":
        final f = _field.firstMatch(rest);
        if (f == null || _lastType == null) return false;
        _lastType!.fields.add((int.parse(f[1]!), int.parse(f[2]!), f[3]!));
      case "variable":
        final v = _variable.firstMatch(rest);
        if (v == null) return false;
        // One outside all functions is there from anywhere
        final inFunction = functions.isNotEmpty && functions.last.end == null;
        _declare(DebugVariable(v[1] == "at" ? placeFixed : placeFrame, int.parse(v[2]!), int.parse(v[3]!), v[4]!,
            v[5] != null, inFunction ? pc : 0, 0xFFFFFFFF));
      case "global":
        final g = _global.firstMatch(rest);
        if (g == null) return false;
        globals.add((g[1]!, int.parse(g[2]!), g[3]!, g[4] != null));
      case "kind":
        final k = _kind.firstMatch(rest);
        if (k == null) return false;
        ofLabels.add((k[1]!, int.parse(k[2]!)));
      case "inline":
        if (rest.length < 2 || !rest.startsWith('"') || !rest.endsWith('"')) return false;
        _open.add([]);
        _declare(DebugVariable(placeInline, 0, 0, rest.substring(1, rest.length - 1), false, pc, 0xFFFFFFFF));
      case "open":
        if (rest.isNotEmpty) return false;
        _open.add([]);
      case "close":
        if (rest.isNotEmpty || _open.length < 2) return false;
        _close(pc);
      default:
        if (rest.isNotEmpty || functions.isEmpty) return false;
        final f = functions.last;
        if (m[1] == "body") f.body = pc;
        if (m[1] == "leave") f.leave = pc;
        if (m[1] == "end") {
          f.end = pc;
          while (_open.length > 1) {
            _close(pc);
          }
          _close(pc);
          _open.add([]);
        }
    }
    return true;
  }

  void _declare(DebugVariable v) {
    variables.add(v);
    if (v.until == 0xFFFFFFFF && v.from != 0) _open.last.add(v);
  }

  void _close(int pc) {
    for (final v in _open.removeLast()) {
      v.until = pc;
    }
  }

  /// The debug file of the program whose code is [code], at [base].
  /// [symbols] has the addresses of its labels.
  Uint8List bytes(List<int> code, int base, Map<String, int> symbols) {
    final names = files.keys.toList()..sort();
    final number = {for (var i = 0; i < names.length; i++) names[i]: i};
    final filesAt = headerBytes;
    final functionsAt = filesAt + 4 * names.length;
    final linesAt = functionsAt + functionBytes * functions.length;
    // The globals and tables of what is in the program
    final places = [
      for (final v in variables)
        if (v.from != v.until) v,
      for (final (label, type, name, hidden) in globals)
        if (symbols[label] case final at?) DebugVariable(placeProgram, at, type, name, hidden, 0, 0xFFFFFFFF)
    ];
    final found = _sorted([
      for (final (label, type) in ofLabels)
        if (symbols[label] case final at?) (at, type)
    ], (f) => f.$1);
    // The types these have, and the types they are made of: from 0, in order
    final typeOf = <int, int>{};
    final used = <DebugType>[];
    void use(int n) {
      final t = types[n];
      if (t == null || typeOf.containsKey(n)) return;
      typeOf[n] = used.length;
      used.add(t);
      use(t.of);
      for (final f in t.fields) {
        use(f.$2);
      }
    }

    for (final v in places) {
      use(v.type);
    }
    for (final (_, type) in found) {
      use(type);
    }
    final fields = [for (final t in used) ...t.fields];
    final typesAt = linesAt + lineBytes * lines.length;
    final fieldsAt = typesAt + typeBytes * used.length;
    final variablesAt = fieldsAt + fieldBytes * fields.length;
    final kindsAt = variablesAt + variableBytes * places.length;
    final textsAt = kindsAt + kindBytes * found.length;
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
    u32(used.length);
    u32(typesAt);
    u32(fields.length);
    u32(fieldsAt);
    u32(places.length);
    u32(variablesAt);
    u32(found.length);
    u32(kindsAt);
    for (final n in names) {
      u32(text(files[n]!));
    }
    // Lines and functions in no file (0) are of the file after the last
    int fileOf(int n) => number[n] ?? names.length;
    for (final f in _sorted(functions, (f) => f.at)) {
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
    for (final (at, file, line, flags) in _sorted(lines, (l) => l.$1)) {
      u32(at - base);
      u16(fileOf(file) | flags);
      u16(line > 0xFFFF ? 0xFFFF : line);
    }
    int typeNumber(int n) => typeOf[n] ?? 0xFFFF;
    var first = 0;
    for (final t in used) {
      u16(t.kind);
      u16(typeNumber(t.of));
      u32(t.bytes);
      u32(t.fields.isEmpty ? t.count : t.fields.length);
      u32(first);
      u32(text(t.name));
      first += t.fields.length;
    }
    for (final (value, type, name) in fields) {
      u32(value);
      u16(typeNumber(type));
      u16(0);
      u32(text(name));
    }
    for (final v in places) {
      final everywhere = v.until == 0xFFFFFFFF;
      u32(everywhere ? 0 : v.from - base);
      u32(everywhere ? 0xFFFFFFFF : v.until - base);
      u32(v.place == placeProgram ? v.at - base : v.at);
      u16(typeNumber(v.type));
      u16(v.place | (v.hidden ? hidden : 0));
      u32(text(v.name));
    }
    for (final (at, type) in found) {
      u32(at - base);
      u16(typeNumber(type));
      u16(0);
    }
    out.add(texts.toBytes());
    while (out.length % 4 != 0) {
      out.addByte(0);
    }
    return out.toBytes();
  }

  /// [list] in the order of [addressOf]; those with the same address stay in
  /// the order they were in (List.sort doesn't promise that).
  static List<T> _sorted<T>(List<T> list, int Function(T) addressOf) {
    final places = [for (var i = 0; i < list.length; i++) i];
    places.sort((a, b) {
      final d = addressOf(list[a]) - addressOf(list[b]);
      return d != 0 ? d : a - b;
    });
    return [for (final i in places) list[i]];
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
