// =============================================================================
// File: hdl/particle/lib/ghz/particle_ghz_core.dart
// Architecture: Particle 32-bit RISC
// Description: ParticleGhzCore, the Particle core built for a GHz at 45 nm
//              (road_to_ghz.md step B, 543-551). Same ISA as ParticleCpuCore;
//              separate instruction and data memories (single-port SRAMs,
//              reads taking two cycles); seven stages with registered control.
// =============================================================================
//
// Stages:
//   IF1   the fetch address goes to the instruction memory, from a register
//         (the fetch PC, the redirect target, or MEM1's data address)
//   IF2   the word comes out of the memory and is appended to the fetch
//         queue (8 halfwords; 10 reading in three cycles)
//   ID    decode the head of the queue into registered control bits; read
//         the registers (the write-back stage's writes bypassed); find the
//         forwarding sources and the hazards against the stages ahead;
//         decide the unconditional FBRA/BBRA imm8
//   EX    the ALU, with operands picked by the forwarding selects ID
//         registered; branches and jumps; addresses; traps and faults
//   MEM1  loads and stores (the address from a register), the FIFOs and
//         MBOX; the only stage that can hold the pipeline
//   MEM2  a load's data comes out of the memory, aligned
//   WB    up to two register writes (a result, and a pointer update or an
//         R14 status)
//
// What the old core did in E from the raw instruction (decode, hazards,
// stall, the fetch address) is spread so that no stage decodes and
// broadcasts in one cycle (road_to_ghz.md row 28's paths):
//   * every redirect goes through one register (redirect*): the cycle after,
//     it addresses the instruction memory, empties the queue and squashes
//     the younger stages; nothing combinational reaches the fetch address
//     from EX;
//   * ID stalls only on a value that arrives late (a load's, TAS's, a FIFO
//     read's or status) from EX or MEM1;
//   * MEM1 holds the pipeline from registered state: a FIFO.R on an empty
//     channel, a FIFO.W or MBOX that can't be sent yet, TAS's read cycle,
//     WAIT and HALT.
//
// Memories: the instruction memory holds addresses 0 .. imemBytes - 1; the
// instruction window, trapTableBase .. imemBytes - 1, is where code is
// fetched from (a fetch outside it takes vector 14). Loads and stores in the
// window use the instruction memory's port (fetch waits a cycle); a store
// there refetches what follows it only when it hits code already fetched
// (566). The data memory holds everything, up to tcmSizeBytes (its copy of
// the window goes unused). Both are 32 bits wide: a fetch brings two
// halfwords. Addresses 0xF000_0000 and up are I/O: loads and stores there
// go out on the I/O port (565), but for the network interface's MBOX value
// and source (0xFFFF_FF04, 0xFFFF_FF08), which the core answers.
//
// Reads in three cycles (CpuConfig.memReadCycles 3, road_to_ghz.md row 36,
// 577): nothing uses a memory's read data in the cycle it comes out of the
// SRAM. Fetch gains IF3 (IF2 registers the word; IF3 predecodes it into the
// queue), a load's word is registered in MEM2 and aligned in WB (ID takes
// it from WB's bypass: a load in MEM2 is late), and TAS takes a third cycle
// in MEM1 (its write cycle registers the read). A taken transfer and a load
// used at once cost a cycle more.
//
// Branch prediction (CpuConfig.btbEntries, road_to_ghz.md step C, 582): a
// direct-mapped branch target buffer looked up with the fetch address
// sends fetch to a predicted-taken transfer's target in the next cycle (no
// bubbles), its entry giving the target (or, for a return, the top of an
// 8-entry return stack), which halfword of the word the transfer ends in,
// and a 2-bit counter. The fetch queue marks the halfword a prediction was
// made at and a 4-deep queue holds the predicted targets for ID, which takes
// the target as the next PC. EX checks the direction (a wrong one redirects
// as a taken branch does today); MEM1 checks the target from registers (a
// wrong one redirects from MEM1, squashing EX and MEM1, as a store's
// refetch does). Entries are written, and the return stack pushed and
// popped, as transfers leave MEM1. Any store into the window clears the
// buffer, so a prediction never comes from changed code; ID also catches a
// mark on an instruction that isn't a transfer (or inside a 2-word one) and
// refetches.
//
// Step B2 (561-565): the multiplier is pipelined over EX, MEM1 and MEM2
// (its result 3 cycles late); the divider works in MEM1, one bit a cycle,
// holding the pipeline; XCHG, XCHGALL and XCHGMOST wait in ID for the
// pipeline to empty and swap there; an MBOX trap is taken in ID once EX is
// empty, or abandons an instruction stalled in MEM1.

import 'package:rohd/rohd.dart';

import '../alu.dart';
import '../constants.dart';
import '../cpu_config.dart';
import '../divider.dart';
import '../ks_adder.dart';
import 'multiplier_stages.dart';
import 'particle_deep_core.dart';

class ParticleGhzCore extends Module {
  // Instruction memory (single port; ParticleSram1p / FakeRAM)
  Logic get imemAddr => output('imemAddr');
  Logic get imemCe => output('imemCe');
  Logic get imemWe => output('imemWe');
  Logic get imemWData => output('imemWData');
  Logic get imemWMask => output('imemWMask');
  Logic get imemRData => input('imemRData');

  // Data memory
  Logic get dmemAddr => output('dmemAddr');
  Logic get dmemCe => output('dmemCe');
  Logic get dmemWe => output('dmemWe');
  Logic get dmemWData => output('dmemWData');
  Logic get dmemWMask => output('dmemWMask');
  Logic get dmemRData => input('dmemRData');

  // I/O (565): loads and stores at 0xF000_0000 and up (but the MBOX
  // registers); read data the cycle after, as a memory's
  Logic get ioAddr => output('ioAddr');
  Logic get ioWData => output('ioWData');
  Logic get ioWMask => output('ioWMask');
  Logic get ioWe => output('ioWe');
  Logic get ioRe => output('ioRe');
  Logic get ioRData => input('ioRData');

  // The network interface, as ParticleCpuCore's
  Logic get mboxStrobeIn => input('mboxStrobeIn');
  Logic get mboxVectorIn => input('mboxVectorIn');
  Logic get mboxDataIn => input('mboxDataIn');
  Logic get mboxSourceIn => input('mboxSourceIn');
  Logic get mboxSendWait => input('mboxSendWait');
  Logic get mboxStrobeOut => output('mboxStrobeOut');
  Logic get mboxVectorOut => output('mboxVectorOut');
  Logic get mboxDataOut => output('mboxDataOut');
  Logic get mboxTargetOut => output('mboxTargetOut');
  Logic get mboxTargetValid => output('mboxTargetValid');
  Logic get mboxReady => output('mboxReady');
  Logic get fifoChanSelect => output('fifoChanSelect');
  Logic get fifoPushData => output('fifoPushData');
  Logic get fifoPushEn => output('fifoPushEn');
  Logic get fifoPopEn => output('fifoPopEn');
  Logic get fifoPopData => input('fifoPopData');
  Logic get fifoStatus => input('fifoStatus');
  Logic get fifoPushWait => input('fifoPushWait');

  Logic get waiting => output('waiting');
  Logic get halted => output('halted');
  Logic get blocked => output('blocked');

  /// The PC of the instruction in EX (for the conductor's CORE_PC).
  Logic get pcOut => output('pc');

  final CpuConfig config;

  /// For tests: the registers R0..R15, and the instruction leaving EX this
  /// cycle (retireValid, retirePc): each instruction once, in order.
  late final List<Logic> regs;
  late final Logic retireValid;
  late final Logic retirePc;

  /// Bits of the instruction memory's word address.
  int get imemAddrBits => (config.imemBytes ~/ 4 - 1).bitLength;

  /// Bits of the data memory's word address.
  int get dmemAddrBits => (config.tcmSizeBytes ~/ 4 - 1).bitLength;

  ParticleGhzCore({
    required Logic clk,
    required Logic reset,
    required Logic imemRData,
    required Logic dmemRData,
    Logic? ioRData,
    Logic? mboxStrobeIn,
    Logic? mboxVectorIn,
    Logic? mboxDataIn,
    Logic? mboxSourceIn,
    Logic? mboxSendWait,
    Logic? fifoPopData,
    Logic? fifoStatus,
    Logic? fifoPushWait,
    Logic? imemStall,
    Logic? dmemStall,
    required this.config,
    super.name = 'particle_ghz_core',
  }) : super(
            definitionName:
                config.deepCore ? 'ParticleDeepCore' : 'ParticleGhzCore') {
    for (final (n, v) in [
      ('imemBytes', config.imemBytes),
      ('tcmSizeBytes', config.tcmSizeBytes),
    ]) {
      if (v < 8 || v & (v - 1) != 0) {
        throw ArgumentError('$n must be a power of two: $v');
      }
    }
    if (config.trapTableBase + 16 * config.trapStrideBytes > config.imemBytes) {
      throw ArgumentError('the trap table must fit in the instruction memory');
    }
    addInput('clk', clk);
    addInput('reset', reset);
    addInput('imemRData', imemRData, width: 32);
    addInput('dmemRData', dmemRData, width: 32);
    addInput('ioRData', ioRData ?? Const(0, width: 32), width: 32);
    addInput('mboxStrobeIn', mboxStrobeIn ?? Const(0));
    addInput('mboxVectorIn', mboxVectorIn ?? Const(0, width: 4), width: 4);
    addInput('mboxDataIn', mboxDataIn ?? Const(0, width: 32), width: 32);
    addInput('mboxSourceIn', mboxSourceIn ?? Const(0, width: 8), width: 8);
    addInput('mboxSendWait', mboxSendWait ?? Const(0));
    addInput('fifoPopData', fifoPopData ?? Const(0, width: 32), width: 32);
    addInput('fifoStatus', fifoStatus ?? Const(0, width: 32), width: 32);
    addInput('fifoPushWait', fifoPushWait ?? Const(0));
    if (config.sramDiv >= 2) {
      addInput('imemStall', imemStall ?? Const(0));
      addInput('dmemStall', dmemStall ?? Const(0));
    }

    addOutput('imemAddr', width: imemAddrBits);
    addOutput('imemCe');
    addOutput('imemWe');
    addOutput('imemWData', width: 32);
    addOutput('imemWMask', width: 32);
    addOutput('dmemAddr', width: dmemAddrBits);
    addOutput('dmemCe');
    addOutput('dmemWe');
    addOutput('dmemWData', width: 32);
    addOutput('dmemWMask', width: 32);

    addOutput('ioAddr', width: 32);
    addOutput('ioWData', width: 32);
    addOutput('ioWMask', width: 32);
    addOutput('ioWe');
    addOutput('ioRe');
    addOutput('mboxStrobeOut');
    addOutput('mboxVectorOut', width: 4);
    addOutput('mboxDataOut', width: 32);
    addOutput('mboxTargetOut', width: 8);
    addOutput('mboxTargetValid');
    addOutput('mboxReady');
    addOutput('fifoChanSelect', width: 2);
    addOutput('fifoPushData', width: 32);
    addOutput('fifoPushEn');
    addOutput('fifoPopEn');
    addOutput('waiting');
    addOutput('halted');
    addOutput('blocked');
    addOutput('pc', width: 32);

    if (config.deepCore) {
      buildDeep();
    } else {
      _build();
    }
  }

  void _build() {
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
    // (592c) The adders as Kogge-Stone modules synthesis maps alone
    final ks = config.ksAdders;
    Logic plus(Logic a, int k) => ks ? ksAddConst(a, k) : a + Const(k, width: a.width);
    if (mc && !r3) {
      throw ArgumentError('sramCycles 2 needs memReadCycles 3');
    }
    final btbN = config.btbEntries;
    if (btbN < 0 || (btbN & (btbN - 1)) != 0) {
      throw ArgumentError('btbEntries must be 0 or a power of two (got $btbN)');
    }
    final btb = btbN > 0;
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
    // IF4 (two-cycle SRAM reads, 594a): the SRAM's word straight into a
    // register, predecoded into the queue the cycle after, so the SRAM's
    // 3.2 ns doesn't share its two cycles with the predecode and the queue
    final f4 = mc;
    final f4Valid = Logic(name: 'f4Valid');
    final f4SkipLow = Logic(name: 'f4SkipLow');
    final f4Fault = Logic(name: 'f4Fault');
    final f4Word = Logic(name: 'f4Word', width: 32);
    final f4Pred = Logic(name: 'f4Pred');
    final f4PredSlot = Logic(name: 'f4PredSlot');
    // The queue's halfwords: two more reading in three cycles, so fetch
    // keeps up with 2-word instructions with two words in flight
    final qCap = f4 ? 12 : (r3 ? 10 : 8);
    final q = [for (var i = 0; i < qCap; i++) Logic(name: 'q$i', width: 16)];
    final qF = [for (var i = 0; i < qCap; i++) Logic(name: 'qFault$i')];
    // Each halfword's predecode, made as it enters the queue (552c): the
    // register read as A (Rr, or R14), whether A and B are read, whether
    // it starts a 2-word instruction
    final qSrcA = [for (var i = 0; i < qCap; i++) Logic(name: 'qSrcA$i', width: 4)];
    final qUsesA = [for (var i = 0; i < qCap; i++) Logic(name: 'qUsesA$i')];
    final qUsesB = [for (var i = 0; i < qCap; i++) Logic(name: 'qUsesB$i')];
    final qTwo = [for (var i = 0; i < qCap; i++) Logic(name: 'qTwo$i')];
    // XCHG, XCHGALL, XCHGMOST: wait for the pipeline to empty (563)
    final qSer = [for (var i = 0; i < qCap; i++) Logic(name: 'qSer$i')];
    // A register-relative branch, its offset in A (BRANCH, RJUMP, JTBL) or
    // B (FBRA/BBRA.cc Rl) (554d)
    final qRegBrA = [for (var i = 0; i < qCap; i++) Logic(name: 'qRegBrA$i')];
    final qRegBrB = [for (var i = 0; i < qCap; i++) Logic(name: 'qRegBrB$i')];
    final qCount = Logic(name: 'qCount', width: 4);
    final qPc = Logic(name: 'qPc', width: 32); // the PC of q0
    // Branch prediction (582): each queue halfword's mark (a prediction was
    // made at it: fetch went on at the predicted target)
    final qPred = [for (var i = 0; i < qCap; i++) Logic(name: 'qPred$i')];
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
    // (594a: six with IF4, a word more in flight)
    final pqN = mc ? 6 : 4;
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
    // (593b) The operation one-hot, decoded in ID, so the ALU has no
    // compare of the operation on its paths (the deep core's)
    final exAluOH = Logic(name: 'exAluOneHot', width: 32);
    // The rotator's amount, B's low bits inverted for a left shift or
    // rotate, made in ID (556b); whether it's left; SBEXTR's top field bit
    // and len != 0 (556c)
    final exShAmt = Logic(name: 'exShAmt', width: 5);
    final exLeft = Logic(name: 'exLeft');
    final exTopIdx = Logic(name: 'exTopIdx', width: 6);
    final exLenNz = Logic(name: 'exLenNz');
    final exConst = Logic(name: 'exConst', width: 32); // LD imm, LDI, CPUINFO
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
    final m1SelfPtr = Logic(name: 'm1SelfPtr'); // stores m1R2, the new pointer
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
    final exLive = (exValid & ~(rValid & (rFromEx | rFromMem1))).named('exLive');
    final m1Live = (m1Valid & ~(rValid & rFromMem1)).named('m1Live');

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
    // What MEM1 waits on that an MBOX trap may abandon (564)
    final m1Stalled = (m1Live &
            ((m1FifoR & fifoEmpty) |
                (m1FifoW & fifoPushWait) |
                (m1Mbox & mboxSendWait) |
                (m1Div & ~divDone) |
                (m1Wait & ~mboxOn)))
        .named('m1Stalled');
    // TAS holds MEM1 for its read cycle (and, reading in three cycles, its
    // write cycle)
    final tasHolds = r3 ? m1Tas & ~m1TasThird : m1Tas & ~m1TasSecond;
    final hold = (mc
            ? m1Stalled | (m1Live & (tasHolds | m1Halt)) | m1BankWait
            : m1Stalled | (m1Live & (tasHolds | m1Halt)))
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
    final m1InWin = inWindow(m1Addr).named('m1InWin');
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
    // Room for the word in flight and this one (no credit for what ID takes)
    final inFlight = (f2Valid & ~rValid).named('inFlight');
    final qCountNow = mux<Logic>(rValid, Const(0, width: 4), qCount);
    var queued = qCountNow.zeroExtend(5) +
        mux<Logic>(inFlight, Const(2, width: 5), Const(0, width: 5));
    if (r3) {
      // and the word in IF3
      queued = queued +
          mux<Logic>(f3Valid & ~rValid, Const(2, width: 5), Const(0, width: 5));
    }
    if (f4) {
      queued = queued +
          mux<Logic>(f4Valid & ~rValid, Const(2, width: 5), Const(0, width: 5));
    }
    final room = queued.lte(Const(qCap - 2, width: 5));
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
      // The speculative return stack as it is this cycle: the committed one
      // in a redirect's cycle (reloaded a cycle after the redirect is
      // decided, off its path)
      rasBase = [
        for (var i = 0; i < rasN; i++) mux<Logic>(rValid, cRas[i], ras[i]).named('rasBase$i'),
      ];
      rasBaseTop = mux<Logic>(rValid, cRasTop, rasTop).named('rasBaseTop');
      fPredHw = mux<Logic>(eRet, btbPick(rasBase, rasBaseTop), eTarget).named('fPredHw');
      fPredict = (fetchIssue &
              eValid &
              eTag.eq(tag) &
              eCtr[1] &
              (fPredSlot | ~fetchPc[1]) &
              pqCount.lt(Const(pqN, width: 3)))
          .named('fPredict');
    }

    // =========================================================================
    // ID: decode the head of the queue
    // =========================================================================
    final iInst = q[0];
    final iOpcode = iInst.slice(15, 8);
    final iRr = iInst.slice(7, 4);
    final iRl = iInst.slice(3, 0);
    final iImm4 = iRl;
    final iImm8 = iInst.slice(7, 0);
    final iImm16 = q[1];
    Logic iOp(int code) => iOpcode.eq(Const(code, width: 8));
    Logic iAny(Iterable<int> codes) =>
        codes.map(iOp).fold<Logic>(Const(0), (a, b) => a | b);

    final twoWordOps = [
      ParticleOpcodes.ldi,
      ParticleOpcodes.ldis,
      if (config.enableLongBranches) ...ParticleOpcodes.longBranchOps,
      if (config.enableImmBextr) ...ParticleOpcodes.immBextrOps,
    ];
    final iTwoWord = qTwo[0];
    final qHas1 = ~qCountNow.eq(0) & ~rValid;
    final qHas2 = qCountNow.gte(Const(2, width: 4)) & ~rValid;
    // An instruction is ready: its words are here (a fault needs one)
    final iReady =
        (qHas1 & (qF[0] | ~iTwoWord | qHas2)).named('iReady');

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
    final iIllegal = (~iAny(validOps)).named('iIllegal');
    final iFault = (qF[0] | iIllegal).named('iFault');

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
    final iSrcA = qSrcA[0];
    final iSrcB = iRl;

    // ALU operations: (opcode, ALU op, operand B: null Rl, else an immediate
    // kind, and whether operand A is Rl)
    final imm4Val = iImm4.zeroExtend(32);
    final imm4SVal = iImm4.signExtend(32);
    final negImm4Val = (c32(0) - imm4Val).named('negImm4Val');
    final imm8Val = iImm8.zeroExtend(32);
    final negImm8Val = (c32(0) - imm8Val).named('negImm8Val');
    final aluTable = <int, (int, Logic?)>{
      ParticleOpcodes.add: (AluOps.add, null),
      ParticleOpcodes.sub: (AluOps.sub, null),
      ParticleOpcodes.addImm4: (AluOps.add, imm4Val),
      ParticleOpcodes.subImm4: (AluOps.sub, imm4Val),
      ParticleOpcodes.neg: (AluOps.neg, null),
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
      ParticleOpcodes.ssltR14Imm8: (AluOps.sslt, iImm8.signExtend(32)),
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
    final iAluOp = Logic(name: 'iAluOp', width: 5);
    final iAluUseImm = Logic(name: 'iAluUseImm');
    final iAluImm = Logic(name: 'iAluImm', width: 32);
    Combinational([
      iAluOp < Const(AluOps.add, width: 5),
      iAluUseImm < Const(0),
      iAluImm < c32(0),
      Case(iOpcode, [
        for (final e in aluTable.entries)
          CaseItem(Const(e.key, width: 8), [
            iAluOp < Const(e.value.$1, width: 5),
            if (e.value.$2 != null) ...[
              iAluUseImm < Const(1),
              iAluImm < e.value.$2!,
            ],
          ]),
        if (config.enableImmBextr)
          CaseItem(Const(ParticleOpcodes.bextrImm, width: 8), [
            iAluOp <
                mux<Logic>(iImm16[15], Const(AluOps.sbextr, width: 5),
                    Const(AluOps.bextr, width: 5)),
            iAluUseImm < Const(1),
            iAluImm < iImm16.zeroExtend(32),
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
            iAluUseImm < Const(1),
            iAluImm < (signed ? imm4SVal : imm4Val),
          ]),
      ]),
    ]);
    final iAluRr = iAny([
      ...aluTable.keys.where((k) => !aluR14Ops.contains(k)),
      if (config.enableImmBextr) ParticleOpcodes.bextrImm,
    ]);
    final iAluR14 = iAny(aluR14Ops);

    // Multiply and divide (561, 562)
    final iMul = config.enableMultiplier ? iAny(mulOps) : Const(0);
    final iMulASigned = iAny([
      ParticleOpcodes.smulh, ParticleOpcodes.mulhsu,
      ParticleOpcodes.smulhImm4, ParticleOpcodes.mulhsuImm4,
    ]);
    final iMulBSigned =
        iAny([ParticleOpcodes.smulh, ParticleOpcodes.smulhImm4]);
    final iMulHigh =
        ~iAny([ParticleOpcodes.mull, ParticleOpcodes.mullImm4]);
    final iDiv = config.enableDivider ? iAny(divOps) : Const(0);
    final iDivSigned = iAny([
      ParticleOpcodes.sdiv, ParticleOpcodes.smod,
      ParticleOpcodes.sdivImm4, ParticleOpcodes.smodImm4,
    ]);
    final iDivRem = iAny([
      ParticleOpcodes.mod, ParticleOpcodes.modImm4,
      ParticleOpcodes.smod, ParticleOpcodes.smodImm4,
    ]);
    // The shadow bank (563)
    final iXchg =
        config.enableShadowBank ? iOp(ParticleOpcodes.xchg) : Const(0);
    final iXchgAll =
        config.enableShadowBank ? iOp(ParticleOpcodes.xchgAll) : Const(0);
    final iXchgMost =
        config.enableShadowBank ? iOp(ParticleOpcodes.xchgMost) : Const(0);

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
    final iConst = Logic(name: 'iConst', width: 32);
    Combinational([
      iConst < c32(0),
      Case(iOpcode, [
        CaseItem(Const(ParticleOpcodes.ldImm4, width: 8), [iConst < imm4Val]),
        CaseItem(Const(ParticleOpcodes.ldNegImm4, width: 8), [iConst < negImm4Val]),
        CaseItem(Const(ParticleOpcodes.ldImm8, width: 8), [iConst < imm8Val]),
        CaseItem(Const(ParticleOpcodes.ldNegImm8, width: 8), [iConst < negImm8Val]),
        CaseItem(Const(ParticleOpcodes.ldi, width: 8), [iConst < iImm16.zeroExtend(32)]),
        CaseItem(Const(ParticleOpcodes.ldis, width: 8), [iConst < iImm16.signExtend(32)]),
        CaseItem(Const(ParticleOpcodes.cpuinfo, width: 8), [
          Case(iImm4, [
            for (final e in cpuinfoItems.entries)
              CaseItem(Const(e.key, width: 4), [iConst < c32(e.value)]),
          ]),
        ]),
      ]),
    ]);
    final iConstOp = iAny([
      ParticleOpcodes.ldImm4, ParticleOpcodes.ldNegImm4, ParticleOpcodes.ldi,
      ParticleOpcodes.ldis, ParticleOpcodes.cpuinfo,
    ]);
    final iConstR14 = iAny([ParticleOpcodes.ldImm8, ParticleOpcodes.ldNegImm8]);

    // Memory
    final iGroup = iOpcode.slice(7, 4);
    final iMode = iOpcode.slice(3, 0);
    final iMemGroup = iGroup.eq(c4(1)) | iGroup.eq(c4(2)) | iGroup.eq(c4(3));
    final iLoad = (iMemGroup & iMode.lte(c4(4))).named('iLoad');
    final iStore = (iMemGroup & iMode.gte(c4(5)) & iMode.lte(c4(9))).named('iStore');
    final iTas = iOp(ParticleOpcodes.tas);
    final iModeOfs = mux<Logic>(iStore, iMode - c4(5), iMode);
    final iPtr = config.enablePointerModes
        ? ((iLoad | iStore) & ~iModeOfs.eq(c4(0))).named('iPtr')
        : Const(0);
    final iPre = iModeOfs.eq(c4(1)) | iModeOfs.eq(c4(3));
    final iInc = iModeOfs.eq(c4(1)) | iModeOfs.eq(c4(2));
    final iSize = mux<Logic>(iTas, Const(2, width: 2),
        mux<Logic>(iGroup.eq(c4(1)), Const(0, width: 2),
            mux<Logic>(iGroup.eq(c4(2)), Const(1, width: 2), Const(2, width: 2))));
    final iPtrReg = mux<Logic>(iStore, iRr, iRl);
    final iStepSize = mux<Logic>(iSize.eq(Const(0, width: 2)), c32(1),
        mux<Logic>(iSize.eq(Const(1, width: 2)), c32(2), c32(4)));

    // FIFO and MBOX
    final iFifo = [
      iOp(ParticleOpcodes.fifoR),
      iOp(ParticleOpcodes.fifoW),
      iOp(ParticleOpcodes.fifoStat),
      iOp(ParticleOpcodes.fifoTryR),
      iOp(ParticleOpcodes.fifoTryW),
      iOp(ParticleOpcodes.mbox),
      iOp(ParticleOpcodes.mboxR),
    ].rconcat();

    // Control transfers EX decides, and their offset source
    final iBrOff = Logic(name: 'iBrOff', width: 7);
    final iBrBack = Logic(name: 'iBrBack');
    final iBrCarry = Logic(name: 'iBrCarry');
    final iBrCond = Logic(name: 'iBrCond', width: 7);
    final iBrAbs = Logic(name: 'iBrAbs');
    final iBranch = Logic(name: 'iBranch');
    // Offsets: 0 imm8, 1 imm4, 2 Rl, 3 Rr, 4 JTBL (Rr << Rl[1:0]),
    // 5 disp16, 6 LEA (disp16 >> 1). Conditions: 0 always, 1 Z, 2 N, 3 P,
    // 4 NZ, 5 EQ, 6 NE.
    CaseItem br(int code, int off,
            {bool back = false, int cond = 0, bool carry = false}) =>
        CaseItem(Const(code, width: 8), [
          iBranch < Const(1),
          iBrOff < Const(1 << off, width: 7),
          iBrBack < c1(back),
          iBrCarry < c1(back || carry),
          iBrCond < Const(1 << cond, width: 7),
        ]);
    Combinational([
      iBranch < Const(0),
      iBrOff < Const(0, width: 7),
      iBrBack < Const(0),
      iBrCarry < Const(0),
      iBrCond < Const(1, width: 7),
      iBrAbs < Const(0),
      Case(iOpcode, [
        br(ParticleOpcodes.jtbl, 4, carry: true),
        br(ParticleOpcodes.branch, 3),
        br(ParticleOpcodes.rjump, 3),
        CaseItem(Const(ParticleOpcodes.jmp, width: 8),
            [iBranch < Const(1), iBrAbs < Const(1)]),
        CaseItem(Const(ParticleOpcodes.reti, width: 8),
            [iBranch < Const(1), iBrAbs < Const(1)]),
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
            iBrOff < Const(1 << 6, width: 7),
          ]),
        ],
      ]),
    ]);
    // The offset's constant part (553b): imm8, imm4, disp16, LEA's
    // disp16 >> 1; inverted for a backward branch
    Logic cTerm(int b, Logic v) => v & iBrOff[b].replicate(31);
    final iDisp16 = iImm16.signExtend(32);
    final iBrConstOff = ([
              cTerm(0, iImm8.zeroExtend(31)),
              cTerm(1, iRl.zeroExtend(31)),
              cTerm(5, iDisp16.getRange(0, 31)),
              cTerm(6, iDisp16.getRange(1, 32)),
            ].reduce((a, b) => a | b) ^
            (iBrBack & ~(iBrOff[2] | iBrOff[3] | iBrOff[4])).replicate(31))
        .named('iBrConstOff');

    // The unconditional imm8 branches: ID decides them
    final iFbra = iOp(ParticleOpcodes.fbraImm8);
    final iBbra = iOp(ParticleOpcodes.bbraImm8);
    final iIdBranch = (iFbra | iBbra).named('iIdBranch');
    // Their target, from registers: qPc +/- imm8 * 2
    final iIdOff = (iImm8.zeroExtend(32) << 1).named('iIdOff');
    final iIdTarget =
        (ks
                ? ksAdd(qPc, mux<Logic>(iBbra, ~iIdOff, iIdOff), iBbra)
                : mux<Logic>(iBbra, qPc - iIdOff, qPc + iIdOff))
            .named('iIdTarget');

    final iLinkWrites = iAny([
      ParticleOpcodes.jmp, ParticleOpcodes.rjump,
      if (config.enableLongBranches) ParticleOpcodes.rjumpDisp16,
    ]);
    final iLink = mux<Logic>(
        config.enableLongBranches
            ? iOp(ParticleOpcodes.rjumpDisp16)
            : Const(0),
        plus(qPc, 4),
        plus(qPc, 2));

    // The result's source (one-hot): 0 ALU, 1 constant, 2 Rl (LD), 3 PUSH4,
    // 4 PUSH8, 5 link, 6 LEA, 7 Rr (TRYR)
    final iLea =
        config.enableLongBranches ? iOp(ParticleOpcodes.lea) : Const(0);
    final iRes = [
      iAluRr | iAluR14,
      iConstOp | iConstR14,
      iOp(ParticleOpcodes.ld),
      iOp(ParticleOpcodes.push4),
      iOp(ParticleOpcodes.push8),
      iLinkWrites,
      iLea,
      iOp(ParticleOpcodes.fifoTryR),
    ].rconcat();

    // Destinations. d1: the result; d2: a pointer update or TRYR's status
    final iD1 = Logic(name: 'iD1', width: 4);
    final iD1v = Logic(name: 'iD1v');
    final iD1late = Logic(name: 'iD1late');
    Combinational([
      iD1 < iRr,
      iD1v < Const(0),
      iD1late < Const(0),
      If(iAluRr | iConstOp | iOp(ParticleOpcodes.ld) | iOp(ParticleOpcodes.push4),
          then: [iD1v < Const(1)]),
      If(iAluR14 | iConstR14 | iOp(ParticleOpcodes.push8),
          then: [iD1v < Const(1), iD1 < c4(14)]),
      If(iOp(ParticleOpcodes.ldi) | iOp(ParticleOpcodes.ldis) | iLinkWrites | iLea,
          then: [iD1v < Const(1), iD1 < iRl]),
      If(iLoad | iOp(ParticleOpcodes.fifoR) | iOp(ParticleOpcodes.fifoTryR) |
              iOp(ParticleOpcodes.fifoStat),
          then: [iD1v < Const(1), iD1late < Const(1)]),
      If(iTas, then: [iD1v < Const(1), iD1 < iRl, iD1late < Const(1)]),
      If(iMul | iDiv, then: [iD1v < Const(1), iD1late < Const(1)]),
      If(iOp(ParticleOpcodes.fifoTryW),
          then: [iD1v < Const(1), iD1 < c4(14), iD1late < Const(1)]),
      If(iOp(ParticleOpcodes.trapR) | iOp(ParticleOpcodes.trapImm4),
          then: [iD1v < Const(1), iD1 < c4(14)]),
    ]);
    final iD2 = Logic(name: 'iD2', width: 4);
    final iD2v = Logic(name: 'iD2v');
    final iD2late = Logic(name: 'iD2late');
    Combinational([
      iD2 < iPtrReg,
      iD2v < Const(0),
      iD2late < Const(0),
      // A load through its own pointer keeps the loaded value
      If(iPtr & ~(iLoad & iRr.eq(iRl)), then: [iD2v < Const(1)]),
      If(iOp(ParticleOpcodes.fifoTryR),
          then: [iD2v < Const(1), iD2 < c4(14), iD2late < Const(1)]),
    ]);
    // Never forward or wait on R0
    final iD1vReal = iD1v & ~iD1.eq(0);
    final iD2vReal = iD2v & ~iD2.eq(0);
    // This instruction's writes as masks (R0 never set)
    Logic oneHot(Logic r, Logic en) =>
        (Const(1, width: 16) << r.zeroExtend(16)) & en.replicate(16);
    final d1m = oneHot(iD1, iD1vReal & ~iFault);
    final d2m = oneHot(iD2, iD2vReal & ~iFault);
    final iWm = (d1m | d2m).named('iWriteMask');
    final iLm = ((d1m & iD1late.replicate(16)) | (d2m & iD2late.replicate(16)))
        .named('iLateMask');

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
            mux<Logic>(anyOf(aFromRlCodes), half.slice(3, 0), half.slice(7, 4))),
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

    final iUsesA = qUsesA[0];
    final iUsesB = qUsesB[0];

    // Register read, with WB's writes (this cycle's) bypassed
    Logic readReg(Logic s) {
      final rf = Logic(name: 'rfRead', width: 32);
      Combinational([
        rf < c32(0),
        Case(s, [
          for (var i = 1; i < 16; i++) CaseItem(c4(i), [rf < regs[i]]),
        ]),
      ]);
      return mux<Logic>(wbD2v & wbD2.eq(s), wbR2, mux<Logic>(wbD1v & wbD1.eq(s), wbVal1, rf));
    }

    // Forwarding: the youngest writer of each source among EX, MEM1 and
    // MEM2. A writer now in MEM1 or MEM2 has its value already: ID forwards
    // it into the operand register (554a). A writer now in EX will be in
    // MEM1: EX forwards from there. A late value from EX or MEM1 isn't ready
    // by then: the masks below stall ID.
    ({Logic sel, Logic val}) source(Logic s, Logic uses, Logic rf) {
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
      return (sel: sel, val: val);
    }

    final srcA = source(iSrcA, iUsesA, readReg(iSrcA));
    final srcB = source(iSrcB, iUsesB, readReg(iSrcB));
    // B as EX gets it: an ALU immediate, or the register forwarded
    final iBVal = mux<Logic>(iAluUseImm, iAluImm, srcB.val).named('iBVal');
    final iLeft = (iAluOp.eq(Const(AluOps.shiftl, width: 5)) |
            iAluOp.eq(Const(AluOps.rotl, width: 5)))
        .named('iLeft');
    // The stall (552b): the registers whose youngest writer in EX or MEM1
    // is late, picked by the sources
    final lateMask =
        (exLm | (m1Lm & ~exWm) | (m2Lm & ~exWm & ~m1Wm)).named('lateMask');
    // Nothing in flight, for XCHG (563)
    final pipeEmpty =
        (~exValid & ~m1Valid & ~m2Valid & ~wbD1v & ~wbD2v).named('pipeEmpty');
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
    final iStall = ((iUsesA & bitAt(lateMask, iSrcA)) |
            (iUsesB & bitAt(lateMask, iSrcB)) |
            (qRegBrA[0] & bitAt(exWm, iSrcA)) |
            (qRegBrB[0] & bitAt(exWm, iSrcB)) |
            (qSer[0] & ~pipeEmpty))
        .named('iStall');


    // ID advances into EX
    // Branch prediction (582): the mark on the instruction's last halfword;
    // a mark on the first halfword of a 2-word instruction means its second
    // isn't (fetch went on at a target): it is refetched, not taken
    final iPredMark = btb
        ? mux<Logic>(iTwoWord & ~qF[0], qPred[1], qPred[0]).named('iPredMark')
        : Const(0);
    final iStale2 = btb
        ? (iReady & qPred[0] & iTwoWord & ~qF[0] & ~mboxWant).named('iStale2')
        : Const(0);
    final idAdvance = (btb
            ? iReady & ~iStall & ~hold & ~mboxWant & ~iStale2
            : iReady & ~iStall & ~hold & ~mboxWant)
        .named('idAdvance');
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
    final valB = pick(exFb, exB).named('valB');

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
      shiftAmount: shAmtX,
      fieldTopIndex: exTopIdx,
      fieldLenNonZero: exLenNz,
      ksAdders: ks,
    );

    // Memory
    // The pointer is A (554g: ID makes Rl A for loads); its step, +/- the
    // size, came from ID
    final newPtr = (ks ? ksAdd(valA, exPtrStep) : valA + exPtrStep).named('newPtr');
    final effAddr = mux<Logic>(exPtr & exPre, newPtr, valA).named('effAddr');
    final memAccess = exLoad | exStore | exTas;
    final misaligned = (memAccess &
            ((exSize.eq(Const(1, width: 2)) & effAddr[0]) |
                (exSize.eq(Const(2, width: 2)) & ~effAddr.slice(1, 0).eq(0))))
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
    final brX = [Const(0), exPc.getRange(1, 32), Const(1)].concat();
    final brY = [Const(0), offsetX, exBrCarry].concat();
    final brSum = (ks ? ksAdd(brX, brY) : brX + brY).named('brSum');
    final relTarget = [brSum.getRange(1, 32), exPc[0]].concat();
    final leaAddr = [brSum.getRange(1, 32), exImm16[0]].concat();
    final isZero = valA.eq(0);
    final isNeg = valA[31];
    final isEq = (valA ^ valB).eq(0);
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
    final absTarget = mux<Logic>(exReti, epc, valA).named('absTarget');
    final brTarget = mux<Logic>(exBrAbs, absTarget, relTarget).named('brTarget');
    final oddTarget = (brTaken & exBrAbs & absTarget[0]).named('oddTarget');

    // The result (early)
    // One-hot (553b)
    Logic resTerm(int b, Logic v) => v & exRes[b].replicate(32);
    final result1 = [
      resTerm(0, alu.result),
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
    Logic vectorAddr(Logic vec) =>
        c32(trapBase) + (vec.zeroExtend(32) << strideShift);
    final vec14 = c32(trapBase + 14 * config.trapStrideBytes);
    final vec15 = c32(trapBase + 15 * config.trapStrideBytes);
    final exFaultAny = (exFault | (misaligned & ~exFault)).named('exFaultAny');
    final exception = (exFaultAny | exTrap).named('exception');
    final exR14 = mux<Logic>(exTrap & ~exFaultAny, exLink, exPc); // TRAP: PC + 2
    final exVector = mux<Logic>(exFault,
        mux<Logic>(exFaultVec14, vec14, vec15),
        mux<Logic>(misaligned, vec14,
            vectorAddr(mux<Logic>(exTrapImm, exRl, valA.slice(3, 0)))));
    // With prediction (582): only a wrong direction redirects here (a taken
    // transfer not predicted, a predicted one not taken: on to the next PC),
    // or a taken one to an odd address; MEM1 checks a predicted target
    final exRedirect = (btb
            ? exception |
                (brTaken & (~exPred | oddTarget)) |
                (exBranch & ~brTaken & exPred)
            : exception | brTaken)
        .named('exRedirect');
    // (593b) One AND-OR on selects that exclude each other, not three
    // multiplexers (the deep core's)
    Logic rTerm(Logic en, Logic v) => v & en.replicate(32);
    final exRedirectTo = [
      rTerm(exception, exVector),
      if (btb) ...[
        rTerm(~exception & brTaken & oddTarget, vec14),
        rTerm(~exception & brTaken & ~oddTarget, brTarget),
        rTerm(~exception & ~brTaken, exNext),
      ] else ...[
        rTerm(~exception & oddTarget, vec14),
        rTerm(~exception & ~oddTarget, brTarget),
      ],
    ].reduce((a, b) => a | b).named('exRedirectTo');

    // =========================================================================
    // MEM1
    // =========================================================================
    // The access: the instruction memory's port in the window, else the
    // data memory's; byte and halfword stores write their lanes
    final m1Mem = m1MemOp();
    final m1Write = r3
        ? m1Store | (m1Tas & m1TasSecond & ~m1TasThird)
        : m1Store | (m1Tas & m1TasSecond);
    final lane = m1Addr.slice(1, 0);
    // A store through Rr == Rl stores the new pointer, m1R2 (554f)
    final storeData = mux<Logic>(m1SelfPtr, m1R2, m1WData).named('storeData');
    final wMask = Logic(name: 'wMask', width: 32);
    final wData = Logic(name: 'wData', width: 32);
    Combinational([
      If(m1Size.eq(Const(2, width: 2)), then: [
        wMask < c32(0xFFFFFFFF),
        wData < storeData,
      ], orElse: [
        If(m1Size.eq(Const(1, width: 2)), then: [
          wMask < mux<Logic>(lane[1], c32(0xFFFF0000), c32(0x0000FFFF)),
          wData < [storeData.slice(15, 0), storeData.slice(15, 0)].concat(),
        ], orElse: [
          wMask < (c32(0xFF) << (lane.zeroExtend(32) << 3)),
          wData < storeData.slice(7, 0).replicate(4),
        ]),
      ]),
    ]);
    final m1Access = (m1Live & m1Mem).named('m1Access');
    imemAddr <= mux<Logic>(m1UsesImem, m1Addr, fetchPc).getRange(2, 2 + imemAddrBits);
    // Two-cycle SRAM reads (585): MEM1's access waits for its bank
    final iM1Conf = mc ? iBusyV & iBusyB.eq(m1Addr[2]) : Const(0);
    final m1ImemGo = mc ? m1UsesImem & ~iM1Conf : m1UsesImem;
    imemCe <= m1ImemGo | fetchIssue;
    imemWe <= m1ImemGo & m1Write;
    imemWData <= wData;
    imemWMask <= wMask;
    // I/O (565): 0xF000_0000 and up; the MBOX registers answered here
    final m1Io = m1Addr.getRange(28, 32).eq(Const(0xF, width: 4)).named('m1Io');
    final m1Ni = [
      m1Addr.eq(c32(0xFFFFFF08)),
      m1Addr.eq(c32(0xFFFFFF04)),
    ].concat().named('m1Ni'); // 1 the value, 2 the source
    final m1UsesDmem = (m1Access & ~m1InWin & ~m1Io).named('m1UsesDmem');
    dmemAddr <= m1Addr.getRange(2, 2 + dmemAddrBits);
    final dM1Conf = mc ? dBusyV & dBusyB.eq(m1Addr[2]) : Const(0);
    if (mc) {
      m1BankWait <= (m1UsesImem & iM1Conf) | (m1UsesDmem & dM1Conf);
    }
    final m1DmemGo = mc ? m1UsesDmem & ~dM1Conf : m1UsesDmem;
    dmemCe <= m1DmemGo;
    dmemWe <= m1DmemGo & m1Write;
    dmemWData <= wData;
    dmemWMask <= wMask;
    ioAddr <= m1Addr;
    ioWData <= wData;
    ioWMask <= wMask;
    ioWe <= m1Fire & m1Write & m1Io;
    ioRe <= m1Fire & (m1Load | m1Tas) & m1Io & m1Ni.eq(0);

    // A store into the window refetches what follows it when it hits code
    // already fetched (566): the instruction in EX, or the stream from the
    // queue's head to the fetch address
    final storeWord = m1Addr.getRange(2, 32);
    final exPc2 = plus(exPc, 2).getRange(2, 32);
    final hitsFetched0 = ((exLive &
                (storeWord.eq(exPc.getRange(2, 32)) | storeWord.eq(exPc2))) |
            (~rValid &
                storeWord.gte(qPc.getRange(2, 32)) &
                storeWord.lt(fPc.getRange(2, 32))));
    // With predictions outstanding what was fetched isn't one run from qPc
    // to fPc: refetch (582)
    final hitsFetched =
        (btb ? hitsFetched0 | pqCount.neq(0) : hitsFetched0).named('hitsFetched');
    final m1Refetch = (m1Fire & (m1Store | m1Tas) & m1InWin & hitsFetched)
        .named('m1Refetch');
    // Branch prediction (582): a predicted-taken transfer whose target was
    // wrong redirects from MEM1
    final m1Mispredict = btb
        ? (m1Fire & m1CheckTarget & ~m1BrTarget.eq(m1PredTarget)).named('m1Mispredict')
        : Const(0);
    final m1Redirect = btb ? (m1Refetch | m1Mispredict).named('m1Redirect') : m1Refetch;

    // The divider (562): started as a divide reaches MEM1, which waits for it
    final divStart =
        (m1Live & m1Div & ~m1DivStarted & ~mboxAbandon).named('divStart');
    final divider = config.enableDivider
        ? ParticleDivider(
            clk: clk,
            reset: reset,
            start: divStart,
            abort: mboxAbandon & m1Div,
            isSigned: m1DivSigned,
            dividend: m1PushData,
            divisor: m1WData,
            // (593b: one adder a step, the sign applied in a cycle of its
            // own; the deep core's)
            fast: true,
          )
        : null;
    divDone <= (divider?.done ?? Const(0));

    // The multiplier's first part (561): rows to MEM2
    final mulRows = config.enableMultiplier ? mulStage1(m1MulA, m1MulB) : null;

    // FIFO and MBOX
    fifoChanSelect <= m1Chan;
    fifoPushData <= m1PushData;
    fifoPushEn <= m1Live &
        ((m1FifoW & ~fifoPushWait) | (m1TryW & ~fifoFull));
    fifoPopEn <= m1Live & (m1FifoR | m1TryR) & ~fifoEmpty;
    mboxStrobeOut <= m1Live & m1Mbox & ~mboxSendWait;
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
    final m1R1Out = Logic(name: 'm1R1Out', width: 32);
    final m1R2Out = Logic(name: 'm1R2Out', width: 32);
    Combinational([
      m1R1Out < m1R1,
      m1R2Out < m1R2,
      If(m1FifoR, then: [m1R1Out < fifoPopData]),
      If(m1TryR, then: [
        If(~fifoEmpty, then: [m1R1Out < fifoPopData]),
        m1R2Out < mux<Logic>(fifoEmpty, c32(0), c32(1)),
      ]),
      If(m1Stat, then: [m1R1Out < fifoStatus]),
      If(m1TryW, then: [m1R1Out < mux<Logic>(fifoFull, c32(0), c32(1))]),
      // TAS: the read (last cycle) comes out of the memory in its write cycle
      If(m1Tas, then: [
        m1R1Out < (r3 ? tasRaw : mux<Logic>(m1InWin, imemRData, dmemRData)),
      ]),
      if (divider != null)
        If(m1Div, then: [
          m1R1Out < mux<Logic>(m1DivRem, divider.remainder, divider.quotient),
        ]),
      If(m1Exc, then: [m1R1Out < m1R14]),
    ]);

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
    // read began two edges ago), or the I/O port's from wbRaw
    final wbWord = mc
        ? mux<Logic>(wbIo, wbRaw, mux<Logic>(wbFromImem, imemRData, dmemRData))
        : wbRaw;
    if (r3) wbVal1 <= mux<Logic>(wbMem, align(wbWord, wbSize, wbLow), wbR1);
    m2R1Out <= mux<Logic>(m2Load,
        mux<Logic>(m2Ni[0], mboxValueReg,
            mux<Logic>(m2Ni[1], mboxSourceReg.zeroExtend(32), ldData)),
        m2R1);
    // The multiplier's second part (561): its result goes to WB, not to
    // ID's forwarding (it's late in MEM2)
    final mulOut = config.enableMultiplier
        ? (() {
            if (ks) {
              // (593b) The last add in halves, carry-select: the low half
              // and both high halves (carry 0 and 1) side by side, the low
              // half's carry picking
              final r = mulReduce(m2Rows, 2);
              final lo = ksAddCarry(r[0].getRange(0, 32), r[1].getRange(0, 32));
              final hiA = r[0].getRange(32, 64);
              final hiB = r[1].getRange(32, 64);
              final hi = mux<Logic>(lo.carry, ksAdd(hiA, hiB, Const(1)), ksAdd(hiA, hiB));
              return mux<Logic>(m2MulHigh, hi, lo.sum);
            }
            final product = mulStage2(m2Rows);
            return mux<Logic>(m2MulHigh, product.getRange(32, 64),
                product.getRange(0, 32));
          })()
        : c32(0);

    retireValid = exFire;
    retirePc = exPc;

    // =========================================================================
    // The fetch queue: drop what ID takes, append what IF2 brings
    // =========================================================================
    final appendCount = Logic(name: 'appendCount', width: 2);
    final app0 = Logic(name: 'app0', width: 16);
    final app1 = Logic(name: 'app1', width: 16);
    final appFault = Logic(name: 'appFault');
    // The word arriving: from the memory (IF2), or reading in three cycles
    // from IF3's register
    // (Two-cycle SRAM reads, 585: IF3 takes it from the memory itself, its
    // read begun two edges ago)
    final fWord = f4 ? f4Word : (r3 ? f3Word : imemRData);
    final fLive = f4 ? f4Valid & ~rValid : (r3 ? f3Valid & ~rValid : f2Valid & ~rValid);
    final fSkipLow = f4 ? f4SkipLow : (r3 ? f3SkipLow : f2SkipLow);
    final fFault = f4 ? f4Fault : (r3 ? f3Fault : f2Fault);
    // Its prediction (582): marks for the halfword it was made at
    final fPredW = f4 ? f4Pred : (r3 ? f3Pred : f2Pred);
    final fPredSlotW = f4 ? f4PredSlot : (r3 ? f3PredSlot : f2PredSlot);
    final mark0 = btb ? fPredW & (fSkipLow | ~fPredSlotW) & ~fFault : Const(0);
    final mark1 = btb ? fPredW & ~fSkipLow & fPredSlotW & ~fFault : Const(0);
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
            // A prediction at the low halfword: the high one isn't on the
            // path (fetch went on at the target)
            if (btb)
              If(fPredW & ~fPredSlotW, then: [
                appendCount < Const(1, width: 2),
              ], orElse: [
                appendCount < Const(2, width: 2),
              ])
            else
              appendCount < Const(2, width: 2),
          ]),
        ]),
      ]),
    ]);
    // The predecode of both halves of the word arriving
    final preLo = predecode(fWord.slice(15, 0));
    final preHi = predecode(fWord.slice(31, 16));
    final app0Pre = (
      srcA: mux<Logic>(fSkipLow, preHi.srcA, preLo.srcA),
      usesA: mux<Logic>(fSkipLow, preHi.usesA, preLo.usesA) & ~appFault,
      usesB: mux<Logic>(fSkipLow, preHi.usesB, preLo.usesB) & ~appFault,
      two: mux<Logic>(fSkipLow, preHi.two, preLo.two),
      regBrA: mux<Logic>(fSkipLow, preHi.regBrA, preLo.regBrA),
      regBrB: mux<Logic>(fSkipLow, preHi.regBrB, preLo.regBrB),
      ser: mux<Logic>(fSkipLow, preHi.ser, preLo.ser),
    );
    final app1Pre = preHi;

    // The queue's next state for each number of halfwords ID may take (0, 1,
    // 2), made without waiting for ID's stall (552a), which then picks one
    final fields = <List<Logic>>[
      q, qF, qSrcA, qUsesA, qUsesB, qTwo, qRegBrA, qRegBrB, qSer,
      if (btb) qPred,
    ];
    final appVals0 = <Logic>[
      app0, appFault, app0Pre.srcA, app0Pre.usesA, app0Pre.usesB, app0Pre.two,
      app0Pre.regBrA & ~appFault, app0Pre.regBrB & ~appFault,
      app0Pre.ser & ~appFault,
      if (btb) mark0,
    ];
    final appVals1 = <Logic>[
      app1, Const(0), app1Pre.srcA, app1Pre.usesA, app1Pre.usesB, app1Pre.two,
      app1Pre.regBrA, app1Pre.regBrB, app1Pre.ser,
      if (btb) mark1,
    ];
    final take2 = (idAdvance & iTwoWord & ~qF[0]).named('take2');
    final take1 = (idAdvance & ~(iTwoWord & ~qF[0])).named('take1');
    final nextFields = [for (final _ in fields) <Logic>[]];
    for (var i = 0; i < qCap; i++) {
      final perK = <List<Logic>>[];
      for (var k = 0; k <= 2; k++) {
        final baseK = (qCountNow - c4(k)).named('qBase$k');
        final keep = Const(i, width: 4).lt(baseK);
        final isApp0 = Const(i, width: 4).eq(baseK);
        final isApp1 = Const(i, width: 4).eq(baseK + c4(1));
        perK.add([
          for (var f = 0; f < fields.length; f++)
            mux<Logic>(
                keep,
                i + k < qCap
                    ? fields[f][i + k]
                    : Const(0, width: fields[f][i].width),
                mux<Logic>(isApp0, appVals0[f],
                    mux<Logic>(isApp1, appVals1[f], fields[f][i]))),
        ]);
      }
      for (var f = 0; f < fields.length; f++) {
        nextFields[f].add(mux<Logic>(take2, perK[2][f],
            mux<Logic>(take1, perK[1][f], perK[0][f])));
      }
    }
    final countK = [
      for (var k = 0; k <= 2; k++)
        qCountNow - c4(k) + appendCount.zeroExtend(4),
    ];
    final qCountNext =
        mux<Logic>(take2, countK[2], mux<Logic>(take1, countK[1], countK[0]));

    // =========================================================================
    // Registers
    // =========================================================================
    // The redirect this cycle decides, oldest first: MEM1's refetch, EX's
    // traps and branches, ID's FBRA/BBRA
    // ID's redirects: an FBRA/BBRA imm8 (unless predicted to its target);
    // with prediction (582) also a mark on an instruction that is no
    // transfer (on to the next PC) and one inside a 2-word instruction
    // (refetch it)
    final pqHead = btb ? hwToPc(pq[0]).named('pqHead') : c32(0);
    final iNext = btb
        ? mux<Logic>(iTwoWord & ~qF[0], plus(qPc, 4), plus(qPc, 2)).named('iNext')
        : c32(0);
    // A predicted FBRA/BBRA imm8 is right: a hit for its address can only
    // come from it, as any store into the window clears the buffer (MEM1
    // still checks its target)
    final idBrMiss = btb ? iIdBranch & ~iFault & ~iPredMark : Const(0);
    final idStale1 = btb
        ? (iPredMark & ~iIdBranch & ~iBranch & ~iFault).named('idStale1')
        : Const(0);
    final idRedirect = (btb
            ? (idAdvance & (idBrMiss | idStale1)) | iStale2
            : idAdvance & iIdBranch & ~iFault)
        .named('idRedirect');
    final idRedirectTo = btb
        ? mux<Logic>(iStale2, qPc, mux<Logic>(idStale1, iNext, iIdTarget))
        : iIdTarget;
    // A predicted instruction leaves ID: its target leaves the queue
    final pqPop = btb ? (idAdvance & iPredMark).named('pqPop') : Const(0);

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
              iStale2)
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
          mux<Logic>(cPush & cTopUp.eq(Const(i, width: 3)), exNext.getRange(1, winBits), cRas[i]),
      ];
      // The speculative one: fetch pushes a predicted call's return address
      // and pops for a predicted return, on the stack as it is this cycle
      // (rasBase: the committed one when a redirect takes effect; nothing
      // older than a redirecting instruction still commits by then)
      final sPush = (fPredict & fPredCall).named('rasPush');
      final sPop = (fPredict & fPredRet).named('rasPop');
      final rasNext = (rasBaseTop + Const(1, width: 3)).named('rasNext');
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
        rasTop < mux<Logic>(sPush, rasNext,
            mux<Logic>(sPop, rasBaseTop - Const(1, width: 3), rasBaseTop)),
        for (var i = 0; i < rasN; i++)
          ras[i] < mux<Logic>(sPush & rasNext.eq(Const(i, width: 3)), fRetHw, rasBase[i]),
      ]);
    }

    Sequential(clk, reset: reset, resetValues: {
      rValid: Const(1),
      rTarget: c32(trapBase),
      rFromEx: Const(0),
      rFromMem1: Const(0),
      fPc: c32(trapBase),
      fStopped: Const(0),
      f2Valid: Const(0),
      f2SkipLow: Const(0),
      f2Fault: Const(0),
      if (r3) f3Valid: Const(0),
      if (f4) f4Valid: Const(0),
      if (f4 && btb) f4Pred: Const(0),
      if (r3) m1TasThird: Const(0),
      if (r3) wbMem: Const(0),
      if (btb) ...{
        f2Pred: Const(0),
        f3Pred: Const(0),
        pqCount: Const(0, width: 3),
        rasTop: Const(0, width: 3),
        cRasTop: Const(0, width: 3),
        for (var i = 0; i < btbN; i++) btbValid[i]: Const(0),
      },
      qCount: Const(0, width: 4),
      qPc: c32(trapBase),
      exValid: Const(0),
      exWm: Const(0, width: 16),
      exLm: Const(0, width: 16),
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
      m2Lm: Const(0, width: 16),
      m1DivStarted: Const(0),
      if (config.enableShadowBank)
        for (var i = 1; i < 16; i++) shadow[i]: c32(0),
      for (var i = 1; i < 16; i++) regs[i]: c32(0),
    }, [
      // ---- Redirect ----
      rValid < (m1Redirect | exRedirectFire | idRedirect | mboxTake),
      rFromEx < Const(0),
      rFromMem1 < Const(0),
      // (593b) The target as one AND-OR on the priorities, not four
      // multiplexers (the deep core's)
      rTarget < () {
        final p1 = mboxAbandon;
        final p2 = ~p1 & m1Redirect;
        final p3 = ~p1 & ~m1Redirect & exRedirectFire;
        final rest = ~p1 & ~m1Redirect & ~exRedirectFire;
        return [
          rTerm(p1 | (rest & mboxTakeId), mboxVector),
          rTerm(p2, btb ? mux<Logic>(m1Refetch, plus(m1Pc, 2), m1BrTarget) : plus(m1Pc, 2)),
          rTerm(p3, exRedirectTo),
          rTerm(rest & ~mboxTakeId, idRedirectTo),
        ].reduce((a, b) => a | b);
      }(),
      If(mboxAbandon | m1Redirect, then: [
        rFromMem1 < Const(1),
      ], orElse: [
        If(exRedirectFire, then: [
          rFromEx < Const(1),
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
      if (f4) ...[
        f4Valid < f3Valid & ~rValid,
        f4SkipLow < f3SkipLow,
        f4Fault < f3Fault,
        f4Word < imemRData,
        if (btb) ...[
          f4Pred < f3Pred & f3Valid & ~rValid,
          f4PredSlot < f3PredSlot,
        ],
      ],
      if (btb) ...[
        f2Pred < fPredict,
        f2PredSlot < fPredSlot,
        if (r3) ...[
          f3Pred < f2Pred & f2Valid & ~rValid,
          f3PredSlot < f2PredSlot,
        ],
        // The predicted targets: emptied by a redirect; ID takes the oldest,
        // fetch adds one
        for (var k = 0; k < pqN; k++)
          pq[k] <
              mux<Logic>(
                  fPredict &
                      mux<Logic>(rValid, Const(0, width: 3),
                              pqCount - mux<Logic>(pqPop, Const(1, width: 3), Const(0, width: 3)))
                          .eq(Const(k, width: 3)),
                  fPredHw,
                  mux<Logic>(pqPop & ~rValid, k + 1 < pqN ? pq[k + 1] : pq[k], pq[k])),
        pqCount <
            mux<Logic>(rValid, Const(0, width: 3),
                    pqCount - mux<Logic>(pqPop, Const(1, width: 3), Const(0, width: 3))) +
                mux<Logic>(fPredict, Const(1, width: 3), Const(0, width: 3)),
      ],
      If(fetchIssue, then: [
        // Predicted (582): on at the target (a +2 one fetches its word and
        // skips the low halfword)
        fPc < (btb
            ? mux<Logic>(fPredict, hwToPc(fPredHw),
                plus([fetchPc.slice(31, 2), Const(0, width: 2)].concat(), 4))
            : plus([fetchPc.slice(31, 2), Const(0, width: 2)].concat(), 4)),
      ], orElse: [
        If(rValid, then: [fPc < rTarget]),
      ]),
      fStopped < mux<Logic>(rValid, fetchFault, fStopped | fetchFault),
      for (var f = 0; f < fields.length; f++)
        for (var i = 0; i < qCap; i++) fields[f][i] < nextFields[f][i],
      qCount < qCountNext,
      qPc < mux<Logic>(rValid, rTarget,
          btb
              ? mux<Logic>(pqPop, pqHead,
                  mux<Logic>(take2, plus(qPc, 4), mux<Logic>(take1, plus(qPc, 2), qPc)))
              : mux<Logic>(take2, plus(qPc, 4), mux<Logic>(take1, plus(qPc, 2), qPc))),

      // ---- ID -> EX ----
      // EX's registers load whenever the pipeline isn't held (552d); exValid
      // says whether they hold an instruction
      exValid < idAdvance | (hold & exLive),
      If(~hold, then: [
        exPc < qPc,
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
        exAluOH < [for (var o = 0; o < 32; o++) iAluOp.eq(Const(o, width: 5))].rconcat(),
        exConst < iConst,
        exLink < iLink,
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
          exPredTarget < pqHead,
          // the next PC; for an FBRA/BBRA imm8 its target
          exNext < mux<Logic>(iIdBranch, iIdTarget, iNext),
          exLastHalf < mux<Logic>(iTwoWord & ~qF[0], qPc + c32(2), qPc),
          exIdBr < iIdBranch & ~iFault,
          exIsCall < iLinkWrites & ~iRl.eq(0) & ~iFault,
          exIsRet < iOp(ParticleOpcodes.jmp) & iRl.eq(0) & iRr.eq(14) & ~iFault,
        ],
        exLinkWrites < iLinkWrites,
        exTrap < (iOp(ParticleOpcodes.trapR) | iOp(ParticleOpcodes.trapImm4)) & ~iFault,
        exTrapImm < iOp(ParticleOpcodes.trapImm4),
        exFault < iFault,
        exFaultVec14 < qF[0],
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
        exA < valA,
        exB < valB,
        exFa < Const(1 << 2, width: 3),
        exFb < Const(1 << 2, width: 3),
      ]),

      // ---- The hazard masks follow their instructions ----
      exWm < mux<Logic>(idAdvance, iWm, mux<Logic>(hold & exLive, exWm, Const(0, width: 16))),
      exLm < mux<Logic>(idAdvance, iLm, mux<Logic>(hold & exLive, exLm, Const(0, width: 16))),
      m1Wm < mux<Logic>(exFire, exWm, mux<Logic>(hold & m1Live, m1Wm, Const(0, width: 16))),
      m1Lm < mux<Logic>(exFire, exLm, mux<Logic>(hold & m1Live, m1Lm, Const(0, width: 16))),

      // ---- EX -> MEM1 ----
      If(exFire, then: [
        m1Valid < Const(1),
        m1Pc < exPc,
        m1Addr < effAddr,
        m1WData < valB,
        m1SelfPtr < exSelfPtr,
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
        m1R2 < mux<Logic>(oddTarget, absTarget, newPtr),
        if (btb) ...[
          m1BrValid < (exBranch | exIdBr) & ~exception & ~oddTarget,
          m1BrTaken < brTaken | exIdBr,
          m1BrTarget < mux<Logic>(exIdBr, exNext, brTarget),
          m1CheckTarget < (exBranch & exPred & brTaken & ~oddTarget & ~exception) |
              (exIdBr & exPred),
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
              tasRaw < mux<Logic>(m1InWin, imemRData, dmemRData),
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
      m2Mul < m1Fire & m1Mul,
      m2MulHigh < m1MulHigh,
      if (mulRows != null)
        for (var i = 0; i < 4; i++) m2Rows[i] < mulRows[i],
      // A multiply's write is late in MEM2, and reading in three cycles a
      // load's from the memory or the I/O port (not the MBOX registers)
      m2Lm < mux<Logic>(
          r3 ? m1Fire & (m1Mul | (m1Load & m1Ni.eq(0))) : m1Fire & m1Mul,
          m1Lm,
          Const(0, width: 16)),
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

      // ---- WB: the register writes (d2 wins) ----
      for (var i = 1; i < 16; i++)
        If(swapNow &
                (iXchgAll | (i < 15 ? iXchgMost : Const(0)) |
                    (iXchg & iRr.eq(c4(i)))),
            then: [
              regs[i] < shadow[i],
              if (config.enableShadowBank) shadow[i] < regs[i],
            ],
            orElse: [
              If(wbD2v & wbD2.eq(c4(i)), then: [regs[i] < wbR2], orElse: [
                If(wbD1v & wbD1.eq(c4(i)), then: [regs[i] < wbVal1]),
              ]),
            ]),

      ...btbSeq,

      // ---- EI, DI, RETI ----
      // (Not for an instruction on a path MEM1 finds mispredicted, 582)
      If(btb
              ? exFire & ~exception & (exEi | (exReti & brTaken)) & ~m1Mispredict
              : exFire & ~exception & (exEi | (exReti & brTaken)),
          then: [trapsMasked < Const(0)]),
      If(btb ? exFire & ~exception & exDi & ~m1Mispredict : exFire & ~exception & exDi,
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
            mux<Logic>(m1Wait, m1Pc + c32(2), m1Pc), qPc),
        trapsMasked < Const(1),
        mboxValueReg < mboxPendingData,
        mboxSourceReg < mboxPendingSrc,
      ]),
    ]);
  }
}
