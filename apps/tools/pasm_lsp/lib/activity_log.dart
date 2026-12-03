// =============================================================================
// File: apps/tools/pasm_lsp/lib/activity_log.dart
// Project: Particle RISC Architecture
// Description: What the language server is doing, written to a log file so a
//              server found using a whole CPU core (580) can be explained:
//              slow requests, a summary of its input each minute, the event
//              loop stalling, and why it exited.
// =============================================================================
//
// The log: ~/Library/Logs/Particle/pasm_lsp.log on macOS,
// %LOCALAPPDATA%\Particle\pasm_lsp.log on Windows,
// ~/.cache/particle/pasm_lsp.log elsewhere. Every line has the time and the
// server's process id (several VS Code windows each run one). Over 2 MB the
// file starts again.
//
// Each line is one of:
//   start      the server started (its workspace, VS Code's process id)
//   slow       a request or notification that took over 500 ms
//   minute     the last minute's input: chunks and bytes read, messages,
//              the time spent handling them (written when there was any,
//              and every 10 minutes when idle)
//   stalled    the minute timer fired late: something held the event loop
//   exit       why the server stopped

import "dart:async";
import "dart:io";

class ActivityLog {
  ActivityLog() : _file = _logFile();

  final File? _file;
  int _chunks = 0, _bytes = 0, _messages = 0, _busyMs = 0;
  int _quietMinutes = 0;
  DateTime _lastTick = DateTime.now();
  Timer? _timer;

  static File? _logFile() {
    final env = Platform.environment;
    String? dir;
    if (Platform.isMacOS && env["HOME"] != null) {
      dir = "${env["HOME"]}/Library/Logs/Particle";
    } else if (Platform.isWindows && env["LOCALAPPDATA"] != null) {
      dir = "${env["LOCALAPPDATA"]}\\Particle";
    } else if (env["HOME"] != null) {
      dir = "${env["HOME"]}/.cache/particle";
    }
    if (dir == null) return null;
    try {
      Directory(dir).createSync(recursive: true);
      return File("$dir${Platform.pathSeparator}pasm_lsp.log");
    } catch (_) {
      return null;
    }
  }

  /// Writes [what] with the time and process id; never throws.
  void write(String what) {
    final f = _file;
    if (f == null) return;
    try {
      if (f.existsSync() && f.lengthSync() > 2 * 1024 * 1024) {
        f.writeAsStringSync("");
      }
      f.writeAsStringSync("${DateTime.now().toIso8601String()} [$pid] $what\n",
          mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// Starts the once-a-minute summary.
  void start(String note) {
    write("start $note");
    _lastTick = DateTime.now();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _minute());
  }

  void stop() => _timer?.cancel();

  /// A chunk of [n] bytes read from stdin.
  void chunk(int n) {
    _chunks++;
    _bytes += n;
  }

  /// A message handled in [ms]; logged when slow.
  void handled(String method, String? file, int ms) {
    _messages++;
    _busyMs += ms;
    if (ms > 500) write("slow $method ${file ?? ""} ${ms}ms");
  }

  void _minute() {
    final now = DateTime.now();
    final late = now.difference(_lastTick).inSeconds - 60;
    _lastTick = now;
    if (late > 30) write("stalled: the minute timer fired ${late}s late");
    final rssMb = ProcessInfo.currentRss ~/ (1024 * 1024);
    if (_chunks > 0 || ++_quietMinutes >= 10) {
      write("minute: $_chunks chunks, $_bytes bytes, $_messages messages, "
          "busy ${_busyMs}ms, rss ${rssMb}MB");
      _quietMinutes = 0;
    }
    _chunks = _bytes = _messages = _busyMs = 0;
  }
}
