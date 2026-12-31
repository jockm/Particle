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

    // Stage 1: lookup in 4 banks of words/4 so each mux tree is shallow.
    final s0Idx = s0AddrQ.getRange(0, idxBits);
    final s0Tag = addrBits > idxBits
        ? s0AddrQ.getRange(idxBits, addrBits)
        : Const(0, width: 1);
    final rfIdx = refillAddr.getRange(0, idxBits);
    final rfTag = addrBits > idxBits
        ? refillAddr.getRange(idxBits, addrBits)
        : Const(0, width: 1);

    final bankWords = words ~/ 4;
    final subBits = idxBits - 2;
    final subIdx = s0Idx.getRange(0, subBits);
    final bankSel = s0Idx.getRange(subBits, idxBits);

    // Registered refill pipeline (4-way one-hot bank select cuts refillAddr
    // fanout across 2,048 L0 data FF enables by 4x: fixes the -0.23 ns path
    // on IHP SG13G2 601.79 MHz post-P&R).
    final rfValidQ = Logic(name: 'rfValidQ');
    final rfBankOhQ = [for (var b = 0; b < 4; b++) Logic(name: 'rfBankOhQ$b')];
    final rfSubIdxQ = Logic(name: 'rfSubIdxQ', width: subBits);
    final rfTagQ = Logic(name: 'rfTagQ', width: tagBits);
    final rfDataQ = Logic(name: 'rfDataQ', width: 32);
    final rfBankSel = rfIdx.getRange(subBits, idxBits);
    final rfSubSel = rfIdx.getRange(0, subBits);

    // Stage 1a: per-bank mux ONLY (registered bValidQ/bTagQ/bDataQ — cuts tag
    // compare out of Stage 1a to clear the -0.28 ns path on 584.98 MHz R3!).
    final bValidQ = [for (var b = 0; b < 4; b++) Logic(name: 'bValidQ$b')];
    final bTagQ = [for (var b = 0; b < 4; b++) Logic(name: 'bTagQ$b', width: tagBits)];
    final bDataQ = [for (var b = 0; b < 4; b++) Logic(name: 'bDataQ$b', width: 32)];
    final s1ValidQ = Logic(name: 's1ValidQ');
    final s1WeQ = Logic(name: 's1WeQ');
    final s1AddrQ = Logic(name: 's1AddrQ', width: addrBits);
    final s1TagQ = Logic(name: 's1TagQ', width: tagBits);
    final s1WDataQ = Logic(name: 's1WDataQ', width: 32);
    final s1WMaskQ = Logic(name: 's1WMaskQ', width: 32);
    final s1BankQ = Logic(name: 's1BankQ', width: 2);

    final bValid = <Logic>[];
    final bTag = <Logic>[];
    final bData = <Logic>[];
    for (var b = 0; b < 4; b++) {
      final start = b * bankWords;
      final end = start + bankWords;
      bValid.add(pickList(validArr.sublist(start, end), subIdx));
      bTag.add(pickList(tagArr.sublist(start, end), subIdx));
      bData.add(pickList(dataArr.sublist(start, end), subIdx));
    }

    // Stage 1b: 4:1 select from registered bank results, then 1 tag compare ->
    // pure output FFs.
    final entryValid = pickList(bValidQ, s1BankQ);
    final entryTag = pickList(bTagQ, s1BankQ);
    final entryData = pickList(bDataQ, s1BankQ);
    final isHit = (s1ValidQ & ~s1WeQ & entryValid & entryTag.eq(s1TagQ)).named('isHit');
    final isMiss = (s1ValidQ & ~isHit).named('isMiss');

    // Output registers (pure FFs).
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

      // Stage 1a capture
      s1ValidQ < s0ValidQ,
      s1WeQ < s0WeQ,
      s1AddrQ < s0AddrQ,
      s1TagQ < s0Tag,
      s1WDataQ < s0WDataQ,
      s1WMaskQ < s0WMaskQ,
      s1BankQ < bankSel,
      for (var b = 0; b < 4; b++) ...[
        bValidQ[b] < bValid[b],
        bTagQ[b] < bTag[b],
        bDataQ[b] < bData[b],
      ],

      // Registered refill stage (4-way one-hot bank select).
      rfValidQ < refillValid,
      for (var b = 0; b < 4; b++)
        rfBankOhQ[b] < (refillValid & rfBankSel.eq(Const(b, width: 2))),
      rfSubIdxQ < rfSubSel,
      rfTagQ < rfTag,
      rfDataQ < refillData,

      // Stage 1b outputs
      hitValidQ < isHit,
      hitDataQ < entryData,
      missValidQ < isMiss,
      missAddrQ < s1AddrQ,
      missWeQ < s1WeQ,
      missWDataQ < s1WDataQ,
      missWMaskQ < s1WMaskQ,
    ];

    // Coherent invalidation on write request (from registered s0*) and refill
    // (gated by per-bank rfBankOhQ[b] so fanout stays shallow).
    for (var i = 0; i < words; i++) {
      final b = i ~/ bankWords;
      final slot = i % bankWords;
      final invMatch = (s0ValidQ & s0WeQ & s0Idx.eq(Const(i, width: idxBits)));
      final fillMatch = (rfValidQ & rfBankOhQ[b] & rfSubIdxQ.eq(Const(slot, width: subBits)));
      seq.add(
        If(invMatch, then: [
          validArr[i] < Const(0),
        ]),
      );
      seq.add(
        If(fillMatch, then: [
          validArr[i] < Const(1),
          tagArr[i] < rfTagQ,
          dataArr[i] < rfDataQ,
        ]),
      );
    }

    Sequential(clk, reset: reset, resetValues: {
      s0ValidQ: Const(0),
      s0WeQ: Const(0),
      s0AddrQ: Const(0, width: addrBits),
      s0WDataQ: Const(0, width: 32),
      s0WMaskQ: Const(0, width: 32),
      s1ValidQ: Const(0),
      s1WeQ: Const(0),
      s1AddrQ: Const(0, width: addrBits),
      s1TagQ: Const(0, width: tagBits),
      s1WDataQ: Const(0, width: 32),
      s1WMaskQ: Const(0, width: 32),
      s1BankQ: Const(0, width: 2),
      for (var b = 0; b < 4; b++) bValidQ[b]: Const(0),
      for (var b = 0; b < 4; b++) bTagQ[b]: Const(0, width: tagBits),
      for (var b = 0; b < 4; b++) bDataQ[b]: Const(0, width: 32),
      rfValidQ: Const(0),
      for (var b = 0; b < 4; b++) rfBankOhQ[b]: Const(0),
      rfSubIdxQ: Const(0, width: subBits),
      rfTagQ: Const(0, width: tagBits),
      rfDataQ: Const(0, width: 32),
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
