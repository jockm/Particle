// =============================================================================
// File: hdl/particleman/lib/particleman_boot_copy.dart
// Architecture: ParticleMan on Particle cores
// Description: At reset, copies a boot image into the DRAM slices of the
//              cores on one controller port, then lets them run (PM-618;
//              phase 10, step 3).
// =============================================================================
//
// A client of the port's arbiter (ParticleManMcbArbiter), as the caches are:
// it writes the image, a word at a time, at [imageBase] in each slice in
// turn, then raises [done]. The cores whose slices these are, and their
// caches, are held in reset until then, so a core's first fetch finds its
// image in DRAM. The image is in a ROM read a clock after its address (so
// synthesis can put it in block RAM).
//
// The memory side is the caches' (particleman_caches.dart): cmdValid until
// cmdReady at a clock edge; a write of one word (cmdMask: the bytes written,
// all four here). [done] rises as the arbiter takes the last write; the port
// does that write a few clocks later, but before any read a core makes after
// it, as a port does its commands in order.

import 'package:rohd/rohd.dart';

class ParticleManBootCopy extends Module {
  Logic get cmdValid => output('cmdValid');
  Logic get cmdWrite => output('cmdWrite');
  Logic get cmdAddr => output('cmdAddr');
  Logic get cmdData => output('cmdData');
  Logic get cmdMask => output('cmdMask');

  /// High once every slice has the image, until the next reset
  Logic get done => output('done');

  /// The image's words (little-endian, from [imageBase])
  final List<int> words;

  /// Each slice's base, in the controller's addresses
  final List<int> sliceBases;

  final int imageBase;

  ParticleManBootCopy({
    required Logic clk,
    required Logic reset,
    required Logic cmdReady,
    required List<int> image,
    required this.sliceBases,
    this.imageBase = 0x100,
    super.name = 'particleman_boot_copy',
  })  : words = [
          for (var i = 0; i < image.length; i += 4)
            [for (var b = 0; b < 4; b++) i + b < image.length ? image[i + b] << (8 * b) : 0].reduce((x, y) => x | y),
        ],
        super(definitionName: 'particleman_boot_copy') {
    if (image.isEmpty) throw ArgumentError('an empty boot image');
    if (sliceBases.isEmpty) throw ArgumentError('no slices to copy into');
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    cmdReady = addInput('cmdReady', cmdReady);
    addOutput('cmdValid');
    addOutput('cmdWrite');
    addOutput('cmdAddr', width: 32);
    addOutput('cmdData', width: 32);
    addOutput('cmdMask', width: 4);
    addOutput('done');

    final n = words.length;
    final iw = (n - 1).bitLength.clamp(1, 32);
    final sw = (sliceBases.length - 1).bitLength.clamp(1, 32);
    Const c(int v, int w) => Const(v, width: w);

    final idx = Logic(name: 'idx', width: iw);
    final slice = Logic(name: 'slice', width: sw);
    final romOut = Logic(name: 'romOut', width: 32);
    // sLoad: the ROM reads idx; sSend: its word is out, until taken
    final sending = Logic(name: 'sending');
    final finished = Logic(name: 'finished');

    // The ROM, read a clock after its address
    Sequential(clk, [
      Case(idx, [for (var i = 0; i < n; i++) CaseItem(c(i, iw), [romOut < c(words[i], 32)])],
          defaultItem: [romOut < c(0, 32)]),
    ]);

    Logic base = c(sliceBases.last, 32);
    for (var s = sliceBases.length - 2; s >= 0; s--) {
      base = mux(slice.eq(c(s, sw)), c(sliceBases[s], 32), base);
    }
    final taken = sending & cmdReady;
    final lastWord = idx.eq(c(n - 1, iw));
    final lastSlice = slice.eq(c(sliceBases.length - 1, sw));

    Sequential(clk, reset: reset, [
      If(taken, then: [
        sending < 0,
        If(lastWord, then: [
          idx < 0,
          If(lastSlice, then: [finished < 1], orElse: [slice < slice + 1]),
        ], orElse: [
          idx < idx + 1,
        ]),
      ], orElse: [
        If(~finished, then: [sending < 1]),
      ]),
    ]);

    cmdValid <= sending;
    cmdWrite <= Const(1);
    cmdAddr <= base + c(imageBase, 32) + [idx, c(0, 2)].swizzle().zeroExtend(32);
    cmdData <= romOut;
    cmdMask <= c(0xF, 4);
    done <= finished;
  }
}
