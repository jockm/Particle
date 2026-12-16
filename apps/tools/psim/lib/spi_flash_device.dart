// =============================================================================
// File: apps/tools/psim/lib/spi_flash_device.dart
// Description: ParticleMan's SPI flash port in psim (PM-698): the board's
//              port (hdl/particleman/lib/particleman_spi_flash.dart) on a
//              channel of a core, reading a flash psim holds in memory.
// =============================================================================
//
// A command word (FIFO.W): bits 23:0 the byte address. The status word
// (FIFO.STAT): bit 31 busy (never, here), bit 30 always 1 (the port is
// there), bits 15:0 the two bytes last read, big-endian. The flash is [bytes] long and erased (0xFF) but for an image
// file placed at an address: a factory data block, say (boards.md, 3.4).

import 'dart:io';

class SpiFlashDevice {
  final int bytes;
  final Map<int, int> _data = {};
  int _last = 0;

  SpiFlashDevice({this.bytes = 8 * 1024 * 1024});

  /// Puts [image] in the flash from [at]
  void place(List<int> image, int at) {
    if (at < 0 || at + image.length > bytes) {
      throw RangeError("${image.length} bytes at 0x${at.toRadixString(16)} don't fit a flash of $bytes bytes");
    }
    for (var i = 0; i < image.length; i++) {
      _data[at + i] = image[i] & 0xFF;
    }
  }

  void placeFile(String path, int at) => place(File(path).readAsBytesSync(), at);

  int _byte(int address) => _data[address % bytes] ?? 0xFF;

  /// A command word: reads the two bytes at its address
  void command(int word) {
    final a = word & 0xFFFFFF;
    _last = (_byte(a) << 8) | _byte(a + 1);
  }

  /// The status word: never busy, there, the bytes last read
  int status() => 0x40000000 | _last;
}
