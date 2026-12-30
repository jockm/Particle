// =============================================================================
// File: apps/tools/psim/lib/values.dart
// Project: Particle RISC Architecture
// Description: The variables of an Action program in a core's memory, written
// as Action writes them: p4db's `print` and `locals`. What each type's bytes
// mean is in Documentation/ParticleMan/contracts.md, "The debug section".
// =============================================================================

import "dart:convert";
import "dart:typed_data";

import "core.dart";
import "debug_info.dart";
import "source_debug.dart";

/// Why there is nothing to show.
class NoValue implements Exception {
  final String message;
  NoValue(this.message);
}

/// Something of type [type] of [program] at [address]. [name] is how it was
/// asked for.
class Value {
  final DebugInfo program;
  final DebugType type;
  final int address;
  final String name;

  /// The variable's own words for an open array's lengths, or for the table of
  /// a value of an interface, where these are not beside it in memory.
  final int? Function(String word)? word;
  Value(this.program, this.type, this.address, this.name, [this.word]);

  Value part(DebugType type, int address, String name) => Value(program, type, address, name);
}

/// Reads and writes out the variables that a core's memory has.
class Values {
  final SourceView view;
  Values(this.view);

  ParticleCore get core => view.core;

  static const _wide = 96, _some = 8, _all = 100, _longText = 200;

  // --------------------------------------------------------------- memory

  int _read(int at, int bytes) {
    if (!core.hasMemory(at) || !core.hasMemory(at + bytes - 1)) {
      throw NoValue("(0x${_hex(at)} is not in memory)");
    }
    var v = 0;
    for (var i = 0; i < bytes && i < 8; i++) {
      v |= core.read8(at + i) << (8 * i);
    }
    return v;
  }

  int _word(int at) => _read(at, 4);

  static String _hex(int v) => v.toRadixString(16).toUpperCase().padLeft(8, "0");

  // -------------------------------------------------------------- the names

  /// The variables that the code of call [f] sees and that are its own, the
  /// first declared first.
  List<Value> locals(Frame f) {
    final (program, seen) = _seen(f);
    return [
      for (final v in seen)
        if (!v.hidden && !seen.any((o) => !identical(o, v) && o.name == v.name && seen.indexOf(o) > seen.indexOf(v)))
          _variable(program!, v, f, seen)
    ];
  }

  /// The variables of the block that [f] is in and the blocks around it: in an
  /// inline function's code, only that function's.
  (DebugInfo?, List<DebugVariable>) _seen(Frame f) {
    for (final p in view.programs) {
      if (!p.functions.contains(f.function)) continue;
      var seen = [
        for (final v in p.variables)
          if (!v.everywhere && f.at >= v.from && f.at < v.until) v
      ];
      seen = seen.sublist(seen.lastIndexWhere((v) => v.place == DebugVariable.inline) + 1);
      return (p, seen);
    }
    return (null, const []);
  }

  Value _variable(DebugInfo p, DebugVariable v, Frame? f, Iterable<DebugVariable> beside) {
    int at(DebugVariable v) {
      if (v.place != DebugVariable.frame) return v.at;
      if (f == null || f.frame == 0) {
        throw NoValue("${f?.function.name ?? "this function"} has no variables here: it is just starting or ending");
      }
      return (f.frame + v.at) & 0xFFFFFFFF;
    }

    return Value(p, p.typeOf(v.type), at(v), v.name, (word) {
      final w = beside.where((o) => o.hidden && o.name == "${v.name}.$word").lastOrNull;
      return w == null ? null : _word(at(w));
    });
  }

  Value? _named(String name, Frame? f) {
    if (f != null) {
      final (p, seen) = _seen(f);
      final v = seen.where((v) => !v.hidden && v.name == name).lastOrNull;
      if (v != null) return _variable(p!, v, f, seen);
    }
    // The package's own globals are named without it in its functions
    final own = f?.function.name.split(".").first;
    for (final p in view.programs) {
      final globals = p.variables.where((v) => v.everywhere);
      for (final n in [if (own != null) "$own.$name", name]) {
        final v = globals.where((v) => !v.hidden && v.name == n).firstOrNull;
        if (v != null) return _variable(p, v, null, globals);
      }
    }
    return null;
  }

  static final _token = RegExp(r'\s*(?:([A-Za-z_][A-Za-z0-9_]*)|(0[xX][0-9A-Fa-f]+|-?\d+)|("(?:[^"\\]|\\.)*")|(.))');

  /// What [text] names in call [f]: `x`, `p.y`, `list[2].name`, `a[i]`, `a.len`.
  Value find(String text, Frame? f) {
    final tokens = [for (final m in _token.allMatches(text.trim())) m[0]!.trim()];
    var at = 0;
    String? next() => at < tokens.length ? tokens[at] : null;
    final isName = RegExp(r'^[A-Za-z_]');

    Value path() {
      if (next() == null || !isName.hasMatch(next()!)) {
        throw NoValue("print shows a variable, or a part of one: print x, print p.y, print a[2]");
      }
      var name = tokens[at++];
      var v = _named(name, f);
      while (v == null && next() == "." && at + 1 < tokens.length) {
        // `package.global`
        name = "$name.${tokens[at + 1]}";
        at += 2;
        v = _named(name, f);
      }
      if (v == null) {
        final later = f != null && _seenLater(name.split(".").first, f);
        throw NoValue("There is no variable '${name.split(".").first}' here${later ? " yet" : ""}.");
      }
      while (next() == "." || next() == "[") {
        if (tokens[at++] == ".") {
          final part = next();
          if (part == null || !isName.hasMatch(part)) throw NoValue("A field's name comes after the '.'.");
          at++;
          v = _field(v!, part);
          continue;
        }
        final by = next();
        if (by == null) throw NoValue("What is in the [ ]?");
        final Object index;
        if (by.startsWith('"')) {
          index = by;
          at++;
        } else if (int.tryParse(by) case final n?) {
          index = n;
          at++;
        } else {
          final i = path();
          final t = i.type;
          index = switch (t.kind) {
            DebugType.unsigned => _read(i.address, t.bytes),
            DebugType.signed => _read(i.address, t.bytes).toSigned(8 * t.bytes),
            _ => show(i, _some),
          };
        }
        if (next() != "]") throw NoValue("There is a '[' without its ']'.");
        at++;
        v = _item(v!, index);
      }
      return v!;
    }

    final v = path();
    if (next() != null) throw NoValue("print shows a variable, or a part of one, and not '${tokens.sublist(at).join(" ")}'.");
    return v;
  }

  /// Whether [name] is a variable of [f]'s function, but not where [f] is.
  bool _seenLater(String name, Frame f) => view.programs.any((p) =>
      p.functions.contains(f.function) &&
      p.variables.any((v) => v.name == name && !v.everywhere && v.from > f.at && v.from < f.function.end));

  // -------------------------------------------------------------- the parts

  /// [v], or what it refers to: a record's address, a value of an interface,
  /// an error. Null when it is empty.
  Value? _own(Value v) {
    switch (v.type.kind) {
      case DebugType.reference:
        final to = _word(v.address);
        return to == 0 ? null : _own(v.part(v.program.typeOf(v.type.of), to, v.name));
      case DebugType.interface:
        final to = _word(v.address);
        if (to == 0) return null;
        final table = v.word?.call("table") ?? _word(v.address + 4);
        // Its second word is set after the first
        if (table == 0) throw NoValue("(being given its value)");
        final found = _ofKind(table);
        if (found == null) throw NoValue("a value at 0x${_hex(to)} of a type that is not known here");
        return Value(found.$1, found.$2, to, v.name);
      case DebugType.error:
        final kind = _word(v.address);
        if (kind == 0) return null;
        final found = _ofKind(kind);
        if (found == null) throw NoValue("an error of a kind that is not known here");
        return Value(found.$1, found.$2, v.address, v.name);
    }
    return v;
  }

  (DebugInfo, DebugType)? _ofKind(int address) {
    for (final p in view.programs) {
      final t = p.kinds[address];
      if (t != null) return (p, p.typeOf(t));
    }
    return null;
  }

  Value _field(Value v, String name) {
    if (name == "len" || name == "capacity") {
      final n = switch (v.type.kind) {
        DebugType.array => v.type.count,
        DebugType.text when name == "capacity" => v.type.bytes,
        DebugType.heap || DebugType.open => _lengths(v).firstOrNull,
        // An array of characters that a function was given has its length beside it
        DebugType.string when name == "capacity" && v.type.name.endsWith("[]") && _word(v.address) != 0 =>
          v.word?.call("len") ?? _word(_word(v.address) - 4),
        DebugType.string || DebugType.text when name == "len" => _text(v).$1.length,
        _ => null,
      };
      if (n != null) return _Number(v, n, "${v.name}.$name");
    }
    final of = _own(v);
    if (of == null) throw NoValue("${v.name} is empty.");
    final f = of.type.fields.where((f) => f.name == name).firstOrNull;
    if (of.type.kind != DebugType.record || f == null) {
      throw NoValue("${v.name} is of type ${typeName(v)}, which has no field '$name'.");
    }
    return of.part(of.program.typeOf(f.type), of.address + f.value, "${v.name}.$name");
  }

  Value _item(Value v, Object index) {
    final shown = "${v.name}[$index]";
    final of = v.type.kind == DebugType.reference ? _own(v) : v;
    if (of == null) throw NoValue("${v.name} is empty.");
    final entries = _collection(of);
    if (entries != null) {
      final keyed = entries.keyed;
      for (var i = 0; i < entries.items.length; i++) {
        if (keyed ? show(entries.keys[i], _some) == "$index" : i == index) {
          final e = entries.items[i];
          return e.part(e.type, e.address, shown);
        }
      }
      throw NoValue(keyed ? "${v.name} has no key $index." : "${v.name} has ${entries.items.length} items.");
    }
    if (index is! int) throw NoValue("${v.name} is not indexed by $index.");
    if (of.type.kind == DebugType.string || of.type.kind == DebugType.text) {
      final (text, _) = _text(of);
      if (index < 0 || index > text.length) throw NoValue("${v.name} has ${text.length} characters.");
      final at = of.type.kind == DebugType.text ? of.address : _word(of.address);
      return of.part(DebugType.byte, at + index, shown);
    }
    final items = _items(of);
    if (items == null) throw NoValue("${v.name} is of type ${typeName(v)}, which has no items.");
    if (index < 0 || index >= items.count) throw NoValue("${v.name} has ${items.count} items, from 0.");
    return of.part(items.type, items.at + index * items.type.bytes, shown);
  }

  /// The lengths of array [v], one for each dimension; empty: it has none yet.
  List<int> _lengths(Value v) {
    if (v.type.kind == DebugType.heap) {
      final at = _word(v.address);
      return at == 0 ? const [] : [_word(at - 4)];
    }
    if (_word(v.address) == 0) return const [];
    return [for (var k = 0; k < v.type.count; k++) v.word?.call("len${k == 0 ? "" : k}") ?? 0];
  }

  _Items? _items(Value v) {
    final p = v.program;
    if (v.type.kind == DebugType.array) return _Items(p.typeOf(v.type.of), v.address, v.type.count);
    if (v.type.kind != DebugType.heap && v.type.kind != DebugType.open) return null;
    final lengths = _lengths(v);
    if (lengths.isEmpty) return _Items(p.typeOf(v.type.of), 0, 0);
    // A row of an array of two or three dimensions is an array in place, and
    // the last dimension of one of strings is each string's
    var of = p.typeOf(v.type.of);
    for (final n in lengths.sublist(1).reversed) {
      of = of.kind == DebugType.string && v.type.count > 1 && identical(of, p.typeOf(v.type.of))
          ? DebugType(DebugType.text, n, 0xFFFF, 0, of.name, const [])
          : p.arrayOf(of, n);
    }
    return _Items(of, _word(v.address), lengths.first);
  }

  // -------------------------------------------------- List, Map, Set

  /// What is in a List, a Map or a Set of lib/std/collections; null for
  /// anything else. They are known by their fields, as in action_lldb.py.
  _Entries? _collection(Value v) {
    if (v.type.kind != DebugType.record) return null;
    final names = v.type.fields.map((f) => f.name).join(" ");
    if (!const {"items count", "keys values slots count", "items slots count"}.contains(names)) return null;
    final count = _number(_field(v, "count"));
    final keyed = names.startsWith("keys");
    final items = _items(_field(v, keyed ? "values" : "items"));
    final keys = keyed ? _items(_field(v, "keys")) : null;
    if (count == null || items == null) return null;
    Iterable<int> places = Iterable.generate(count < items.count ? count : items.count);
    if (names.contains("slots")) {
      final slots = _field(v, "slots");
      final dead = _items(_field(slots, "dead"));
      final used = _number(_field(slots, "used"));
      if (dead == null || used == null) return null;
      places = [
        for (var i = 0; i < used && i < dead.count && i < items.count; i++)
          if (_read(dead.at + i * dead.type.bytes, dead.type.bytes) == 0) i
      ];
    }
    List<Value> all(_Items of) => [for (final i in places) v.part(of.type, of.at + i * of.type.bytes, "")];
    return _Entries(all(items), keys == null ? const [] : all(keys), keyed);
  }

  int? _number(Value v) => v.type.kind == DebugType.unsigned ? _read(v.address, v.type.bytes) : null;

  // ------------------------------------------------------------ writing

  /// `u32 nums[] = length 3: {1, 2, 3}`. [whole]: over several lines when it
  /// is long, and more of it.
  String line(Value v, {bool whole = false}) {
    final (before, after) = _declared(v.program, v.type);
    // Of a part, its whole type first: a[1][3] would look like an item of a[1]
    final isPart = v.name.endsWith("]") || v.name.contains(".");
    final start = isPart ? "$before$after ${v.name} = " : "$before ${v.name}$after = ";
    String text;
    try {
      text = show(v, whole ? _all : _some);
      final long = start.length + text.length > _wide;
      if (long && whole) text = _lines(v) ?? text;
      if (long && !whole) text = "${text.substring(0, _wide - start.length)} ...";
    } on NoValue catch (e) {
      text = e.message;
    }
    return "$start$text";
  }

  /// The type of [v] as Action writes it: `u32`, `Point`, `string[]`.
  String typeName(Value v) {
    final (before, after) = _declared(v.program, v.type);
    return "$before$after";
  }

  /// What comes before the name, and after it.
  (String, String) _declared(DebugInfo p, DebugType t) {
    if (t.kind == DebugType.reference) return _declared(p, p.typeOf(t.of));
    if (t.name.endsWith("[]")) return (t.name.substring(0, t.name.length - 2), "[]");
    if (t.kind == DebugType.text) return (t.name, "[${t.bytes}]");
    if (t.kind != DebugType.array && t.kind != DebugType.heap && t.kind != DebugType.open) return (t.name, "");
    final own = t.kind == DebugType.array ? "[${t.count}]" : "[]" * (t.count == 0 ? 1 : t.count);
    final of = p.typeOf(t.of);
    final (before, after) = _declared(p, of);
    final isRef = of.kind == DebugType.reference || of.kind == DebugType.interface;
    return (isRef ? "ref $before" : before, "$own$after");
  }

  /// [v] over several lines: a line for each field, or for each item that is
  /// more than a number. Null when it has none.
  String? _lines(Value v) {
    final of = v.type.kind == DebugType.array || v.type.kind == DebugType.heap || v.type.kind == DebugType.open
        ? v
        : _own(v);
    if (of == null) return null;
    final out = <String>[];
    String one(Value e) => _part(e, 0);
    var head = of.type.kind == DebugType.record && v.type.kind != DebugType.record && v.type.kind != DebugType.reference
        ? "${of.type.name} "
        : "";
    final entries = _collection(of);
    final items = entries == null ? _items(of) : null;
    if (entries != null || items != null) {
      final n = entries?.items.length ?? items!.count;
      head = entries != null ? "count $n: " : of.type.kind == DebugType.array ? "" : "length ${_lengths(of).join(" x ")}: ";
      final each = [
        for (var i = 0; i < n && i < _all; i++)
          entries == null
              ? one(of.part(items!.type, items.at + i * items.type.bytes, ""))
              : entries.keyed
                  ? "${one(entries.keys[i])}: ${one(entries.items[i])}"
                  : one(entries.items[i])
      ];
      if (each.every((e) => e.length <= 20)) {
        // Short ones side by side
        var line = "";
        for (var i = 0; i < each.length; i++) {
          final e = "${each[i]}${i + 1 < n ? "," : ""}";
          if (line.isNotEmpty && line.length + e.length > _wide - 4) {
            out.add(line);
            line = "";
          }
          line += line.isEmpty ? e : " $e";
        }
        if (line.isNotEmpty) out.add(line);
      } else {
        for (var i = 0; i < each.length; i++) {
          out.add(entries?.keyed ?? false ? each[i] : "[$i] ${each[i]}");
        }
      }
      if (n > each.length) out.add("... and ${n - each.length} more");
    } else if (of.type.kind == DebugType.record) {
      for (final f in of.type.fields) {
        out.add("${f.name}: ${one(of.part(of.program.typeOf(f.type), of.address + f.value, ""))}");
      }
    }
    return out.isEmpty ? null : "$head{\n${out.map((l) => "  $l\n").join()}}";
  }

  /// A part of a value that is shown: why not, when it can't be.
  String _part(Value v, int depth) {
    try {
      return show(v, _some, depth);
    } on NoValue catch (e) {
      return e.message;
    }
  }

  /// The value of [v] in one line, with at most [most] items of each array.
  String show(Value v, int most, [int depth = 0]) {
    if (v is _Number) return "${v.number}";
    final t = v.type;
    switch (t.kind) {
      case DebugType.unsigned:
        final n = _read(v.address, t.bytes);
        return t.bytes == 8 ? "${BigInt.from(n).toUnsigned(64)}" : "$n";
      case DebugType.signed:
        return "${_read(v.address, t.bytes).toSigned(8 * t.bytes)}";
      case DebugType.boolean:
        return _read(v.address, 1) == 0 ? "false" : "true";
      case DebugType.float:
        return _float(_read(v.address, t.bytes), t.bytes);
      case DebugType.enumeration:
        final signed = v.program.typeOf(t.of).kind == DebugType.signed;
        var n = _read(v.address, t.bytes);
        if (signed) n = n.toSigned(8 * t.bytes);
        // A member's value is kept in 32 bits
        final m = t.fields.where((f) => f.value == (n & 0xFFFFFFFF)).firstOrNull;
        return m?.name ?? "$n (no ${t.name})";
      case DebugType.string || DebugType.text:
        if (t.kind == DebugType.string && _word(v.address) == 0) return "empty";
        final (text, cut) = _text(v);
        return "${_quoted(text)}${cut ? "..." : ""}";
      case DebugType.function:
        final to = _word(v.address);
        if (to == 0) return "empty";
        final f = view.functionAt(to);
        return f != null && f.at == to ? f.name : "0x${_hex(to)}";
      case DebugType.reference || DebugType.interface || DebugType.error:
        final of = _own(v);
        if (of == null) return t.kind == DebugType.error ? "none" : "empty";
        final value = show(of, most, depth);
        if (t.kind == DebugType.reference) return value;
        return of.type.fields.isEmpty ? of.type.name : "${of.type.name} $value";
      case DebugType.array || DebugType.heap || DebugType.open:
        final lengths = t.kind == DebugType.array ? const <int>[] : _lengths(v);
        if (t.kind != DebugType.array && lengths.isEmpty) return "empty";
        final items = _items(v)!;
        final head = lengths.isEmpty ? "" : "length ${lengths.join(" x ")}: ";
        if (depth > 3) return "$head{...}";
        return "$head${_braces(items.count, most, (i) => _part(v.part(items.type, items.at + i * items.type.bytes, ""), depth + 1))}";
      case DebugType.record:
        // References can go round
        if (depth > 3) return "{...}";
        final entries = _collection(v);
        if (entries != null) {
          final n = entries.items.length;
          return "count $n: ${_braces(n, most, (i) {
            final item = _part(entries.items[i], depth + 1);
            return entries.keyed ? "${_part(entries.keys[i], depth + 1)}: $item" : item;
          })}";
        }
        return "{${[
          for (final f in t.fields) "${f.name}: ${_part(v.part(v.program.typeOf(f.type), v.address + f.value, ""), depth + 1)}"
        ].join(", ")}}";
    }
    return "(a type that p4db doesn't know)";
  }

  String _braces(int count, int most, String Function(int) each) =>
      "{${[for (var i = 0; i < count && i < most; i++) each(i), if (count > most) "..."].join(", ")}}";

  /// The bytes of string [v] up to its end; and whether there are more.
  (List<int>, bool) _text(Value v) {
    final inPlace = v.type.kind == DebugType.text;
    final at = inPlace ? v.address : _word(v.address);
    final out = <int>[];
    if (at == 0) return (out, false);
    while (!inPlace || out.length < v.type.bytes) {
      if (out.length >= _longText) return (out, true);
      final c = _read(at + out.length, 1);
      if (c == 0) break;
      out.add(c);
    }
    return (out, false);
  }

  static String _quoted(List<int> text) {
    const names = {9: r"\t", 10: r"\n", 13: r"\r", 34: r'\"', 92: r"\\"};
    String one(int c) => names[c] ?? (c < 32 || c == 127 ? "\\x${c.toRadixString(16).padLeft(2, "0")}" : String.fromCharCode(c));
    String all;
    try {
      all = utf8.decode(text).runes.map(one).join();
    } on FormatException {
      all = text.map((c) => c < 128 ? one(c) : "\\x${c.toRadixString(16)}").join();
    }
    return '"$all"';
  }

  /// The shortest number that is [bits] again.
  static String _float(int bits, int bytes) {
    final d = ByteData(8);
    if (bytes == 8) {
      d.setInt64(0, bits);
      return "${d.getFloat64(0)}";
    }
    d.setUint32(0, bits);
    final v = d.getFloat32(0);
    if (v.isNaN || v.isInfinite) return "$v";
    for (var digits = 1; digits < 9; digits++) {
      final short = double.parse(v.toStringAsPrecision(digits));
      d.setFloat32(4, short);
      if (d.getUint32(4) == bits) return "$short";
    }
    return "${double.parse(v.toStringAsPrecision(9))}";
  }
}

/// A length, which is in no variable of its own.
class _Number extends Value {
  final int number;
  _Number(Value of, this.number, String name) : super(of.program, DebugType.word, 0, name);
}

class _Items {
  final DebugType type;
  final int at, count;
  _Items(this.type, this.at, this.count);
}

class _Entries {
  final List<Value> items, keys;
  final bool keyed;
  _Entries(this.items, this.keys, this.keyed);
}
