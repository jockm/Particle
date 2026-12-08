// =============================================================================
// File: apps/tools/psim/lib/udp_device.dart
// Project: Particle RISC Architecture
// Description: ParticleMan's UDP device (Documentation/ParticleMan/network.md,
//              11.2): on one channel of a core (the I/O core), it sends the
//              datagrams the core writes there through a real socket on the
//              host, and puts the datagrams that arrive into the channel.
//              Off unless a cluster file asks for it ("udp_device").
// =============================================================================
import "dart:collection";
import "dart:io";
import "dart:typed_data";

import "core.dart";

/// The message format between the I/O core and core 0 (the PmNet group of
/// firmware/particleman/abi/particleman_abi.json; psim doesn't read it): a
/// header word, the remote IPv4 address, a ports word, then the payload's
/// bytes packed little-endian into words, the last padded with zeros.
class PmNet {
  /// Header: the payload's bytes (bits 11:0), the kind (15:12), the core
  /// (23:16) and channel (27:24) it is for.
  static const bytesMask = 0xFFF;
  static const kindShift = 12;
  static const kindMask = 0xF;
  static const destCoreShift = 16;
  static const destChannelShift = 24;

  /// The kind of a UDP datagram, in either direction.
  static const kindDatagram = 1;

  /// Words before the payload: the header, the address and the ports.
  static const headerWords = 3;
}

/// A UDP device on [channel] of [core]. Words the core writes to the channel
/// are collected into messages, and each datagram message is sent to its
/// remote address and port. Datagrams that arrive are put into the channel's
/// queue as messages, as fast as the queue has room.
class UdpDevice {
  final ParticleCore core;
  final int channel;
  final String label;

  /// The port to bind on 127.0.0.1 (0: any free one), and a file to write
  /// the port into, so a test on the host can find it.
  final int requestedPort;
  final String? portFile;

  /// Where an arriving datagram's header says it is for.
  final int destCore;
  final int destChannel;

  RawDatagramSocket? _socket;

  /// Words of the message the core is writing.
  final List<int> _out = [];

  /// Datagrams that have arrived, and the words of the one being put into
  /// the channel.
  final Queue<Datagram> _arrived = Queue();
  final Queue<int> _inWords = Queue();

  /// Datagrams sent and received.
  int sent = 0, received = 0;

  final Set<String> _warned = {};

  UdpDevice(this.core, this.channel,
      {required this.label,
      this.requestedPort = 0,
      this.portFile,
      this.destCore = 0,
      this.destChannel = 1});

  /// The port the device is bound to, once open.
  int get port => _socket?.port ?? 0;

  /// Binds the socket and starts taking datagrams.
  Future<void> open() async {
    final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, requestedPort);
    _socket = s;
    s.listen((event) {
      if (event != RawSocketEvent.read) return;
      for (var d = s.receive(); d != null; d = s.receive()) {
        _arrived.add(d);
      }
    });
    stdout.writeln("[SIM] $label: UDP device on channel $channel, 127.0.0.1:${s.port}");
    final file = portFile;
    if (file != null) File(file).writeAsStringSync("${s.port}\n");
  }

  void close() {
    _socket?.close();
    _socket = null;
  }

  /// Whether a datagram that arrived is still being put into the channel.
  bool get hasPending => _arrived.isNotEmpty || _inWords.isNotEmpty;

  /// A word the core wrote to the device's channel: when it completes a
  /// message, the message is sent.
  void write(int word) {
    _out.add(word & 0xFFFFFFFF);
    final bytes = _out.first & PmNet.bytesMask;
    if (_out.length < PmNet.headerWords + (bytes + 3) ~/ 4) return;
    final kind = (_out[0] >> PmNet.kindShift) & PmNet.kindMask;
    final ip = _out[1], ports = _out[2];
    final payload = Uint8List(bytes);
    for (var i = 0; i < bytes; i++) {
      payload[i] = (_out[PmNet.headerWords + i ~/ 4] >> (8 * (i % 4))) & 0xFF;
    }
    _out.clear();
    if (kind != PmNet.kindDatagram) {
      _warn("a message of kind $kind on the UDP device's channel: only datagrams (kind "
          "${PmNet.kindDatagram}) are sent; it was dropped");
      return;
    }
    // The host is the simulation's whole network, so a broadcast goes to
    // 127.0.0.1 (PM-629: StubOS finds ThinServer with a broadcast)
    final to = ip == 0xFFFFFFFF
        ? InternetAddress.loopbackIPv4
        : InternetAddress.fromRawAddress(
            Uint8List.fromList([ip & 0xFF, (ip >> 8) & 0xFF, (ip >> 16) & 0xFF, (ip >> 24) & 0xFF]));
    _socket?.send(payload, to, ports & 0xFFFF);
    sent++;
  }

  /// Puts the words of arrived datagrams into the channel's queue, while it
  /// has room (a long datagram goes in as the core reads it).
  void deliver() {
    final q = core.fifos[channel];
    while (q.length < 256) {
      if (_inWords.isEmpty) {
        if (_arrived.isEmpty) return;
        _queue(_arrived.removeFirst());
        continue;
      }
      q.add(_inWords.removeFirst());
    }
  }

  /// [d] as the words of a message, into [_inWords].
  void _queue(Datagram d) {
    final n = d.data.length;
    if (n > PmNet.bytesMask) {
      _warn("a datagram of $n bytes from ${d.address.address}:${d.port} is longer than a message "
          "can say (${PmNet.bytesMask}); it was dropped");
      return;
    }
    final raw = d.address.rawAddress;
    _inWords
      ..add(n |
          (PmNet.kindDatagram << PmNet.kindShift) |
          (destCore << PmNet.destCoreShift) |
          (destChannel << PmNet.destChannelShift))
      ..add((raw[0] | raw[1] << 8 | raw[2] << 16 | raw[3] << 24) & 0xFFFFFFFF)
      ..add((d.port & 0xFFFF) | ((port & 0xFFFF) << 16));
    for (var w = 0; w < (n + 3) ~/ 4; w++) {
      var v = 0;
      for (var b = 0; b < 4; b++) {
        final i = w * 4 + b;
        if (i < n) v |= d.data[i] << (8 * b);
      }
      _inWords.add(v);
    }
    received++;
  }

  void _warn(String what) {
    if (_warned.add(what)) stdout.writeln("\n[SIM] $label: $what");
  }
}
