// =============================================================================
// File: hdl/particle/lib/ghz/multicycle_sram.dart
// Architecture: Particle 32-bit RISC
// Description: Decoupled multi-cycle SRAM wrapper (sramDiv = 2, 3, 4) with a
//              coherent flop L0 instruction buffer (road_to_ghz.md row 43,
//              adapted from MicroRISC4's multicycle_sram.dart).
// =============================================================================
//
// Breaks the 130 nm (~447 MHz) and 7 nm SRAM clock-to-output wall:
//   - ParticleSramDivClock generates a glitch-free synchronous divided clock
//     (sram_clk_q = clk / sramDiv) from a single FF so constraint.sdc attaches
//     create_generated_clock directly to its /Q pin (no set_dont_touch).
//   - ParticleMulticycleSram isolates all SRAM pins behind pure core-clock
//     flip-flops: request registers drive the macro, and macro rd_out lands
//     directly in a core-clock capture FF with sramDiv full cycles of margin.
//   - When enableL0 is true (instruction memory), a direct-mapped 16-word
//     coherent flop L0 buffer serves loop hits at full core_clk speed and
//     invalidates any matching line immediately on a write.

import 'package:rohd/rohd.dart';

/// Glitch-free synchronous clock divider producing `sram_clk_q = clk / div`.
///
/// Supports `div` in `{2, 3, 4}`. Emits:
/// - `sramClk`: the divided clock FF output (`sram_clk_q`).
/// - `sramCapture`: high on the single core cycle whose rising edge causes
///   `sram_clk_q` to rise (0 -> 1), i.e., when the SRAM macro samples inputs.
class ParticleSramDivClock extends Module {
  Logic get sramClk => output('sram_clk');
  Logic get sramCapture => output('sram_capture');

  final int div;

  ParticleSramDivClock({
    required Logic clk,
    required Logic reset,
    required this.div,
    super.name = 'sram_div_clk',
  }) : super(definitionName: 'ParticleSramDivClock_d$div') {
    if (div < 2 || div > 4) {
      throw ArgumentError('sramDiv must be 2, 3, or 4 (got $div)');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final sramClkQ = Logic(name: 'sram_clk_q');
    final capture = Logic(name: 'sram_capture_int');

    if (div == 2) {
      Sequential(clk, reset: reset, resetValues: {
        sramClkQ: Const(0),
      }, [
        sramClkQ < ~sramClkQ,
      ]);
      // Rises on the next edge when currently 0.
      capture <= ~sramClkQ;
    } else if (div == 3) {
      // Phase sequence: 0 -> 1 -> 2 -> 0
      // sram_clk_q:     0    1    0    0  (rises on edge 0 -> 1)
      final cnt = Logic(name: 'div_cnt', width: 2);
      Sequential(clk, reset: reset, resetValues: {
        cnt: Const(0, width: 2),
        sramClkQ: Const(0),
      }, [
        If(cnt.eq(Const(2, width: 2)), then: [
          cnt < Const(0, width: 2),
          sramClkQ < Const(0),
        ], orElse: [
          cnt < cnt + Const(1, width: 2),
          sramClkQ < cnt.eq(Const(0, width: 2)),
        ]),
      ]);
      capture <= cnt.eq(Const(0, width: 2));
    } else {
      // div == 4: 0 -> 1 -> 2 -> 3 -> 0
      // sram_clk_q: 0    0    1    1    0  (rises on edge 1 -> 2)
      final cnt = Logic(name: 'div_cnt', width: 2);
      Sequential(clk, reset: reset, resetValues: {
        cnt: Const(0, width: 2),
        sramClkQ: Const(0),
      }, [
        cnt < cnt + Const(1, width: 2),
        sramClkQ < (cnt.eq(Const(1, width: 2)) | cnt.eq(Const(2, width: 2))),
      ]);
      capture <= cnt.eq(Const(1, width: 2));
    }

    addOutput('sram_clk') <= sramClkQ;
    addOutput('sram_capture') <= capture;
  }
}

/// Decoupled multi-cycle SRAM wrapper with optional coherent flop L0 buffer.
///
/// Core-side protocol (synchronous to `clk`):
/// - Drive `ce`, `we`, `addr`, `wData`, `wMask`.
/// - `stall` is high while an SRAM miss/write is in flight (pure FF Q output;
///   no combinational loop back through `addr`).
/// - On a read that hits L0 (when `enableL0` is true), `stall` stays low and
///   `rData` returns the cached word on the next rising edge (same timing as
///   a 1-cycle synchronous SRAM).
/// - On a miss or write, `busy` goes high for the duration of the `sram_clk`
///   transfer; when `done` pulses (and `stall` drops), `rData` holds the word
///   captured from `macroRData`.
class ParticleMulticycleSram extends Module {
  Logic get sramCe => output('sram_ce');
  Logic get sramWe => output('sram_we');
  Logic get sramAddr => output('sram_addr');
  Logic get sramWData => output('sram_wdata');
  Logic get sramWMask => output('sram_wmask');

  Logic get rData => output('r_data');
  Logic get stall => output('stall');
  Logic get done => output('done');
  Logic get l0Hit => output('l0_hit');

  final int addrBits;
  final int div;
  final bool enableL0;
  final int l0Words;

  ParticleMulticycleSram({
    required Logic clk,
    required Logic reset,
    required Logic sramCapture,
    required Logic ce,
    required Logic we,
    required Logic addr,
    required Logic wData,
    required Logic wMask,
    required Logic macroRData,
    required this.addrBits,
    required this.div,
    this.enableL0 = false,
    this.l0Words = 16,
    super.name = 'mc_sram',
  }) : super(
            definitionName:
                'ParticleMulticycleSram_a${addrBits}_d${div}${enableL0 ? '_l0_$l0Words' : ''}') {
    if (enableL0 && (l0Words < 2 || (l0Words & (l0Words - 1)) != 0)) {
      throw ArgumentError('l0Words must be a power of two >= 2 (got $l0Words)');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    sramCapture = addInput('sram_capture', sramCapture);
    ce = addInput('ce', ce);
    we = addInput('we', we);
    addr = addInput('addr', addr, width: addrBits);
    wData = addInput('w_data', wData, width: 32);
    wMask = addInput('w_mask', wMask, width: 32);
    macroRData = addInput('macro_r_data', macroRData, width: 32);

    // Request registers driving the SRAM macro pins directly (pure FFs).
    final reqCeQ = Logic(name: 'reqCeQ');
    final reqWeQ = Logic(name: 'reqWeQ');
    final reqAddrQ = Logic(name: 'reqAddrQ', width: addrBits);
    final reqWdQ = Logic(name: 'reqWdQ', width: 32);
    final reqWMaskQ = Logic(name: 'reqWMaskQ', width: 32);

    // FSM states:
    //   0 = IDLE
    //   1 = WAIT_CAPTURE (request latched; waiting for sramCapture edge)
    //   2 = WAIT_DATA    (macro captured request; waiting `div` core cycles)
    final stateQ = Logic(name: 'stateQ', width: 2);
    final waitCntQ = Logic(name: 'waitCntQ', width: 3);
    final rdRegQ = Logic(name: 'rdRegQ', width: 32);
    final doneQ = Logic(name: 'doneQ');

    // Optional direct-mapped coherent flop L0 buffer.
    final idxBits = (l0Words - 1).bitLength;
    final tagBits = (addrBits - idxBits).clamp(1, 32);
    final l0Valid = enableL0
        ? [for (var i = 0; i < l0Words; i++) Logic(name: 'l0Valid$i')]
        : <Logic>[];
    final l0Tag = enableL0
        ? [for (var i = 0; i < l0Words; i++) Logic(name: 'l0Tag$i', width: tagBits)]
        : <Logic>[];
    final l0Data = enableL0
        ? [for (var i = 0; i < l0Words; i++) Logic(name: 'l0Data$i', width: 32)]
        : <Logic>[];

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

    Logic hitNow = Const(0);
    Logic hitWord = Const(0, width: 32);
    final inIdx = addr.getRange(0, idxBits);
    final inTag = addrBits > idxBits
        ? addr.getRange(idxBits, addrBits)
        : Const(0, width: 1);
    final reqIdx = reqAddrQ.getRange(0, idxBits);
    final reqTag = addrBits > idxBits
        ? reqAddrQ.getRange(idxBits, addrBits)
        : Const(0, width: 1);
    if (enableL0) {
      final v = pickList(l0Valid, inIdx);
      final t = pickList(l0Tag, inIdx);
      hitWord = pickList(l0Data, inIdx);
      hitNow = (ce & ~we & stateQ.eq(Const(0, width: 2)) & v & t.eq(inTag))
          .named('l0HitNow');
    }

    // Start a macro transaction on IDLE when accessing and not hitting L0.
    final startMiss =
        (stateQ.eq(Const(0, width: 2)) & ce & ~hitNow).named('startMiss');
    final captureNow =
        (stateQ.eq(Const(1, width: 2)) & sramCapture).named('captureNow');
    // After the rising sram_clk edge that sampled inputs, wait `div - 1`
    // core cycles before sampling macro_r_data (so the macro has `div` full
    // core periods from its own rising edge to rdRegQ's D pin).
    final dataReady = (stateQ.eq(Const(2, width: 2)) &
            waitCntQ.eq(Const(div - 1, width: 3)))
        .named('dataReady');

    final seqBody = <Conditional>[
      doneQ < Const(0),
      Case(stateQ, [
        CaseItem(Const(0, width: 2), [
          // Always capture request payload in IDLE so reqAddrQ/reqWdQ/reqWMaskQ/
          // reqWeQ have no combinational dependency on ce/hitNow/startMiss.
          reqWeQ < we,
          reqAddrQ < addr,
          reqWdQ < wData,
          reqWMaskQ < wMask,
          If(hitNow, then: [
            rdRegQ < hitWord,
            doneQ < Const(1),
          ], orElse: [
            If(startMiss, then: [
              reqCeQ < Const(1),
              stateQ < Const(1, width: 2),
            ]),
          ]),
        ]),
        CaseItem(Const(1, width: 2), [
          If(captureNow, then: [
            // Keep reqCeQ high across the rising sram_clk edge so the macro
            // samples the request with full hold margin; clear in WAIT_DATA.
            waitCntQ < Const(0, width: 3),
            stateQ < Const(2, width: 2),
          ]),
        ]),
        CaseItem(Const(2, width: 2), [
          If(waitCntQ.eq(Const(0, width: 3)), then: [
            reqCeQ < Const(0),
          ]),
          If(reqWeQ, then: [
            reqCeQ < Const(0),
            stateQ < Const(0, width: 2),
            doneQ < Const(1),
          ], orElse: [
            If(dataReady, then: [
              reqCeQ < Const(0),
              rdRegQ < macroRData,
              stateQ < Const(0, width: 2),
              doneQ < Const(1),
            ], orElse: [
              waitCntQ < waitCntQ + Const(1, width: 3),
            ]),
          ]),
        ]),
      ]),
    ];

    if (enableL0) {
      // Immediate invalidation on any write request (100% coherent), and
      // refill on read completion.
      for (var i = 0; i < l0Words; i++) {
        final matchIn = inIdx.eq(Const(i, width: idxBits));
        final matchReq = reqIdx.eq(Const(i, width: idxBits));
        // startMiss (IDLE) and dataReady (WAIT_DATA) are mutually exclusive by
        // stateQ; keeping them in separate If blocks cuts ce/startMiss off
        // l0Tag[i] and l0Data[i].
        seqBody.add(
          If(startMiss & we & matchIn, then: [
            l0Valid[i] < Const(0),
          ]),
        );
        seqBody.add(
          If(dataReady & ~reqWeQ & matchReq, then: [
            l0Valid[i] < Const(1),
            l0Tag[i] < reqTag,
            l0Data[i] < macroRData,
          ]),
        );
      }
    }

    Sequential(clk, reset: reset, resetValues: {
      reqCeQ: Const(0),
      reqWeQ: Const(0),
      reqAddrQ: Const(0, width: addrBits),
      reqWdQ: Const(0, width: 32),
      reqWMaskQ: Const(0, width: 32),
      stateQ: Const(0, width: 2),
      waitCntQ: Const(0, width: 3),
      rdRegQ: Const(0, width: 32),
      doneQ: Const(0),
      if (enableL0)
        for (var i = 0; i < l0Words; i++) l0Valid[i]: Const(0),
    }, seqBody);

    // Pure FF stall: high whenever a macro transaction is in flight.
    addOutput('sram_ce') <= reqCeQ;
    addOutput('sram_we') <= reqWeQ;
    addOutput('sram_addr', width: addrBits) <= reqAddrQ;
    addOutput('sram_wdata', width: 32) <= reqWdQ;
    addOutput('sram_wmask', width: 32) <= reqWMaskQ;
    addOutput('r_data', width: 32) <= rdRegQ;
    addOutput('stall') <= ~stateQ.eq(Const(0, width: 2));
    addOutput('done') <= doneQ;
    addOutput('l0_hit') <= hitNow;
  }
}
