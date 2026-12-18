// =============================================================================
// File: hdl/particleman/lib/particleman_caches.dart
// Description: A core's instruction and data caches, in front of its private
//              slice of DRAM (phase 10, step 3; PM-617, PM-709).
// =============================================================================
//
// The core sees memory as it sees block RAM (ParticleBlockRamTdp with wideA):
// port A gives the halfword at memPortAAddr and the one after it, port B
// reads and writes words; an address taken at a clock edge is answered in the
// next cycle. When a cache can't answer, it raises memWait (the core's
// CpuConfig.enableMemWait), which holds the core until it can: it answers the
// access the core made at the last clock edge where memWait was low.
//
// Both caches are direct-mapped: [cacheBytes] each (4 KiB), 16-byte lines,
// the data in block RAM, the tags (with a valid bit) in LUT RAM, so a hit is
// known in the cycle the address is presented.
//
// * Fetch: a hit when the line is there, and, for the last halfword of a line
//   (whose next halfword is in the next line), the next line too. Lines are
//   indexed by line number, so the next line's slot follows: the block RAM's
//   wide read gives the right halfword when that line is there.
// * Loads: a hit when the word's line is there. A miss fills the line.
// * Stores write through: each goes to DRAM (through a queue of four), and
//   into the data cache when its line is there; a store doesn't fill a line.
//   A store also drops the line from the instruction cache if it is there,
//   so code written by the core (a program loaded by the stub) is fetched
//   from DRAM. TAS on a line that isn't there fills it first, then writes.
// * Addresses 0xF0000000 and up are I/O, not memory: neither cache nor DRAM
//   (the design takes those stores, as before).
// * Each core's addresses are its slice: DRAM address = [sliceBase] + (core
//   address mod [sliceBytes]). An MMU would take the place of that sum; the
//   caches use DRAM addresses.
// * At reset every line is dropped (256 cycles per cache, with memWait high):
//   a worker reset copies the boot image into DRAM again.
//
// The memory side: a command (memCmdValid/memCmdReady): a write of one word
// (memCmdWrite, memCmdAddr, memCmdData, memCmdMask) or a read of a line
// (memCmdAddr, 16-byte aligned), answered by four words, in order, on
// memRValid/memRData. A line is read only when the store queue is empty, so
// it has every store made before it.
//
// While the core is held, each cache keeps the data of the access it made
// (the block RAM reads every cycle, and could otherwise show a store made
// since, as TAS would) until the core goes on.

import 'package:particle_rohd/block_ram_tdp.dart';
import 'package:particle_rohd/lut_ram.dart';
import 'package:rohd/rohd.dart';

class ParticleManCaches extends Module {
  // The core's side
  Logic get aAddr => input('aAddr');
  Logic get aData => output('aData');
  Logic get aDataNext => output('aDataNext');
  Logic get bAddr => input('bAddr');
  Logic get bWData => input('bWData');
  Logic get bBEn => input('bBEn');
  Logic get bWEn => input('bWEn');
  Logic get bREn => input('bREn');
  Logic get bData => output('bData');
  Logic get memWait => output('memWait');

  // The memory's side
  Logic get memCmdValid => output('memCmdValid');
  Logic get memCmdReady => input('memCmdReady');
  Logic get memCmdWrite => output('memCmdWrite');
  Logic get memCmdAddr => output('memCmdAddr');
  Logic get memCmdData => output('memCmdData');
  Logic get memCmdMask => output('memCmdMask');
  Logic get memRValid => input('memRValid');
  Logic get memRData => input('memRData');

  final int cacheBytes;
  final int sliceBase;
  final int sliceBytes;

  ParticleManCaches({
    required Logic clk,
    required Logic reset,
    required Logic aAddr,
    required Logic bAddr,
    required Logic bWData,
    required Logic bBEn,
    required Logic bWEn,
    required Logic bREn,
    required Logic memCmdReady,
    required Logic memRValid,
    required Logic memRData,
    this.cacheBytes = 4096,
    this.sliceBase = 0,
    this.sliceBytes = 8 * 1024 * 1024,
    super.name = 'particleman_caches',
  }) {
    if (cacheBytes & (cacheBytes - 1) != 0 || cacheBytes < 64) {
      throw ArgumentError('cacheBytes must be a power of two, 64 or more');
    }
    if (sliceBytes & (sliceBytes - 1) != 0 || sliceBytes <= cacheBytes) {
      throw ArgumentError('sliceBytes must be a power of two, more than cacheBytes');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    aAddr = addInput('aAddr', aAddr, width: 32);
    bAddr = addInput('bAddr', bAddr, width: 32);
    bWData = addInput('bWData', bWData, width: 32);
    bBEn = addInput('bBEn', bBEn, width: 4);
    bWEn = addInput('bWEn', bWEn);
    bREn = addInput('bREn', bREn);
    memCmdReady = addInput('memCmdReady', memCmdReady);
    memRValid = addInput('memRValid', memRValid);
    memRData = addInput('memRData', memRData, width: 32);
    addOutput('aData', width: 16);
    addOutput('aDataNext', width: 16);
    addOutput('bData', width: 32);
    addOutput('memWait');
    addOutput('memCmdValid');
    addOutput('memCmdWrite');
    addOutput('memCmdAddr', width: 32);
    addOutput('memCmdData', width: 32);
    addOutput('memCmdMask', width: 4);
    _build(clk, reset);
  }

  void _build(Logic clk, Logic reset) {
    final lines = cacheBytes ~/ 16;
    final idxBits = (lines - 1).bitLength; // 8 for 4 KiB
    final sliceBits = (sliceBytes - 1).bitLength; // 23 for 8 MB
    final tagBits = sliceBits - 4 - idxBits;
    final wordBits = (cacheBytes ~/ 4 - 1).bitLength; // 10
    Logic c(int v, int w) => Const(v, width: w);

    // The FSM: idle; clearing the tags; a fill (waiting for the store queue,
    // asking, taking the four words); checking again; reading the access
    // again; done (its data in the block RAM's output)
    const sIdle = 0, sClear = 1, sWaitQ = 2, sAsk = 3, sTake = 4, sCheck = 5, sReplay = 6, sDone = 7;
    final state = Logic(name: 'state', width: 3);
    final busy = ~state.eq(c(sIdle, 3));
    final clearIdx = Logic(name: 'clearIdx', width: idxBits);
    final fillD = Logic(name: 'fillD'); // the fill is the data cache's
    final fillLine = Logic(name: 'fillLine', width: sliceBits - 4); // line number in the slice
    final beat = Logic(name: 'beat', width: 2);

    // The store queue (write-through): four entries
    const qDepth = 4;
    final qAddr = [for (var i = 0; i < qDepth; i++) Logic(name: 'qAddr$i', width: 32)];
    final qData = [for (var i = 0; i < qDepth; i++) Logic(name: 'qData$i', width: 32)];
    final qMask = [for (var i = 0; i < qDepth; i++) Logic(name: 'qMask$i', width: 4)];
    final qHead = Logic(name: 'qHead', width: 2);
    final qTail = Logic(name: 'qTail', width: 2);
    final qCount = Logic(name: 'qCount', width: 3);
    final qEmpty = qCount.eq(c(0, 3));

    // Held: the core waits this cycle; heldBefore: it waited last cycle
    final heldBefore = Logic(name: 'heldBefore');
    final wait = busy | qCount.gte(c(qDepth - 1, 3));
    memWait <= wait;
    final adv = ~wait; // the core takes this cycle's accesses at the next edge

    // The accesses the core made at the last edge it went on at
    final kAAddr = Logic(name: 'kAAddr', width: 32);
    final kBAddr = Logic(name: 'kBAddr', width: 32);
    final kBREn = Logic(name: 'kBREn');
    final kTas = Logic(name: 'kTas'); // a TAS whose line wasn't there: its write waits
    final kBWData = Logic(name: 'kBWData', width: 32);
    final kBBEn = Logic(name: 'kBBEn', width: 4);

    // The addresses the caches look at: the core's while it goes on, the kept
    // ones while it is held
    final aA = mux(wait, kAAddr, aAddr);
    final bA = mux(wait, kBAddr, bAddr);
    Logic io(Logic a) => a.slice(31, 28).eq(c(0xF, 4));
    Logic inSlice(Logic a) => a.slice(sliceBits - 1, 0);
    Logic lineOf(Logic a) => inSlice(a).slice(sliceBits - 1, 4);
    Logic idxOfLine(Logic l) => l.slice(idxBits - 1, 0);
    Logic tagOfLine(Logic l) => l.slice(sliceBits - 5, idxBits);
    Logic entry(Logic l) => [c(1, 1), tagOfLine(l)].swizzle(); // valid, tag
    // The DRAM address of [a], an address in the slice
    Logic dramOf(Logic a) => c(sliceBase, 32) + a.zeroExtend(32);

    // --- Tags (LUT RAM: read in the cycle, written at the edge) ---
    final tagW = 1 + tagBits;
    final iTagWAddr = Logic(name: 'iTagWAddr', width: idxBits);
    final iTagWData = Logic(name: 'iTagWData', width: tagW);
    final iTagWEn = Logic(name: 'iTagWEn');
    final dTagWAddr = Logic(name: 'dTagWAddr', width: idxBits);
    final dTagWData = Logic(name: 'dTagWData', width: tagW);
    final dTagWEn = Logic(name: 'dTagWEn');
    final aLine = lineOf(aA);
    final aLineNext = (aLine + c(1, sliceBits - 4)).named('aLineNext');
    final iTags = ParticleLutRam(
        clk: clk, wAddr: iTagWAddr, wData: iTagWData, wEn: iTagWEn,
        rAddrA: idxOfLine(aLine), rAddrB: idxOfLine(aLineNext),
        depth: lines, width: tagW, name: 'iTags');
    // A copy for the stores, which drop lines from the instruction cache.
    // iSnoop and dTags use one read port; the other reads the same address,
    // as XST keeps a memory read at a constant address in registers, not
    // in LUT RAM (phase 10, step 3: make particleman-cache-synth)
    final bIdx = idxOfLine(lineOf(bA)).named('bIdx');
    final iSnoop = ParticleLutRam(
        clk: clk, wAddr: iTagWAddr, wData: iTagWData, wEn: iTagWEn,
        rAddrA: bIdx, rAddrB: bIdx,
        depth: lines, width: tagW, name: 'iSnoop');
    final dTags = ParticleLutRam(
        clk: clk, wAddr: dTagWAddr, wData: dTagWData, wEn: dTagWEn,
        rAddrA: bIdx, rAddrB: bIdx,
        depth: lines, width: tagW, name: 'dTags');

    final lastHalf = aA.slice(3, 1).eq(c(7, 3));
    final iHitLine = iTags.rDataA.eq(entry(aLine));
    final iHitNext = iTags.rDataB.eq(entry(aLineNext));
    final iHit = (iHitLine & (~lastHalf | iHitNext)).named('iHit');
    final dHit = (io(bA) | dTags.rDataA.eq(entry(lineOf(bA)))).named('dHit');
    final iSnoopHit = iSnoop.rDataA.eq(entry(lineOf(bA)));

    // This cycle's store (taken at the next edge), and a TAS waiting for its
    // line (written when the line is in, in the cycle sDone)
    final storeNow = adv & bWEn & ~io(bAddr) & ~(bREn & ~dHit);
    final tasNow = state.eq(c(sDone, 3)) & kTas;
    final storeAny = storeNow | tasNow;
    final stAddr = mux(tasNow, kBAddr, bAddr);
    final stData = mux(tasNow, kBWData, bWData);
    final stMask = mux(tasNow, kBBEn, bBEn);

    // --- Data (block RAM) ---
    final fillWord = [idxOfLine(fillLine), beat].swizzle(); // the word filled
    final taking = state.eq(c(sTake, 3)) & memRValid;
    Logic bank0(Logic a) => mux(a[1], (a.slice(wordBits + 1, 2) + c(1, wordBits)), a.slice(wordBits + 1, 2));
    final iRam = ParticleBlockRamTdp(
      clk: clk,
      addrA: aA.slice(wordBits + 1, 1),
      addrA0: bank0(aA),
      addrB: fillWord,
      wDataB: memRData,
      bEnB: c(0xF, 4),
      wEnB: taking & ~fillD,
      rEnB: c(0, 1),
      depthWords: cacheBytes ~/ 4,
      wideA: true,
      name: 'iRam',
    );
    final dRam = ParticleBlockRamTdp(
      clk: clk,
      addrA: c(0, wordBits + 1),
      addrB: mux(taking, fillWord, mux(tasNow, kBAddr, bA).slice(wordBits + 1, 2)),
      wDataB: mux(taking, memRData, stData),
      bEnB: mux(taking, c(0xF, 4), stMask),
      wEnB: (taking & fillD) | (storeAny & mux(tasNow, c(1, 1), dHit)),
      rEnB: c(1, 1),
      depthWords: cacheBytes ~/ 4,
      name: 'dRam',
    );

    // What the core is given: the block RAM's data, or while it was held the
    // data kept from its access
    final kA = Logic(name: 'kA', width: 16);
    final kANext = Logic(name: 'kANext', width: 16);
    final kB = Logic(name: 'kB', width: 32);
    aData <= mux(heldBefore, kA, iRam.rDataA);
    aDataNext <= mux(heldBefore, kANext, iRam.rDataANext);
    bData <= mux(heldBefore, kB, dRam.rDataB);

    // --- The memory side ---
    final asking = state.eq(c(sAsk, 3));
    // Entry [i] of [xs]
    Logic pick(List<Logic> xs, Logic i) {
      var r = xs[0];
      for (var k = 1; k < xs.length; k++) {
        r = mux(i.eq(c(k, i.width)), xs[k], r);
      }
      return r;
    }

    final qHeadAddr = pick(qAddr, qHead);
    final qHeadData = pick(qData, qHead);
    final qHeadMask = pick(qMask, qHead);
    final writing = ~qEmpty; // the queue goes first; a fill waits for it
    memCmdValid <= writing | asking;
    memCmdWrite <= writing;
    memCmdAddr <= mux(writing, qHeadAddr, dramOf([fillLine, c(0, 4)].swizzle()));
    memCmdData <= qHeadData;
    memCmdMask <= qHeadMask;
    final popQ = writing & memCmdReady;

    // --- Tag writes: the clear, a fill's last word, a store dropping a line ---
    final fillDone = taking & beat.eq(c(3, 2));
    final clearing = state.eq(c(sClear, 3));
    final drop = storeAny & iSnoopHit;
    iTagWEn <= clearing | (fillDone & ~fillD) | drop;
    iTagWAddr <= mux(clearing, clearIdx, mux(fillDone, idxOfLine(fillLine), idxOfLine(lineOf(stAddr))));
    iTagWData <= mux(fillDone & ~fillD, entry(fillLine), c(0, tagW));
    dTagWEn <= clearing | (fillDone & fillD);
    dTagWAddr <= mux(clearing, clearIdx, idxOfLine(fillLine));
    dTagWData <= mux(clearing, c(0, tagW), entry(fillLine));

    // A miss at this cycle's check: which line to fill
    final iMissLine = mux(iHitLine, aLineNext, aLine);
    final dMiss = kBREn & ~dHit;

    final pushQ = storeAny;
    Sequential(clk, reset: reset, resetValues: {
      state: c(sClear, 3),
      clearIdx: c(0, idxBits),
      fillD: c(0, 1),
      fillLine: c(0, sliceBits - 4),
      beat: c(0, 2),
      qHead: c(0, 2),
      qTail: c(0, 2),
      qCount: c(0, 3),
      heldBefore: c(0, 1),
      kAAddr: c(0, 32),
      kBAddr: c(0, 32),
      kBREn: c(0, 1),
      kTas: c(0, 1),
      kBWData: c(0, 32),
      kBBEn: c(0, 4),
      kA: c(0, 16),
      kANext: c(0, 16),
      kB: c(0, 32),
    }, [
      heldBefore < wait,
      // The accesses taken at an edge the core goes on at
      If(adv, then: [
        kAAddr < aAddr,
        kBAddr < bAddr,
        kBREn < bREn & ~io(bAddr),
        kTas < bWEn & bREn & ~io(bAddr) & ~dHit,
        kBWData < bWData,
        kBBEn < bBEn,
      ]),
      // The data of the access, kept from the first edge the core is held at
      If(~heldBefore, then: [kA < iRam.rDataA, kANext < iRam.rDataANext, kB < dRam.rDataB]),
      If(state.eq(c(sDone, 3)), then: [
        kA < iRam.rDataA, kANext < iRam.rDataANext, kB < dRam.rDataB,
      ]),
      // The store queue
      If(pushQ, then: [
        for (var i = 0; i < qDepth; i++)
          If(qTail.eq(c(i, 2)), then: [
            qAddr[i] < [dramOf(inSlice(stAddr)).slice(31, 2), c(0, 2)].swizzle(),
            qData[i] < stData,
            qMask[i] < stMask,
          ]),
        qTail < qTail + c(1, 2),
      ]),
      If(popQ, then: [qHead < qHead + c(1, 2)]),
      qCount < qCount + mux(pushQ, c(1, 3), c(0, 3)) - mux(popQ, c(1, 3), c(0, 3)),
      Case(state, [
        CaseItem(c(sClear, 3), [
          clearIdx < clearIdx + c(1, idxBits),
          If(clearIdx.eq(c(lines - 1, idxBits)), then: [state < c(sIdle, 3)]),
        ]),
        CaseItem(c(sIdle, 3), [
          // At an edge the core goes on at: a miss starts a fill
          If(adv & ~iHit, then: [
            fillD < c(0, 1),
            fillLine < iMissLine,
            state < c(sWaitQ, 3),
          ], orElse: [
            If(adv & bREn & ~io(bAddr) & ~dHit, then: [
              fillD < c(1, 1),
              fillLine < lineOf(bAddr),
              state < c(sWaitQ, 3),
            ]),
          ]),
        ]),
        CaseItem(c(sWaitQ, 3), [
          If(qEmpty, then: [state < c(sAsk, 3)]),
        ]),
        CaseItem(c(sAsk, 3), [
          // The queue is empty here, so this is the fill's request
          If(memCmdReady, then: [beat < c(0, 2), state < c(sTake, 3)]),
        ]),
        CaseItem(c(sTake, 3), [
          If(memRValid, then: [
            beat < beat + c(1, 2),
            If(beat.eq(c(3, 2)), then: [state < c(sCheck, 3)]),
          ]),
        ]),
        CaseItem(c(sCheck, 3), [
          // The kept accesses again: another line may be missing
          If(~iHit, then: [
            fillD < c(0, 1),
            fillLine < iMissLine,
            state < c(sWaitQ, 3),
          ], orElse: [
            If(dMiss, then: [
              fillD < c(1, 1),
              fillLine < lineOf(kBAddr),
              state < c(sWaitQ, 3),
            ], orElse: [
              state < c(sReplay, 3),
            ]),
          ]),
        ]),
        // The block RAMs read the kept accesses at this edge ...
        CaseItem(c(sReplay, 3), [state < c(sDone, 3)]),
        // ... and their data is taken at this one (a waiting TAS writes too)
        CaseItem(c(sDone, 3), [state < c(sIdle, 3), kTas < c(0, 1)]),
      ]),
    ]);
  }
}
