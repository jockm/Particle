// =============================================================================
// File: apps/tools/psim/lib/source_debug.dart
// Project: Particle RISC Architecture
// Description: p4db's view of one core as Action source: the programs loaded
// in it that have debug information, where it is, its calls, its source.
// =============================================================================

import "dart:io";

import "core.dart";
import "debug_info.dart";

/// How far a step goes.
enum StepKind {
  /// To the next line, into a function that is called.
  step,

  /// To the next line of this function, over the functions it calls.
  next,

  /// Out of this function, to where it was called.
  out,
}

class SourceView {
  final ParticleCore core;
  final programs = <DebugInfo>[];
  SourceView(this.core);

  bool get hasSource => programs.isNotEmpty;

  T? _first<T>(T? Function(DebugInfo) f) {
    for (final p in programs) {
      final r = f(p);
      if (r != null) return r;
    }
    return null;
  }

  DebugFunction? functionAt(int pc) => _first((p) => p.functionAt(pc));
  DebugLine? lineAt(int pc) => _first((p) => p.lineAt(pc));
  DebugLine? startAt(int pc) => _first((p) => p.startAt(pc));

  /// The file that `main` is in.
  String? get mainFile => _first((p) => p.functions.where((f) => f.name == "main").firstOrNull?.file);

  static final _sources = <String, List<String>?>{};

  /// Line [n] of [file], or null when it can't be read.
  static String? sourceLine(String? file, int n) {
    if (file == null) return null;
    final text = _sources.putIfAbsent(file, () {
      try {
        return File(file).readAsLinesSync();
      } on FileSystemException {
        return null;
      }
    });
    return text == null || n < 1 || n > text.length ? null : text[n - 1];
  }

  /// The calls, the innermost first. It is empty where the core is in code
  /// without debug information that wasn't called from code with it.
  List<Frame> calls() {
    final out = <Frame>[];
    var pc = core.pc, r10 = core.r[10];
    final memory = core.mem.length;
    int word(int at) => at >= 0 && at + 4 <= memory && at % 4 == 0 ? core.read32(at) : 0;
    var f = functionAt(pc);
    if (f == null) {
      // A routine in assembly: R14 is often where it was called from
      pc = core.r[14];
      f = functionAt(pc);
      if (f == null || pc < f.body || pc > f.leave) return out;
    }
    var innermost = pc == core.pc;
    while (f != null && out.length < 1000) {
      final int frame, back, callers;
      if (innermost && (pc < f.body || pc > f.leave)) {
        // Before its frame is set up, or after it is gone
        frame = 0;
        back = core.r[14];
        callers = r10;
      } else if (innermost && pc == f.leave && f.leave != f.end) {
        frame = 0;
        back = word(core.r[15]);
        callers = r10;
      } else {
        frame = r10;
        callers = word(r10);
        back = word(r10 + 4);
      }
      // The line of the call, not of what comes after it
      out.add(Frame(f, lineAt(innermost ? pc : pc - 1), frame, back, callers, innermost ? pc : pc - 1));
      innermost = false;
      if (back == 0 || (frame != 0 && callers <= frame)) break;
      pc = back;
      r10 = callers;
      f = functionAt(pc - 1);
    }
    return out;
  }

  /// "quicksort at apps/bench/qsort.act:14", or the address.
  String describe(int pc, {bool call = false}) {
    final at = call ? pc - 1 : pc;
    final f = functionAt(at);
    if (f == null) return "0x${pc.toRadixString(16).toUpperCase().padLeft(8, "0")}, in code without debug information";
    final l = lineAt(at);
    if (l == null) return "${f.name}, at its start${f.file == null ? "" : " (${f.file}:${f.line})"}";
    return "${f.name}${l.inline ? ", in an inline function," : ""} at ${l.file ?? "?"}:${l.line}";
  }

  /// Whether a step of [kind] that started at [start] ends where the core is
  /// now, at an instruction it hasn't run.
  bool ends(StepKind kind, StepStart start) {
    final pc = core.pc, r10 = core.r[10];
    if (kind == StepKind.out && !start.inline) return pc == start.returnTo && r10 == start.callerFrame;
    final l = startAt(pc);
    if (l == null) return false;
    // The stack grows down: a frame below the start's is of a call from it
    final deeper = start.frame != 0 && r10 < start.frame;
    if (kind != StepKind.step && deeper) return false;
    // Out of an inline function: to its caller, or further
    if (kind == StepKind.out) return !l.inline || r10 != start.frame;
    if (kind == StepKind.next && l.inline && !start.inline && r10 == start.frame) return false;
    return r10 != start.frame || l.line != start.line || l.file != start.file;
  }

  StepStart start() {
    final here = calls();
    if (here.isEmpty || functionAt(core.pc) == null) return StepStart(0, null, 0, 0, 0, false);
    final f = here.first;
    return StepStart(f.frame, f.line?.file, f.line?.line ?? 0, f.returnTo, f.callerFrame, f.line?.inline ?? false);
  }
}

class StepStart {
  final int frame, line, returnTo, callerFrame;
  final String? file;
  final bool inline;
  StepStart(this.frame, this.file, this.line, this.returnTo, this.callerFrame, this.inline);
}
