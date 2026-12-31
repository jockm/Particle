// =============================================================================
// File: hdl/particle/lib/fast/l0_icache_2s.dart
// Description: 2-stage coherent flop L0 instruction buffer for ParticleFastCore
//              (Documentation/fast_core.md, decision 619).
// =============================================================================
//
// Lessons from Phase 0 (deepd4 bench-ghz) & IHP r3-d4-btb16:
//   * 16 words was too small (particles +425%, qsort +322%): default here is
//     64 words (256 B), configurable as any power of two.
//   * Combinational `ce -> l0Tag mux -> rdRegQ` added 1.68 ns straight onto
//     redirectValid! Here Stage 0 registers the incoming request (pure FFs)
//     and Stage 1 performs the tag compare & data read in isolation.
//   * Writes invalidate matching lines immediately (100% coherent for
//     self-modifying code).

import 'dart:math' as math;

import 'package:rohd/rohd.dart';

/// 2-stage direct-mapped coherent flop L0 instruction buffer.
///
/// Latency:
///   * Hit: `hitValid` pulses 2 cycles after `reqValid` (pure FF output).
///   * Miss: `missValid` pulses 2 cycles after `reqValid` with `missAddr` /
///     `missWe` / `missWData` / `missWMask` already registered.
///   * Refill: pulse `refillValid` with `refillAddr` and `refillData` to fill
///     the line.
class L0Icache2s extends Module {
  Logic get hitValid => output('hitValid');
  Logic get hitData => output('hitData');
  Logic get missValid => output('missValid');
  Logic get missAddr => output('missAddr');
  Logic get missWe => output('missWe');
  Logic get missWData => output('missWData');
  Logic get missWMask => output('missWMask');

  final int addrBits;
  final int words;

  L0Icache2s({
    required Logic clk,
    required Logic reset,
    required Logic reqValid,
    required Logic reqWe,
    required Logic reqAddr,
    required Logic reqWData,
    required Logic reqWMask,
    required Logic refillValid,
    required Logic refillAddr,
    required Logic refillData,
    required this.addrBits,
    this.words = 64,
    super.name = 'l0_icache_2s',
  }) : super(definitionName: 'ParticleL0Icache2s_a${addrBits}_w$words') {
    assert(words >= 4 && (words & (words - 1)) == 0,
        'words must be a power of 2 >= 4');
    final idxBits = (math.log(words) / math.ln2).round();
    final tagBits = (addrBits - idxBits).clamp(1, 32);

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    reqValid = addInput('reqValid', reqValid);
    reqWe = addInput('reqWe', reqWe);
    reqAddr = addInput('reqAddr', reqAddr, width: addrBits);
    reqWData = addInput('reqWData', reqWData, width: 32);
    reqWMask = addInput('reqWMask', reqWMask, width: 32);
    refillValid = addInput('refillValid', refillValid);
    refillAddr = addInput('refillAddr', refillAddr, width: addrBits);
    refillData = addInput('refillData', refillData, width: 32);

    // Stage 0: pure-FF request latch (isolates core redirectValid/ce).
    final s0ValidQ = Logic(name: 's0ValidQ');
    final s0WeQ = Logic(name: 's0WeQ');
    final s0AddrQ = Logic(name: 's0AddrQ', width: addrBits);
    final s0WDataQ = Logic(name: 's0WDataQ', width: 32);
    final s0WMaskQ = Logic(name: 's0WMaskQ', width: 32);

    // Coherent direct-mapped flop arrays.
    final validArr = [for (var i = 0; i < words; i++) Logic(name: 'v$i')];
    final tagArr = [for (var i = 0; i < words; i++) Logic(name: 't$i', width: tagBits)];
    final dataArr = [for (var i = 0; i < words; i++) Logic(name: 'd$i', width: 32)];

    Logic pickList(List<Logic> items, Logic sel) {
      var level = items;
      for (var b = 0; level.length > 1; b++) {
        level = [
          for (var i = 0; i < level.length; i += 2)
            mux<Logic>(sel[b], level[i + 1], level[i]),
        ];
      }
      return level.first;
    }

    // Stage 1: tag/data lookup on registered s0AddrQ (never touches reqAddr/reqValid!).
    final s0Idx = s0AddrQ.getRange(0, idxBits);
    final s0Tag = addrBits > idxBits
        ? s0AddrQ.getRange(idxBits, addrBits)
        : Const(0, width: 1);
    final rfIdx = refillAddr.getRange(0, idxBits);
    final rfTag = addrBits > idxBits
        ? refillAddr.getRange(idxBits, addrBits)
        : Const(0, width: 1);

    final entryValid = pickList(validArr, s0Idx);
    final entryTag = pickList(tagArr, s0Idx);
    final entryData = pickList(dataArr, s0Idx);

    final isHit = (s0ValidQ & ~s0WeQ & entryValid & entryTag.eq(s0Tag))
        .named('isHit');
    final isMiss = (s0ValidQ & ~isHit).named('isMiss');

    // Stage 1 output registers (pure FFs).
    final hitValidQ = Logic(name: 'hitValidQ');
    final hitDataQ = Logic(name: 'hitDataQ', width: 32);
    final missValidQ = Logic(name: 'missValidQ');
    final missAddrQ = Logic(name: 'missAddrQ', width: addrBits);
    final missWeQ = Logic(name: 'missWeQ');
    final missWDataQ = Logic(name: 'missWDataQ', width: 32);
    final missWMaskQ = Logic(name: 'missWMaskQ', width: 32);

    final seq = <Conditional>[
      // Stage 0 capture
      s0ValidQ < reqValid,
      s0WeQ < reqWe,
      s0AddrQ < reqAddr,
      s0WDataQ < reqWData,
      s0WMaskQ < reqWMask,

      // Stage 1 outputs
      hitValidQ < isHit,
      hitDataQ < entryData,
      missValidQ < isMiss,
      missAddrQ < s0AddrQ,
      missWeQ < s0WeQ,
      missWDataQ < s0WDataQ,
      missWMaskQ < s0WMaskQ,
    ];

    // Coherent invalidation on write request (from registered s0*) and refill.
    for (var i = 0; i < words; i++) {
      final invMatch = (s0ValidQ & s0WeQ & s0Idx.eq(Const(i, width: idxBits)));
      final fillMatch = (refillValid & rfIdx.eq(Const(i, width: idxBits)));
      seq.add(
        If(invMatch, then: [
          validArr[i] < Const(0),
        ]),
      );
      seq.add(
        If(fillMatch, then: [
          validArr[i] < Const(1),
          tagArr[i] < rfTag,
          dataArr[i] < refillData,
        ]),
      );
    }

    Sequential(clk, reset: reset, resetValues: {
      s0ValidQ: Const(0),
      s0WeQ: Const(0),
      s0AddrQ: Const(0, width: addrBits),
      s0WDataQ: Const(0, width: 32),
      s0WMaskQ: Const(0, width: 32),
      hitValidQ: Const(0),
      hitDataQ: Const(0, width: 32),
      missValidQ: Const(0),
      missAddrQ: Const(0, width: addrBits),
      missWeQ: Const(0),
      missWDataQ: Const(0, width: 32),
      missWMaskQ: Const(0, width: 32),
      for (var i = 0; i < words; i++) validArr[i]: Const(0),
    }, seq);

    addOutput('hitValid') <= hitValidQ;
    addOutput('hitData', width: 32) <= hitDataQ;
    addOutput('missValid') <= missValidQ;
    addOutput('missAddr', width: addrBits) <= missAddrQ;
    addOutput('missWe') <= missWeQ;
    addOutput('missWData', width: 32) <= missWDataQ;
    addOutput('missWMask', width: 32) <= missWMaskQ;
  }
}
