part of '../compiler.dart';

// Debug information (`--debug`; road_to_action_tools.md, 8.3): the lines
// `.debug ...` that say which code belongs to which line and function. They
// make no code: pasm puts them in the program's debug file (--debug-info),
// with their addresses (contracts.md, "The debug section").
//
//   .debug file 1 "apps/x.act"        file 1, before its first use
//   .debug function 1 12 "main"       a function starts, declared at 1:12
//   .debug body                       its frame is set up: R10 points to it
//   .debug line 1 13                  a statement of line 13 starts here
//   .debug line 1 13 again            that line goes on (a loop's step)
//   .debug line 1 13 inline           a line of an inline function, whose code
//                                     is in place of its call (both: inline again)
//   .debug leave                      R10 is the caller's again
//   .debug end                        the function's code ends
//
// A debug build has no optimisations, so every variable stays in the frame,
// and R5 to R10 are free: each function keeps its caller's R10 beside its
// return address and points R10 at the two. So `(R10)` is the caller's R10
// and the word after it the return address, wherever the function is.

/// The register that points to the frame in a debug build.
const _frameReg = 10;

final _locParts = RegExp(r'^(.*?):(\d+):(\d+)$');

extension _DebugLines on CodeGen {
  /// The file and line of [loc]; null for code that is in no file.
  (int, int)? _debugPlace(String? loc) {
    final m = loc == null ? null : _locParts.firstMatch(loc);
    if (m == null || m[1]!.startsWith('<')) return null;
    var path = m[1]!;
    final here = '${Directory.current.path}/';
    if (path.startsWith(here)) path = path.substring(here.length);
    var n = _debugFiles[path];
    if (n == null) {
      n = _debugFiles[path] = _debugFiles.length + 1;
      asm.add('    .debug  file $n "$path"');
    }
    return (n, int.parse(m[2]!));
  }

  String get _debugInline => inlineReturnStack.isEmpty ? '' : ' inline';

  /// Statement [s] starts here.
  void _debugLine(AstNode s) {
    if (!debug || s is BlockNode || s is CaseLabelNode || s is DefaultLabelNode) return;
    final at = _debugPlace(s.loc);
    if (at == null) return;
    _debugAt = at;
    asm.add('    .debug  line ${at.$1} ${at.$2}$_debugInline');
  }

  /// The line that was [at] goes on here.
  void _debugGoOn((int, int)? at) {
    if (!debug || at == null) return;
    _debugAt = at;
    asm.add('    .debug  line ${at.$1} ${at.$2}$_debugInline again');
  }

  void _debugFunction(FuncDeclNode f) {
    if (!debug) return;
    final at = _debugPlace(f.loc) ?? (0, 0);
    _debugAt = null;
    asm.add('    .debug  function ${at.$1} ${at.$2} "${sourceName(f.name)}"');
  }

  /// The frame that a debugger reads: the return address and the caller's R10
  /// are on the stack ([caller]), or there is no caller.
  void _debugFrame({required bool caller}) {
    if (!debug) return;
    if (!caller) {
      emit('PUSH32  R0', 'No caller');
      emit('PUSH32  R0');
      stackOffset += 8;
    } else {
      emit('PUSH32  R$_frameReg', "The caller's frame");
      stackOffset += 4;
      savedRegs = [_frameReg];
    }
    emit('LD      R$_frameReg, R15', "This function's frame");
    asm.add('    .debug  body');
  }

  void _debugNote(String what) {
    if (debug) asm.add('    .debug  $what');
  }
}
