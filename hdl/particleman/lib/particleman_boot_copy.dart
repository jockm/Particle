// =============================================================================
// File: hdl/particleman/lib/particleman_boot_copy.dart
// Architecture: ParticleMan on Particle cores
// Description: At reset, copies a boot image into the DRAM slices of the
//              cores on one controller port, then lets them run (PM-618;
//              phase 10, step 3).
// =============================================================================
//
// A client of the port's arbiter (ParticleManMcbArbiter), as the caches are:
// it writes zeros from address 0 to [imageBase] and the image from there, a
// word at a time, in each slice in turn, then raises [done]. The zeros
// matter: DDR2 keeps what a run before left in it (also across loading a new
// bitstream), and a core's zero page must start clear, as block RAM's did (a
// worker stub that finds its startup marker set takes the reset for its
// program's exit). The rest of a slice keeps its old contents, an old
// program's image too, so the boards' worker stub never runs an image it
// finds there (PmStubNoStandalone). The cores whose slices these are, and their
// caches, are held in reset until then, so a core's first fetch finds its
// image in DRAM. The image is in a ROM read a clock after its address: a
// case statement (synthesis puts a small one in LUTs), or, with
// [romFileStem] (core 0's image, about 120 KB), a block RAM loaded from
// the bank files <romFileStem>_bank0.hex and _bank1.hex, as
// ParticleBlockRamTdp.bankFiles writes them for the image at [imageBase].
//
// The memory side is the caches' (particleman_caches.dart): cmdValid until
// cmdReady at a clock edge; a write of one word (cmdMask: the bytes written,
// all four here). [done] rises as the arbiter takes the last write; the port
// does that write a few clocks later, but before any read a core makes after
// it, as a port does its commands in order.

import 'package:particle_rohd/block_ram_tdp.dart';
import 'package:rohd/rohd.dart';

class ParticleManBootCopy extends Module {
  Logic get cmdValid => output('cmdValid');
  Logic get cmdWrite => output('cmdWrite');
  Logic get cmdAddr => output('cmdAddr');
  Logic get cmdData => output('cmdData');
  Logic get cmdMask => output('cmdMask');

  /// High once every slice has the image, until the next reset
  Logic get done => output('done');

  /// The words written from address 0: zeros up to [imageBase], then the
  /// image's (little-endian)
  final List<int> words;

  /// Each slice's base, in the controller's addresses
  final List<int> sliceBases;

  final int imageBase;

  /// With it, the ROM is a block RAM loaded from these bank files
  final String? romFileStem;

  ParticleManBootCopy({
    required Logic clk,
    required Logic reset,
    required Logic cmdReady,
    required List<int> image,
    required this.sliceBases,
    this.imageBase = 0x100,
    this.romFileStem,
    super.name = 'particleman_boot_copy',
  })  : words = [
          for (var i = 0; i < imageBase; i += 4) 0,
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
    if (romFileStem == null) {
      Sequential(clk, [
        Case(idx, [for (var i = 0; i < n; i++) CaseItem(c(i, iw), [romOut < c(words[i], 32)])],
            defaultItem: [romOut < c(0, 32)]),
      ]);
    } else {
      var depth = 1;
      while (depth < n) {
        depth <<= 1;
      }
      final aw = (depth - 1).bitLength;
      final rom = ParticleBlockRamTdp(
        clk: clk,
        addrA: Const(0, width: aw + 1),
        addrB: idx.zeroExtend(aw).named('romAddr'),
        wDataB: c(0, 32),
        bEnB: c(0, 4),
        wEnB: Const(0),
        rEnB: Const(1),
        depthWords: depth,
        initialBytes: image,
        loadOffset: imageBase,
        initFileBank0: '${romFileStem}_bank0.hex',
        initFileBank1: '${romFileStem}_bank1.hex',
        name: 'rom',
      );
      romOut <= rom.rDataB;
    }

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
    cmdAddr <= base + [idx, c(0, 2)].swizzle().zeroExtend(32);
    cmdData <= romOut;
    cmdMask <= c(0xF, 4);
    done <= finished;
  }
}
