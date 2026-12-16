// =============================================================================
// File: hdl/particleman/lib/particleman_mii_mac.dart
// Description: ParticleMan's Ethernet MAC (PM-695): MII at 100 Mbit/s, only
//              what the I/O core's firmware uses (616). Frames go a word at a
//              time through a channel-like port on the system's clock; each
//              way they pass through a buffer in block RAM that crosses into
//              the PHY's clocks (TX_CLK, RX_CLK). Documentation/ParticleMan/
//              boards.md, 3.3.
// =============================================================================
//
// A frame, either way, is a header word, then the frame's bytes (from the
// destination address to the end of the payload: no preamble, no FCS) packed
// four to a word, the first in bits 31:24 (network order), after two bytes of
// padding: so the IP header that follows the 14-byte Ethernet header starts a
// word, and its addresses are words.
//
//   To send: the header's bits 15:0 are the frame's length in bytes (at most
//   1514); then ceil((length + 2) / 4) words. The MAC sends the preamble,
//   pads a short frame with zeros to 60 bytes, adds the FCS and waits the
//   inter-frame gap. It starts a frame only once all of it is in the buffer.
//
//   Received: the header's bits 15:0 are the length (without the FCS), bits
//   31:16 the words that follow, ceil((length + 6) / 4): the FCS is still
//   there, in the last four bytes. Only good frames arrive: one with a bad
//   FCS, shorter than 64 bytes, with RX_ER, or that doesn't fit the buffer is
//   dropped. There is no address filter: the firmware takes what it wants.
//
// The port: push a word (pushWait while the transmit buffer is full), pop a
// word (popData is the word at the head; statusWord bit 0 says the receive
// buffer is empty, bit 1 that the transmit buffer is full), as a channel.
//
// The crossings: each buffer has a write pointer and a read pointer, each
// owned by one clock. A pointer seen by the other clock goes through two
// flip-flops in Gray code; since a frame's commit moves the write pointer
// many words at once, what crosses is a copy that steps one word a cycle
// after it (a Gray code may change only one bit at a time).

import 'package:rohd/rohd.dart';

import 'particleman_dual_clock_ram.dart';

/// Ethernet's CRC-32 (reflected, 0xEDB88320), one nibble at a time, the low
/// bit first: each next bit as the XOR of current bits and nibble bits
class _Crc32Nibble {
  /// For bit i of the result: which crc bits (0..31) and data bits (32..35)
  final List<Set<int>> terms;
  _Crc32Nibble._(this.terms);

  factory _Crc32Nibble() {
    var s = [for (var i = 0; i < 32; i++) {i}];
    for (var b = 0; b < 4; b++) {
      final fb = {...s[0]}..toggleAll({32 + b});
      final n = <Set<int>>[];
      for (var i = 0; i < 32; i++) {
        final next = i < 31 ? {...s[i + 1]} : <int>{};
        if ((0xEDB88320 >> i) & 1 == 1) next.toggleAll(fb);
        n.add(next);
      }
      s = n;
    }
    return _Crc32Nibble._(s);
  }

  Logic apply(Logic crc, Logic nibble) => [
        for (var i = 31; i >= 0; i--)
          terms[i].isEmpty
              ? Const(0)
              : terms[i].map((t) => t < 32 ? crc[t] : nibble[t - 32]).reduce((a, b) => a ^ b),
      ].swizzle();
}

extension on Set<int> {
  void toggleAll(Set<int> other) {
    for (final t in other) {
      if (!remove(t)) add(t);
    }
  }
}

/// The software model of the same CRC, over bytes (the tests use it)
int particleManCrc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c ^= b & 0xFF;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) == 1 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

class ParticleManMiiMac extends Module {
  /// Words in each buffer (2 KiB: a whole frame and some)
  static const depth = 512;

  /// The CRC register after a good frame and its FCS
  static const crcResidue = 0xDEBB20E3;

  Logic get popData => output('popData');
  Logic get statusWord => output('statusWord');
  Logic get pushWait => output('pushWait');
  Logic get txEn => output('txEn');
  Logic get txd => output('txd');

  ParticleManMiiMac({
    required Logic clk,
    required Logic reset,
    required Logic pushEn,
    required Logic pushData,
    required Logic popEn,
    required Logic txClk,
    required Logic rxClk,
    required Logic rxDv,
    required Logic rxEr,
    required Logic rxd,
    super.name = 'particleman_mii_mac',
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    pushEn = addInput('pushEn', pushEn);
    pushData = addInput('pushData', pushData, width: 32);
    popEn = addInput('popEn', popEn);
    txClk = addInput('txClk', txClk);
    rxClk = addInput('rxClk', rxClk);
    rxDv = addInput('rxDv', rxDv);
    rxEr = addInput('rxEr', rxEr);
    rxd = addInput('rxd', rxd, width: 4);
    addOutput('popData', width: 32);
    addOutput('statusWord', width: 32);
    addOutput('pushWait');
    addOutput('txEn');
    addOutput('txd', width: 4);

    const a = 9; // address bits
    const p = a + 1; // pointer bits: the address and a lap bit
    Logic c(int v, [int w = p]) => Const(v, width: w);
    Logic gray(Logic x) => x ^ (x >>> 1);
    Logic fromGray(Logic g) {
      final bits = List<Logic>.filled(g.width, Const(0));
      bits[g.width - 1] = g[g.width - 1];
      for (var i = g.width - 2; i >= 0; i--) {
        bits[i] = bits[i + 1] ^ g[i];
      }
      return bits.reversed.toList().swizzle();
    }

    // A pointer seen by another clock: two flip-flops there, then binary
    Logic crossInto(Logic dstClk, Logic dstReset, Logic srcGray, String n) {
      final s1 = Logic(name: '${n}_s1', width: p);
      final s2 = Logic(name: '${n}_s2', width: p);
      Sequential(dstClk, reset: dstReset, [s1 < srcGray, s2 < s1]);
      return fromGray(s2);
    }

    // The published copy of a pointer: one step a cycle after [target]
    Logic publish(Logic srcClk, Logic srcReset, Logic target, String n) {
      final pub = Logic(name: '${n}_pub', width: p);
      final g = Logic(name: '${n}_gray', width: p);
      Sequential(srcClk, reset: srcReset, [
        If(pub.neq(target), then: [pub < pub + 1]),
        g < gray(pub),
      ]);
      return g;
    }

    // The system's reset, taken into each of the PHY's clocks
    Logic resetIn(Logic k, String n) {
      final r1 = Logic(name: '${n}_reset_s1');
      final r2 = Logic(name: '${n}_reset_s2');
      Sequential(k, [r1 < reset, r2 < r1]);
      return r2;
    }

    final txReset = resetIn(txClk, 'tx');
    final rxReset = resetIn(rxClk, 'rx');
    final crc32 = _Crc32Nibble();

    // ======================= Transmit =======================
    // The system's side: the write pointer, the frame being written, the
    // commit
    final txW = Logic(name: 'tx_w', width: p);
    final txLeft = Logic(name: 'tx_left', width: 10);
    final txCommit = Logic(name: 'tx_commit', width: p);
    final txRdAddr = Logic(name: 'tx_rd_addr', width: p); // the PHY side's
    final txRdGray = publish(txClk, txReset, txRdAddr, 'tx_rd');
    final txRdSeen = crossInto(clk, reset, txRdGray, 'tx_rd_seen');
    final txFull = txW.getRange(0, a).eq(txRdSeen.getRange(0, a)) & txW[a].neq(txRdSeen[a]);
    final txWrite = pushEn & ~txFull;
    final txWords = ((pushData.getRange(0, 11).zeroExtend(12) + c(5, 12)) >>> 2).getRange(0, 10);
    Sequential(clk, reset: reset, [
      If(txWrite, then: [
        txW < txW + 1,
        If(txLeft.eq(c(0, 10)), then: [
          txLeft < txWords,
        ], orElse: [
          txLeft < txLeft - 1,
          If(txLeft.eq(c(1, 10)), then: [txCommit < txW + 1]),
        ]),
      ]),
    ]);
    final txCommitGray = publish(clk, reset, txCommit, 'tx_commit');

    // The PHY's side, on TX_CLK
    final txCommitSeen = crossInto(txClk, txReset, txCommitGray, 'tx_commit_seen');
    final txRam = ParticleManDualClockRam(
      wClk: clk,
      wEn: txWrite,
      wAddr: txW.getRange(0, a),
      wData: pushData,
      rClk: txClk,
      rAddr: txRdAddr.getRange(0, a),
      depthWords: depth,
      name: 'tx_buffer',
    );
    final txWord = txRam.rData;
    // States: 0 idle, 1 preamble, 2 data, 3 padding, 4 FCS, 5 gap
    final tState = Logic(name: 'tx_state', width: 3);
    final tCount = Logic(name: 'tx_count', width: 5);
    final tLen = Logic(name: 'tx_len', width: 11);
    final tSent = Logic(name: 'tx_sent', width: 11);
    final tCur = Logic(name: 'tx_cur', width: 32);
    final tPos = Logic(name: 'tx_pos', width: 2);
    final tHi = Logic(name: 'tx_hi');
    final tCrc = Logic(name: 'tx_crc', width: 32);
    final tEn = Logic(name: 'tx_en_q');
    final tD = Logic(name: 'tx_d_q', width: 4);
    Logic isT(int s) => tState.eq(Const(s, width: 3));
    final tByte = mux(tPos.eq(Const(0, width: 2)), tCur.getRange(24, 32),
        mux(tPos.eq(Const(1, width: 2)), tCur.getRange(16, 24),
            mux(tPos.eq(Const(2, width: 2)), tCur.getRange(8, 16), tCur.getRange(0, 8))));
    final tDataNib = mux(tHi, tByte.getRange(4, 8), tByte.getRange(0, 4));
    final tPadNib = Const(0, width: 4);
    final tFcs = ~tCrc;
    Logic fcsNib = tFcs.getRange(28, 32);
    for (var k = 6; k >= 0; k--) {
      fcsNib = mux(tCount.eq(Const(k, width: 5)), tFcs.getRange(4 * k, 4 * k + 4), fcsNib);
    }
    final tLast = tHi & (tSent + 1).eq(tLen);
    final tPadLast = tHi & (tSent + 1).eq(Const(60, width: 11));
    final tSending = txRdAddr.neq(txCommitSeen);
    Sequential(txClk, reset: txReset, [
      If(isT(0), then: [
        tEn < Const(0),
        tCrc < Const(0xFFFFFFFF, width: 32),
        If(tSending, then: [
          tLen < txWord.getRange(0, 11),
          txRdAddr < txRdAddr + 1,
          tCount < Const(0, width: 5),
          tState < Const(1, width: 3),
        ]),
      ]),
      If(isT(1), then: [
        tEn < Const(1),
        tD < mux<Logic>(tCount.eq(Const(15, width: 5)), Const(0xD, width: 4), Const(5, width: 4)),
        tCount < tCount + 1,
        If(tCount.eq(Const(15, width: 5)), then: [
          tCur < txWord,
          txRdAddr < txRdAddr + 1,
          tPos < Const(2, width: 2),
          tHi < Const(0),
          tSent < Const(0, width: 11),
          tState < Const(2, width: 3),
        ]),
      ]),
      If(isT(2), then: [
        tEn < Const(1),
        tD < tDataNib,
        tCrc < crc32.apply(tCrc, tDataNib),
        tHi < ~tHi,
        If(tHi, then: [
          tSent < tSent + 1,
          tPos < tPos + 1,
          If(tLast, then: [
            tCount < Const(0, width: 5),
            tState < mux<Logic>((tSent + 1).lt(Const(60, width: 11)), Const(3, width: 3), Const(4, width: 3)),
          ], orElse: [
            If(tPos.eq(Const(3, width: 2)), then: [
              tCur < txWord,
              txRdAddr < txRdAddr + 1,
            ]),
          ]),
        ]),
      ]),
      If(isT(3), then: [
        tEn < Const(1),
        tD < tPadNib,
        tCrc < crc32.apply(tCrc, tPadNib),
        tHi < ~tHi,
        If(tHi, then: [
          tSent < tSent + 1,
          If(tPadLast, then: [
            tCount < Const(0, width: 5),
            tState < Const(4, width: 3),
          ]),
        ]),
      ]),
      If(isT(4), then: [
        tEn < Const(1),
        tD < fcsNib,
        tCount < tCount + 1,
        If(tCount.eq(Const(7, width: 5)), then: [
          tCount < Const(0, width: 5),
          tState < Const(5, width: 3),
        ]),
      ]),
      If(isT(5), then: [
        tEn < Const(0),
        tCount < tCount + 1,
        If(tCount.eq(Const(23, width: 5)), then: [tState < Const(0, width: 3)]),
      ]),
    ]);
    txEn <= tEn;
    txd <= tD;

    // ======================= Receive =======================
    // The PHY's side, on RX_CLK
    final rDv = Logic(name: 'rx_dv_q');
    final rEr = Logic(name: 'rx_er_q');
    final rD = Logic(name: 'rx_d_q', width: 4);
    Sequential(rxClk, [rDv < rxDv, rEr < rxEr, rD < rxd]);
    final rxR = Logic(name: 'rx_r', width: p); // the system side's
    final rxRGray = publish(clk, reset, rxR, 'rx_r');
    final rxRSeen = crossInto(rxClk, rxReset, rxRGray, 'rx_r_seen');
    final rState = Logic(name: 'rx_state', width: 3); // 0 idle, 1 preamble, 2 data, 3 last word, 4 commit
    final rTmp = Logic(name: 'rx_tmp', width: p);
    final rCommit = Logic(name: 'rx_commit', width: p);
    final rHdr = Logic(name: 'rx_hdr', width: p);
    final rWord = Logic(name: 'rx_word', width: 32);
    final rPos = Logic(name: 'rx_pos', width: 2);
    final rHi = Logic(name: 'rx_hi');
    final rLow = Logic(name: 'rx_low', width: 4);
    final rBytes = Logic(name: 'rx_bytes', width: 12);
    final rCrc = Logic(name: 'rx_crc', width: 32);
    final rOvf = Logic(name: 'rx_ovf');
    final rErr = Logic(name: 'rx_err');
    Logic isR(int s) => rState.eq(Const(s, width: 3));
    final rRoom = ~(rTmp - rxRSeen)[a];
    final rByte = [rD, rLow].swizzle();
    final rWordWith = mux(rPos.eq(Const(0, width: 2)), [rByte, rWord.getRange(0, 24)].swizzle(),
        mux(rPos.eq(Const(1, width: 2)), [rWord.getRange(24, 32), rByte, rWord.getRange(0, 16)].swizzle(),
            mux(rPos.eq(Const(2, width: 2)), [rWord.getRange(16, 32), rByte, rWord.getRange(0, 8)].swizzle(),
                [rWord.getRange(8, 32), rByte].swizzle())));
    // The RAM's write port: data words, the last partial word, the header
    final rWEn = Logic(name: 'rx_wen');
    final rWAddr = Logic(name: 'rx_waddr', width: p);
    final rWData = Logic(name: 'rx_wdata', width: 32);
    final rLen = (rBytes - Const(4, width: 12)).zeroExtend(16);
    final rWordsWritten = (rTmp - rHdr - 1).zeroExtend(16);
    final rGood = ~rOvf & ~rErr & rBytes.gte(Const(64, width: 12)) & rCrc.eq(Const(crcResidue, width: 32));
    final rDataWrite = isR(2) & rDv & rHi & rPos.eq(Const(3, width: 2)) & rRoom;
    final rTailWrite = isR(3) & rPos.neq(Const(0, width: 2)) & rRoom;
    final rHdrWrite = isR(4) & rGood;
    rWEn <= rDataWrite | rTailWrite | rHdrWrite;
    rWAddr <= mux(rHdrWrite, rHdr, rTmp);
    rWData <= mux(rHdrWrite, [rWordsWritten, rLen].swizzle(), mux(rDataWrite, rWordWith, rWord));
    Sequential(rxClk, reset: rxReset, [
      If(isR(0), then: [
        If(rDv & rD.eq(Const(5, width: 4)), then: [rState < Const(1, width: 3)]),
      ]),
      If(isR(1), then: [
        If(~rDv, then: [
          rState < Const(0, width: 3),
        ], orElse: [
          If(rD.eq(Const(0xD, width: 4)), then: [
            rHdr < rCommit,
            rTmp < rCommit + 1,
            rWord < Const(0, width: 32),
            rPos < Const(2, width: 2),
            rHi < Const(0),
            rBytes < Const(0, width: 12),
            rCrc < Const(0xFFFFFFFF, width: 32),
            rOvf < Const(0),
            rErr < Const(0),
            rState < Const(2, width: 3),
          ], orElse: [
            If(rD.neq(Const(5, width: 4)), then: [rState < Const(0, width: 3)]),
          ]),
        ]),
      ]),
      If(isR(2), then: [
        If(rDv, then: [
          rCrc < crc32.apply(rCrc, rD),
          rHi < ~rHi,
          If(rEr, then: [rErr < Const(1)]),
          If(~rHi, then: [
            rLow < rD,
          ], orElse: [
            If(rBytes.lt(Const(4000, width: 12)), then: [rBytes < rBytes + 1]),
            rPos < rPos + 1,
            If(rPos.eq(Const(3, width: 2)), then: [
              rWord < Const(0, width: 32),
              If(rRoom, then: [rTmp < rTmp + 1], orElse: [rOvf < Const(1)]),
            ], orElse: [
              rWord < rWordWith,
            ]),
          ]),
        ], orElse: [
          rState < Const(3, width: 3),
        ]),
      ]),
      If(isR(3), then: [
        If(rPos.neq(Const(0, width: 2)), then: [
          If(rRoom, then: [rTmp < rTmp + 1], orElse: [rOvf < Const(1)]),
        ]),
        rState < Const(4, width: 3),
      ]),
      If(isR(4), then: [
        If(rGood, then: [rCommit < rTmp]),
        rState < Const(0, width: 3),
      ]),
    ]);
    final rCommitGray = publish(rxClk, rxReset, rCommit, 'rx_commit');

    // The system's side: the head word, read ahead
    final rxCommitSeen = crossInto(clk, reset, rCommitGray, 'rx_commit_seen');
    final rxEmpty = rxR.eq(rxCommitSeen);
    final rxPop = popEn & ~rxEmpty;
    final rxNext = mux(rxPop, rxR + 1, rxR);
    final rxRam = ParticleManDualClockRam(
      wClk: rxClk,
      wEn: rWEn,
      wAddr: rWAddr.getRange(0, a),
      wData: rWData,
      rClk: clk,
      rAddr: rxNext.getRange(0, a),
      depthWords: depth,
      name: 'rx_buffer',
    );
    Sequential(clk, reset: reset, [If(rxPop, then: [rxR < rxR + 1])]);

    popData <= rxRam.rData;
    pushWait <= txFull;
    statusWord <= [Const(0, width: 30), txFull, rxEmpty].swizzle();
  }
}
