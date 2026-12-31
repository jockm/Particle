// =============================================================================
// File: hdl/particle/lib/ghz/particle_deep_core.dart
// Description: The deep core (step D, 587c-589; Documentation/deep_core.md):
//              ParticleGhzCore's ports and ISA, its pipeline laid out again
//              for about 1 ns of logic a stage at 130 nm (500 MHz on IHP).
//              Built as ParticleGhzCore with CpuConfig.deepCore.
// =============================================================================
//
// It begins as the GHz core's pipeline, copied, and is restaged one step at
// a time toward deep_core.md's layout, the differential ISA test and make
// asic-depth run at each step.

import 'package:rohd/rohd.dart';
import '../alu.dart';
import '../constants.dart';
import '../divider.dart';
import 'multiplier_stages.dart';
import 'particle_ghz_core.dart';
import '../ks_adder.dart';

/// Kept-hierarchy register mirror so synthesis cannot merge dedicated
/// fanout-isolation copies back onto a high-fanout driver net (MR4 row 44).
class ParticleKeepReg extends Module {
  Logic get q => output('q');
  ParticleKeepReg(
    Logic clk,
    Logic reset,
    Logic en,
    Logic d, {
    int resetValue = 0,
    super.name = 'keep_reg',
  }) : super(definitionName: 'ParticleKeepReg_w${d.width}') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    en = addInput('en', en);
    d = addInput('d', d, width: d.width);
    final qOut = addOutput('q', width: d.width);
    Sequential(clk, reset: reset, resetValues: {
      qOut: Const(resetValue, width: d.width),
    }, [
      If(en, then: [qOut < d]),
    ]);
  }
}

/// The deep core's pipeline (ParticleGhzCore with CpuConfig.deepCore).
extension ParticleDeepBuild on ParticleGhzCore {
  void buildDeep() {
    final clk = input('clk');
    final reset = input('reset');
    final trapBase = config.trapTableBase;
    final strideShift = (config.trapStrideBytes - 1).bitLength;
    if (config.trapStrideBytes != 1 << strideShift) {
      throw ArgumentError('trapStrideBytes must be a power of two');
    }
    if (config.memReadCycles != 2 && config.memReadCycles != 3) {
      throw ArgumentError('memReadCycles must be 2 or 3 '
          '(got ${config.memReadCycles})');
    }
    // Reads in three cycles (row 36): the registers and terms it adds exist
    // only then, so with 2 the core is as before
    final r3 = config.memReadCycles == 3;
    // Two-cycle SRAM reads (585): two banks a memory; a read's data used in
    // the second cycle after its edge
    if (config.sramCycles != 1 && config.sramCycles != 2) {
      throw ArgumentError('sramCycles must be 1 or 2 (got ${config.sramCycles})');
    }
    final mc = config.sramCycles == 2;
    if (mc && !r3) {
      throw ArgumentError('sramCycles 2 needs memReadCycles 3');
    }
    // Decoupled SRAM clock divider (row 43): when sramDiv >= 2, freeze the
    // pipeline on imemStall | dmemStall (pure FF Q outputs from
    // ParticleMulticycleSram) while keeping mboxStrobeIn active.
    final sdiv = config.sramDiv >= 2;
    final sramWait = sdiv
        ? (input('imemStall') | input('dmemStall')).named('sramWait')
        : Const(0);
    final coreRun = (~sramWait).named('coreRun');
    final btbN = config.btbEntries;
    if (btbN < 0 || (btbN & (btbN - 1)) != 0) {
      throw ArgumentError('btbEntries must be 0 or a power of two (got $btbN)');
    }
    // The deep core: reads in three cycles. Branch prediction (596a, step
    // 1): the GHz core's branch target buffer for transfers whose target is
    // a constant (relative branches, FBRA/BBRA imm8), no return stack yet
    if (!r3) throw ArgumentError('the deep core needs memReadCycles 3');
    final btb = btbN != 0;
    Logic c32(int v) => Const(v & 0xFFFFFFFF, width: 32);
    Logic c4(int v) => Const(v, width: 4);
    Logic c1(bool b) => Const(b ? 1 : 0);

    // Whether byte address [a] is in the instruction window. With
    // imemBytes a power of two (it must be), "below imemBytes" is its high
    // bits zero; with trapTableBase a power of two too, "from trapTableBase"
    // is then a bit between them set (553c). Else compare.
    final imemShift = config.imemBytes.bitLength - 1;
    final baseIsPow2 = trapBase > 0 && trapBase & (trapBase - 1) == 0;
    Logic inWindow(Logic a) {
      final below = a.getRange(imemShift, 32).eq(0);
      if (trapBase == 0) return below;
      if (baseIsPow2) {
        final baseShift = trapBase.bitLength - 1;
        return below & a.getRange(baseShift, imemShift).or();
      }
      return below & a.gte(c32(trapBase));
    }

    // =========================================================================
    // Registers of every stage (declared first: the stages read each other's)
    // =========================================================================
    // Redirect: the decision of the last cycle (one register for all)
    final rValid = Logic(name: 'redirectValid');
    final rTarget = Logic(name: 'redirectTarget', width: 32);
    final rFromEx = Logic(name: 'redirectFromEx'); // squash EX now
    final rFromMem1 = Logic(name: 'redirectFromMem1'); // squash EX and MEM1

    // Fetch
    final fPc = Logic(name: 'fPc', width: 32); // next word to fetch (aligned)
    final fStopped = Logic(name: 'fStopped'); // after a fetch fault
    final f2Valid = Logic(name: 'f2Valid'); // IF2: a word arrives this cycle
    final f2SkipLow = Logic(name: 'f2SkipLow'); // first word at a +2 target
    final f2Fault = Logic(name: 'f2Fault'); // outside the window
    // IF3 (reads in three cycles): the word IF2 brought, registered
    final f3Valid = Logic(name: 'f3Valid');
    final f3SkipLow = Logic(name: 'f3SkipLow');
    final f3Fault = Logic(name: 'f3Fault');
    final f3Word = Logic(name: 'f3Word', width: 32);
    // AL (deep core): the fetched halfwords in a ring (each with whether
    // its fetch faulted), its head, how many it holds, and the PC of its
    // head. A 2-entry skid buffer of whole instructions between it and ID:
    // the ring gives one an instruction when the buffer, as registered, has
    // room, so ID's stall never reaches the ring
    const ringN = 16;
    final ring = [for (var i = 0; i < ringN; i++) Logic(name: 'ring$i', width: 16)];
    final ringF = [for (var i = 0; i < ringN; i++) Logic(name: 'ringFault$i')];
    // Each halfword's predecode, made as it is written (from the fetched
    // word's register), so taking the head instruction is only muxes: A's
    // register, A and B read, 2-word, register-relative branch (A, B), XCHG*
    final ringSrcA = [for (var i = 0; i < ringN; i++) Logic(name: 'ringSrcA$i', width: 4)];
    final ringPreBits = [for (var i = 0; i < ringN; i++) Logic(name: 'ringPre$i', width: 6)];
    // (596a) A prediction made at the halfword: fetch went on at its target
    final ringPred = [for (var i = 0; i < ringN; i++) Logic(name: 'ringPred$i')];
    final ringHead = Logic(name: 'ringHead', width: 4);
    final ringCount = Logic(name: 'ringCount', width: 5);
    final ringPc = Logic(name: 'ringPc', width: 32);
    // F4 (two-cycle SRAM reads): the word from the memory, registered
    final f4Valid = mc ? Logic(name: 'f4Valid') : Const(0);
    final f4SkipLow = mc ? Logic(name: 'f4SkipLow') : Const(0);
    final f4Fault = mc ? Logic(name: 'f4Fault') : Const(0);
    final f4Word = mc ? Logic(name: 'f4Word', width: 32) : Const(0, width: 32);
    final f4Pred = Logic(name: 'f4Pred');
    final f4PredSlot = Logic(name: 'f4PredSlot');
    // The skid buffer's entries: the halfword, the next (a 2-word
    // instruction's second), the PC, a fetch fault, and the predecode
    // (552c): the register read as A, whether A and B are read, 2-word,
    // a register-relative branch (554d), XCHG* (563)
    final skN = 2;
    ({
      Logic hw0, Logic hw1, Logic pc, Logic fault, Logic srcA, Logic usesA,
      Logic usesB, Logic two, Logic regBrA, Logic regBrB, Logic ser, Logic pred,
      Logic predTgt,
    }) skEntry(int k) => (
          hw0: Logic(name: 'sk${k}Hw0', width: 16),
          hw1: Logic(name: 'sk${k}Hw1', width: 16),
          pc: Logic(name: 'sk${k}Pc', width: 32),
          fault: Logic(name: 'sk${k}Fault'),
          srcA: Logic(name: 'sk${k}SrcA', width: 4),
          usesA: Logic(name: 'sk${k}UsesA'),
          usesB: Logic(name: 'sk${k}UsesB'),
          two: Logic(name: 'sk${k}Two'),
          regBrA: Logic(name: 'sk${k}RegBrA'),
          regBrB: Logic(name: 'sk${k}RegBrB'),
          ser: Logic(name: 'sk${k}Ser'),
          pred: Logic(name: 'sk${k}Pred'),
          predTgt: Logic(name: 'sk${k}PredTgt', width: (config.imemBytes.bitLength - 2).clamp(1, 32)),
        );
    final sk = [for (var k = 0; k < skN; k++) skEntry(k)];
    final skCount = Logic(name: 'skCount', width: 2);
    // ID's instruction: the skid buffer's head
    final idPc = sk[0].pc;
    final idFault = sk[0].fault;
    // The PC of the next instruction to leave the front end: the skid
    // buffer's head, or the ring's, or D2's instruction's (MBOX's return
    // address, the refetch check)
    final d2Valid = Logic(name: 'd2Valid');
    final d2Pc = Logic(name: 'd2Pc', width: 32);
    final frontPc = mux<Logic>(d2Valid, d2Pc,
            mux<Logic>(skCount.eq(0), ringPc, sk[0].pc))
        .named('frontPc');
    final qCap = 2; // (the GHz core's queue, for what still names it)
    final qPred = [for (var i = 0; i < qCap; i++) Const(0)];
    // The buffer: entry i for fetch words whose address has i in bits
    // [2, 2 + idxBits); a tag (the rest of the window's bits), the halfword
    // the transfer ends in (slot), the target (a halfword address in the
    // window), whether it is a return (take the return stack's top), and a
    // 2-bit counter (taken from 2)
    final winBits = config.imemBytes.bitLength - 1;
    final idxBits = btb ? btbN.bitLength - 1 : 0;
    final tagBits = btb ? (winBits - 2 - idxBits).clamp(1, 32) : 1;
    final hwBits = winBits - 1; // a halfword address in the window
    final btbValid = [for (var i = 0; i < btbN; i++) Logic(name: 'btbValid$i')];
    final btbTag = [for (var i = 0; i < btbN; i++) Logic(name: 'btbTag$i', width: tagBits)];
    final btbSlot = [for (var i = 0; i < btbN; i++) Logic(name: 'btbSlot$i')];
    final btbTarget = [for (var i = 0; i < btbN; i++) Logic(name: 'btbTarget$i', width: hwBits)];
    final btbRet = [for (var i = 0; i < btbN; i++) Logic(name: 'btbRet$i')];
    final btbCall = [for (var i = 0; i < btbN; i++) Logic(name: 'btbCall$i')];
    final btbCtr = [for (var i = 0; i < btbN; i++) Logic(name: 'btbCtr$i', width: 2)];
    // The return stacks (8 entries each, rings of return addresses): fetch
    // pushes and pops the speculative one as it predicts calls and returns;
    // the committed one follows calls and returns as they leave EX, and is
    // copied into the speculative one on every redirect
    const rasN = 8;
    final ras = [for (var i = 0; i < (btb ? rasN : 0); i++) Logic(name: 'ras$i', width: hwBits)];
    final rasTop = Logic(name: 'rasTop', width: 3);
    final cRas = [for (var i = 0; i < (btb ? rasN : 0); i++) Logic(name: 'cRas$i', width: hwBits)];
    final cRasTop = Logic(name: 'cRasTop', width: 3);
    // The predicted targets waiting for ID, oldest first (pushed as fetch
    // predicts, taken as ID takes a marked instruction)
    // (596a: six, for the deep front end's words in flight and its ring)
    const pqN = 6;
    final pq = [for (var i = 0; i < (btb ? pqN : 0); i++) Logic(name: 'pq$i', width: hwBits)];
    final pqCount = Logic(name: 'pqCount', width: 3);
    // The word in IF2 / IF3 was predicted, and the halfword it ends in
    final f2Pred = Logic(name: 'f2Pred');
    final f2PredSlot = Logic(name: 'f2PredSlot');
    final f3Pred = Logic(name: 'f3Pred');
    final f3PredSlot = Logic(name: 'f3PredSlot');
    Logic hwToPc(Logic hw) => [Const(0, width: 32 - winBits), hw, Const(0)].concat();

    // EX (from ID)
    final exValid = Logic(name: 'exValid');
    final exPc = Logic(name: 'exPc', width: 32);
    final exA = Logic(name: 'exA', width: 32); // registers as read in ID
    final exB = Logic(name: 'exB', width: 32);
    // Forwarding selects, one-hot: MEM1's two results, MEM2's, WB's
    // EX forwards only from MEM1 (554a): MEM1's r2, r1, or the operand as
    // ID made it (the other stages' values already forwarded there)
    final exFa = Logic(name: 'exFa', width: 3);
    final exFb = Logic(name: 'exFb', width: 3);
    final exRr = Logic(name: 'exRr', width: 4);
    final exRl = Logic(name: 'exRl', width: 4);
    final exImm16 = Logic(name: 'exImm16', width: 16);
    final exAluOp = Logic(name: 'exAluOp', width: 5);
    // (deep core) The operation one-hot, decoded in D1
    final exAluOH = Logic(name: 'exAluOneHot', width: 32);
    // The rotator's amount, B's low bits inverted for a left shift or
    // rotate, made in ID (556b); whether it's left; SBEXTR's top field bit
    // and len != 0 (556c)
    final exShAmt = Logic(name: 'exShAmt', width: 5);
    final exLeft = Logic(name: 'exLeft');
    final exTopIdx = Logic(name: 'exTopIdx', width: 6);
    final exLenNz = Logic(name: 'exLenNz');
    final exConst = Logic(name: 'exConst', width: 32); // LD imm, LDI, CPUINFO
    // (deep core) A constant-offset transfer's target, and LEA's, made in
    // D2: pc/2 + the offset's constant part (+ carry)
    final exConstSum = Logic(name: 'exConstSum', width: 31);
    // (deep core) A register-offset transfer taken: its target, made in EX,
    // redirects from MEM1; and MEM1's PC + 2
    final m1LateBr = Logic(name: 'm1LateBr');
    // (deep core) A register-offset branch's target, staggered as the add
    // is: the low 16 bits of pc/2 + offset in EX, the high 15 in MEM1
    final m1LateTarget = Logic(name: 'm1LateTarget', width: 32);
    final m1NiR = Logic(name: 'm1Ni', width: 2);
    final m1LateLo = Logic(name: 'm1LateLo', width: 16);
    final m1LateC = Logic(name: 'm1LateC');
    final m1LatePcHi = Logic(name: 'm1LatePcHi', width: 15);
    final m1LateOffHi = Logic(name: 'm1LateOffHi', width: 15);
    final m1LatePc0 = Logic(name: 'm1LatePc0');
    final m1Pc2 = Logic(name: 'm1Pc2', width: 32);
    final exLink = Logic(name: 'exLink', width: 32); // PC + 2 (or + 4)
    // The result's source (one-hot): ALU, constant, Rl (LD), PUSH4, PUSH8,
    // link, LEA, Rr (TRYR's when the channel is empty)
    final exRes = Logic(name: 'exRes', width: 8);
    final exD1 = Logic(name: 'exD1', width: 4);
    final exD1v = Logic(name: 'exD1v');
    final exD1late = Logic(name: 'exD1late');
    final exD2 = Logic(name: 'exD2', width: 4);
    final exD2v = Logic(name: 'exD2v');
    final exD2late = Logic(name: 'exD2late');
    // Memory: load, store, TAS; size (0: 8, 1: 16, 2: 32); pointer mode
    final exLoad = Logic(name: 'exLoad');
    final exStore = Logic(name: 'exStore');
    final exTas = Logic(name: 'exTas');
    final exSize = Logic(name: 'exSize', width: 2);
    final exPtr = Logic(name: 'exPtr');
    final exPre = Logic(name: 'exPre');
    final exInc = Logic(name: 'exInc');
    final exSelfPtr = Logic(name: 'exSelfPtr'); // a store through Rr == Rl
    final exPtrStep = Logic(name: 'exPtrStep', width: 32); // +/- the size
    // (deep core) The pointer's step one-hot: +1, +2, +4, -1, -2, -4
    final exStepOH = Logic(name: 'exStepOH', width: 6);
    // (deep core, 591b) The staggered add: ADD, SUB and NEG make their low
    // half in EX and their high half in MEM1; SLT and the other less-than
    // comparisons finish in MEM1 (late). exSub: subtract (SUB, NEG, the
    // comparisons). An operand whose high half wasn't final when ID took
    // it is pending, with its register, until MEM2 has it
    final exStag = Logic(name: 'exStag');
    final exSub = Logic(name: 'exSub');
    final exAPend = Logic(name: 'exAPend');
    final exBPend = Logic(name: 'exBPend');
    final exASrc = Logic(name: 'exASrc', width: 4);
    final exBSrc = Logic(name: 'exBSrc', width: 4);
    final exSm = Logic(name: 'exStagMask', width: 16);
    // FIFO and MBOX: R, W, STAT, TRYR, TRYW, MBOX Imm4, MBOX Rl
    final exFifo = Logic(name: 'exFifo', width: 7);
    // Control: branch offset source (one-hot: imm8, imm4, Rl, Rr, JTBL,
    // disp16, LEA), backward, carry, condition (one-hot: always, Z, N, P,
    // NZ, EQ, NE), absolute (JMP), RETI
    final exBrOff = Logic(name: 'exBrOff', width: 7);
    // The branch offset's constant part, made in ID and already inverted for
    // a backward branch (553b); and whether a register-sourced offset is
    // inverted
    final exBrConstOff = Logic(name: 'exBrConstOff', width: 31);
    // Which register offset (one-hot, 555a): Rr << 0, 1, 2, 3 (JTBL's
    // shift decided in ID), Rl, Rl inverted (a backward branch)
    final exOffSel = Logic(name: 'exOffSel', width: 6);
    final exBrCarry = Logic(name: 'exBrCarry');
    final exBrCond = Logic(name: 'exBrCond', width: 7);
    final exBrAbs = Logic(name: 'exBrAbs');
    final exReti = Logic(name: 'exReti');
    final exBranch = Logic(name: 'exBranch'); // EX decides a control transfer
    // Branch prediction (582): EX's transfer was predicted taken, and the
    // target (or an FBRA/BBRA imm8's, which ID decides); the next PC if it
    // isn't taken; the address of its last halfword; an FBRA/BBRA imm8; a
    // call (a JMP or RJUMP with a link); a return (JMP R14, R0)
    final exPred = Logic(name: 'exPred');
    final exPredTarget = Logic(name: 'exPredTarget', width: 32);
    final exNext = Logic(name: 'exNext', width: 32);
    final exFall = Logic(name: 'exFall', width: 32);
    final exLastHalf = Logic(name: 'exLastHalf', width: 32);
    final exIdBr = Logic(name: 'exIdBr');
    final exIsCall = Logic(name: 'exIsCall');
    final exIsRet = Logic(name: 'exIsRet');
    // In MEM1: a transfer resolved (taken or not, and where), whether its
    // target is to be checked against the prediction
    final m1BrValid = Logic(name: 'm1BrValid');
    final m1BrTaken = Logic(name: 'm1BrTaken');
    final m1BrTarget = Logic(name: 'm1BrTarget', width: 32);
    final m1CheckTarget = Logic(name: 'm1CheckTarget');
    final m1PredTarget = Logic(name: 'm1PredTarget', width: 32);
    final m1LastHalf = Logic(name: 'm1LastHalf', width: 32);
    final m1IsCall = Logic(name: 'm1IsCall');
    final m1IsRet = Logic(name: 'm1IsRet');
    final exLinkWrites = Logic(name: 'exLinkWrites'); // JMP, RJUMP link
    final exTrap = Logic(name: 'exTrap'); // TRAP Rr / TRAP Imm4
    final exTrapImm = Logic(name: 'exTrapImm');
    final exFault = Logic(name: 'exFault'); // illegal (15) or fetch (14)
    final exFaultVec14 = Logic(name: 'exFaultVec14');
    final exEi = Logic(name: 'exEi');
    final exDi = Logic(name: 'exDi');
    final exWait = Logic(name: 'exWait');
    final exHalt = Logic(name: 'exHalt');
    // Multiply (561): A and B signed, the high word; divide (562): signed,
    // the remainder
    final exMul = Logic(name: 'exMul');
    final exMulASigned = Logic(name: 'exMulASigned');
    final exMulBSigned = Logic(name: 'exMulBSigned');
    final exMulHigh = Logic(name: 'exMulHigh');
    final exDiv = Logic(name: 'exDiv');
    final exDivSigned = Logic(name: 'exDivSigned');
    final exDivRem = Logic(name: 'exDivRem');

    // Hazard masks (552b), one bit a register: which EX and MEM1 write, and
    // which of those writes come late
    final exWm = Logic(name: 'exWriteMask', width: 16);
    final exLm = Logic(name: 'exLateMask', width: 16);
    final m1Wm = Logic(name: 'm1WriteMask', width: 16);
    final m1Lm = Logic(name: 'm1LateMask', width: 16);

    // MEM1
    final m1Valid = Logic(name: 'm1Valid');
    final m1Pc = Logic(name: 'm1Pc', width: 32);
    final m1Addr = Logic(name: 'm1Addr', width: 32);
    final m1WData = Logic(name: 'm1WData', width: 32);
    final m1Size = Logic(name: 'm1Size', width: 2);
    final m1Load = Logic(name: 'm1Load');
    final m1Store = Logic(name: 'm1Store');
    final m1Tas = Logic(name: 'm1Tas');
    final m1TasSecond = Logic(name: 'm1TasSecond'); // TAS's write cycle
    // Reads in three cycles: TAS's third cycle, after its write cycle
    // registered the read (tasRaw)
    final m1TasThird = r3 ? Logic(name: 'm1TasThird') : Const(0);
    final tasRaw = Logic(name: 'tasRaw', width: 32);
    // (deep core) Both memories' words, the window picking after
    final tasRawI = Logic(name: 'tasRawI', width: 32);
    // (deep core, 586a) A store's lanes and mask, made in EX, so the
    // memories' data pins come from registers
    final m1StData = Logic(name: 'm1StData', width: 32);
    final m1StMask = Logic(name: 'm1StMask', width: 32);
    final m1Fifo = Logic(name: 'm1Fifo', width: 7);
    final m1Chan = Logic(name: 'm1Chan', width: 2);
    final m1PushData = Logic(name: 'm1PushData', width: 32);
    final m1MboxVec = Logic(name: 'm1MboxVec', width: 4);
    final m1MboxTarget = Logic(name: 'm1MboxTarget', width: 8);
    final m1Wait = Logic(name: 'm1Wait');
    final m1Halt = Logic(name: 'm1Halt');
    final m1D1 = Logic(name: 'm1D1', width: 4);
    final m1D1v = Logic(name: 'm1D1v');
    final m1D1late = Logic(name: 'm1D1late');
    final m1D2 = Logic(name: 'm1D2', width: 4);
    final m1D2v = Logic(name: 'm1D2v');
    final m1D2late = Logic(name: 'm1D2late');
    final m1R1 = Logic(name: 'm1R1', width: 32);
    final m1R2 = Logic(name: 'm1R2', width: 32);
    // A trap or fault: m1R1 holds the result anyway, and MEM1 writes R14
    // from m1R14 (556d)
    final m1Exc = Logic(name: 'm1Exc');
    final m1Mul = Logic(name: 'm1Mul');
    final m1MulA = Logic(name: 'm1MulA', width: 33);
    final m1MulB = Logic(name: 'm1MulB', width: 33);
    final m1MulHigh = Logic(name: 'm1MulHigh');
    // (deep core) The multiply runs while MEM1 holds: Booth rows and a
    // carry-save level (18 to 12 rows), three more (to 4), two more (to 2),
    // a 64-bit Kogge-Stone add, then MEM1 fires with the product as its
    // result
    final mulPh = Logic(name: 'mulPhase', width: 3);
    final mulRowsA = [for (var i = 0; i < 12; i++) Logic(name: 'mulRowsA$i', width: 66)];
    final mulRowsC = [for (var i = 0; i < 4; i++) Logic(name: 'mulRowsC$i', width: 66)];
    final mulRowsB = [for (var i = 0; i < 2; i++) Logic(name: 'mulRowsB$i', width: 66)];
    final mulProd = Logic(name: 'mulProd', width: 32);
    // (deep core) The rotator's operations and CLZ, over EX and MEM1: EX
    // rotates by 1 (left), 1, 2 and 4 and makes the masks, MEM1 rotates by
    // 8 and 16 and applies them (CLZ from A, registered); their result is
    // late until MEM2
    final m1AluLate = Logic(name: 'm1AluLate');
    // (591b) The staggered add's second half: its operands' high halves
    // (from MEM2 when the producer was just ahead), the low half's carry,
    // whether the low halves were equal, and the comparison (one-hot: SLT,
    // SSLT, SLE, SSLE)
    final m1Stag = Logic(name: 'm1Stag');
    final m1Sub = Logic(name: 'm1Sub');
    final m1CLo = Logic(name: 'm1CLo');
    final m1EqLo = Logic(name: 'm1EqLo');
    final m1AHi = Logic(name: 'm1AHi', width: 16);
    final m1BHi = Logic(name: 'm1BHi', width: 16);
    final m1AFromM2 = Logic(name: 'm1AFromM2');
    final m1BFromM2 = Logic(name: 'm1BFromM2');
    final m1Cmp = Logic(name: 'm1Cmp', width: 4);
    final m1Sm = Logic(name: 'm1StagMask', width: 16);
    final m1AluA = Logic(name: 'm1AluA', width: 32);
    final m1Rot = Logic(name: 'm1Rot', width: 32);
    final m1RotAmt = Logic(name: 'm1RotAmt', width: 2);
    final m1ShMask = Logic(name: 'm1ShMask', width: 32);
    final m1ShFill = Logic(name: 'm1ShFill', width: 32);
    // shift group, BGET, CLZ
    final m1LateKind = Logic(name: 'm1LateKind', width: 3);
    final m1Div = Logic(name: 'm1Div');
    final m1DivSigned = Logic(name: 'm1DivSigned');
    final m1DivRem = Logic(name: 'm1DivRem');
    final m1DivStarted = Logic(name: 'm1DivStarted');
    final m1R14 = Logic(name: 'm1R14', width: 32);

    // MEM2
    final m2Valid = Logic(name: 'm2Valid');
    final m2R1Out = Logic(name: 'm2R1Out', width: 32); // a load's, aligned
    final m2Mul = Logic(name: 'm2Mul');
    final m2MulHigh = Logic(name: 'm2MulHigh');
    final m2Rows = [for (var i = 0; i < 4; i++) Logic(name: 'm2MulRow$i', width: 66)];
    final m2Lm = Logic(name: 'm2LateMask', width: 16); // a multiply's write
    final m2Io = Logic(name: 'm2Io'); // a load from the I/O port
    final m2Ni = Logic(name: 'm2Ni', width: 2); // the MBOX value (1), source (2)
    final m2Load = Logic(name: 'm2Load');
    final m2FromImem = Logic(name: 'm2FromImem');
    final m2Size = Logic(name: 'm2Size', width: 2);
    final m2Low = Logic(name: 'm2Low', width: 2);
    final m2D1 = Logic(name: 'm2D1', width: 4);
    final m2D1v = Logic(name: 'm2D1v');
    final m2D1late = Logic(name: 'm2D1late');
    final m2D2 = Logic(name: 'm2D2', width: 4);
    final m2D2v = Logic(name: 'm2D2v');
    final m2R1 = Logic(name: 'm2R1', width: 32);
    final m2R2 = Logic(name: 'm2R2', width: 32);

    // WB
    final wbD1 = Logic(name: 'wbD1', width: 4);
    final wbD1v = Logic(name: 'wbD1v');
    final wbD2 = Logic(name: 'wbD2', width: 4);
    final wbD2v = Logic(name: 'wbD2v');
    final wbR1 = Logic(name: 'wbR1', width: 32);
    final wbR2 = Logic(name: 'wbR2', width: 32);
    // Reads in three cycles: a load's word as it came out of the memory (or
    // the I/O port), aligned here; wbVal1 is what WB writes as d1
    final wbMem = Logic(name: 'wbMem');
    final wbRaw = Logic(name: 'wbRaw', width: 32);
    final wbSize = Logic(name: 'wbSize', width: 2);
    final wbLow = Logic(name: 'wbLow', width: 2);
    // Two-cycle SRAM reads (585): WB takes the word from the memory itself
    // (wbRaw holds only an I/O read)
    final wbIo = mc ? Logic(name: 'wbIo') : Const(0);
    final wbFromImem = mc ? Logic(name: 'wbFromImem') : Const(0);
    // Which bank each memory's access at the last edge went to (585)
    final iBusyV = mc ? Logic(name: 'imemBusyV') : Const(0);
    final iBusyB = mc ? Logic(name: 'imemBusyBank') : Const(0);
    final dBusyV = mc ? Logic(name: 'dmemBusyV') : Const(0);
    final dBusyB = mc ? Logic(name: 'dmemBusyBank') : Const(0);
    // MEM1's access finding its bank just used: MEM1 waits a cycle
    final m1BankWait = mc ? Logic(name: 'm1BankWait') : Const(0);
    final wbVal1 = r3 ? Logic(name: 'wbVal1', width: 32) : wbR1;
    // (deep core, 590a) With two-cycle SRAM reads, the memories' words go
    // into registers as a load leaves WB, with no logic after the SRAM but
    // its bank select; W2 picks the memory, aligns the word and writes the
    // register. A load's value is late in WB too (a cycle more before an
    // instruction can use it); WB writes the others as before
    final ldLate = mc;
    final wbMemL = ldLate ? wbMem : Const(0);
    final w2Valid = ldLate ? Logic(name: 'w2Valid') : Const(0);
    final w2D1 = ldLate ? Logic(name: 'w2D1', width: 4) : Const(0, width: 4);
    final w2Val = ldLate ? Logic(name: 'w2Val', width: 32) : c32(0);
    final w2Imem = Logic(name: 'w2ImemWord', width: 32);
    final w2Dmem = Logic(name: 'w2DmemWord', width: 32);
    final w2IoWord = Logic(name: 'w2IoWord', width: 32);
    final w2Io = Logic(name: 'w2Io');
    final w2FromImem = Logic(name: 'w2FromImem');
    final w2Size = Logic(name: 'w2Size', width: 2);
    final w2Low = Logic(name: 'w2Low', width: 2);
    final m2Wm = ldLate ? Logic(name: 'm2WriteMask', width: 16) : Const(0, width: 16);
    final wbLm = ldLate ? Logic(name: 'wbLateMask', width: 16) : Const(0, width: 16);

    // Asynchronous-trap state (no MBOX receive in B1: the mask and EPC only)
    final epc = Logic(name: 'epc', width: 32);
    final trapsMasked = Logic(name: 'trapsMasked');
    // MBOX receive (564): the one waiting, and the last one taken's value
    // and sender (NI_MBOX_VALUE, NI_MBOX_SOURCE)
    final mboxPending = Logic(name: 'mboxPending');
    final mboxPendingVec = Logic(name: 'mboxPendingVec', width: 4);
    final mboxPendingData = Logic(name: 'mboxPendingData', width: 32);
    final mboxPendingSrc = Logic(name: 'mboxPendingSrc', width: 8);
    final mboxValueReg = Logic(name: 'mboxValueReg', width: 32);
    final mboxSourceReg = Logic(name: 'mboxSourceReg', width: 8);
    final shadow = [
      Const(0, width: 32),
      for (var i = 1; i < 16; i++)
        config.enableShadowBank
            ? Logic(name: 's$i', width: 32)
            : Const(0, width: 32),
    ];

    // The register file: flip-flops, R0 always 0
    regs = [
      Const(0, width: 32),
      for (var i = 1; i < 16; i++) Logic(name: 'r$i', width: 32),
    ];

    // =========================================================================
    // Squashing and holding
    // =========================================================================
    // (deep core) A store into fetched code, fired last cycle: this cycle it
    // redirects (from MEM2) to the instruction after it, and what is in EX
    // and MEM1 now came after it
    final refetchPend = Logic(name: 'refetchPend');
    final refetchTarget = Logic(name: 'refetchTarget', width: 32);
    final exLive =
        (exValid & ~(rValid & (rFromEx | rFromMem1)) & ~refetchPend).named('exLive');
    final m1Live = (m1Valid & ~(rValid & rFromMem1) & ~refetchPend).named('m1Live');

    final fifoEmpty = fifoStatus[0];
    final fifoFull = fifoStatus[1];
    // MEM1's FIFO and MBOX operations: R, W, STAT, TRYR, TRYW, MBOX, MBOX Rl
    final m1FifoR = m1Fifo[0], m1FifoW = m1Fifo[1], m1Stat = m1Fifo[2];
    final m1TryR = m1Fifo[3], m1TryW = m1Fifo[4];
    final m1Mbox = m1Fifo[5] | m1Fifo[6];
    final mboxSendWait = input('mboxSendWait');
    final fifoPushWait = input('fifoPushWait');
    final divDone = Logic(name: 'divDone');
    final mboxOn = config.enableMboxReceive ? mboxPending : Const(0);
    // Dedicated kept-hierarchy mirror of m1Fifo[0] driving hold/exFire only
    // (decouples the critical enable path from m1R1Out, fifoPopEn, blocked).
    final m1FifoRHoldD = Logic(name: 'm1FifoRHoldD');
    final m1FifoRHoldEn = Logic(name: 'm1FifoRHoldEn');
    final m1FifoRHold = ParticleKeepReg(
      clk, reset, m1FifoRHoldEn, m1FifoRHoldD,
      name: 'm1FifoRHold_reg',
    ).q;
    // What MEM1 waits on that an MBOX trap may abandon (564)
    final m1Stalled = (m1Live &
            ((m1FifoRHold & fifoEmpty) |
                (m1FifoW & fifoPushWait) |
                (m1Mbox & mboxSendWait) |
                (m1Div & ~divDone) |
                (m1Wait & ~mboxOn)))
        .named('m1Stalled');
    // TAS holds MEM1 for its read cycle (and, reading in three cycles, its
    // write cycle)
    final tasHolds = r3 ? m1Tas & ~m1TasThird : m1Tas & ~m1TasSecond;
    // (deep core: and a multiply until its product is made)
    final mulHolds = config.enableMultiplier
        ? m1Mul & ~mulPh.eq(4)
        : Const(0);
    final hold = (mc
            ? m1Stalled | (m1Live & (tasHolds | m1Halt | mulHolds)) | m1BankWait
            : m1Stalled | (m1Live & (tasHolds | m1Halt | mulHolds)))
        .named('hold');
    // An MBOX trap to take (564): waiting, unmasked, and no HALT in MEM1
    final mboxWant = (mboxOn & ~trapsMasked & ~(m1Live & m1Halt)).named('mboxWant');
    // Taken in MEM1, abandoning what's stalled there (a WAIT: past it)
    final mboxAbandon =
        (mboxWant & (m1Stalled | (m1Live & m1Wait))).named('mboxAbandon');
    final m1Fire = (m1Live & ~hold & ~mboxAbandon).named('m1Fire');
    final exFire = (exLive & ~hold & ~mboxAbandon).named('exFire');

    // =========================================================================
    // IF1 / IF2: fetch
    // =========================================================================
    // MEM1's load or store in the window takes the instruction memory's port
    // The window check, in MEM1 from the registered address (554e)
    // (deep core: decided in EX from the address and registered, so MEM1's
    // hold comes from registers)
    final m1InWin = Logic(name: 'm1InWin');
    // A memory access in MEM1 (TAS's third cycle has none), made afresh
    // where it's used
    Logic m1MemOp() => r3
        ? m1Load | m1Store | (m1Tas & ~m1TasThird)
        : m1Load | m1Store | m1Tas;
    final m1UsesImem = (m1Live & m1MemOp() & m1InWin).named('m1UsesImem');
    // Where fetch reads: the redirect target, or the next word
    final fetchPc = mux<Logic>(rValid, rTarget, fPc).named('fetchPc');
    final fetchOk = inWindow([fetchPc.slice(31, 2), Const(0, width: 2)].concat())
        .named('fetchOk');
    // Room in the ring for the words in flight and this one, from
    // registers only (no credit for what AL takes this cycle)
    final inFlightWords = [
      f2Valid, f3Valid, if (mc) f4Valid,
    ].map((v) => mux<Logic>(v, Const(2, width: 6), Const(0, width: 6)))
        .reduce((a, b) => a + b);
    final queued = (ringCount.zeroExtend(6) + inFlightWords).named('fQueued');
    final room = (rValid | queued.lte(Const(ringN - 2, width: 6))).named('fRoom');
    final fStoppedNow = fStopped & ~rValid;
    // Two-cycle SRAM reads (585): not a bank the last edge accessed
    final fetchIssue = (mc
            // (and not in reset, so the banks the core tracks are all the
            // accesses there are)
            ? ~m1UsesImem & room & fetchOk & ~fStoppedNow &
                ~(iBusyV & iBusyB.eq(fetchPc[2])) & ~reset
            : ~m1UsesImem & room & fetchOk & ~fStoppedNow)
        .named('fetchIssue');
    final fetchFault =
        (~m1UsesImem & room & ~fetchOk & ~fStoppedNow).named('fetchFault');

    // Branch prediction (582): the buffer's entry for the word fetched; a
    // prediction when it is valid, its tag matches, its counter says taken,
    // the transfer ends in the part of the word fetched (not the low
    // halfword when fetch starts at the high one), and the target queue has
    // room
    Logic btbPick(List<Logic> xs, Logic sel) {
      // A balanced tree of 2:1 muxes on sel's bits, lowest first
      var level = xs;
      for (var b = 0; level.length > 1; b++) {
        level = [
          for (var i = 0; i < level.length; i += 2)
            mux<Logic>(sel[b], level[i + 1], level[i]),
        ];
      }
      return level.first;
    }

    Logic fPredict = Const(0);
    Logic fPredSlot = Const(0);
    Logic fPredHw = Const(0, width: hwBits);
    Logic fPredCall = Const(0), fPredRet = Const(0);
    Logic fRetHw = Const(0, width: hwBits);
    var rasBase = <Logic>[];
    Logic rasBaseTop = Const(0, width: 3);
    if (btb) {
      final idx = fetchPc.getRange(2, 2 + idxBits);
      final tag = fetchPc.getRange(2 + idxBits, 2 + idxBits + tagBits);
      final eValid = btbPick(btbValid, idx);
      final eTag = btbPick(btbTag, idx);
      fPredSlot = btbPick(btbSlot, idx).named('fPredSlot');
      final eCtr = btbPick(btbCtr, idx);
      final eRet = btbPick(btbRet, idx);
      fPredCall = btbPick(btbCall, idx).named('fPredCall');
      fPredRet = eRet;
      // A predicted call's return address: the halfword after its last
      fRetHw = (fetchPc.getRange(1, winBits) | fPredSlot.zeroExtend(hwBits)) +
          Const(1, width: hwBits);
      final eTarget = btbPick(btbTarget, idx);
      // Read cRas and ras in parallel so rValid never sits in front of the
      // 8:1 return-stack mux tree.
      final cRasPick = btbPick(cRas, cRasTop).named('cRasPick');
      final sRasPick = btbPick(ras, rasTop).named('sRasPick');
      rasBase = [
        for (var i = 0; i < rasN; i++)
          mux<Logic>(rValid, cRas[i], ras[i]).named('rasBase$i'),
      ];
      rasBaseTop = mux<Logic>(rValid, cRasTop, rasTop).named('rasBaseTop');
      fPredHw = mux<Logic>(eRet, mux<Logic>(rValid, cRasPick, sRasPick), eTarget)
          .named('fPredHw');
      fPredict = (fetchIssue &
              eValid &
              eTag.eq(tag) &
              eCtr[1] &
              (fPredSlot | ~fetchPc[1]) &
              pqCount.lt(Const(pqN, width: 3)))
          .named('fPredict');
    }

    // =========================================================================
    // D1: decode the skid buffer's head (deep core: registered into D2)
    // =========================================================================
    final xInst = sk[0].hw0;
    final xOpcode = xInst.slice(15, 8);
    final xRr = xInst.slice(7, 4);
    final xRl = xInst.slice(3, 0);
    final xImm4 = xRl;
    final xImm8 = xInst.slice(7, 0);
    final xImm16 = sk[0].hw1;
    Logic xOp(int code) => xOpcode.eq(Const(code, width: 8));
    Logic xAny(Iterable<int> codes) =>
        codes.map(xOp).fold<Logic>(Const(0), (a, b) => a | b);

    final twoWordOps = [
      ParticleOpcodes.ldi,
      ParticleOpcodes.ldis,
      if (config.enableLongBranches) ...ParticleOpcodes.longBranchOps,
      if (config.enableImmBextr) ...ParticleOpcodes.immBextrOps,
    ];
    final xTwoWord = sk[0].two;
    // An instruction is ready: the skid buffer has one (with its words)
    final xReady = (~skCount.eq(0) & ~rValid).named('xReady');

    const mulOps = [
      ParticleOpcodes.mull, ParticleOpcodes.mulh, ParticleOpcodes.smulh,
      ParticleOpcodes.mulhsu, ParticleOpcodes.mullImm4,
      ParticleOpcodes.mulhImm4, ParticleOpcodes.smulhImm4,
      ParticleOpcodes.mulhsuImm4,
    ];
    const divOps = [
      ParticleOpcodes.div, ParticleOpcodes.mod, ParticleOpcodes.divImm4,
      ParticleOpcodes.modImm4, ParticleOpcodes.sdiv, ParticleOpcodes.smod,
      ParticleOpcodes.sdivImm4, ParticleOpcodes.smodImm4,
    ];
    final validOps = [
      for (final code in ParticleOpcodes.all)
        if ((config.enableMultiplier || !mulOps.contains(code)) &&
            (config.enableDivider || !divOps.contains(code)) &&
            (config.enablePointerModes ||
                !ParticleOpcodes.pointerModeOps.contains(code)) &&
            (config.enableSubword ||
                !ParticleOpcodes.subwordOps.contains(code)) &&
            (config.enableShadowBank ||
                !ParticleOpcodes.shadowOps.contains(code)) &&
            (config.enableLongBranches ||
                !ParticleOpcodes.longBranchOps.contains(code)) &&
            (config.enableImmBextr ||
                !ParticleOpcodes.immBextrOps.contains(code)) &&
            (config.enableWaitHalt ||
                !ParticleOpcodes.waitHaltOps.contains(code)))
          code,
    ];
    // (deep core) Tables on the opcode as gates: each bit an OR, over the
    // high nibble's 16 values, of that value decoded ANDed with an OR of
    // the low nibble's decoded values. A constant case statement would
    // become a ROM in Yosys, which then moves D2's register (and its
    // enable, D2's late advance) in front of the ROM's address
    final opHi = [for (var h = 0; h < 16; h++) xOpcode.slice(7, 4).eq(Const(h, width: 4))];
    final opLo = [for (var l = 0; l < 16; l++) xOpcode.slice(3, 0).eq(Const(l, width: 4))];
    Logic opBit(bool Function(int code) on) {
      final terms = <Logic>[];
      for (var h = 0; h < 16; h++) {
        final los = [for (var l = 0; l < 16; l++) if (on((h << 4) | l)) opLo[l]];
        if (los.isEmpty) continue;
        terms.add(los.length == 16
            ? opHi[h]
            : opHi[h] & los.reduce((a, b) => a | b));
      }
      return terms.isEmpty ? Const(0) : terms.reduce((a, b) => a | b);
    }
    Logic opTable(String name, int width, int Function(int code) value) => [
          for (var b = 0; b < width; b++) opBit((c) => (value(c) >> b) & 1 == 1),
        ].rconcat().named(name);

    final validSet = validOps.toSet();
    final xIllegal = opTable('xIllegal', 1, (c) => validSet.contains(c) ? 0 : 1);
    final xFault = (idFault | xIllegal).named('xFault');

    // Registers read: A is Rr (R14 for the imm8 forms that read it), B is Rl
    const readsR14 = [
      ParticleOpcodes.push8,
      ParticleOpcodes.sltR14Imm8, ParticleOpcodes.sltR14NegImm8,
      ParticleOpcodes.ssltR14Imm8, ParticleOpcodes.ssltR14NegImm8,
      ParticleOpcodes.fbraZImm8, ParticleOpcodes.fbraNImm8,
      ParticleOpcodes.fbraPImm8, ParticleOpcodes.fbraNZImm8,
      ParticleOpcodes.bbraZImm8, ParticleOpcodes.bbraNImm8,
      ParticleOpcodes.bbraPImm8, ParticleOpcodes.bbraNZImm8,
    ];
    final xSrcA = sk[0].srcA;
    // (591b: NEG Rr is SUB R0, Rr: B reads Rr)
    final xSrcB = mux<Logic>(xOpcode.eq(Const(ParticleOpcodes.neg, width: 8)), xRr, xRl);

    // ALU operations: (opcode, ALU op, operand B: null Rl, else an immediate
    // kind, and whether operand A is Rl)
    final imm4Val = xImm4.zeroExtend(32);
    final imm4SVal = xImm4.signExtend(32);
    final negImm4Val = (c32(0) - imm4Val).named('negImm4Val');
    final imm8Val = xImm8.zeroExtend(32);
    final negImm8Val = (c32(0) - imm8Val).named('negImm8Val');
    // (deep core) The ALU operations finished in MEM1: the rotator's, CLZ,
    // and (591b) the less-than comparisons, which need the staggered add's
    // high half
    final deepLateOps = [
      ...AluPart.lateOps,
      AluOps.slt, AluOps.sslt, AluOps.sle, AluOps.ssle,
    ];
    final aluTable = <int, (int, Logic?)>{
      ParticleOpcodes.add: (AluOps.add, null),
      ParticleOpcodes.sub: (AluOps.sub, null),
      ParticleOpcodes.addImm4: (AluOps.add, imm4Val),
      ParticleOpcodes.subImm4: (AluOps.sub, imm4Val),
      // (591b: 0 - Rr, the staggered adder's subtract)
      ParticleOpcodes.neg: (AluOps.sub, null),
      ParticleOpcodes.sadd: (AluOps.add, null),
      ParticleOpcodes.ssub: (AluOps.sub, null),
      ParticleOpcodes.saddImm4: (AluOps.add, imm4SVal),
      ParticleOpcodes.ssubImm4: (AluOps.sub, imm4SVal),
      ParticleOpcodes.notOp: (AluOps.not, null),
      ParticleOpcodes.nezOp: (AluOps.nez, null),
      ParticleOpcodes.andOp: (AluOps.and, null),
      ParticleOpcodes.orOp: (AluOps.or, null),
      ParticleOpcodes.xorOp: (AluOps.xor, null),
      ParticleOpcodes.andImm4: (AluOps.and, imm4Val),
      ParticleOpcodes.orImm4: (AluOps.or, imm4Val),
      ParticleOpcodes.xorImm4: (AluOps.xor, imm4Val),
      ParticleOpcodes.shiftL: (AluOps.shiftl, null),
      ParticleOpcodes.shiftR: (AluOps.shiftr, null),
      ParticleOpcodes.ashiftR: (AluOps.ashiftr, null),
      ParticleOpcodes.rotL: (AluOps.rotl, null),
      ParticleOpcodes.rotR: (AluOps.rotr, null),
      ParticleOpcodes.shiftLImm4: (AluOps.shiftl, imm4Val),
      ParticleOpcodes.shiftRImm4: (AluOps.shiftr, imm4Val),
      ParticleOpcodes.ashiftRImm4: (AluOps.ashiftr, imm4Val),
      ParticleOpcodes.rotLImm4: (AluOps.rotl, imm4Val),
      ParticleOpcodes.rotRImm4: (AluOps.rotr, imm4Val),
      ParticleOpcodes.sext8: (AluOps.sext8, null),
      ParticleOpcodes.sext16: (AluOps.sext16, null),
      ParticleOpcodes.bextr: (AluOps.bextr, null),
      ParticleOpcodes.clz: (AluOps.clz, null),
      ParticleOpcodes.bset: (AluOps.bset, null),
      ParticleOpcodes.bsetImm4: (AluOps.bset, imm4Val),
      ParticleOpcodes.bclr: (AluOps.bclr, null),
      ParticleOpcodes.bclrImm4: (AluOps.bclr, imm4Val),
      ParticleOpcodes.binv: (AluOps.binv, null),
      ParticleOpcodes.binvImm4: (AluOps.binv, imm4Val),
      ParticleOpcodes.bget: (AluOps.bget, null),
      ParticleOpcodes.bgetImm4: (AluOps.bget, imm4Val),
      ParticleOpcodes.rev32: (AluOps.rev32, null),
      ParticleOpcodes.slt: (AluOps.slt, null),
      ParticleOpcodes.sltImm4: (AluOps.slt, imm4Val),
      ParticleOpcodes.sltNegImm4: (AluOps.slt, negImm4Val),
      ParticleOpcodes.sltR14Imm8: (AluOps.slt, imm8Val),
      ParticleOpcodes.sltR14NegImm8: (AluOps.slt, negImm8Val),
      ParticleOpcodes.sslt: (AluOps.sslt, null),
      ParticleOpcodes.ssltImm4: (AluOps.sslt, imm4SVal),
      ParticleOpcodes.ssltNegImm4: (AluOps.sslt, negImm4Val),
      ParticleOpcodes.ssltR14Imm8: (AluOps.sslt, xImm8.signExtend(32)),
      ParticleOpcodes.ssltR14NegImm8: (AluOps.sslt, negImm8Val),
      ParticleOpcodes.seq: (AluOps.seq, null),
      ParticleOpcodes.sne: (AluOps.sne, null),
      ParticleOpcodes.sle: (AluOps.sle, null),
      ParticleOpcodes.ssle: (AluOps.ssle, null),
    };
    const aluR14Ops = [
      ParticleOpcodes.sltR14Imm8, ParticleOpcodes.sltR14NegImm8,
      ParticleOpcodes.ssltR14Imm8, ParticleOpcodes.ssltR14NegImm8,
    ];
    final xAluOp = Logic(name: 'xAluOp', width: 5);
    final xAluUseImm = Logic(name: 'xAluUseImm');
    final xAluImm = Logic(name: 'xAluImm', width: 32);
    Combinational([
      xAluOp < Const(AluOps.add, width: 5),
      xAluUseImm < Const(0),
      xAluImm < c32(0),
      Case(xOpcode, [
        for (final e in aluTable.entries)
          CaseItem(Const(e.key, width: 8), [
            xAluOp < Const(e.value.$1, width: 5),
            if (e.value.$2 != null) ...[
              xAluUseImm < Const(1),
              xAluImm < e.value.$2!,
            ],
          ]),
        if (config.enableImmBextr)
          CaseItem(Const(ParticleOpcodes.bextrImm, width: 8), [
            xAluOp <
                mux<Logic>(xImm16[15], Const(AluOps.sbextr, width: 5),
                    Const(AluOps.bextr, width: 5)),
            xAluUseImm < Const(1),
            xAluImm < xImm16.zeroExtend(32),
          ]),
        // The multiply's and divide's immediate forms: B the immediate
        for (final (code, signed) in [
          if (config.enableMultiplier) ...[
            (ParticleOpcodes.mullImm4, false),
            (ParticleOpcodes.mulhImm4, false),
            (ParticleOpcodes.smulhImm4, true),
            (ParticleOpcodes.mulhsuImm4, false),
          ],
          if (config.enableDivider) ...[
            (ParticleOpcodes.divImm4, false),
            (ParticleOpcodes.modImm4, false),
            (ParticleOpcodes.sdivImm4, true),
            (ParticleOpcodes.smodImm4, true),
          ],
        ])
          CaseItem(Const(code, width: 8), [
            xAluUseImm < Const(1),
            xAluImm < (signed ? imm4SVal : imm4Val),
          ]),
      ]),
    ]);
    final xAluRr = xAny([
      ...aluTable.keys.where((k) => !aluR14Ops.contains(k)),
      if (config.enableImmBextr) ParticleOpcodes.bextrImm,
    ]);
    final xAluR14 = xAny(aluR14Ops);

    // Multiply and divide (561, 562)
    final xMul = config.enableMultiplier ? xAny(mulOps) : Const(0);
    final xMulASigned = xAny([
      ParticleOpcodes.smulh, ParticleOpcodes.mulhsu,
      ParticleOpcodes.smulhImm4, ParticleOpcodes.mulhsuImm4,
    ]);
    final xMulBSigned =
        xAny([ParticleOpcodes.smulh, ParticleOpcodes.smulhImm4]);
    final xMulHigh =
        ~xAny([ParticleOpcodes.mull, ParticleOpcodes.mullImm4]);
    final xDiv = config.enableDivider ? xAny(divOps) : Const(0);
    final xDivSigned = xAny([
      ParticleOpcodes.sdiv, ParticleOpcodes.smod,
      ParticleOpcodes.sdivImm4, ParticleOpcodes.smodImm4,
    ]);
    final xDivRem = xAny([
      ParticleOpcodes.mod, ParticleOpcodes.modImm4,
      ParticleOpcodes.smod, ParticleOpcodes.smodImm4,
    ]);
    // The shadow bank (563)
    final xXchg =
        config.enableShadowBank ? xOp(ParticleOpcodes.xchg) : Const(0);
    final xXchgAll =
        config.enableShadowBank ? xOp(ParticleOpcodes.xchgAll) : Const(0);
    final xXchgMost =
        config.enableShadowBank ? xOp(ParticleOpcodes.xchgMost) : Const(0);

    // Constants (result known in ID)
    final cpuinfoItems = <int, int>{
      ParticleCpuInfo.id: ParticleCpuInfo.idValue,
      ParticleCpuInfo.version: ParticleCpuInfo.versionValue,
      ParticleCpuInfo.coreId: config.coreId,
      ParticleCpuInfo.tcmBytes: config.tcmSizeBytes,
      ParticleCpuInfo.clockKhz: config.systemClockHz ~/ 1000,
      ParticleCpuInfo.counts: config.cpuinfoCounts,
      ParticleCpuInfo.caps0: config.cpuinfoCaps0,
      ParticleCpuInfo.caps1: 0,
    };
    final xConst = Logic(name: 'xConst', width: 32);
    Combinational([
      xConst < c32(0),
      Case(xOpcode, [
        CaseItem(Const(ParticleOpcodes.ldImm4, width: 8), [xConst < imm4Val]),
        CaseItem(Const(ParticleOpcodes.ldNegImm4, width: 8), [xConst < negImm4Val]),
        CaseItem(Const(ParticleOpcodes.ldImm8, width: 8), [xConst < imm8Val]),
        CaseItem(Const(ParticleOpcodes.ldNegImm8, width: 8), [xConst < negImm8Val]),
        CaseItem(Const(ParticleOpcodes.ldi, width: 8), [xConst < xImm16.zeroExtend(32)]),
        CaseItem(Const(ParticleOpcodes.ldis, width: 8), [xConst < xImm16.signExtend(32)]),
        CaseItem(Const(ParticleOpcodes.cpuinfo, width: 8), [
          Case(xImm4, [
            for (final e in cpuinfoItems.entries)
              CaseItem(Const(e.key, width: 4), [xConst < c32(e.value)]),
          ]),
        ]),
      ]),
    ]);
    final xConstOp = xAny([
      ParticleOpcodes.ldImm4, ParticleOpcodes.ldNegImm4, ParticleOpcodes.ldi,
      ParticleOpcodes.ldis, ParticleOpcodes.cpuinfo,
    ]);
    final xConstR14 = xAny([ParticleOpcodes.ldImm8, ParticleOpcodes.ldNegImm8]);

    // Memory
    final xGroup = xOpcode.slice(7, 4);
    final xMode = xOpcode.slice(3, 0);
    final xMemGroup = xGroup.eq(c4(1)) | xGroup.eq(c4(2)) | xGroup.eq(c4(3));
    final xLoad = (xMemGroup & xMode.lte(c4(4))).named('xLoad');
    final xStore = (xMemGroup & xMode.gte(c4(5)) & xMode.lte(c4(9))).named('xStore');
    final xTas = xOp(ParticleOpcodes.tas);
    final xModeOfs = mux<Logic>(xStore, xMode - c4(5), xMode);
    final xPtr = config.enablePointerModes
        ? ((xLoad | xStore) & ~xModeOfs.eq(c4(0))).named('xPtr')
        : Const(0);
    final xPre = xModeOfs.eq(c4(1)) | xModeOfs.eq(c4(3));
    final xInc = xModeOfs.eq(c4(1)) | xModeOfs.eq(c4(2));
    final xSize = mux<Logic>(xTas, Const(2, width: 2),
        mux<Logic>(xGroup.eq(c4(1)), Const(0, width: 2),
            mux<Logic>(xGroup.eq(c4(2)), Const(1, width: 2), Const(2, width: 2))));
    final xPtrReg = mux<Logic>(xStore, xRr, xRl);
    final xStepSize = mux<Logic>(xSize.eq(Const(0, width: 2)), c32(1),
        mux<Logic>(xSize.eq(Const(1, width: 2)), c32(2), c32(4)));

    // FIFO and MBOX
    final xFifo = [
      xOp(ParticleOpcodes.fifoR),
      xOp(ParticleOpcodes.fifoW),
      xOp(ParticleOpcodes.fifoStat),
      xOp(ParticleOpcodes.fifoTryR),
      xOp(ParticleOpcodes.fifoTryW),
      xOp(ParticleOpcodes.mbox),
      xOp(ParticleOpcodes.mboxR),
    ].rconcat();

    // Control transfers EX decides, and their offset source
    final xBrOff = Logic(name: 'xBrOff', width: 7);
    final xBrBack = Logic(name: 'xBrBack');
    final xBrCarry = Logic(name: 'xBrCarry');
    final xBrCond = Logic(name: 'xBrCond', width: 7);
    final xBrAbs = Logic(name: 'xBrAbs');
    final xBranch = Logic(name: 'xBranch');
    // Offsets: 0 imm8, 1 imm4, 2 Rl, 3 Rr, 4 JTBL (Rr << Rl[1:0]),
    // 5 disp16, 6 LEA (disp16 >> 1). Conditions: 0 always, 1 Z, 2 N, 3 P,
    // 4 NZ, 5 EQ, 6 NE.
    CaseItem br(int code, int off,
            {bool back = false, int cond = 0, bool carry = false}) =>
        CaseItem(Const(code, width: 8), [
          xBranch < Const(1),
          xBrOff < Const(1 << off, width: 7),
          xBrBack < c1(back),
          xBrCarry < c1(back || carry),
          xBrCond < Const(1 << cond, width: 7),
        ]);
    Combinational([
      xBranch < Const(0),
      xBrOff < Const(0, width: 7),
      xBrBack < Const(0),
      xBrCarry < Const(0),
      xBrCond < Const(1, width: 7),
      xBrAbs < Const(0),
      Case(xOpcode, [
        br(ParticleOpcodes.jtbl, 4, carry: true),
        br(ParticleOpcodes.branch, 3),
        br(ParticleOpcodes.rjump, 3),
        CaseItem(Const(ParticleOpcodes.jmp, width: 8),
            [xBranch < Const(1), xBrAbs < Const(1)]),
        CaseItem(Const(ParticleOpcodes.reti, width: 8),
            [xBranch < Const(1), xBrAbs < Const(1)]),
        br(ParticleOpcodes.fbraZR, 2, cond: 1),
        br(ParticleOpcodes.fbraNR, 2, cond: 2),
        br(ParticleOpcodes.fbraPR, 2, cond: 3),
        br(ParticleOpcodes.bbraZR, 2, back: true, cond: 1),
        br(ParticleOpcodes.bbraNR, 2, back: true, cond: 2),
        br(ParticleOpcodes.bbraPR, 2, back: true, cond: 3),
        br(ParticleOpcodes.fbraZImm4, 1, cond: 1),
        br(ParticleOpcodes.fbraNImm4, 1, cond: 2),
        br(ParticleOpcodes.fbraPImm4, 1, cond: 3),
        br(ParticleOpcodes.fbraNZImm4, 1, cond: 4),
        br(ParticleOpcodes.fbraZImm8, 0, cond: 1),
        br(ParticleOpcodes.fbraNImm8, 0, cond: 2),
        br(ParticleOpcodes.fbraPImm8, 0, cond: 3),
        br(ParticleOpcodes.fbraNZImm8, 0, cond: 4),
        br(ParticleOpcodes.bbraZImm4, 1, back: true, cond: 1),
        br(ParticleOpcodes.bbraNImm4, 1, back: true, cond: 2),
        br(ParticleOpcodes.bbraPImm4, 1, back: true, cond: 3),
        br(ParticleOpcodes.bbraNZImm4, 1, back: true, cond: 4),
        br(ParticleOpcodes.bbraZImm8, 0, back: true, cond: 1),
        br(ParticleOpcodes.bbraNImm8, 0, back: true, cond: 2),
        br(ParticleOpcodes.bbraPImm8, 0, back: true, cond: 3),
        br(ParticleOpcodes.bbraNZImm8, 0, back: true, cond: 4),
        if (config.enableLongBranches) ...[
          br(ParticleOpcodes.braDisp16, 5),
          br(ParticleOpcodes.rjumpDisp16, 5),
          br(ParticleOpcodes.braZDisp16, 5, cond: 1),
          br(ParticleOpcodes.braNZDisp16, 5, cond: 4),
          br(ParticleOpcodes.braNDisp16, 5, cond: 2),
          br(ParticleOpcodes.braPDisp16, 5, cond: 3),
          br(ParticleOpcodes.beqDisp16, 5, cond: 5),
          br(ParticleOpcodes.bneDisp16, 5, cond: 6),
          // LEA uses the adder, but doesn't branch
          CaseItem(Const(ParticleOpcodes.lea, width: 8), [
            xBrOff < Const(1 << 6, width: 7),
          ]),
        ],
      ]),
    ]);
    // The offset's constant part (553b): imm8, imm4, disp16, LEA's
    // disp16 >> 1; inverted for a backward branch
    Logic cTerm(int b, Logic v) => v & xBrOff[b].replicate(31);
    final xDisp16 = xImm16.signExtend(32);
    final xBrConstOff = ([
              cTerm(0, xImm8.zeroExtend(31)),
              cTerm(1, xRl.zeroExtend(31)),
              cTerm(5, xDisp16.getRange(0, 31)),
              cTerm(6, xDisp16.getRange(1, 32)),
            ].reduce((a, b) => a | b) ^
            (xBrBack & ~(xBrOff[2] | xBrOff[3] | xBrOff[4])).replicate(31))
        .named('xBrConstOff');

    // The unconditional imm8 branches: ID decides them
    final xFbra = xOp(ParticleOpcodes.fbraImm8);
    final xBbra = xOp(ParticleOpcodes.bbraImm8);
    final xIdBranch = (xFbra | xBbra).named('xIdBranch');
    // Their target, from registers: qPc +/- imm8 * 2
    final xIdOff = (xImm8.zeroExtend(32) << 1).named('xIdOff');
    // (deep core: one Kogge-Stone adder, the offset inverted for BBRA)
    // (deep core) Carry-select: the offset is under 1 KB, so the low 10
    // bits add and the high 22 are the PC's, or one more or one less, made
    // beside them from the skid register
    final idLo = ksAddCarry(idPc.getRange(0, 10),
        mux<Logic>(xBbra, ~xIdOff.getRange(0, 10), xIdOff.getRange(0, 10)), xBbra);
    final idPcHi = idPc.getRange(10, 32);
    final idHiInc = ksAddConst(idPcHi, 1);
    final idHiDec = ksAddConst(idPcHi, -1);
    final xIdTarget = [
      mux<Logic>(xBbra, mux<Logic>(idLo.carry, idPcHi, idHiDec),
          mux<Logic>(idLo.carry, idHiInc, idPcHi)),
      idLo.sum,
    ].concat().named('xIdTarget');

    final xLinkWrites = xAny([
      ParticleOpcodes.jmp, ParticleOpcodes.rjump,
      if (config.enableLongBranches) ParticleOpcodes.rjumpDisp16,
    ]);
    final xLink = mux<Logic>(
        config.enableLongBranches
            ? xOp(ParticleOpcodes.rjumpDisp16)
            : Const(0),
        ksAddConst(idPc, 4),
        ksAddConst(idPc, 2));

    // The result's source (one-hot): 0 ALU, 1 constant, 2 Rl (LD), 3 PUSH4,
    // 4 PUSH8, 5 link, 6 LEA, 7 Rr (TRYR)
    final xLea =
        config.enableLongBranches ? xOp(ParticleOpcodes.lea) : Const(0);
    final xRes = [
      xAluRr | xAluR14,
      xConstOp | xConstR14,
      xOp(ParticleOpcodes.ld),
      xOp(ParticleOpcodes.push4),
      xOp(ParticleOpcodes.push8),
      xLinkWrites,
      xLea,
      xOp(ParticleOpcodes.fifoTryR),
    ].rconcat();

    // Destinations. d1: the result; d2: a pointer update or TRYR's status.
    // (Deep core: a table on the opcode, made here from the same rules, so
    // synthesis sees one function of the opcode's 8 bits rather than a chain
    // of priority ifs.) d1: 0 none, 1 Rr, 2 R14, 3 Rl; and whether late
    const opLd = ParticleOpcodes.ld;
    final d1Rules = <(Iterable<int>, int, bool)>[
      ([
        ...aluTable.keys.where((k) => !aluR14Ops.contains(k)),
        if (config.enableImmBextr) ParticleOpcodes.bextrImm,
        ParticleOpcodes.ldImm4, ParticleOpcodes.ldNegImm4, ParticleOpcodes.ldi,
        ParticleOpcodes.ldis, ParticleOpcodes.cpuinfo, opLd,
        ParticleOpcodes.push4,
      ], 1, false),
      ([
        ...aluR14Ops, ParticleOpcodes.ldImm8, ParticleOpcodes.ldNegImm8,
        ParticleOpcodes.push8,
      ], 2, false),
      ([
        ParticleOpcodes.ldi, ParticleOpcodes.ldis, ParticleOpcodes.jmp,
        ParticleOpcodes.rjump,
        if (config.enableLongBranches) ...[
          ParticleOpcodes.rjumpDisp16, ParticleOpcodes.lea,
        ],
      ], 3, false),
      // (loads: keep the register chosen so far, late)
      ([
        for (var g = 1; g <= 3; g++)
          for (var m = 0; m <= 4; m++) (g << 4) | m,
        ParticleOpcodes.fifoR, ParticleOpcodes.fifoTryR,
        ParticleOpcodes.fifoStat,
      ], -1, true),
      ([ParticleOpcodes.tas], 3, true),
      ([
        if (config.enableMultiplier) ...mulOps,
        if (config.enableDivider) ...divOps,
      ], -1, true),
      ([ParticleOpcodes.fifoTryW], 2, true),
      ([ParticleOpcodes.trapR, ParticleOpcodes.trapImm4], 2, false),
      // (deep core: the rotator's operations and CLZ, finished in MEM1)
      ([
        for (final e in aluTable.entries)
          if (deepLateOps.contains(e.value.$1)) e.key,
        if (config.enableImmBextr) ParticleOpcodes.bextrImm,
      ], -1, true),
    ];
    final d1Kind = List.filled(256, 0), d1Late = List.filled(256, false);
    for (final (codes, kind, late) in d1Rules) {
      for (final c in codes) {
        d1Kind[c] = kind < 0 ? (d1Kind[c] == 0 ? 1 : d1Kind[c]) : kind;
        if (late) d1Late[c] = true;
        if (kind < 0 && !late) d1Late[c] = false;
      }
    }
    final xD1Kind = opTable('xD1Kind', 2, (c) => d1Kind[c]);
    final xD1late = opTable('xD1late', 1, (c) => d1Late[c] ? 1 : 0);
    final xD1 = mux<Logic>(xD1Kind[1],
            mux<Logic>(xD1Kind[0], xRl, c4(14)), xRr)
        .named('xD1');
    final xD1v = (~xD1Kind.eq(0)).named('xD1v');
    // d2: a pointer mode's register (Rr for a store, else Rl) unless a load
    // through its own pointer (it keeps the loaded value); TRYR's status
    // into R14, late
    final ptrCodes = <int>{
      if (config.enablePointerModes)
        for (var g = 1; g <= 3; g++)
          for (var m = 1; m <= 9; m++)
            if (m != 5) (g << 4) | m,
    };
    final storeCodes2 = <int>{
      for (var g = 1; g <= 3; g++)
        for (var m = 5; m <= 9; m++) (g << 4) | m,
    };
    final loadCodes2 = <int>{
      for (var g = 1; g <= 3; g++)
        for (var m = 0; m <= 4; m++) (g << 4) | m,
    };
    // ptr, store, load, tryR
    final xD2Bits = opTable('xD2Bits', 4, (c) =>
        ptrCodes.contains(c) || c == ParticleOpcodes.fifoTryR
            ? (ptrCodes.contains(c) ? 1 : 0) |
                (storeCodes2.contains(c) ? 2 : 0) |
                (loadCodes2.contains(c) ? 4 : 0) |
                (c == ParticleOpcodes.fifoTryR ? 8 : 0)
            : 0);
    final xD2 = mux<Logic>(xD2Bits[3], c4(14), mux<Logic>(xD2Bits[1], xRr, xRl))
        .named('xD2');
    final xD2v = ((xD2Bits[0] & ~(xD2Bits[2] & xRr.eq(xRl))) | xD2Bits[3])
        .named('xD2v');
    final xD2late = xD2Bits[3];
    // Precompute 16-bit one-hot masks for Rr/Rl directly from raw instruction
    // fields in parallel with the opcode tables (MR4 buildSlotRegMask: removes
    // opTable -> mux(xD1/xD2) -> eq(0) -> shift(1 << r) from D1's critical path).
    Logic ohMask16(Logic r) =>
        [for (var i = 0; i < 16; i++) i == 0 ? Const(0) : r.eq(c4(i))].rconcat();
    final rrMask = ohMask16(xRr);
    final rlMask = ohMask16(xRl);
    final r14Mask = Const(1 << 14, width: 16);
    final xNotFault = ~xFault;
    final d1m = ((rrMask &
                (xD1Kind.eq(Const(1, width: 2)) & xNotFault).replicate(16)) |
            (r14Mask &
                (xD1Kind.eq(Const(2, width: 2)) & xNotFault).replicate(16)) |
            (rlMask &
                (xD1Kind.eq(Const(3, width: 2)) & xNotFault).replicate(16)))
        .named('d1m');
    final d2PtrEn = xD2Bits[0] & ~(xD2Bits[2] & xRr.eq(xRl)) & xNotFault;
    final d2m = ((r14Mask & (xD2Bits[3] & xNotFault).replicate(16)) |
            (rrMask & (d2PtrEn & xD2Bits[1]).replicate(16)) |
            (rlMask & (d2PtrEn & ~xD2Bits[1]).replicate(16)))
        .named('d2m');
    final xWm = (d1m | d2m).named('xWriteMask');
    final xLm = ((d1m & xD1late.replicate(16)) | (d2m & xD2late.replicate(16)))
        .named('xLateMask');
    // (591b) Staggered: ADD, SUB, NEG; half-capable (reading only its
    // operands' low halves in EX): those and the less-than comparisons;
    // subtracting: SUB, NEG and the comparisons
    final stagCodes = {
      for (final e in aluTable.entries)
        if (e.value.$1 == AluOps.add || e.value.$1 == AluOps.sub) e.key,
    };
    const cmpOps = [AluOps.slt, AluOps.sslt, AluOps.sle, AluOps.ssle];
    final cmpCodes = {
      for (final e in aluTable.entries)
        if (cmpOps.contains(e.value.$1)) e.key,
    };
    final subCodes = {
      for (final e in aluTable.entries)
        if (e.value.$1 == AluOps.sub || cmpOps.contains(e.value.$1)) e.key,
    };
    final xStag = opTable('xStag', 1, (c) => stagCodes.contains(c) ? 1 : 0);
    final xHalf = opTable('xHalf', 1,
        (c) => stagCodes.contains(c) || cmpCodes.contains(c) ? 1 : 0);
    final xSub = opTable('xSub', 1, (c) => subCodes.contains(c) ? 1 : 0);
    final xSm = (d1m & xStag.replicate(16)).named('xStagMask');

    // The sources each instruction reads (a source it doesn't read can't
    // stall it)
    // Predecode (552c): from a halfword alone, as it enters the queue
    final aluRrCodes = [
      ...aluTable.keys.where((k) => !aluR14Ops.contains(k)),
      if (config.enableImmBextr) ParticleOpcodes.bextrImm,
    ];
    final aluImmCodes = [
      ...aluTable.entries.where((e) => e.value.$2 != null).map((e) => e.key),
      if (config.enableImmBextr) ParticleOpcodes.bextrImm,
    ];
    const unaryCodes = [
      ParticleOpcodes.neg, ParticleOpcodes.notOp, ParticleOpcodes.nezOp,
      ParticleOpcodes.sext8, ParticleOpcodes.sext16, ParticleOpcodes.rev32,
    ];
    final loadCodes = [
      for (var g = 1; g <= 3; g++)
        for (var m = 0; m <= 4; m++) (g << 4) | m,
    ];
    final storeCodes = [
      for (var g = 1; g <= 3; g++)
        for (var m = 5; m <= 9; m++) (g << 4) | m,
    ];
    final noACodes = [
      ParticleOpcodes.ld, ParticleOpcodes.ldImm4, ParticleOpcodes.ldImm8,
      ParticleOpcodes.ldNegImm4, ParticleOpcodes.ldNegImm8,
      ParticleOpcodes.ldi, ParticleOpcodes.ldis,
      ParticleOpcodes.trapImm4, ParticleOpcodes.fbraImm8,
      ParticleOpcodes.bbraImm8, ParticleOpcodes.cpuinfo,
      ParticleOpcodes.ei, ParticleOpcodes.di, ParticleOpcodes.reti,
      ParticleOpcodes.waitOp, ParticleOpcodes.haltOp,
      ParticleOpcodes.fifoR, ParticleOpcodes.fifoStat,
      if (config.enableLongBranches) ...[
        ParticleOpcodes.lea, ParticleOpcodes.braDisp16,
        ParticleOpcodes.rjumpDisp16,
      ],
    ];
    final usesBCodes = {
      ParticleOpcodes.neg,
      ...aluRrCodes.where(
          (k) => !aluImmCodes.contains(k) && !unaryCodes.contains(k)),
      ...storeCodes, ParticleOpcodes.tas,
      if (config.enableMultiplier) ...[
        ParticleOpcodes.mull, ParticleOpcodes.mulh, ParticleOpcodes.smulh,
        ParticleOpcodes.mulhsu,
      ],
      if (config.enableDivider) ...[
        ParticleOpcodes.div, ParticleOpcodes.mod, ParticleOpcodes.sdiv,
        ParticleOpcodes.smod,
      ],
      ParticleOpcodes.ld, ParticleOpcodes.fbraZR, ParticleOpcodes.fbraNR,
      ParticleOpcodes.fbraPR, ParticleOpcodes.bbraZR, ParticleOpcodes.bbraNR,
      ParticleOpcodes.bbraPR, ParticleOpcodes.fifoR, ParticleOpcodes.fifoW,
      ParticleOpcodes.fifoStat, ParticleOpcodes.fifoTryR,
      ParticleOpcodes.fifoTryW, ParticleOpcodes.mboxR,
      if (config.enableLongBranches) ...[
        ParticleOpcodes.beqDisp16, ParticleOpcodes.bneDisp16,
      ],
    };
    // Loads, CLZ and BEXTR imm read Rl as A (554b, g)
    final aFromRlCodes = [
      ...loadCodes,
      ParticleOpcodes.clz,
      if (config.enableImmBextr) ParticleOpcodes.bextrImm,
    ];
    const regBrACodes = [
      ParticleOpcodes.branch, ParticleOpcodes.rjump, ParticleOpcodes.jtbl,
    ];
    const regBrBCodes = [
      ParticleOpcodes.fbraZR, ParticleOpcodes.fbraNR, ParticleOpcodes.fbraPR,
      ParticleOpcodes.bbraZR, ParticleOpcodes.bbraNR, ParticleOpcodes.bbraPR,
    ];
    ({
      Logic srcA,
      Logic usesA,
      Logic usesB,
      Logic two,
      Logic regBrA,
      Logic regBrB,
      Logic ser,
    }) predecode(Logic half) {
      final opc = half.slice(15, 8);
      Logic anyOf(Iterable<int> codes) => codes
          .map((c) => opc.eq(Const(c, width: 8)))
          .fold<Logic>(Const(0), (a, b) => a | b);
      return (
        srcA: mux<Logic>(anyOf(readsR14), c4(14),
            // (591b: NEG reads R0 as A)
            mux<Logic>(anyOf([ParticleOpcodes.neg]), c4(0),
            mux<Logic>(anyOf(aFromRlCodes), half.slice(3, 0), half.slice(7, 4)))),
        usesA: ~anyOf(noACodes),
        usesB: anyOf(usesBCodes),
        two: anyOf(twoWordOps),
        regBrA: anyOf(regBrACodes),
        regBrB: anyOf(regBrBCodes),
        ser: config.enableShadowBank
            ? anyOf([
                ParticleOpcodes.xchg, ParticleOpcodes.xchgAll,
                ParticleOpcodes.xchgMost,
              ])
            : Const(0),
      );
    }

    final xUsesA = sk[0].usesA;
    final xUsesB = sk[0].usesB;

    // =========================================================================
    // D2 (deep core): ID's decode, registered; register read, forwarding and
    // the hazard check from these registers
    // =========================================================================
    final d2Pairs = <(Logic, Logic)>[(d2Pc, idPc)];
    Logic d2(Logic x, String n) {
      final r = Logic(name: 'd2$n', width: x.width);
      d2Pairs.add((r, x));
      return r;
    }
    final iInst = d2(xInst, 'Inst');
    final iRr = d2(xRr, 'Rr');
    final iRl = d2(xRl, 'Rl');
    final iImm16 = d2(xImm16, 'Imm16');
    final iTwoWord = d2(xTwoWord, 'TwoWord');
    final iFault = d2(xFault, 'Fault');
    final iSrcA = d2(xSrcA, 'SrcA');
    final iSrcB = d2(xSrcB, 'SrcB');
    final iAluOp = d2(xAluOp, 'AluOp');
    final iAluOH = d2(
        [for (var o = 0; o < 32; o++) xAluOp.eq(Const(o, width: 5))].rconcat(),
        'AluOneHot');
    final iAluUseImm = d2(xAluUseImm, 'AluUseImm');
    final iAluImm = d2(xAluImm, 'AluImm');
    final iMul = d2(xMul, 'Mul');
    final iMulASigned = d2(xMulASigned, 'MulASigned');
    final iMulBSigned = d2(xMulBSigned, 'MulBSigned');
    final iMulHigh = d2(xMulHigh, 'MulHigh');
    final iDiv = d2(xDiv, 'Div');
    final iDivSigned = d2(xDivSigned, 'DivSigned');
    final iDivRem = d2(xDivRem, 'DivRem');
    final iXchg = d2(xXchg, 'Xchg');
    final iXchgAll = d2(xXchgAll, 'XchgAll');
    final iXchgMost = d2(xXchgMost, 'XchgMost');
    final iConst = d2(xConst, 'Const');
    final iLoad = d2(xLoad, 'Load');
    final iStore = d2(xStore, 'Store');
    final iTas = d2(xTas, 'Tas');
    final iPtr = d2(xPtr, 'Ptr');
    final iPre = d2(xPre, 'Pre');
    final iInc = d2(xInc, 'Inc');
    final iSize = d2(xSize, 'Size');
    final iStepSize = d2(xStepSize, 'StepSize');
    final iFifo = d2(xFifo, 'Fifo');
    final iBrOff = d2(xBrOff, 'BrOff');
    final iBrBack = d2(xBrBack, 'BrBack');
    final iBrCarry = d2(xBrCarry, 'BrCarry');
    final iBrCond = d2(xBrCond, 'BrCond');
    final iBrAbs = d2(xBrAbs, 'BrAbs');
    final iBranch = d2(xBranch, 'Branch');
    final iBrConstOff = d2(xBrConstOff, 'BrConstOff');
    final iIdBranch = d2(xIdBranch, 'IdBranch');
    final iIdTarget = d2(xIdTarget, 'IdTarget');
    final iLinkWrites = d2(xLinkWrites, 'LinkWrites');
    final iLink = d2(xLink, 'Link');
    final iRes = d2(xRes, 'Res');
    final iD1 = d2(xD1, 'D1');
    final iD1late = d2(xD1late, 'D1late');
    final iD2 = d2(xD2, 'D2');
    final iD2late = d2(xD2late, 'D2late');
    final xD1vReal = xD1v & ~xD1.eq(0);
    final xD2vReal = xD2v & ~xD2.eq(0);
    final iD1vReal = d2(xD1vReal, 'D1vReal');
    final iD2vReal = d2(xD2vReal, 'D2vReal');
    final iWm = d2(xWm, 'Wm');
    final iLm = d2(xLm, 'Lm');
    final iStag = d2(xStag, 'Stag');
    final iHalf = d2(xHalf, 'Half');
    final iSub = d2(xSub, 'Sub');
    final iSm = d2(xSm, 'Sm');
    final iUsesA = d2(xUsesA, 'UsesA');
    final iUsesB = d2(xUsesB, 'UsesB');
    final iPc = d2Pc;
    final iPredMark = btb ? d2(sk[0].pred, 'PredMark') : Const(0);
    final iPredTarget = btb ? d2(sk[0].predTgt, 'PredTgt') : Const(0, width: hwBits);
    // (596a) The next instruction's PC (a predicted transfer not taken
    // goes on there)
    final iNextPc = btb
        ? d2(mux<Logic>(sk[0].two & ~idFault, ksAddConst(idPc, 4), ksAddConst(idPc, 2)),
            'NextPc')
        : c32(0);
    // The registers whose late writer would stall it (its sources), and
    // whose writer in EX would (a register-relative branch's offset), one-hot
    // without R0
    Logic ohNo0(Logic r) => (Const(1, width: 16) << r.zeroExtend(16)) & Const(0xFFFE, width: 16);
    final iLateSel = d2(
        (ohNo0(xSrcA) & xUsesA.replicate(16)) | (ohNo0(xSrcB) & xUsesB.replicate(16)),
        'LateSel');
    final iBrSel = d2(
        (ohNo0(xSrcA) & sk[0].regBrA.replicate(16)) |
            (ohNo0(xSrcB) & sk[0].regBrB.replicate(16)),
        'BrSel');
    final iFetchFault = d2(idFault, 'FetchFault');
    final iRegBrA = d2(sk[0].regBrA, 'RegBrA');
    final iRegBrB = d2(sk[0].regBrB, 'RegBrB');
    final iSer = d2(sk[0].ser, 'Ser');
    // An instruction is ready in D2
    final iReady = (d2Valid & ~rValid).named('iReady');
    final iOpcode = iInst.slice(15, 8);
    Logic iOp(int code) => iOpcode.eq(Const(code, width: 8));
    // D1's instruction goes to D2 when D2 is empty or its instruction leaves
    final d1Ready = (~skCount.eq(0) & ~rValid).named('d1Ready');

    // Register read, with WB's writes (this cycle's) bypassed
    Logic readReg(Logic s) {
      final rf = Logic(name: 'rfRead', width: 32);
      Combinational([
        rf < c32(0),
        Case(s, [
          for (var i = 1; i < 16; i++) CaseItem(c4(i), [rf < regs[i]]),
        ]),
      ]);
      // (590a) W2's load, older than WB's writes
      // (deep core) As one AND-OR, its selects (from register numbers, all
      // early) excluding each other, so a load's value from W2 passes one
      // level rather than three multiplexers
      Logic term(Logic en, Logic v) => v & en.replicate(32);
      final hWb2 = wbD2v & wbD2.eq(s);
      final hWb1 = ~hWb2 & wbD1v & ~wbMemL & wbD1.eq(s);
      final hW2 = ldLate ? ~hWb2 & ~hWb1 & w2Valid & w2D1.eq(s) : Const(0);
      return [
        term(hWb2, wbR2),
        term(hWb1, wbVal1),
        if (ldLate) term(hW2, w2Val),
        term(~hWb2 & ~hWb1 & ~hW2, rf),
      ].reduce((a, b) => a | b);
    }

    // Forwarding: the youngest writer of each source among EX, MEM1 and
    // MEM2. A writer now in MEM1 or MEM2 has its value already: ID forwards
    // it into the operand register (554a). A writer now in EX will be in
    // MEM1: EX forwards from there. A late value from EX or MEM1 isn't ready
    // by then: the masks below stall ID.
    ({Logic sel, Logic val, Logic pend}) source(Logic s, Logic uses, Logic rf) {
      final real = uses & ~s.eq(0);
      Logic hit(Logic v, Logic live, Logic d) => live & v & d.eq(s);
      final e2 = hit(exD2v, exLive, exD2), e1 = hit(exD1v, exLive, exD1);
      final a2 = hit(m1D2v, m1Live, m1D2), a1 = hit(m1D1v, m1Live, m1D1);
      final b2 = hit(m2D2v, m2Valid, m2D2), b1 = hit(m2D1v, m2Valid, m2D1);
      final inE = e2 | e1, inA = a2 | a1;
      // EX's selects: MEM1's r2, r1, or the operand
      final sel = [
        real & e2,
        real & ~e2 & e1,
        ~(real & inE),
      ].rconcat();
      Logic term(Logic en, Logic v) => v & en.replicate(32);
      final val = [
        term(a2, m1R2),
        term(~a2 & a1, m1R1),
        term(~inA & b2, m2R2),
        term(~inA & ~b2 & b1, m2R1Out),
        term(~inA & ~b2 & ~b1, rf),
      ].reduce((x, y) => x | y);
      // (591b) A staggered value whose high half isn't final: its writer
      // is in EX, or in MEM1 (MEM2 has it from the cycle after)
      final pend = (real & ~e2 & e1 & exStag) |
          (real & ~inE & ~a2 & a1 & m1Stag);
      return (sel: sel, val: val, pend: pend);
    }

    final srcA = source(iSrcA, iUsesA, readReg(iSrcA));
    final srcB = source(iSrcB, iUsesB, readReg(iSrcB));
    // B as EX gets it: an ALU immediate, or the register forwarded
    final iBVal = mux<Logic>(iAluUseImm, iAluImm, srcB.val).named('iBVal');
    // (591b) Only a half-capable instruction takes a pending value; any
    // other waits for it (below)
    final iAPend = (iHalf & srcA.pend).named('iAPend');
    final iBPend = (iHalf & ~iAluUseImm & srcB.pend).named('iBPend');
    final iLeft = (iAluOp.eq(Const(AluOps.shiftl, width: 5)) |
            iAluOp.eq(Const(AluOps.rotl, width: 5)))
        .named('iLeft');
    // The stall (552b): the registers whose youngest writer in EX or MEM1
    // is late, picked by the sources
    final lateMask =
        (exLm |
                (m1Lm & ~exWm) |
                (m2Lm & ~exWm & ~m1Wm) |
                (ldLate ? wbLm & ~exWm & ~m1Wm & ~m2Wm : Const(0, width: 16)))
            .named('lateMask');
    // Nothing in flight, for XCHG (563)
    final exMayRedirect = Logic(name: 'exMayRedirect');
    final pipeEmpty =
        (~exValid & ~m1Valid & ~m2Valid & ~wbD1v & ~wbD2v & ~w2Valid)
            .named('pipeEmpty');
    // XCHG's swap (deep core): which registers, registered as it leaves ID
    // and swapped the cycle after, so the swap isn't on ID's decode path;
    // the instruction behind it waits that cycle
    final swapMask = Logic(name: 'swapMask', width: 16);
    Logic bitAt(Logic mask, Logic s) {
      final r = Logic(name: 'maskAt', width: 1);
      Combinational([
        r < Const(0),
        Case(s, [
          for (var i = 1; i < 16; i++) CaseItem(c4(i), [r < mask[i]]),
        ]),
      ]);
      return r;
    }

    // A register-relative branch takes its offset unforwarded (554d): it
    // waits a cycle when EX writes the offset's register
    // (deep core: the sources as one-hot masks, made in D1, so the check
    // is an AND-OR)
    // (591b) A staggered result in EX or MEM1 is late to all but a
    // half-capable instruction
    final stagMask = (exSm | (m1Sm & ~exWm)).named('stagMask');
    final iStall = ((lateMask & iLateSel).or() |
            (~iHalf & (stagMask & iLateSel).or()) |
            (exWm & iBrSel).or() |
            (iSer & ~pipeEmpty) |
            // (deep core: an FBRA/BBRA imm8 waits while EX may redirect)
            (iIdBranch & exMayRedirect) |
            (config.enableShadowBank ? swapMask.or() : Const(0)))
        .named('iStall');


    // ID advances into EX
    // Branch prediction (582): the mark on the instruction's last halfword;
    // a mark on the first halfword of a 2-word instruction means its second
    // isn't (fetch went on at a target): it is refetched, not taken
    // (596a) The mark, carried from AL
    final idAdvance =
        (iReady & ~iStall & ~hold & ~mboxWant).named('idAdvance');
    // An MBOX trap taken in ID: EX empty, nothing stalled in MEM1 (564)
    final mboxAtId =
        (mboxWant & ~mboxAbandon & ~rValid & ~exValid).named('mboxAtId');
    // XCHG*: swapped as they leave ID (the pipeline is empty)
    final swapNow = (idAdvance & ~iFault).named('swapNow');

    // =========================================================================
    // EX
    // =========================================================================
    // One-hot, so an AND-OR rather than a chain of muxes
    Logic pick(Logic sel, Logic reg) {
      Logic term(Logic en, Logic v) => v & en.replicate(32);
      return term(sel[0], m1R2) | term(sel[1], m1R1) | term(sel[2], reg);
    }
    final valA = pick(exFa, exA).named('valA');
    // Dedicated kept-hierarchy mirror of exFa for pointer/address/bounds/
    // redirect paths so exFa buffering is cut in half (MR4 row 44).
    final exFaPtrD = Logic(name: 'exFaPtrD', width: 3);
    final exFaPtr = ParticleKeepReg(
      clk, reset, sdiv ? coreRun : Const(1), exFaPtrD,
      name: 'exFaPtr_reg',
    ).q;
    final valAPtr = pick(exFaPtr, exA).named('valAPtr');
    // Dedicated kept-hierarchy mirror of exFa for branch condition checks
    // (isZero/isNeg/isEq -> condMet -> brTaken -> redirectTarget).
    final exFaBr = ParticleKeepReg(
      clk, reset, sdiv ? coreRun : Const(1), exFaPtrD,
      name: 'exFaBr_reg',
    ).q;
    final valABr = pick(exFaBr, exA).named('valABr');
    exFaPtrD <= mux<Logic>(hold, Const(1 << 2, width: 3), srcA.sel);
    final valB = pick(exFb, exB).named('valB');

    // (591b) A pending operand's high half: MEM2 has it once its writer
    // has left MEM1 (a writer of the register still in MEM1 is the one)
    final aInM1 = (m1Valid & m1D1v & m1D1.eq(exASrc)).named('aPendInM1');
    final bInM1 = (m1Valid & m1D1v & m1D1.eq(exBSrc)).named('bPendInM1');
    final aInM2 =
        (m2Valid & m2D1v & m2D1.eq(exASrc) & ~aInM1).named('aPendInM2');
    final bInM2 =
        (m2Valid & m2D1v & m2D1.eq(exBSrc) & ~bInM1).named('bPendInM2');
    final aHiNow = mux<Logic>(exAPend & aInM2, m2R1.slice(31, 16),
            valA.slice(31, 16))
        .named('aHiNow');
    final bHiNow = mux<Logic>(exBPend & bInM2, m2R1.slice(31, 16),
            valB.slice(31, 16))
        .named('bHiNow');
    // The low half: ADD, SUB (and NEG, as 0 - Rr), and the comparisons'
    final stagLo = ksAddCarry(valA.slice(15, 0),
        valB.slice(15, 0) ^ exSub.replicate(16), exSub);
    final eqLo = valA.slice(15, 0).eq(valB.slice(15, 0)).named('eqLo');

    // The rotator's amount, forwarded like B but from values inverted
    // already for a left shift (556b)
    final shAmtX = Logic(name: 'shAmtX', width: 5);
    {
      Logic term(Logic en, Logic v) => v & en.replicate(5);
      final l5 = exLeft.replicate(5);
      shAmtX <= term(exFb[0], m1R2.slice(4, 0) ^ l5) |
          term(exFb[1], m1R1.slice(4, 0) ^ l5) |
          term(exFb[2], exShAmt);
    }
    final alu = ParticleAlu(
      // ID put an immediate in B, and Rl in A for CLZ and BEXTR imm (554b)
      operandA: valA,
      operandB: valB,
      aluOp: exAluOp,
      aluOneHot: exAluOH,
      withAdder: false,
      shiftAmount: shAmtX,
      fieldTopIndex: exTopIdx,
      fieldLenNonZero: exLenNz,
      // (deep core: the one-cycle operations; the rotator's and CLZ in MEM1)
      part: AluPart.early,
    );
    final exAluLate = deepLateOps
        .map((o) => exAluOH[o])
        .reduce((a, b) => a | b)
        .named('exAluLate');
    // The rotator's first stages (a left rotate goes right by 1, then by
    // the inverted amount), and its masks, for MEM1
    Logic exOp(int o) => exAluOH[o];
    var exRotV = ParticleRotateStage(valA, exLeft, 1, name: 'deep_rot_left').y;
    for (var k = 0; k < 3; k++) {
      exRotV = ParticleRotateStage(exRotV, shAmtX[k], 1 << k, name: 'deep_rot$k').y;
    }
    final exRot = exRotV.named('exRot');
    final shS = valB.getRange(0, 5);
    final shLen = valB.getRange(5, 10);
    final leftMaskBits = [for (var i = 0; i < 32; i++) shS.lte(Const(i, width: 5))];
    final leftMask = leftMaskBits.rconcat();
    final rightMask = leftMaskBits.concat();
    final lenMask = [for (var i = 0; i < 32; i++) Const(i, width: 5).lt(shLen)].rconcat();
    final exIsBextr = exOp(AluOps.bextr) | exOp(AluOps.sbextr);
    final exShMask = mux<Logic>(exOp(AluOps.shiftl), leftMask,
            mux<Logic>(exOp(AluOps.rotl) | exOp(AluOps.rotr), c32(0xFFFFFFFF),
                mux<Logic>(exIsBextr, rightMask & lenMask, rightMask)))
        .named('exShMask');
    final fieldTop = valA[exTopIdx.getRange(0, 5)] & ~exTopIdx[5] & exLenNz;
    final exShFill = ((~rightMask & (exOp(AluOps.ashiftr) & valA[31]).replicate(32)) |
            (~lenMask & (exOp(AluOps.sbextr) & fieldTop).replicate(32)))
        .named('exShFill');
    final exLateKind = [
      exOp(AluOps.shiftl) | exOp(AluOps.shiftr) | exOp(AluOps.ashiftr) |
          exOp(AluOps.rotl) | exOp(AluOps.rotr) | exIsBextr,
      exOp(AluOps.bget),
      exOp(AluOps.clz),
    ].rconcat().named('exLateKind');

    // Memory
    // The pointer is A (554g: ID makes Rl A for loads); its step, +/- the
    // size, came from ID
    // (deep core) Six constant adds, picked by the step: each is a short
    // carry chain, not a 32-bit adder
    final ptrAdds = [
      for (final step in [1, 2, 4, -1, -2, -4]) ksAddConst(valAPtr, step),
    ];
    final newPtr = [
      for (var k = 0; k < 6; k++) ptrAdds[k] & exStepOH[k].replicate(32),
    ].reduce((a, b) => a | b).named('newPtr');
    // The address's window, I/O, and NI checks, computed directly from
    // valAPtr against constant-shifted bounds in parallel with ptrAdds (0 adder
    // delay on m1InWin, m1Io, and m1NiR).
    const ptrSteps = [1, 2, 4, -1, -2, -4];
    Logic isIo(Logic a) => a.getRange(28, 32).eq(Const(0xF, width: 4));
    Logic inRangeShifted(Logic a, int lo, int hi, int step) {
      final loS = (lo - step) & 0xFFFFFFFF;
      final hiS = (hi - step) & 0xFFFFFFFF;
      return loS <= hiS
          ? a.gte(c32(loS)) & a.lte(c32(hiS))
          : a.gte(c32(loS)) | a.lte(c32(hiS));
    }
    Logic checkEffPre(Logic Function(Logic) base, Logic Function(Logic, int) shifted) =>
        mux<Logic>(
            exPtr & exPre,
            [
              for (var k = 0; k < ptrSteps.length; k++)
                shifted(valAPtr, ptrSteps[k]) & exStepOH[k],
            ].reduce((a, b) => a | b),
            base(valAPtr));
    Logic checkEqK(int k) => checkEffPre(
          (a) => a.eq(c32(k)),
          (a, step) => a.eq(c32((k - step) & 0xFFFFFFFF)),
        );
    Logic checkInWinEff() => checkEffPre(
          inWindow,
          (a, step) => inRangeShifted(a, trapBase, config.imemBytes - 1, step),
        );
    Logic checkIsIoEff() => checkEffPre(
          isIo,
          (a, step) => inRangeShifted(a, 0xF0000000, 0xFFFFFFFF, step),
        );
    final effAddr = mux<Logic>(exPtr & exPre, newPtr, valAPtr).named('effAddr');
    // A store's lanes and mask (586a). A store through Rr == Rl stores the
    // new pointer (554f)
    final exLane = effAddr.slice(1, 0);
    final exStoreData =
        mux<Logic>(exSelfPtr, newPtr, valB).named('exStoreData');
    final exStData = Logic(name: 'exStData', width: 32);
    final exStMask = Logic(name: 'exStMask', width: 32);
    Combinational([
      If(exSize.eq(Const(2, width: 2)), then: [
        exStMask < c32(0xFFFFFFFF),
        exStData < exStoreData,
      ], orElse: [
        If(exSize.eq(Const(1, width: 2)), then: [
          exStMask < mux<Logic>(exLane[1], c32(0xFFFF0000), c32(0x0000FFFF)),
          exStData < [exStoreData.slice(15, 0), exStoreData.slice(15, 0)].concat(),
        ], orElse: [
          exStMask < (c32(0xFF) << (exLane.zeroExtend(32) << 3)),
          exStData < exStoreData.slice(7, 0).replicate(4),
        ]),
      ]),
    ]);
    final memAccess = exLoad | exStore | exTas;
    // (deep core: from the address's low two bits alone, not the adder)
    final effLow = mux<Logic>(exPtr & exPre,
        valAPtr.slice(1, 0) + exPtrStep.slice(1, 0), valAPtr.slice(1, 0));
    final misaligned = (memAccess &
            ((exSize.eq(Const(1, width: 2)) & effLow[0]) |
                (exSize.eq(Const(2, width: 2)) & ~effLow.eq(0))))
        .named('misaligned');

    // Branches: one adder on halfwords, pc/2 + offset (+1 for JTBL), or
    // pc/2 - offset
    // The offset: the constant part from ID (inverted there for a backward
    // branch), or one from a register, unforwarded (554d), picked by ID's
    // one-hot select (555a): Rr << 0..3 (JTBL's Rr << Rl[1:0]), Rl, ~Rl
    Logic offTerm(int b, Logic v) => v.getRange(0, 31) & exOffSel[b].replicate(31);
    final offsetX = [
      for (var k = 0; k < 4; k++) offTerm(k, exA << k),
      offTerm(4, exB),
      offTerm(5, ~exB),
      exBrConstOff,
    ].reduce((a, b) => a | b).named('brOffsetX');
    // (deep core) A constant offset's target came from D2; a register
    // offset's is made here and redirects from MEM1
    final exRegBr = (exBranch & exOffSel.or()).named('exRegBr');
    final regLo = ksAddCarry(exPc.getRange(1, 17), offsetX.getRange(0, 16), exBrCarry);
    m1LateTarget <= [
      ksAdd(m1LatePcHi, m1LateOffHi, m1LateC),
      m1LateLo,
      m1LatePc0,
    ].concat();
    final relTarget = [exConstSum, exPc[0]].concat();
    final leaAddr = [exConstSum, exImm16[0]].concat();
    final isZero = valABr.eq(0);
    final isNeg = valABr[31];
    final isEq = (valABr ^ valB).eq(0);
    final condMet = (exBrCond[0] |
            (exBrCond[1] & isZero) |
            (exBrCond[2] & isNeg) |
            (exBrCond[3] & ~isNeg & ~isZero) |
            (exBrCond[4] & ~isZero) |
            (exBrCond[5] & isEq) |
            (exBrCond[6] & ~isEq))
        .named('condMet');
    final brTaken = (exBranch & condMet).named('brTaken');
    // Only an absolute target (JMP, RETI) can be odd: a relative one keeps
    // the PC's bit 0, always 0 (555b)
    final absTarget = mux<Logic>(exReti, epc, valAPtr).named('absTarget');
    final brTarget = mux<Logic>(exBrAbs, absTarget, relTarget).named('brTarget');
    final oddTarget = (brTaken & exBrAbs & absTarget[0]).named('oddTarget');

    // The result (early)
    // One-hot (553b)
    Logic resTerm(int b, Logic v) => v & exRes[b].replicate(32);
    final result1 = [
      resTerm(0, alu.result),
      // (591b) the staggered add's low half; MEM1 adds the high
      stagLo.sum.zeroExtend(32) & exStag.replicate(32),
      resTerm(1, exConst),
      resTerm(2, valB),
      resTerm(3, (valA << 4) | exRl.zeroExtend(32)),
      resTerm(4, (valA << 8) | exImm16.slice(7, 0).zeroExtend(32)),
      resTerm(5, exLink),
      resTerm(6, leaAddr),
      resTerm(7, valA),
    ].reduce((a, b) => a | b).named('exResult');

    // Traps and faults: the instruction does nothing but write R14 and
    // redirect
    // (an OR when the table's base has no bits where the vector goes)
    Logic vectorAddr(Logic vec) =>
        (trapBase & (15 << strideShift)) == 0
            ? c32(trapBase) | (vec.zeroExtend(32) << strideShift)
            : c32(trapBase) + (vec.zeroExtend(32) << strideShift);
    final vec14 = c32(trapBase + 14 * config.trapStrideBytes);
    final vec15 = c32(trapBase + 15 * config.trapStrideBytes);
    final exFaultAny = (exFault | (misaligned & ~exFault)).named('exFaultAny');
    final exception = (exFaultAny | exTrap).named('exception');
    m1FifoRHoldEn <= (sdiv ? coreRun & (exFire | ~hold) : (exFire | ~hold));
    m1FifoRHoldD <= exFire & ~exception & exFifo[0];
    final exR14 = mux<Logic>(exTrap & ~exFaultAny, exLink, exPc); // TRAP: PC + 2
    final exVector = mux<Logic>(exFault,
        mux<Logic>(exFaultVec14, vec14, vec15),
        mux<Logic>(misaligned, vec14,
            vectorAddr(mux<Logic>(exTrapImm, exRl, valA.slice(3, 0)))));
    // With prediction (582): only a wrong direction redirects here (a taken
    // transfer not predicted, a predicted one not taken: on to the next PC),
    // or a taken one to an odd address; MEM1 checks a predicted target
    // (596a) With prediction: a taken transfer not predicted (or to an odd
    // address), or a predicted one not taken (on to the next PC). A
    // predicted one is to the right target: only constant targets are in
    // the buffer, written by the instruction itself
    final exRedirect = (btb
            ? exception |
                (brTaken & ~exRegBr & (~exPred | oddTarget | (exBrAbs & ~exIsRet))) |
                (exBranch & ~brTaken & exPred)
            : exception | (brTaken & ~exRegBr))
        .named('exRedirect');
    // (deep core: the target doesn't wait for the decision; with no
    // redirect it isn't used)
    final exRedirectTo = (false
            ? c32(0)
            // (deep core) One AND-OR on selects that exclude each other:
            // the late ones (a misaligned access, an odd target, both from
            // the forwarded A) meet the targets once, not through three
            // multiplexers
            : () {
                Logic term(Logic en, Logic v) => v & en.replicate(32);
                final oddAbs = exBrAbs & absTarget[0];
                final s14 = (~exFault & misaligned) | (~exception & oddAbs);
                return [
                  term(exFault, mux<Logic>(exFaultVec14, vec14, vec15)),
                  term(s14, vec14),
                  term(~exFault & ~misaligned & exTrap,
                      vectorAddr(mux<Logic>(exTrapImm, exRl, valA.slice(3, 0)))),
                  term(~exception & ~oddAbs & (btb ? brTaken : Const(1)), brTarget),
                  // (596a) a predicted transfer not taken: the next PC
                  if (btb) term(~exception & ~brTaken, exFall),
                ].reduce((a, b) => a | b);
              }())
        .named('exRedirectTo');
    // EX holds something that may redirect (from registers): the redirect
    // target is then EX's, and ID's FBRA/BBRA imm8 waits a cycle
    exMayRedirect <=
        exValid & (exBranch | exTrap | exFault | exLoad | exStore | exTas);

    // =========================================================================
    // MEM1
    // =========================================================================
    // The access: the instruction memory's port in the window, else the
    // data memory's; byte and halfword stores write their lanes
    final m1Mem = m1MemOp();
    final m1Write = r3
        ? m1Store | (m1Tas & m1TasSecond & ~m1TasThird)
        : m1Store | (m1Tas & m1TasSecond);
    final wMask = m1StMask;
    final wData = m1StData;
    final m1Access = (m1Live & m1Mem).named('m1Access');
    imemAddr <= mux<Logic>(m1UsesImem, m1Addr, fetchPc).getRange(2, 2 + imemAddrBits);
    // Two-cycle SRAM reads (585): MEM1's access waits for its bank
    final iM1Conf = mc ? iBusyV & iBusyB.eq(m1Addr[2]) : Const(0);
    final m1ImemGo = mc ? m1UsesImem & ~iM1Conf : m1UsesImem;
    imemCe <= (sdiv ? coreRun & (m1ImemGo | fetchIssue) : (m1ImemGo | fetchIssue));
    imemWe <= m1ImemGo & m1Write;
    imemWData <= wData;
    imemWMask <= wMask;
    // I/O (565): 0xF000_0000 and up; the MBOX registers answered here
    final m1Io = Logic(name: 'm1Io');
    // (deep core: from EX, so the I/O port's enables aren't a 32-bit
    // compare after MEM1's address register)
    final m1Ni = m1NiR; // 1 the value, 2 the source
    final m1UsesDmem = (m1Access & ~m1InWin & ~m1Io).named('m1UsesDmem');
    dmemAddr <= m1Addr.getRange(2, 2 + dmemAddrBits);
    final dM1Conf = mc ? dBusyV & dBusyB.eq(m1Addr[2]) : Const(0);
    if (mc) {
      m1BankWait <= (m1UsesImem & iM1Conf) | (m1UsesDmem & dM1Conf);
    }
    final m1DmemGo = mc ? m1UsesDmem & ~dM1Conf : m1UsesDmem;
    dmemCe <= (sdiv ? coreRun & m1DmemGo : m1DmemGo);
    dmemWe <= m1DmemGo & m1Write;
    dmemWData <= wData;
    dmemWMask <= wMask;
    ioAddr <= m1Addr;
    ioWData <= wData;
    ioWMask <= wMask;
    ioWe <= (sdiv ? coreRun & m1Fire & m1Write & m1Io : m1Fire & m1Write & m1Io);
    ioRe <= (sdiv
        ? coreRun & m1Fire & (m1Load | m1Tas) & m1Io & m1Ni.eq(0)
        : m1Fire & (m1Load | m1Tas) & m1Io & m1Ni.eq(0));

    // A store into the window refetches what follows it when it hits code
    // already fetched (566): the instruction in EX, or the stream from the
    // queue's head to the fetch address
    final storeWord = m1Addr.getRange(2, 32);
    final exPc2 = (exPc + c32(2)).getRange(2, 32);
    final hitsFetched0 = ((exLive &
                (storeWord.eq(exPc.getRange(2, 32)) | storeWord.eq(exPc2))) |
            (~rValid &
                storeWord.gte(frontPc.getRange(2, 32)) &
                storeWord.lt(fPc.getRange(2, 32))));
    // With predictions outstanding what was fetched isn't one run from qPc
    // to fPc: refetch (582)
    final hitsFetched =
        (btb ? hitsFetched0 | pqCount.neq(0) : hitsFetched0).named('hitsFetched');
    final m1Refetch = (m1Fire & (m1Store | m1Tas) & m1InWin & hitsFetched)
        .named('m1Refetch');
    // Branch prediction (582): a predicted-taken return whose target was
    // wrong redirects from MEM1
    final m1Mispredict = (btb
            ? m1Live & m1CheckTarget & m1BrTaken & m1BrTarget.neq(m1PredTarget)
            : Const(0))
        .named('m1Mispredict');
    // (deep core: and a register-offset transfer taken, from MEM1)
    // (never held in MEM1, so not waiting for hold)
    final m1LateRedirect = (m1Live & m1LateBr).named('m1LateRedirect');
    final m1Redirect =
        (refetchPend | m1LateRedirect | m1Mispredict).named('m1Redirect');

    // The divider (562): started as a divide reaches MEM1, which waits for it
    final divStart =
        ((sdiv ? coreRun : Const(1)) & m1Live & m1Div & ~m1DivStarted & ~mboxAbandon)
            .named('divStart');
    final divider = config.enableDivider
        ? ParticleDivider(
            clk: clk,
            reset: reset,
            start: divStart,
            abort: mboxAbandon & m1Div,
            isSigned: m1DivSigned,
            dividend: m1PushData,
            divisor: m1WData,
            fast: true,
          )
        : null;
    divDone <= (divider?.done ?? Const(0));

    // The multiplier's first part (561): rows to MEM2
    // (deep core: in MEM1 over three cycles)
    final List<Logic>? mulRows = null;
    final mulA = config.enableMultiplier
        ? mulReduce(mulBoothRows(m1MulA, m1MulB), 1)
        : <Logic>[];
    final mulC = config.enableMultiplier ? mulReduce(mulRowsA, 3) : <Logic>[];
    final mulB = config.enableMultiplier ? mulReduce(mulRowsC, 2) : <Logic>[];
    final mulSum = config.enableMultiplier
        ? ksAdd(mulRowsB[0].getRange(0, 64), mulRowsB[1].getRange(0, 64)).named('mulSum')
        : Const(0, width: 64);

    // FIFO and MBOX
    fifoChanSelect <= m1Chan;
    fifoPushData <= m1PushData;
    fifoPushEn <= (sdiv ? coreRun : Const(1)) &
        m1Live &
        ((m1FifoW & ~fifoPushWait) | (m1TryW & ~fifoFull));
    fifoPopEn <= (sdiv ? coreRun : Const(1)) & m1Live & (m1FifoR | m1TryR) & ~fifoEmpty;
    mboxStrobeOut <= (sdiv ? coreRun : Const(1)) & m1Live & m1Mbox & ~mboxSendWait;
    mboxVectorOut <= m1MboxVec;
    mboxDataOut <= m1PushData;
    mboxTargetOut <= m1MboxTarget;
    mboxTargetValid <= m1Fifo[6];
    mboxReady <= (config.enableMboxReceive ? ~mboxPending : Const(1));
    waiting <= m1Live & m1Wait;
    halted <= m1Live & m1Halt;
    blocked <= (m1Live &
            (m1Wait |
                m1Halt |
                (m1FifoR & fifoEmpty) |
                (m1FifoW & fifoPushWait) |
                (m1Mbox & mboxSendWait)))
        .named('coreBlocked');
    pcOut <= exPc;

    // MEM1's results: a FIFO's value is taken now (late, but ready in MEM2)
    // The rotator's last two stages, the masks applied; BGET; CLZ
    final m1Rot8 = ParticleRotateStage(m1Rot, m1RotAmt[0], 8, name: 'deep_rot3').y;
    final m1Rot16 = ParticleRotateStage(m1Rot8, m1RotAmt[1], 16, name: 'deep_rot4').y;
    // (591b) The staggered add's high half, and the comparisons
    final m1AHiV = mux<Logic>(m1AFromM2, m2R1.slice(31, 16), m1AHi).named('m1AHiV');
    final m1BHiV = mux<Logic>(m1BFromM2, m2R1.slice(31, 16), m1BHi).named('m1BHiV');
    final stagHi =
        ksAddCarry(m1AHiV, m1BHiV ^ m1Sub.replicate(16), m1CLo);
    final cmpLtu = ~stagHi.carry;
    final cmpLts = mux<Logic>(m1AHiV[15] ^ m1BHiV[15], m1AHiV[15], cmpLtu);
    final cmpEq = m1EqLo & m1AHiV.eq(m1BHiV);
    final cmpFlag = ((m1Cmp[0] & cmpLtu) |
            (m1Cmp[1] & cmpLts) |
            (m1Cmp[2] & (cmpLtu | cmpEq)) |
            (m1Cmp[3] & (cmpLts | cmpEq)))
        .named('cmpFlag');
    final lateResult = ((((m1Rot16 & m1ShMask) | m1ShFill) & m1LateKind[0].replicate(32)) |
            (m1Rot16[0] & m1LateKind[1]).zeroExtend(32) |
            (ParticleAlu.countLeadingZeros(m1AluA) & m1LateKind[2].replicate(32)))
        .named('lateResult');
    final m1R1Out = Logic(name: 'm1R1Out', width: 32);
    final m1R2Out = Logic(name: 'm1R2Out', width: 32);
    // (deep core) One AND-OR on the selects, all registers (they exclude
    // each other: a trap or fault clears the others as it enters MEM1), not
    // a chain of muxes, which put the late result (first) behind eight
    Logic m1Term(Logic en, Logic v) => v & en.replicate(32);
    final tryRHit = (m1TryR & ~fifoEmpty).named('tryRHit');
    final m1MulSel = config.enableMultiplier ? m1Mul : Const(0);
    final m1DivSel = divider != null ? m1Div : Const(0);
    final m1AnySel = (m1AluLate | m1Stag | m1FifoR | tryRHit | m1Stat | m1MulSel |
            m1TryW | m1Tas | m1DivSel | m1Exc)
        .named('m1AnySel');
    m1R1Out <= [
      m1Term(m1AluLate, lateResult),
      // (591b) a comparison's flag: zero but for the one it sets, so no
      // select of its own
      cmpFlag.zeroExtend(32),
      m1Term(m1Stag, [stagHi.sum, m1R1.slice(15, 0)].concat()),
      m1Term(m1FifoR | tryRHit, fifoPopData),
      m1Term(m1Stat, fifoStatus),
      if (config.enableMultiplier) m1Term(m1Mul, mulProd),
      m1Term(m1TryW, (~fifoFull).zeroExtend(32)),
      // TAS: the read (last cycle) comes out of the memory in its write cycle
      m1Term(m1Tas, r3 ? mux<Logic>(m1InWin, tasRawI, tasRaw) : mux<Logic>(m1InWin, imemRData, dmemRData)),
      if (divider != null)
        m1Term(m1Div, mux<Logic>(m1DivRem, divider!.remainder, divider.quotient)),
      m1Term(m1Exc, m1R14),
      m1Term(~m1AnySel, m1R1),
    ].reduce((a, b) => a | b);
    m1R2Out <= mux<Logic>(m1TryR, (~fifoEmpty).zeroExtend(32), m1R2);

    // =========================================================================
    // MEM2: a load's data, aligned (byte and halfword loads zero-extend)
    // =========================================================================
    final rd = mux<Logic>(m2Io, ioRData, mux<Logic>(m2FromImem, imemRData, dmemRData));
    Logic align(Logic raw, Logic size, Logic low) {
      final ld = Logic(name: 'ldData', width: 32);
      Combinational([
        If(size.eq(Const(2, width: 2)), then: [
          ld < raw,
        ], orElse: [
          If(size.eq(Const(1, width: 2)), then: [
            ld < mux<Logic>(low[1], raw.slice(31, 16), raw.slice(15, 0)).zeroExtend(32),
          ], orElse: [
            Case(low, [
              for (var b = 0; b < 4; b++)
                CaseItem(Const(b, width: 2),
                    [ld < raw.slice(b * 8 + 7, b * 8).zeroExtend(32)]),
            ]),
          ]),
        ]),
      ]);
      return ld;
    }

    // Reading in three cycles, MEM2 only registers the word (wbRaw) and WB
    // aligns it; MEM2's value for a load is then never forwarded (late)
    final ldData = r3 ? m2R1 : align(rd, m2Size, m2Low);
    // Two-cycle SRAM reads (585): the word straight from the memory (its
    // read began two edges ago) into W2's registers, or the I/O port's from
    // wbRaw; W2 picks and aligns it (590a)
    if (ldLate) {
      wbVal1 <= wbR1;
      w2Val <= align(
          mux<Logic>(w2Io, w2IoWord, mux<Logic>(w2FromImem, w2Imem, w2Dmem)),
          w2Size,
          w2Low);
    } else if (r3) {
      wbVal1 <= mux<Logic>(wbMem, align(wbRaw, wbSize, wbLow), wbR1);
    }
    m2R1Out <= mux<Logic>(m2Load,
        mux<Logic>(m2Ni[0], mboxValueReg,
            mux<Logic>(m2Ni[1], mboxSourceReg.zeroExtend(32), ldData)),
        m2R1);
    // The multiplier's second part (561): its result goes to WB, not to
    // ID's forwarding (it's late in MEM2)
    // (deep core: made in MEM1)
    final mulOut = c32(0);

    retireValid = (sdiv ? coreRun : Const(1)) & exFire & ~m1LateRedirect & ~m1Mispredict;
    retirePc = exPc;

    // =========================================================================
    // AL: the ring takes the word fetched; its head instruction goes to the
    // skid buffer (deep core)
    // =========================================================================
    final appendCount = Logic(name: 'appendCount', width: 2);
    final app0 = Logic(name: 'app0', width: 16);
    final app1 = Logic(name: 'app1', width: 16);
    final appFault = Logic(name: 'appFault');
    // The word arriving: F4's register (two-cycle SRAM reads), or IF3's
    final fWord = mc ? f4Word : f3Word;
    final fLive = mc ? f4Valid & ~rValid : f3Valid & ~rValid;
    final fSkipLow = mc ? f4SkipLow : f3SkipLow;
    final fFault = mc ? f4Fault : f3Fault;
    // (596a) Its prediction: the halfword it was made at is marked; made at
    // the low halfword, the high one isn't on the path
    final fPredW = btb ? (mc ? f4Pred : f3Pred) : Const(0);
    final fPredSlotW = btb ? (mc ? f4PredSlot : f3PredSlot) : Const(0);
    final mark0 = (fPredW & (fSkipLow | ~fPredSlotW) & ~fFault).named('fMark0');
    final mark1 = (fPredW & ~fSkipLow & fPredSlotW & ~fFault).named('fMark1');
    Combinational([
      appendCount < Const(0, width: 2),
      app0 < fWord.slice(15, 0),
      app1 < fWord.slice(31, 16),
      appFault < Const(0),
      If(fLive, then: [
        If(fFault, then: [
          appendCount < Const(1, width: 2),
          appFault < Const(1),
        ], orElse: [
          If(fSkipLow, then: [
            appendCount < Const(1, width: 2),
            app0 < fWord.slice(31, 16),
          ], orElse: [
            If(fPredW & ~fPredSlotW, then: [
              appendCount < Const(1, width: 2),
            ], orElse: [
              appendCount < Const(2, width: 2),
            ]),
          ]),
        ]),
      ]),
    ]);
    // The predecode of the halfwords written: [usesA, usesB, two, regBrA,
    // regBrB, ser]
    final pLo = predecode(fWord.slice(15, 0));
    final pHi = predecode(fWord.slice(31, 16));
    Logic preBits(dynamic p) => <Logic>[
          p.usesA as Logic, p.usesB as Logic, p.two as Logic,
          p.regBrA as Logic, p.regBrB as Logic, p.ser as Logic,
        ].rconcat();
    final app0SrcA = mux<Logic>(fSkipLow, pHi.srcA, pLo.srcA);
    final app0Pre = mux<Logic>(fSkipLow, preBits(pHi), preBits(pLo));
    final app1Pre = preBits(pHi);
    // The ring's head instruction: its halfwords, the first one's predecode
    final ringTail = (ringHead + ringCount.slice(3, 0)).named('ringTail');
    final alHw0 = btbPick(ring, ringHead).named('alHw0');
    final alHw1 = btbPick(ring, ringHead + Const(1, width: 4)).named('alHw1');
    final alF0 = btbPick(ringF, ringHead).named('alFault0');
    final alPreB = btbPick(ringPreBits, ringHead).named('alPre');
    final alPre = (
      srcA: btbPick(ringSrcA, ringHead).named('alSrcA'),
      usesA: alPreB[0],
      usesB: alPreB[1],
      two: alPreB[2],
      regBrA: alPreB[3],
      regBrB: alPreB[4],
      ser: alPreB[5],
    );
    final alTwo = (alPre.two & ~alF0).named('alTwo');
    // (596a) The mark on the head instruction's last halfword; a mark on
    // the first halfword of a 2-word instruction means its second isn't on
    // the path: refetch it (and clear the buffer)
    final alPredMark = btb
        ? mux<Logic>(alTwo, btbPick(ringPred, ringHead + Const(1, width: 4)),
                btbPick(ringPred, ringHead))
            .named('alPredMark')
        : Const(0);
    final alHas = (~ringCount.eq(0) &
            (~alTwo | ringCount.gte(Const(2, width: 5))))
        .named('alHas');
    // To the skid buffer when it has room as registered (not as ID leaves
    // it this cycle)
    final alStale2 = btb
        ? (alHas & alTwo & btbPick(ringPred, ringHead) & ~rValid).named('alStale2')
        : Const(0);
    final alPush = (alHas & ~skCount.eq(2) & ~rValid & ~alStale2).named('alPush');
    // The predicted targets: the head's goes with it (the ring's PC jumps)
    final pqHead = btb ? hwToPc(pq[0]).named('pqHead') : c32(0);
    final pqPop = btb ? (alPush & alPredMark).named('pqPop') : Const(0);
    final alNew = (
      hw0: alHw0,
      hw1: alHw1,
      pc: ringPc,
      fault: alF0,
      srcA: alPre.srcA,
      usesA: alPre.usesA & ~alF0,
      usesB: alPre.usesB & ~alF0,
      two: alPre.two,
      regBrA: alPre.regBrA & ~alF0,
      regBrB: alPre.regBrB & ~alF0,
      ser: alPre.ser & ~alF0,
      pred: alPredMark & ~alF0,
      predTgt: btb ? pq[0] : Const(0, width: hwBits),
    );
    final alTake =
        mux<Logic>(alPush, mux<Logic>(alTwo, Const(2, width: 5), Const(1, width: 5)),
                Const(0, width: 5))
            .named('alTake');
    // The skid buffer's next state: ID takes the head (idAdvance), AL adds
    List<Logic> skFields(
            ({
              Logic hw0, Logic hw1, Logic pc, Logic fault, Logic srcA,
              Logic usesA, Logic usesB, Logic two, Logic regBrA, Logic regBrB,
              Logic ser, Logic pred, Logic predTgt,
            }) e) =>
        [e.hw0, e.hw1, e.pc, e.fault, e.srcA, e.usesA, e.usesB, e.two, e.regBrA,
         e.regBrB, e.ser, e.pred, e.predTgt];
    final f0 = skFields(sk[0]), f1 = skFields(sk[1]), fNew = skFields(alNew);
    final d1ToD2 = (d1Ready & (~d2Valid | idAdvance)).named('d1ToD2');
    final skPop = d1ToD2;
    final skNext0 = [
      for (var f = 0; f < f0.length; f++)
        mux<Logic>(skPop, mux<Logic>(skCount.eq(2), f1[f], fNew[f]),
            mux<Logic>(skCount.eq(0), fNew[f], f0[f])),
    ];
    final skNext1 = [
      for (var f = 0; f < f0.length; f++)
        mux<Logic>(skPop | skCount.eq(1), fNew[f], f1[f]),
    ];
    final skCountNext = mux<Logic>(rValid, Const(0, width: 2),
        skCount - skPop.zeroExtend(2) + alPush.zeroExtend(2));

    // =========================================================================
    // Registers
    // =========================================================================
    // The redirect this cycle decides, oldest first: MEM1's refetch, EX's
    // traps and branches, ID's FBRA/BBRA
    // ID's redirects: an FBRA/BBRA imm8 (unless predicted to its target);
    // with prediction (582) also a mark on an instruction that is no
    // transfer (on to the next PC) and one inside a 2-word instruction
    // (refetch it)
    final iNext = iNextPc;
    // A predicted FBRA/BBRA imm8 is right: a hit for its address can only
    // come from it, as any store into the window clears the buffer (MEM1
    // still checks its target)
    final idBrMiss = btb ? iIdBranch & ~iFault & ~iPredMark : Const(0);
    final idStale1 = btb
        ? (iPredMark & ~iIdBranch & ~iBranch & ~iFault).named('idStale1')
        : Const(0);
    final idRedirect = (btb
            ? idAdvance & (idBrMiss | idStale1)
            : idAdvance & iIdBranch & ~iFault)
        .named('idRedirect');
    // (596a) AL's refetch of a 2-word instruction a mark cut, when ID
    // doesn't redirect (it is older)
    final alRedirect = (alStale2 & ~idRedirect).named('alRedirect');
    final idRedirectTo = btb
        ? mux<Logic>(idRedirect, mux<Logic>(idStale1, iNext, iIdTarget), ringPc)
        : iIdTarget;

    // The buffer's update (582), as a transfer leaves MEM1: its entry is the
    // one for the word its last halfword is in; taken, it is written (the
    // counter up, or 2 when new), not taken, an entry for it counts down.
    // Any store into the window, or a mark ID found wrong, clears it all.
    // The return stack: a call pushes its link, a return pops
    final exRedirectFire = (exFire & exRedirect).named('exRedirectFire');
    // An MBOX trap (564): in MEM1 (abandoning) or in ID (unless a store's
    // refetch wins this cycle)
    final mboxTakeId = (mboxAtId & ~m1Redirect).named('mboxTakeId');
    final mboxTake = (mboxAbandon | mboxTakeId).named('mboxTake');
    final mboxVector = vectorAddr(mboxPendingVec);

    final btbSeq = <Conditional>[];
    if (btb) {
      final uIdx = m1LastHalf.getRange(2, 2 + idxBits);
      final uTag = m1LastHalf.getRange(2 + idxBits, 2 + idxBits + tagBits);
      final uSlot = m1LastHalf[1];
      final uHit = (btbPick(btbValid, uIdx) & btbPick(btbTag, uIdx).eq(uTag) &
              btbPick(btbSlot, uIdx).eq(uSlot))
          .named('btbUpdHit');
      final uCtr = btbPick(btbCtr, uIdx);
      final upd = (m1Fire & m1BrValid).named('btbUpd');
      final writeTaken =
          (upd & m1BrTaken & (m1IsRet | inWindow(m1BrTarget))).named('btbWriteTaken');
      final writeNotTaken = (upd & ~m1BrTaken & uHit).named('btbWriteNotTaken');
      final ctrUp = mux<Logic>(uHit,
          mux<Logic>(uCtr.eq(Const(3, width: 2)), uCtr, uCtr + Const(1, width: 2)),
          Const(2, width: 2));
      final ctrDown =
          mux<Logic>(uCtr.eq(Const(0, width: 2)), uCtr, uCtr - Const(1, width: 2));
      final btbClear = ((m1Fire & (m1Store | m1Tas) & m1InWin) |
              (idAdvance & idStale1) |
              alRedirect)
          .named('btbClear');
      // The committed return stack: a call pushes its return address, a
      // return pops, as they leave EX (not on a path MEM1 squashes now)
      final cFire = (exFire & ~exception & ~m1Redirect).named('rasCommit');
      final cPush = (cFire & exIsCall).named('cRasPush');
      final cPop = (cFire & exIsRet & brTaken).named('cRasPop');
      final cTopUp = cRasTop + Const(1, width: 3);
      final cTopNext = mux<Logic>(cPush, cTopUp,
              mux<Logic>(cPop, cRasTop - Const(1, width: 3), cRasTop))
          .named('cRasTopNext');
      final cRasNext = [
        for (var i = 0; i < rasN; i++)
          mux<Logic>(cPush & cTopUp.eq(Const(i, width: 3)),
              exLink.getRange(1, winBits), cRas[i]),
      ];
      // The speculative one: on rValid, reload cleanly from cRas (no
      // rValid mux in front of the +1/-1 adders or eq compares); otherwise
      // push/pop using rasTop directly.
      final sPush = (fPredict & fPredCall).named('rasPush');
      final sPop = (fPredict & fPredRet).named('rasPop');
      final sTopUp = (rasTop + Const(1, width: 3)).named('rasTopUp');
      final sTopDn = (rasTop - Const(1, width: 3)).named('rasTopDn');
      final cTopDn = (cRasTop - Const(1, width: 3)).named('cRasTopDn');
      btbSeq.addAll([
        for (var i = 0; i < btbN; i++)
          If(btbClear, then: [
            btbValid[i] < Const(0),
          ], orElse: [
            If(uIdx.eq(Const(i, width: idxBits)), then: [
              If(writeTaken, then: [
                btbValid[i] < Const(1),
                btbTag[i] < uTag,
                btbSlot[i] < uSlot,
                btbTarget[i] < m1BrTarget.getRange(1, winBits),
                btbRet[i] < m1IsRet,
                btbCall[i] < m1IsCall,
                btbCtr[i] < ctrUp,
              ], orElse: [
                If(writeNotTaken, then: [btbCtr[i] < ctrDown]),
              ]),
            ]),
          ]),
        cRasTop < cTopNext,
        for (var i = 0; i < rasN; i++) cRas[i] < cRasNext[i],
        rasTop < mux<Logic>(
            rValid,
            mux<Logic>(sPush, cTopUp, mux<Logic>(sPop, cTopDn, cRasTop)),
            mux<Logic>(sPush, sTopUp, mux<Logic>(sPop, sTopDn, rasTop))),
        for (var i = 0; i < rasN; i++)
          ras[i] < mux<Logic>(
              rValid,
              mux<Logic>(sPush & cTopUp.eq(Const(i, width: 3)), fRetHw, cRas[i]),
              mux<Logic>(sPush & sTopUp.eq(Const(i, width: 3)), fRetHw, ras[i])),
      ]);
    }

    final pqSeq = <Conditional>[];
    if (btb) {
      // The predicted targets: emptied by a redirect; ID takes the oldest,
      // fetch adds one. Keep rValid out of pqCount subtract/compare paths.
      final pqNextBase =
          (pqCount - mux<Logic>(pqPop, Const(1, width: 3), Const(0, width: 3)))
              .named('pqNextBase');
      for (var k = 0; k < pqN; k++) {
        final shiftVal =
            mux<Logic>(pqPop, k + 1 < pqN ? pq[k + 1] : pq[k], pq[k]);
        final normalVal = mux<Logic>(
            fPredict & pqNextBase.eq(Const(k, width: 3)), fPredHw, shiftVal);
        pqSeq.add(pq[k] <
            (k == 0
                ? mux<Logic>(
                    rValid, mux<Logic>(fPredict, fPredHw, pq[k]), normalVal)
                : mux<Logic>(rValid, pq[k], normalVal)));
      }
      pqSeq.add(pqCount <
          mux<Logic>(
              rValid,
              mux<Logic>(fPredict, Const(1, width: 3), Const(0, width: 3)),
              pqNextBase +
                  mux<Logic>(fPredict, Const(1, width: 3), Const(0, width: 3))));
    }

    Sequential(clk, reset: reset, resetValues: {
      rValid: Const(1),
      rTarget: c32(trapBase),
      rFromEx: Const(0),
      rFromMem1: Const(0),
      refetchPend: Const(0),
      fPc: c32(trapBase),
      fStopped: Const(0),
      f2Valid: Const(0),
      f2SkipLow: Const(0),
      f2Fault: Const(0),
      if (r3) f3Valid: Const(0),
      if (r3) m1TasThird: Const(0),
      if (r3) wbMem: Const(0),
      if (btb) ...{
        f2Pred: Const(0),
        f3Pred: Const(0),
        f4Pred: Const(0),
        pqCount: Const(0, width: 3),
        rasTop: Const(0, width: 3),
        cRasTop: Const(0, width: 3),
        for (var i = 0; i < btbN; i++) btbValid[i]: Const(0),
      },
      ringHead: Const(0, width: 4),
      ringCount: Const(0, width: 5),
      ringPc: c32(trapBase),
      skCount: Const(0, width: 2),
      d2Valid: Const(0),
      if (mc) f4Valid: Const(0),
      exValid: Const(0),
      exWm: Const(0, width: 16),
      exLm: Const(0, width: 16),
      exSm: Const(0, width: 16),
      m1Sm: Const(0, width: 16),
      exAPend: Const(0),
      exBPend: Const(0),
      m1Stag: Const(0),
      m1Wm: Const(0, width: 16),
      m1Lm: Const(0, width: 16),
      m1Valid: Const(0),
      m1TasSecond: Const(0),
      m2Valid: Const(0),
      wbD1v: Const(0),
      wbD2v: Const(0),
      epc: c32(0),
      trapsMasked: Const(0),
      mboxPending: Const(0),
      mboxValueReg: c32(0),
      mboxSourceReg: Const(0, width: 8),
      m2Mul: Const(0),
      if (config.enableMultiplier) mulPh: Const(0, width: 3),
      m2Lm: Const(0, width: 16),
      if (ldLate) ...{
        w2Valid: Const(0),
        m2Wm: Const(0, width: 16),
        wbLm: Const(0, width: 16),
      },
      m1DivStarted: Const(0),
      if (config.enableShadowBank)
        for (var i = 1; i < 16; i++) shadow[i]: c32(0),
      for (var i = 1; i < 16; i++) regs[i]: c32(0),
    }, [
      // Always capture incoming MBOX even while sramWait holds the pipeline.
      If(sdiv ? mboxStrobeIn : Const(0), then: [
        mboxPending < Const(1),
        mboxPendingVec < mboxVectorIn,
        mboxPendingData < mboxDataIn,
        mboxPendingSrc < mboxSourceIn,
      ]),
      If(sdiv ? coreRun : Const(1), then: [
      // ---- Redirect ----
      rValid < (m1Redirect | exRedirectFire | idRedirect | alRedirect | mboxTake),
      rFromEx < Const(0),
      rFromMem1 < Const(0),
      refetchPend < m1Refetch,
      refetchTarget < m1Pc2,
      // (deep core: MEM1's and MEM2's redirects first, from registers; MBOX
      // can't abandon MEM1 then)
      // (deep core) The target as one AND-OR on the priorities (all from
      // registers but MBOX's), so EX's target, the latest, passes one level
      // rather than three multiplexers
      rTarget < () {
        Logic term(Logic en, Logic v) => v & en.replicate(32);
        final p1 = m1Redirect;
        final p2 = ~p1 & mboxAbandon;
        final p3 = ~p1 & ~mboxAbandon & exMayRedirect;
        final p4 = ~p1 & ~mboxAbandon & ~exMayRedirect & mboxTakeId;
        final p5 = ~p1 & ~mboxAbandon & ~exMayRedirect & ~mboxTakeId;
        return [
          term(p1,
              mux<Logic>(refetchPend, refetchTarget,
                  mux<Logic>(m1Mispredict, m1BrTarget, m1LateTarget))),
          term(p2 | p4, mboxVector),
          term(p3, exRedirectTo),
          term(p5, idRedirectTo),
        ].reduce((a, b) => a | b);
      }(),
      If(m1Redirect | mboxAbandon, then: [
        rFromMem1 < Const(1),
      ], orElse: [
        If(exMayRedirect, then: [
          rFromEx < exRedirectFire,
        ]),
      ]),

      // ---- Fetch ----
      f2Valid < (fetchIssue | fetchFault),
      f2SkipLow < fetchPc[1],
      f2Fault < fetchFault,
      if (r3) ...[
        f3Valid < f2Valid & ~rValid,
        f3SkipLow < f2SkipLow,
        f3Fault < f2Fault,
        if (!mc) f3Word < imemRData,
      ],
      if (btb) ...[
        f2Pred < fPredict,
        f2PredSlot < fPredSlot,
        if (r3) ...[
          f3Pred < f2Pred & f2Valid & ~rValid,
          f3PredSlot < f2PredSlot,
        ],
        ...pqSeq,
      ],
      If(fetchIssue, then: [
        // Predicted (582): on at the target (a +2 one fetches its word and
        // skips the low halfword)
        // (deep core: both next words made beside the pick, from the
        // registers, so the redirect's select comes last; 596a: or the
        // predicted target)
        fPc < mux<Logic>(fPredict, hwToPc(fPredHw),
            mux<Logic>(rValid,
                [ksAddConst(rTarget.slice(31, 2), 1), Const(0, width: 2)].concat(),
                [ksAddConst(fPc.slice(31, 2), 1), Const(0, width: 2)].concat())),
      ], orElse: [
        If(rValid, then: [fPc < rTarget]),
      ]),
      fStopped < mux<Logic>(rValid, fetchFault, fStopped | fetchFault),
      // ---- F4 (two-cycle SRAM reads): the word into a register ----
      if (mc) ...[
        f4Valid < f3Valid & ~rValid,
        f4SkipLow < f3SkipLow,
        f4Fault < f3Fault,
        f4Word < imemRData,
        if (btb) ...[
          f4Pred < f3Pred & f3Valid & ~rValid,
          f4PredSlot < f3PredSlot,
        ],
      ],
      // ---- AL: the ring and the skid buffer ----
      If(rValid, then: [
        ringHead < Const(0, width: 4),
        ringCount < Const(0, width: 5),
        ringPc < rTarget,
      ], orElse: [
        // Each made for 0, 1 and 2 halfwords taken, then picked (the
        // length comes late, from the head's predecode)
        ringHead < mux<Logic>(alPush,
            mux<Logic>(alTwo, ringHead + Const(2, width: 4), ringHead + Const(1, width: 4)),
            ringHead),
        ringCount < mux<Logic>(alPush,
            mux<Logic>(alTwo, ringCount - Const(2, width: 5), ringCount - Const(1, width: 5)),
            ringCount) +
            appendCount.zeroExtend(5),
        // (Kogge-Stone written out: as two $add cells Yosys's opt_share
        // made one adder of a picked constant, which put the head's 16:1
        // read and the length in front of a 32-bit carry chain: the worst
        // path on IHP, 3.1 ns)
        ringPc < mux<Logic>(alPush,
            mux<Logic>(pqPop, pqHead,
                mux<Logic>(alTwo, ksAddConst(ringPc, 4), ksAddConst(ringPc, 2))),
            ringPc),
        for (var i = 0; i < ringN; i++)
          If(~appendCount.eq(0) & ringTail.eq(Const(i, width: 4)), then: [
            ring[i] < app0,
            ringF[i] < appFault,
            ringSrcA[i] < app0SrcA,
            ringPreBits[i] < app0Pre,
            ringPred[i] < mark0,
          ], orElse: [
            If(appendCount.eq(2) &
                    (ringTail + Const(1, width: 4)).eq(Const(i, width: 4)),
                then: [
                  ring[i] < app1,
                  ringF[i] < Const(0),
                  ringSrcA[i] < pHi.srcA,
                  ringPreBits[i] < app1Pre,
                  ringPred[i] < mark1,
                ]),
          ]),
      ]),
      skCount < skCountNext,
      // ---- D1 -> D2 ----
      d2Valid < ~rValid & (d1ToD2 | (d2Valid & ~idAdvance)),
      If(d1ToD2, then: [for (final (r, x) in d2Pairs) r < x]),
      for (var f = 0; f < f0.length; f++) ...[
        f0[f] < skNext0[f],
        f1[f] < skNext1[f],
      ],

      // ---- ID -> EX ----
      // EX's registers load whenever the pipeline isn't held (552d); exValid
      // says whether they hold an instruction
      exValid < idAdvance | (hold & exLive),
      If(~hold, then: [
        exPc < iPc,
        exA < srcA.val,
        exB < iBVal,
        exShAmt < iBVal.slice(4, 0) ^ iLeft.replicate(5),
        exLeft < iLeft,
        // From the immediate itself (SBEXTR is BEXTR imm only), not B:
        // B can be a load's value forwarded from the memory (556c)
        exTopIdx < (iImm16.slice(4, 0).zeroExtend(6) +
            iImm16.slice(9, 5).zeroExtend(6) -
            Const(1, width: 6)),
        exLenNz < ~iImm16.slice(9, 5).eq(0),
        exFa < srcA.sel,
        exFb < srcB.sel,
        exRr < iRr,
        exRl < iRl,
        exImm16 < mux<Logic>(iTwoWord, iImm16, iInst),
        exAluOp < iAluOp,
        exAluOH < iAluOH,
        exConst < iConst,
        exLink < iLink,
        exConstSum < ([iPc.getRange(1, 32)] .first +
                iBrConstOff +
                iBrCarry.zeroExtend(31)),
        exRes < iRes,
        exD1 < iD1,
        exD1v < iD1vReal & ~iFault,
        exD1late < iD1late,
        exD2 < iD2,
        exD2v < iD2vReal & ~iFault,
        exD2late < iD2late,
        exLoad < iLoad & ~iFault,
        exStore < iStore & ~iFault,
        exTas < iTas & ~iFault,
        exSize < iSize,
        exPtr < iPtr,
        exPre < iPre,
        exInc < iInc,
        exSelfPtr < iPtr & iStore & iRr.eq(iRl),
        exPtrStep < mux<Logic>(iInc, iStepSize, c32(0) - iStepSize),
        exStepOH < [
          iInc & iStepSize[0], iInc & iStepSize[1], iInc & iStepSize[2],
          ~iInc & iStepSize[0], ~iInc & iStepSize[1], ~iInc & iStepSize[2],
        ].rconcat(),
        exStag < iStag & ~iFault,
        exSub < iSub,
        exAPend < iAPend,
        exBPend < iBPend,
        exASrc < iSrcA,
        exBSrc < iSrcB,
        exFifo < mux<Logic>(iFault, Const(0, width: 7), iFifo),
        exBrOff < iBrOff,
        exBrConstOff < iBrConstOff,
        exOffSel < [
          iBrOff[3] | (iBrOff[4] & iRl.slice(1, 0).eq(Const(0, width: 2))),
          iBrOff[4] & iRl.slice(1, 0).eq(Const(1, width: 2)),
          iBrOff[4] & iRl.slice(1, 0).eq(Const(2, width: 2)),
          iBrOff[4] & iRl.slice(1, 0).eq(Const(3, width: 2)),
          iBrOff[2] & ~iBrBack,
          iBrOff[2] & iBrBack,
        ].rconcat(),
        exBrCarry < iBrCarry,
        exBrCond < iBrCond,
        exBrAbs < iBrAbs,
        exReti < iOp(ParticleOpcodes.reti),
        exBranch < iBranch & ~iFault,
        if (btb) ...[
          exPred < iPredMark & (iBranch | iIdBranch) & ~iFault,
          exPredTarget < hwToPc(iPredTarget),
          // an FBRA/BBRA imm8's target
          exNext < iIdTarget,
          exFall < iNextPc,
          exLastHalf < mux<Logic>(iTwoWord & ~iFetchFault, ksAddConst(iPc, 2), iPc),
          exIdBr < iIdBranch & ~iFault,
          exIsCall < iLinkWrites & ~iRl.eq(0) & ~iFault,
          exIsRet < iOp(ParticleOpcodes.jmp) & iRl.eq(0) & iRr.eq(14) & ~iFault,
        ],
        exLinkWrites < iLinkWrites,
        exTrap < (iOp(ParticleOpcodes.trapR) | iOp(ParticleOpcodes.trapImm4)) & ~iFault,
        exTrapImm < iOp(ParticleOpcodes.trapImm4),
        exFault < iFault,
        exFaultVec14 < iFetchFault,
        exEi < iOp(ParticleOpcodes.ei) & ~iFault,
        exDi < iOp(ParticleOpcodes.di) & ~iFault,
        exWait < iOp(ParticleOpcodes.waitOp) & ~iFault,
        exHalt < iOp(ParticleOpcodes.haltOp) & ~iFault,
        exMul < iMul & ~iFault,
        exMulASigned < iMulASigned,
        exMulBSigned < iMulBSigned,
        exMulHigh < iMulHigh,
        exDiv < iDiv & ~iFault,
        exDivSigned < iDivSigned,
        exDivRem < iDivRem,
      ], orElse: [
        // EX waits: keep its operands, forwarded now (the stages it took
        // them from move on)
        // (591b: a pending high half, from MEM2 when it has it)
        exA < [aHiNow, valA.slice(15, 0)].concat(),
        exB < [bHiNow, valB.slice(15, 0)].concat(),
        exAPend < exAPend & ~aInM2,
        exBPend < exBPend & ~bInM2,
        exFa < Const(1 << 2, width: 3),
        exFb < Const(1 << 2, width: 3),
      ]),

      // ---- The hazard masks follow their instructions ----
      exWm < mux<Logic>(idAdvance, iWm, mux<Logic>(hold & exLive, exWm, Const(0, width: 16))),
      exLm < mux<Logic>(idAdvance, iLm, mux<Logic>(hold & exLive, exLm, Const(0, width: 16))),
      exSm < mux<Logic>(idAdvance, iSm, mux<Logic>(hold & exLive, exSm, Const(0, width: 16))),
      m1Wm < mux<Logic>(exFire, exWm, mux<Logic>(hold & m1Live, m1Wm, Const(0, width: 16))),
      m1LateBr < mux<Logic>(exFire, brTaken & exRegBr & ~exception,
          mux<Logic>(hold & m1Live, m1LateBr, Const(0))),
      m1Lm < mux<Logic>(exFire, exLm, mux<Logic>(hold & m1Live, m1Lm, Const(0, width: 16))),
      m1Sm < mux<Logic>(exFire, exSm & ~exception.replicate(16),
          mux<Logic>(hold & m1Live, m1Sm, Const(0, width: 16))),
      // (591b) MEM2 moves on while MEM1 waits: keep the high halves taken
      If(~exFire & hold, then: [
        m1AHi < m1AHiV,
        m1BHi < m1BHiV,
        m1AFromM2 < Const(0),
        m1BFromM2 < Const(0),
      ]),

      // ---- EX -> MEM1 ----
      If(exFire, then: [
        m1Valid < Const(1),
        m1Pc < exPc,
        m1Pc2 < exPc + c32(2),
        m1AluLate < exRes[0] & exAluLate & ~exception,
        // (591b) the staggered add's second half
        m1Stag < exStag & ~exception,
        m1Sub < exSub,
        m1CLo < stagLo.carry,
        m1EqLo < eqLo,
        m1AHi < aHiNow,
        m1BHi < bHiNow,
        m1AFromM2 < exAPend & aInM1,
        m1BFromM2 < exBPend & bInM1,
        m1Cmp < [
          for (final o in [AluOps.slt, AluOps.sslt, AluOps.sle, AluOps.ssle])
            exAluOH[o] & ~exception,
        ].rconcat(),
        m1AluA < valA,
        m1Rot < exRot,
        m1RotAmt < shAmtX.getRange(3, 5),
        m1ShMask < exShMask,
        m1ShFill < exShFill,
        m1LateKind < exLateKind,
        m1InWin < checkInWinEff(),
        m1Io < checkIsIoEff(),
        m1NiR < [
          checkEqK(0xFFFFFF08),
          checkEqK(0xFFFFFF04),
        ].concat(),
        m1LateLo < regLo.sum,
        m1LateC < regLo.carry,
        m1LatePcHi < exPc.getRange(17, 32),
        m1LateOffHi < offsetX.getRange(16, 31),
        m1LatePc0 < exPc[0],
        m1Addr < effAddr,
        m1WData < valB,
        m1StData < exStData,
        m1StMask < exStMask,
        m1Size < exSize,
        m1Load < exLoad & ~exception,
        m1Store < exStore & ~exception,
        m1Tas < exTas & ~exception,
        m1TasSecond < Const(0),
        if (r3) m1TasThird < Const(0),
        m1Fifo < mux<Logic>(exception, Const(0, width: 7), exFifo),
        m1Chan < valB.slice(1, 0),
        m1PushData < valA,
        m1MboxVec < mux<Logic>(exFifo[6], valB.slice(11, 8), exRl),
        m1MboxTarget < valB.slice(7, 0),
        m1Wait < exWait,
        m1Halt < exHalt,
        m1Mul < exMul & ~exception,
        m1MulA < mux<Logic>(exMulASigned, valA.signExtend(33), valA.zeroExtend(33)),
        m1MulB < mux<Logic>(exMulBSigned, valB.signExtend(33), valB.zeroExtend(33)),
        m1MulHigh < exMulHigh,
        m1Div < exDiv & ~exception,
        m1DivSigned < exDivSigned,
        m1DivRem < exDivRem,
        m1DivStarted < Const(0),
        // A trap or fault writes only R14
        m1D1 < mux<Logic>(exception, c4(14), exD1),
        m1D1v < exception | exD1v,
        m1D1late < exD1late & ~exception,
        m1R1 < result1,
        m1Exc < exception,
        m1R14 < exR14,
        // A branch to an odd address: R14 is the target (after the link)
        m1D2 < mux<Logic>(oddTarget & ~exception, c4(14), exD2),
        m1D2v < ~exception & (exD2v | oddTarget),
        m1D2late < exD2late,
        // (by the decode, not oddTarget: an absolute branch's m1R2 is used
        // only when its target is odd, to write R14)
        m1R2 < mux<Logic>(exBrAbs, absTarget, newPtr),
        if (btb) ...[
          // constant targets and returns (checked via m1CheckTarget)
          m1BrValid < ((exBranch & ~exRegBr & (~exBrAbs | exIsRet)) | exIdBr) & ~exception & ~oddTarget,
          m1BrTaken < brTaken | exIdBr,
          m1BrTarget < mux<Logic>(exIdBr, exNext, brTarget),
          m1CheckTarget < exPred & exIsRet & ~exception & ~oddTarget,
          m1PredTarget < exPredTarget,
          m1LastHalf < exLastHalf,
          m1IsCall < exIsCall,
          m1IsRet < exIsRet,
        ],
      ], orElse: [
        If(hold, then: [
          If(~m1Live, then: [m1Valid < Const(0)]),
          // TAS: the read cycle, then the write cycle
          // (two-cycle SRAM reads: once the access went ahead)
          If(mc ? m1Live & m1Tas & ~m1BankWait : m1Live & m1Tas,
              then: [m1TasSecond < Const(1)]),
          // Reading in three cycles: the write cycle registers the read
          if (r3)
            If(
                mc
                    ? m1Live & m1Tas & m1TasSecond & ~m1BankWait
                    : m1Live & m1Tas & m1TasSecond,
                then: [
              m1TasThird < Const(1),
              tasRaw < dmemRData,
              tasRawI < imemRData,
            ]),
          If(divStart, then: [m1DivStarted < Const(1)]),
        ], orElse: [
          m1Valid < Const(0),
        ]),
      ]),

      // ---- MEM1 -> MEM2 ----
      m2Valid < m1Fire,
      m2Load < m1Load,
      m2FromImem < m1InWin,
      m2Io < m1Io & m1Ni.eq(0),
      m2Ni < mux<Logic>(m1Load, m1Ni, Const(0, width: 2)),
      m2Mul < Const(0),
      if (config.enableMultiplier) ...[
        mulPh < mux<Logic>(m1Live & m1Mul & ~m1Fire,
            mux<Logic>(mulPh.eq(4), mulPh, mulPh + Const(1, width: 3)),
            Const(0, width: 3)),
        for (var i = 0; i < 12; i++) mulRowsA[i] < mulA[i],
        for (var i = 0; i < 4; i++) mulRowsC[i] < mulC[i],
        for (var i = 0; i < 2; i++) mulRowsB[i] < mulB[i],
        mulProd < mux<Logic>(m1MulHigh, mulSum.getRange(32, 64), mulSum.getRange(0, 32)),
      ],
      m2MulHigh < m1MulHigh,
      if (mulRows != null)
        for (var i = 0; i < 4; i++) m2Rows[i] < mulRows[i],
      // A multiply's write is late in MEM2, and reading in three cycles a
      // load's from the memory or the I/O port (not the MBOX registers)
      m2Lm < mux<Logic>(
          m1Fire & m1Load & m1Ni.eq(0),
          m1Lm,
          Const(0, width: 16)),
      if (ldLate) m2Wm < mux<Logic>(m1Fire, m1Wm, Const(0, width: 16)),
      m2Size < m1Size,
      m2Low < m1Addr.slice(1, 0),
      m2D1 < m1D1,
      m2D1v < m1Fire & m1D1v,
      m2D1late < m1D1late,
      m2D2 < m1D2,
      m2D2v < m1Fire & m1D2v,
      m2R1 < m1R1Out,
      m2R2 < m1R2Out,

      // ---- MEM2 -> WB ----
      wbD1 < m2D1,
      wbD1v < m2Valid & m2D1v,
      wbD2 < m2D2,
      wbD2v < m2Valid & m2D2v,
      wbR1 < (config.enableMultiplier
          ? mux<Logic>(m2Mul, mulOut, m2R1Out)
          : m2R1Out),
      wbR2 < m2R2,
      if (r3) ...[
        wbMem < m2Valid & m2Load & m2Ni.eq(0),
        wbRaw < (mc ? ioRData : rd),
        if (mc) ...[
          wbIo < m2Io,
          wbFromImem < m2FromImem,
          iBusyV < imemCe,
          iBusyB < imemAddr[0],
          dBusyV < dmemCe,
          dBusyB < dmemAddr[0],
        ],
        wbSize < m2Size,
        wbLow < m2Low,
      ],

      // ---- WB -> W2 (590a): a load's word, straight from the memory ----
      if (ldLate) ...[
        wbLm < m2Lm,
        w2Valid < wbD1v & wbMem,
        w2D1 < wbD1,
        w2Imem < imemRData,
        w2Dmem < dmemRData,
        w2IoWord < wbRaw,
        w2Io < wbIo,
        w2FromImem < wbFromImem,
        w2Size < wbSize,
        w2Low < wbLow,
      ],

      // ---- WB: the register writes (d2 wins) ----
      swapMask < [
        Const(0),
        for (var i = 1; i < 16; i++)
          swapNow &
              (iXchgAll | (i < 15 ? iXchgMost : Const(0)) |
                  (iXchg & iRr.eq(c4(i)))),
      ].rconcat(),
      for (var i = 1; i < 16; i++)
        If(swapMask[i],
            then: [
              regs[i] < shadow[i],
              if (config.enableShadowBank) shadow[i] < regs[i],
            ],
            orElse: [
              If(wbD2v & wbD2.eq(c4(i)), then: [regs[i] < wbR2], orElse: [
                If(wbD1v & ~wbMemL & wbD1.eq(c4(i)), then: [regs[i] < wbVal1],
                    orElse: [
                      // (590a) W2's load, older than WB's writes
                      if (ldLate)
                        If(w2Valid & w2D1.eq(c4(i)), then: [regs[i] < w2Val]),
                    ]),
              ]),
            ]),

      ...btbSeq,

      // ---- EI, DI, RETI ----
      // (Not for an instruction on a path MEM1 finds mispredicted, 582)
      If(exFire & ~exception & (exEi | (exReti & brTaken)) & ~m1LateRedirect & ~m1Mispredict,
          then: [trapsMasked < Const(0)]),
      If(exFire & ~exception & exDi & ~m1LateRedirect & ~m1Mispredict,
          then: [trapsMasked < Const(1)]),

      // ---- MBOX receive (564): a new strobe replaces a waiting one ----
      If(mboxStrobeIn, then: [
        mboxPending < Const(1),
        mboxPendingVec < mboxVectorIn,
        mboxPendingData < mboxDataIn,
        mboxPendingSrc < mboxSourceIn,
      ], orElse: [
        If(mboxTake, then: [mboxPending < Const(0)]),
      ]),
      If(mboxTake, then: [
        epc < mux<Logic>(mboxAbandon,
            mux<Logic>(m1Wait, m1Pc2, m1Pc), frontPc),
        trapsMasked < Const(1),
        mboxValueReg < mboxPendingData,
        mboxSourceReg < mboxPendingSrc,
      ]),
      ]), // end If(coreRun)
    ]);
  }
}
