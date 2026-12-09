// =============================================================================
// File: apps/tools/psim/lib/console_input.dart
// Project: Particle RISC Architecture
// Description: Console input (ParticleMan, phase 4): the bytes typed on the
//              host's terminal (or piped in) go into channel 0 of one core,
//              which reads them with FIFO.R. Off unless --console-input or a
//              cluster file's "console_input" asks for it.
// =============================================================================
import "dart:async";
import "dart:collection";
import "dart:io";

import "core.dart";

/// The host's standard input, into channel 0 of [core]. Piped input goes in
/// as it comes. From a terminal, each key goes in as it is pressed (raw mode):
/// the core echoes what it wants shown, so a line isn't shown twice. Enter
/// (CR) arrives as a newline, and Ctrl-C stops psim, as it does in line mode.
/// With [passControlKeys] (--console-keys), Ctrl-C, Ctrl-\ and Ctrl-Z go to
/// the core as bytes (3, 28, 26: ParticleMan's kill keys, PM-640), and
/// Ctrl-] (29) stops psim instead.
class ConsoleInput {
  /// --console-keys: the control keys go to the core; Ctrl-] stops psim.
  static bool passControlKeys = false;

  final ParticleCore core;
  final Queue<int> _bytes = Queue();
  StreamSubscription<List<int>>? _sub;

  /// Whether standard input has ended (end of file, or the pipe closed).
  bool ended = false;

  ConsoleInput(this.core) {
    core.consoleInput = true;
  }

  /// The terminal's modes before raw mode, to put back; null for a pipe.
  bool? _echo;
  bool? _line;
  StreamSubscription<ProcessSignal>? _sigint;

  /// The terminal's settings before --console-keys turned its signal keys
  /// off (stty -g), to put back.
  String? _stty;

  void _stop() {
    close();
    stdout.writeln(passControlKeys ? "\n[SIM] Stopped (Ctrl-])" : "\n[SIM] Stopped (Ctrl-C)");
    exit(130);
  }

  /// Runs stty on the terminal; its output, or null if it failed.
  static String? _sttyRun(String args) {
    try {
      final r = Process.runSync("sh", ["-c", "stty $args < /dev/tty"]);
      return r.exitCode == 0 ? (r.stdout as String).trim() : null;
    } on ProcessException {
      return null;
    }
  }

  void open() {
    if (stdin.hasTerminal) {
      _echo = stdin.echoMode;
      _line = stdin.lineMode;
      stdin.echoMode = false;
      stdin.lineMode = false;
      if (passControlKeys) {
        // The signal keys come as bytes: the terminal sends no SIGINT,
        // SIGQUIT or SIGTSTP while psim runs (stty -isig, put back on close)
        _stty = _sttyRun("-g");
        if (_stty != null) _sttyRun("-isig");
        // A SIGINT from elsewhere (kill -INT) is Ctrl-C all the same
        _sigint = ProcessSignal.sigint.watch().listen((_) => _bytes.add(3));
        _sub = stdin.listen((data) {
          for (final b in data) {
            if (b == 29) _stop();
            _bytes.add(b == 13 ? 10 : b);
          }
        }, onDone: () => ended = true);
        return;
      }
      // Ctrl-C, as a signal or as a byte: the terminal's modes go back first
      _sigint = ProcessSignal.sigint.watch().listen((_) => _stop());
      _sub = stdin.listen((data) {
        for (final b in data) {
          if (b == 3) _stop();
          _bytes.add(b == 13 ? 10 : b);
        }
      }, onDone: () => ended = true);
      return;
    }
    _sub = stdin.listen(_bytes.addAll, onDone: () => ended = true);
  }

  void close() {
    final saved = _stty;
    if (saved != null) {
      _sttyRun(saved);
      _stty = null;
    }
    // The modes first: cancelling the subscription closes standard input
    if (_echo != null) {
      try {
        stdin.lineMode = _line!;
        stdin.echoMode = _echo!;
      } on StdinException {
        // The terminal has gone
      }
      _echo = null;
    }
    _sigint?.cancel();
    _sigint = null;
    _sub?.cancel();
    _sub = null;
  }

  /// Whether bytes that arrived are still to go into the channel.
  bool get hasPending => _bytes.isNotEmpty;

  /// Whether more can still come: bytes waiting, or input not ended.
  bool get live => !ended || _bytes.isNotEmpty;

  /// Puts arrived bytes into channel 0, while it has room.
  void deliver() {
    final q = core.fifos[0];
    while (_bytes.isNotEmpty && q.length < 256) {
      q.add(_bytes.removeFirst());
    }
  }

  /// Whether the core waits for a byte that only the host can give.
  bool get coreWaits => core.stalled && core.waitingChannel == 0 && core.fifos[0].isEmpty;
}
