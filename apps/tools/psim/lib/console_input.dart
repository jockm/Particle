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

/// The host's standard input, into channel 0 of [core]. The terminal stays
/// in line mode: a line arrives when Enter is pressed.
class ConsoleInput {
  final ParticleCore core;
  final Queue<int> _bytes = Queue();
  StreamSubscription<List<int>>? _sub;

  /// Whether standard input has ended (end of file, or the pipe closed).
  bool ended = false;

  ConsoleInput(this.core) {
    core.consoleInput = true;
  }

  void open() {
    _sub = stdin.listen(_bytes.addAll, onDone: () => ended = true);
  }

  void close() {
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
