// =============================================================================
// File: hdl/parcore/lib/ghz_estimate.dart
// Description: What a stage core's run would cost on ParticleGhzCore
//              (road_to_ghz.md step B), from a profile of the run on today's
//              core: profile_parcore.dart --ghz (559).
// =============================================================================
//
// The GHz core runs one instruction a cycle (2-word ones too), and adds:
//   * 3 bubbles after a control transfer EX decides (a taken branch, a
//     jump, a trap), 2 after FBRA/BBRA imm8 (ID decides them);
//   * 2 bubbles when an instruction uses the late result (a load's, TAS's,
//     FIFO.R's, FIFO.STAT's, FIFO.TRYR's, FIFO.TRYW's) of the one just ahead,
//     1 when one instruction lies between;
//   * 1 bubble when a register-relative branch (BRANCH, RJUMP, JTBL,
//     FBRA/BBRA.cc Rl) takes its offset from the instruction just ahead.
// From each instruction's count and how often it was taken (the profile),
// and the program's code, this adds them up. It leaves out what it can't see
// from the profile: waits in FIFO.R and FIFO.W and for MBOX (they depend on
// the other cores), and the fetch's cycle when a load or store uses the
// instruction memory.

import 'package:particle_rohd/constants.dart';

/// The GHz core's costs, in bubbles.
class GhzCosts {
  static const takenEx = 3;
  static const takenId = 2;
  static const lateNext = 2;
  static const lateGap = 1;
  static const regBranch = 1;
}

/// What the estimate needs of one instruction.
class GhzInst {
  final int opcode;
  final int length; // bytes: 2 or 4
  final List<int> reads; // registers read (R0 left out)
  final Set<int> writes; // registers written
  final Set<int> lateWrites; // those whose value comes late
  final bool control; // a control transfer (it may be taken)
  final bool idBranch; // FBRA/BBRA imm8: ID decides it
  final int? regBranchOffset; // a register-relative branch's offset register

  const GhzInst(this.opcode, this.length, this.reads, this.writes,
      this.lateWrites, this.control, this.idBranch, this.regBranchOffset);
}

final _loads = [
  for (var g = 1; g <= 3; g++)
    for (var m = 0; m <= 4; m++) (g << 4) | m,
];
final _stores = [
  for (var g = 1; g <= 3; g++)
    for (var m = 5; m <= 9; m++) (g << 4) | m,
];
const _twoWord = [
  ParticleOpcodes.ldi,
  ParticleOpcodes.ldis,
  ParticleOpcodes.lea,
  ParticleOpcodes.bextrImm,
  ParticleOpcodes.braDisp16,
  ParticleOpcodes.rjumpDisp16,
  ParticleOpcodes.braZDisp16,
  ParticleOpcodes.braNZDisp16,
  ParticleOpcodes.braNDisp16,
  ParticleOpcodes.braPDisp16,
  ParticleOpcodes.beqDisp16,
  ParticleOpcodes.bneDisp16,
];
const _readsR14 = [
  ParticleOpcodes.push8,
  ParticleOpcodes.sltR14Imm8,
  ParticleOpcodes.sltR14NegImm8,
  ParticleOpcodes.ssltR14Imm8,
  ParticleOpcodes.ssltR14NegImm8,
  ParticleOpcodes.fbraZImm8,
  ParticleOpcodes.fbraNImm8,
  ParticleOpcodes.fbraPImm8,
  ParticleOpcodes.fbraNZImm8,
  ParticleOpcodes.bbraZImm8,
  ParticleOpcodes.bbraNImm8,
  ParticleOpcodes.bbraPImm8,
  ParticleOpcodes.bbraNZImm8,
];
// ALU operations writing Rr, from Rr (and Rl when in _aluUsesB)
const _aluRr = [
  ParticleOpcodes.add,
  ParticleOpcodes.sub,
  ParticleOpcodes.addImm4,
  ParticleOpcodes.subImm4,
  ParticleOpcodes.neg,
  ParticleOpcodes.sadd,
  ParticleOpcodes.ssub,
  ParticleOpcodes.saddImm4,
  ParticleOpcodes.ssubImm4,
  ParticleOpcodes.notOp,
  ParticleOpcodes.nezOp,
  ParticleOpcodes.andOp,
  ParticleOpcodes.orOp,
  ParticleOpcodes.xorOp,
  ParticleOpcodes.andImm4,
  ParticleOpcodes.orImm4,
  ParticleOpcodes.xorImm4,
  ParticleOpcodes.shiftL,
  ParticleOpcodes.shiftR,
  ParticleOpcodes.ashiftR,
  ParticleOpcodes.rotL,
  ParticleOpcodes.rotR,
  ParticleOpcodes.shiftLImm4,
  ParticleOpcodes.shiftRImm4,
  ParticleOpcodes.ashiftRImm4,
  ParticleOpcodes.rotLImm4,
  ParticleOpcodes.rotRImm4,
  ParticleOpcodes.sext8,
  ParticleOpcodes.sext16,
  ParticleOpcodes.bextr,
  ParticleOpcodes.clz,
  ParticleOpcodes.bset,
  ParticleOpcodes.bsetImm4,
  ParticleOpcodes.bclr,
  ParticleOpcodes.bclrImm4,
  ParticleOpcodes.binv,
  ParticleOpcodes.binvImm4,
  ParticleOpcodes.bget,
  ParticleOpcodes.bgetImm4,
  ParticleOpcodes.rev32,
  ParticleOpcodes.slt,
  ParticleOpcodes.sltImm4,
  ParticleOpcodes.sltNegImm4,
  ParticleOpcodes.sslt,
  ParticleOpcodes.ssltImm4,
  ParticleOpcodes.ssltNegImm4,
  ParticleOpcodes.seq,
  ParticleOpcodes.sne,
  ParticleOpcodes.sle,
  ParticleOpcodes.ssle,
  ParticleOpcodes.bextrImm,
  ParticleOpcodes.mull,
  ParticleOpcodes.mulh,
  ParticleOpcodes.smulh,
  ParticleOpcodes.mulhsu,
  ParticleOpcodes.mullImm4,
  ParticleOpcodes.mulhImm4,
  ParticleOpcodes.smulhImm4,
  ParticleOpcodes.mulhsuImm4,
  ParticleOpcodes.div,
  ParticleOpcodes.mod,
  ParticleOpcodes.sdiv,
  ParticleOpcodes.smod,
  ParticleOpcodes.divImm4,
  ParticleOpcodes.modImm4,
  ParticleOpcodes.sdivImm4,
  ParticleOpcodes.smodImm4,
];
const _aluUsesB = [
  ParticleOpcodes.add,
  ParticleOpcodes.sub,
  ParticleOpcodes.sadd,
  ParticleOpcodes.ssub,
  ParticleOpcodes.andOp,
  ParticleOpcodes.orOp,
  ParticleOpcodes.xorOp,
  ParticleOpcodes.shiftL,
  ParticleOpcodes.shiftR,
  ParticleOpcodes.ashiftR,
  ParticleOpcodes.rotL,
  ParticleOpcodes.rotR,
  ParticleOpcodes.bextr,
  ParticleOpcodes.bset,
  ParticleOpcodes.bclr,
  ParticleOpcodes.binv,
  ParticleOpcodes.bget,
  ParticleOpcodes.slt,
  ParticleOpcodes.sslt,
  ParticleOpcodes.seq,
  ParticleOpcodes.sne,
  ParticleOpcodes.sle,
  ParticleOpcodes.ssle,
  ParticleOpcodes.mull,
  ParticleOpcodes.mulh,
  ParticleOpcodes.smulh,
  ParticleOpcodes.mulhsu,
  ParticleOpcodes.div,
  ParticleOpcodes.mod,
  ParticleOpcodes.sdiv,
  ParticleOpcodes.smod,
];
const _aluR14 = [
  ParticleOpcodes.sltR14Imm8,
  ParticleOpcodes.sltR14NegImm8,
  ParticleOpcodes.ssltR14Imm8,
  ParticleOpcodes.ssltR14NegImm8,
];
// Instructions that don't read Rr as A (loads, CLZ and BEXTR imm read Rl)
const _noA = [
  ParticleOpcodes.ld,
  ParticleOpcodes.ldImm4,
  ParticleOpcodes.ldImm8,
  ParticleOpcodes.ldNegImm4,
  ParticleOpcodes.ldNegImm8,
  ParticleOpcodes.ldi,
  ParticleOpcodes.ldis,
  ParticleOpcodes.trapImm4,
  ParticleOpcodes.fbraImm8,
  ParticleOpcodes.bbraImm8,
  ParticleOpcodes.cpuinfo,
  ParticleOpcodes.ei,
  ParticleOpcodes.di,
  ParticleOpcodes.reti,
  ParticleOpcodes.waitOp,
  ParticleOpcodes.haltOp,
  ParticleOpcodes.fifoR,
  ParticleOpcodes.fifoStat,
  ParticleOpcodes.lea,
  ParticleOpcodes.braDisp16,
  ParticleOpcodes.rjumpDisp16,
  ParticleOpcodes.clz,
  ParticleOpcodes.bextrImm,
];
const _otherUsesB = [
  ParticleOpcodes.tas,
  ParticleOpcodes.ld,
  ParticleOpcodes.fbraZR,
  ParticleOpcodes.fbraNR,
  ParticleOpcodes.fbraPR,
  ParticleOpcodes.bbraZR,
  ParticleOpcodes.bbraNR,
  ParticleOpcodes.bbraPR,
  ParticleOpcodes.fifoR,
  ParticleOpcodes.fifoW,
  ParticleOpcodes.fifoStat,
  ParticleOpcodes.fifoTryR,
  ParticleOpcodes.fifoTryW,
  ParticleOpcodes.mboxR,
  ParticleOpcodes.beqDisp16,
  ParticleOpcodes.bneDisp16,
  ParticleOpcodes.mbox,
];
const _control = [
  ParticleOpcodes.jmp,
  ParticleOpcodes.rjump,
  ParticleOpcodes.trapR,
  ParticleOpcodes.trapImm4,
  ParticleOpcodes.branch,
  ParticleOpcodes.jtbl,
  ParticleOpcodes.reti,
  ParticleOpcodes.fbraImm8,
  ParticleOpcodes.fbraZR,
  ParticleOpcodes.fbraNR,
  ParticleOpcodes.fbraPR,
  ParticleOpcodes.fbraZImm4,
  ParticleOpcodes.fbraNImm4,
  ParticleOpcodes.fbraPImm4,
  ParticleOpcodes.fbraZImm8,
  ParticleOpcodes.fbraNImm8,
  ParticleOpcodes.fbraPImm8,
  ParticleOpcodes.fbraNZImm4,
  ParticleOpcodes.fbraNZImm8,
  ParticleOpcodes.bbraImm8,
  ParticleOpcodes.bbraZR,
  ParticleOpcodes.bbraNR,
  ParticleOpcodes.bbraPR,
  ParticleOpcodes.bbraZImm4,
  ParticleOpcodes.bbraNImm4,
  ParticleOpcodes.bbraPImm4,
  ParticleOpcodes.bbraZImm8,
  ParticleOpcodes.bbraNImm8,
  ParticleOpcodes.bbraPImm8,
  ParticleOpcodes.bbraNZImm4,
  ParticleOpcodes.bbraNZImm8,
  ParticleOpcodes.braZDisp16,
  ParticleOpcodes.braNZDisp16,
  ParticleOpcodes.braNDisp16,
  ParticleOpcodes.braPDisp16,
  ParticleOpcodes.braDisp16,
  ParticleOpcodes.rjumpDisp16,
  ParticleOpcodes.beqDisp16,
  ParticleOpcodes.bneDisp16,
];

/// Decodes the instruction whose first halfword is [h].
GhzInst ghzDecode(int h) {
  final op = (h >> 8) & 0xFF;
  final rr = (h >> 4) & 0xF;
  final rl = h & 0xF;
  final isLoad = _loads.contains(op);
  final isStore = _stores.contains(op);
  final ptrMode = (isLoad || isStore) && ((op & 0xF) % 5) != 0;

  // Sources (as the GHz core reads them)
  final reads = <int>[];
  final aFromRl =
      isLoad || op == ParticleOpcodes.clz || op == ParticleOpcodes.bextrImm;
  if (_readsR14.contains(op)) {
    reads.add(14);
  } else if (aFromRl) {
    reads.add(rl);
  } else if (!_noA.contains(op)) {
    reads.add(rr);
  }
  if (_aluUsesB.contains(op) || isStore || _otherUsesB.contains(op)) {
    reads.add(rl);
  }
  reads.removeWhere((r) => r == 0);

  // Destinations
  final writes = <int>{};
  final late = <int>{};
  void w(int r, {bool isLate = false}) {
    if (r == 0) return;
    writes.add(r);
    if (isLate) late.add(r);
  }

  if (_aluRr.contains(op) ||
      [
        ParticleOpcodes.ldImm4,
        ParticleOpcodes.ldNegImm4,
        ParticleOpcodes.cpuinfo,
        ParticleOpcodes.ld,
        ParticleOpcodes.push4
      ].contains(op)) {
    w(rr);
  }
  if (_aluR14.contains(op) ||
      [
        ParticleOpcodes.ldImm8,
        ParticleOpcodes.ldNegImm8,
        ParticleOpcodes.push8,
        ParticleOpcodes.trapR,
        ParticleOpcodes.trapImm4
      ].contains(op)) {
    w(14);
  }
  if ([
    ParticleOpcodes.ldi,
    ParticleOpcodes.ldis,
    ParticleOpcodes.jmp,
    ParticleOpcodes.rjump,
    ParticleOpcodes.rjumpDisp16,
    ParticleOpcodes.lea
  ].contains(op)) {
    w(rl);
  }
  if (isLoad || op == ParticleOpcodes.fifoR || op == ParticleOpcodes.fifoStat)
    w(rr, isLate: true);
  if (op == ParticleOpcodes.fifoTryR) {
    w(rr, isLate: true);
    w(14, isLate: true);
  }
  if (op == ParticleOpcodes.fifoTryW) w(14, isLate: true);
  if (op == ParticleOpcodes.tas) w(rl, isLate: true);
  if (ptrMode && !(isLoad && rr == rl)) w(isStore ? rr : rl);

  int? regBranch;
  if ([ParticleOpcodes.branch, ParticleOpcodes.rjump, ParticleOpcodes.jtbl]
      .contains(op)) regBranch = rr;
  if ([
    ParticleOpcodes.fbraZR,
    ParticleOpcodes.fbraNR,
    ParticleOpcodes.fbraPR,
    ParticleOpcodes.bbraZR,
    ParticleOpcodes.bbraNR,
    ParticleOpcodes.bbraPR
  ].contains(op)) {
    regBranch = rl;
  }

  return GhzInst(
      op,
      _twoWord.contains(op) ? 4 : 2,
      reads,
      writes,
      late,
      _control.contains(op),
      op == ParticleOpcodes.fbraImm8 || op == ParticleOpcodes.bbraImm8,
      regBranch == 0 ? null : regBranch);
}

/// One core's estimate.
class GhzCoreEstimate {
  int instructions = 0;
  int takenBubbles = 0;
  int lateBubbles = 0;
  int regBranchBubbles = 0;

  /// The bubbles each instruction causes (by its address).
  final Map<int, int> bubblesAt = {};

  /// The cycles the core spends on its own work (no waits).
  int get cycles =>
      instructions + takenBubbles + lateBubbles + regBranchBubbles;

  void _add(int addr, int n) {
    if (n > 0) bubblesAt.update(addr, (x) => x + n, ifAbsent: () => n);
  }
}

/// Estimates a core's own cycles on the GHz core. [halfword] reads the
/// program at an address; [counts] holds, for each instruction run, how
/// often it ran and how often the next instruction wasn't the next in
/// memory; [starts] is every instruction's address in the program (from
/// its listing), to find the instruction before a branch.
GhzCoreEstimate estimateGhzCore({
  required int Function(int addr) halfword,
  required Map<int, (int entries, int taken)> counts,
  required List<int> starts,
}) {
  final sorted = [...starts]..sort();
  final startSet = sorted.toSet();
  int? before(int a) {
    // Binary search for the last start below a
    var lo = 0, hi = sorted.length - 1, best = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid] < a) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return best < 0 ? null : sorted[best];
  }

  final est = GhzCoreEstimate();
  final decoded = <int, GhzInst>{};
  GhzInst dec(int a) => decoded.putIfAbsent(a, () => ghzDecode(halfword(a)));

  counts.forEach((a, v) {
    final (entries, taken) = v;
    if (entries == 0 || !startSet.contains(a)) return;
    final i = dec(a);
    est.instructions += entries;

    // Control transfers
    final tb = taken * (i.idBranch ? GhzCosts.takenId : GhzCosts.takenEx);
    est.takenBubbles += tb;
    est._add(a, tb);

    // A late result used by the next instruction, or the one after
    final fallThrough = entries - taken;
    if (i.lateWrites.isNotEmpty && !i.control && fallThrough > 0) {
      final n1 = a + i.length;
      final i1 = dec(n1);
      if (i1.reads.any(i.lateWrites.contains)) {
        final b = fallThrough * GhzCosts.lateNext;
        est.lateBubbles += b;
        est._add(a, b);
      } else if (!i1.control) {
        final still = i.lateWrites.difference(i1.writes);
        final i2 = dec(n1 + i1.length);
        if (i2.reads.any(still.contains)) {
          final b = fallThrough * GhzCosts.lateGap;
          est.lateBubbles += b;
          est._add(a, b);
        }
      }
    }

    // A register-relative branch whose offset the instruction ahead writes
    // (early: a late write is counted above)
    final off = i.regBranchOffset;
    if (off != null) {
      final p = before(a);
      if (p != null) {
        final ip = dec(p);
        if (p + ip.length == a &&
            !ip.control &&
            ip.writes.contains(off) &&
            !ip.lateWrites.contains(off)) {
          final b = entries * GhzCosts.regBranch;
          est.regBranchBubbles += b;
          est._add(a, b);
        }
      }
    }
  });
  return est;
}
