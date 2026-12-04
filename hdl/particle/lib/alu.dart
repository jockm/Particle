// =============================================================================
// File: hdl/particle/lib/alu.dart
// Architecture: Particle 32-bit RISC Core
// Description: Combinational ALU with 32-bit logic, shifts, math, comparisons,
//              and extended native instructions (NEG, REV32, SEQ, SNE, SLE, SSLE).
// =============================================================================
//
// The units are shared so the ALU stays small:
//   * One 33-bit adder does ADD and SUB, and its carry gives every less-than
//     (SLT, SSLT, SLE, SSLE); one equality compare gives SEQ, SNE and the
//     "or equal" of SLE and SSLE.
//   * One right-rotator does every shift and rotate, BEXTR and BGET: a left
//     shift or rotate by s is a right rotate by -s, and masks then clear (or,
//     for ASHIFTR, fill with the sign) the bits shifted in.
//   * One logic unit does AND, OR, XOR and NOT, and BSET, BCLR and BINV with a
//     one-hot bit made from the shift masks.
//   * The one-bit results (comparisons, NEZ, BGET) share one flag.

import 'package:rohd/rohd.dart';
import 'constants.dart';
import 'ks_adder.dart';

/// Which of the ALU's operations an instance makes (the deep core splits
/// them over two stages, step D).
enum AluPart {
  /// Every operation.
  all,

  /// The one-cycle ones (with a Kogge-Stone adder): add and subtract, the
  /// compares, the logic and bit operations, NEG, REV32, SEXT, NEZ.
  early,

  /// The rotator's and CLZ: shifts, rotates, BEXTR, SBEXTR, BGET, CLZ.
  late;

  /// The ALU operations [late] makes.
  static const lateOps = [
    AluOps.shiftl, AluOps.shiftr, AluOps.ashiftr, AluOps.rotl, AluOps.rotr,
    AluOps.bextr, AluOps.sbextr, AluOps.bget, AluOps.clz,
  ];
}

class ParticleAlu extends Module {
  /// Which operations it makes (default: all).
  final AluPart part;

  /// Whether it makes the adder's operations (default: yes).
  final bool withAdder;

  /// Whether its adder is a Kogge-Stone module of its own (default: no;
  /// see CpuConfig.ksAdders).
  final bool ksAdders;

  Logic get result => output('result');
  Logic get isZero => output('isZero');
  Logic get isNegative => output('isNegative');

  /// [shiftAmount] (optional): the rotator's amount, operand B's low 5
  /// bits already inverted for a left shift or rotate (made early by a
  /// pipelined core). [fieldTopIndex] and [fieldLenNonZero] (optional,
  /// together): SBEXTR's top field bit, B's s + len - 1 (6 bits), and
  /// whether len isn't 0. Without them the ALU makes them from B.
  /// [aluOneHot] (optional): the operation one-hot (32 bits, bit `aluOp`),
  /// made early by a pipelined core, so no decode is on the ALU's paths
  /// (the deep core's). [withAdder] false leaves out the adder's
  /// operations (ADD, SUB, NEG and the less-than comparisons), which a
  /// pipelined core makes itself (the deep core, in two halves).
  ParticleAlu({
    required Logic operandA,
    required Logic operandB,
    required Logic aluOp,
    Logic? shiftAmount,
    Logic? aluOneHot,
    Logic? fieldTopIndex,
    Logic? fieldLenNonZero,
    this.part = AluPart.all,
    this.withAdder = true,
    this.ksAdders = false,
    super.name = 'particle_alu',
  }) {
    operandA = addInput('operandA', operandA, width: ParticleWidths.word);
    operandB = addInput('operandB', operandB, width: ParticleWidths.word);
    aluOp = addInput('aluOp', aluOp, width: 5);
    if (aluOneHot != null) {
      _aluOneHot = addInput('aluOneHot', aluOneHot, width: 32);
    }
    if (shiftAmount != null) {
      _shiftAmount = addInput('shiftAmount', shiftAmount, width: 5);
    }
    if ((fieldTopIndex == null) != (fieldLenNonZero == null)) {
      throw ArgumentError('fieldTopIndex and fieldLenNonZero go together');
    }
    if (fieldTopIndex != null) {
      _fieldTopIndex = addInput('fieldTopIndex', fieldTopIndex, width: 6);
      _fieldLenNonZero = addInput('fieldLenNonZero', fieldLenNonZero!);
    }

    addOutput('result', width: ParticleWidths.word);
    addOutput('isZero');
    addOutput('isNegative');

    _build();
  }

  Logic? _shiftAmount;
  Logic? _aluOneHot;
  Logic? _fieldTopIndex;
  Logic? _fieldLenNonZero;

  void _build() {
    const w = ParticleWidths.word;
    final a = input('operandA');
    final b = input('operandB');
    final aluOp = input('aluOp');

    final opHot = _aluOneHot;
    Logic isOp(int code) =>
        opHot != null ? opHot[code] : aluOp.eq(Const(code, width: 5));
    Logic anyOp(List<int> codes) =>
        codes.map(isOp).reduce((x, y) => x | y);
    Logic ones(Logic bit) => bit.replicate(w);

    // ---- Adder: ADD, SUB, and the less-than comparisons ----
    final subtract = anyOp([
      AluOps.sub,
      AluOps.slt,
      AluOps.sslt,
      AluOps.sle,
      AluOps.ssle,
    ]);
    // {0, A, 1} + {0, B ^ sub, sub}: the low bit carries sub in
    final addX = [Const(0), a, Const(1)].concat();
    final addY = [Const(0), b ^ ones(subtract), subtract].concat();
    final sum = Logic(name: 'alu_sum', width: w + 2);
    // (the GHz core with the operation one-hot and Kogge-Stone adders, 593b:
    // two adders, A + B and A - B, side by side, the operation picking after,
    // so its select, fanned out to every bit, isn't in front of the adder)
    final dual = part == AluPart.all && ksAdders && opHot != null;
    final diff = dual
        ? ksAdd(addX, [Const(0), ~b, Const(1)].concat()).named('alu_diff')
        : null;
    sum <= (dual
        ? mux(subtract,
            diff!, ksAdd(addX, [Const(0), b, Const(0)].concat()))
        : part == AluPart.all && !ksAdders
        ? addX + addY
        : ksAdd(addX, addY));
    final addOut = sum.getRange(1, w + 1);
    // For a subtraction the carry out is 1 when A >= B (unsigned)
    final ltu = ~(dual ? diff! : sum)[w + 1];
    final signA = a[w - 1];
    final signB = b[w - 1];
    final lts = mux(signA ^ signB, signA, ltu);
    final eq = a.eq(b);

    // ---- Rotator: shifts, rotates, BEXTR, BGET ----
    final s = b.getRange(0, 5);
    final left = anyOp([AluOps.shiftl, AluOps.rotl]);
    // A left rotate by s is a right rotate by 32 - s: by 1, a fixed stage
    // whose select (the operation) is early, so it goes first; then by ~s
    // (31 - s), so the amount needs no negation
    final amount = _shiftAmount ?? (s ^ left.replicate(5));
    var rot = ParticleRotateStage(a, left, 1, name: 'rot_stage_left').y;
    for (var k = 0; k < 5; k++) {
      rot = ParticleRotateStage(rot, amount[k], 1 << k, name: 'rot_stage$k').y;
    }
    // leftMask bit i = (i >= s): the bits a left shift by s keeps.
    // rightMask is its mirror image: the bits a right shift by s keeps.
    final leftMaskBits = [
      for (var i = 0; i < w; i++) s.lte(Const(i, width: 5)),
    ];
    final leftMask = leftMaskBits.rconcat();
    final rightMask = leftMaskBits.concat();
    // BEXTR's length mask: bit i = (i < len)
    final len = b.getRange(5, 10);
    final lenMask = [
      for (var i = 0; i < w; i++) Const(i, width: 5).lt(len),
    ].rconcat();
    final isBextr = anyOp([AluOps.bextr, AluOps.sbextr]);
    final shiftMask = mux(
      isOp(AluOps.shiftl),
      leftMask,
      mux(
        anyOp([AluOps.rotl, AluOps.rotr]),
        ones(Const(1)),
        mux(isBextr, rightMask & lenMask, rightMask),
      ),
    );
    // SBEXTR: the bits from len up copy the field's top bit, bit
    // pos + len - 1 of A (0 past bit 31, and for a field of length 0). It is
    // taken from A, beside the rotator rather than after it, to keep it off
    // the path from the ALU to the register file.
    final topIndex = _fieldTopIndex ??
        (s.zeroExtend(6) + len.zeroExtend(6) - Const(1, width: 6));
    final fieldTop = a[topIndex.getRange(0, 5)] &
        ~topIndex[5] &
        (_fieldLenNonZero ?? len.neq(0));
    final signFill = (~rightMask & ones(isOp(AluOps.ashiftr) & signA)) |
        (~lenMask & ones(isOp(AluOps.sbextr) & fieldTop));
    final shiftOut = (rot & shiftMask) | signFill;

    // ---- Logic unit: AND, OR, XOR, NOT, BSET, BCLR, BINV ----
    // The one-hot bit s: bit i of leftMask without bit i-1
    final oneHot = [
      for (var i = 0; i < w; i++)
        i == 0 ? leftMaskBits[0] : leftMaskBits[i] & ~leftMaskBits[i - 1],
    ].rconcat();
    final bitOp = anyOp([AluOps.bset, AluOps.bclr, AluOps.binv]);
    final logicB =
        mux(bitOp, oneHot, mux(isOp(AluOps.not), ones(Const(1)), b));
    // Two-bit function: 0 AND, 1 OR (OR, BSET), 2 XOR (XOR, NOT, BINV),
    // 3 AND NOT (BCLR); one LUT per bit
    final fn1 = anyOp([AluOps.xor, AluOps.not, AluOps.binv, AluOps.bclr]);
    final fn0 = anyOp([AluOps.or, AluOps.bset, AluOps.bclr]);
    // (with the operation one-hot, the deep core's: one AND-OR on the
    // operations, and the bit's one-hot decoded directly from s)
    final flatLogic = opHot != null;
    final Logic logicOut;
    if (flatLogic) {
      final bit = [for (var i = 0; i < w; i++) s.eq(Const(i, width: 5))].rconcat();
      logicOut = [
        (a & b) & ones(isOp(AluOps.and)),
        (a | b) & ones(isOp(AluOps.or)),
        (a ^ b) & ones(isOp(AluOps.xor)),
        ~a & ones(isOp(AluOps.not)),
        (a | bit) & ones(isOp(AluOps.bset)),
        (a & ~bit) & ones(isOp(AluOps.bclr)),
        (a ^ bit) & ones(isOp(AluOps.binv)),
      ].reduce((x, y) => x | y);
    } else {
      logicOut = mux(
        fn1,
        mux(fn0, a & ~logicB, a ^ logicB),
        mux(fn0, a | logicB, a & logicB),
      );
    }

    // ---- One-bit results ----
    final flag = Logic(name: 'alu_flag');
    // (with the operation one-hot, the deep core's and the GHz core's: an
    // AND-OR on the decoded operation, not a multiplexer on aluOp after the
    // adder's carry)
    if (opHot != null) {
      flag <= [
        if (withAdder) ...[
          isOp(AluOps.slt) & ltu,
          isOp(AluOps.sslt) & lts,
          isOp(AluOps.sle) & (ltu | eq),
          isOp(AluOps.ssle) & (lts | eq),
        ],
        isOp(AluOps.seq) & eq,
        isOp(AluOps.sne) & ~eq,
        isOp(AluOps.nez) & a.neq(0),
        // (BGET: in the deep core it's late, made in MEM1)
        if (part == AluPart.all) isOp(AluOps.bget) & rot[0],
      ].reduce((x, y) => x | y);
    } else {
    Combinational([
      Case(aluOp, [
        CaseItem(Const(AluOps.slt, width: 5), [flag < ltu]),
        CaseItem(Const(AluOps.sslt, width: 5), [flag < lts]),
        CaseItem(Const(AluOps.sle, width: 5), [flag < (ltu | eq)]),
        CaseItem(Const(AluOps.ssle, width: 5), [flag < (lts | eq)]),
        CaseItem(Const(AluOps.seq, width: 5), [flag < eq]),
        CaseItem(Const(AluOps.sne, width: 5), [flag < ~eq]),
        CaseItem(Const(AluOps.nez, width: 5), [flag < a.neq(0)]),
        CaseItem(Const(AluOps.bget, width: 5), [flag < rot[0]]),
      ], defaultItem: [
        flag < Const(0),
      ]),
    ]);
    }

    // ---- The rest ----
    final negOut = ksAdders ? ksAddConst(~a, 1) : Const(0, width: w) - a;
    final rev32Out = [
      a.getRange(0, 8),
      a.getRange(8, 16),
      a.getRange(16, 24),
      a.getRange(24, 32),
    ].concat();
    final clzOut = _countLeadingZeros(a);

    // ---- Result: one group per unit, ORed together ----
    final groups = <(Logic, Logic)>[
      (anyOp([AluOps.add, AluOps.sub]), addOut),
      (
        // (flat: already zero for any other operation)
        flatLogic ? Const(1) : anyOp([
          AluOps.and,
          AluOps.or,
          AluOps.xor,
          AluOps.not,
          AluOps.bset,
          AluOps.bclr,
          AluOps.binv,
        ]),
        logicOut
      ),
      (
        anyOp([
          AluOps.shiftl,
          AluOps.shiftr,
          AluOps.ashiftr,
          AluOps.rotl,
          AluOps.rotr,
          AluOps.bextr,
          AluOps.sbextr,
        ]),
        shiftOut
      ),
      (isOp(AluOps.neg), negOut),
      (isOp(AluOps.rev32), rev32Out),
      (isOp(AluOps.clz), clzOut),
      (isOp(AluOps.sext8), a.getRange(0, 8).signExtend(w)),
      (isOp(AluOps.sext16), a.getRange(0, 16).signExtend(w)),
    ];
    // (A part keeps its own groups: early, all but the rotator's and CLZ;
    // late, only those)
    final keep = switch (part) {
      AluPart.all => groups,
      AluPart.early => [
          if (withAdder) groups[0],
          groups[1],
          if (withAdder) groups[3],
          groups[4],
          groups[6],
          groups[7],
        ],
      AluPart.late => [groups[2], groups[5]],
    };
    final flagHere = part == AluPart.late
        ? (rot[0] & isOp(AluOps.bget))
        : part == AluPart.early
            ? flag & ~isOp(AluOps.bget)
            : flag;
    final aluRes = Logic(name: 'alu_res', width: w);
    aluRes <=
        keep
            .map((g) => g.$2 & ones(g.$1))
            .reduce((x, y) => x | y) |
        flagHere.zeroExtend(w);

    output('result') <= aluRes;
    output('isZero') <= aluRes.eq(0);
    output('isNegative') <= aluRes[w - 1];
  }

  /// The number of leading zeros of [x] (32 when x is 0), as a tree: each
  /// level joins two halves, keeping whether each is all zero and the count
  /// of leading zeros within it.
  /// The number of leading zeros of [x] (32 when it is 0), as a tree.
  static Logic countLeadingZeros(Logic x) => _countLeadingZeros(x);

  static Logic _countLeadingZeros(Logic x) {
    // Pairs of bits, most significant first: count is 1 when the high bit is 0
    var groups = <(Logic, Logic)>[
      for (var i = x.width - 1; i > 0; i -= 2)
        (~x[i] & ~x[i - 1], ~x[i]),
    ];
    while (groups.length > 1) {
      groups = [
        for (var i = 0; i < groups.length; i += 2)
          (
            groups[i].$1 & groups[i + 1].$1,
            // High half all zero: its size plus the low half's count
            mux(
              groups[i].$1,
              [Const(1), groups[i + 1].$2].concat(),
              [Const(0), groups[i].$2].concat(),
            ),
          ),
      ];
    }
    final (allZero, count) = groups.first;
    // count is 5 bits (0..31); all zero gives 32
    return mux(allZero, Const(32, width: ParticleWidths.word),
        count.zeroExtend(ParticleWidths.word));
  }
}

/// One stage of the ALU's rotator: [y] is [a] rotated right by [count] bits
/// when [s] is high, else [a].
///
/// Each stage is generated as its own module marked `(* keep_hierarchy *)`.
/// Left to itself, Yosys's ECP5 mapping merges the five stages into a 32-way
/// multiplexer per bit, about 500 LUT4s; kept apart, each stage is 32 LUT4s.
class ParticleRotateStage extends Module with SystemVerilog {
  Logic get y => output('y');

  /// The rotation, in bits.
  final int count;

  ParticleRotateStage(Logic a, Logic s, this.count,
      {super.name = 'rotate_stage'})
      : super(definitionName: 'ParticleRotateStage_$count') {
    a = addInput('a', a, width: a.width);
    s = addInput('s', s);
    addOutput('y', width: a.width);
    y <= mux(s, [a.getRange(0, count), a.getRange(count, a.width)].concat(), a);
  }

  @override
  String? definitionVerilog(String definitionType) {
    final w = input('a').width;
    return '''
(* keep_hierarchy *)
module $definitionType (
  input logic [${w - 1}:0] a,
  input logic s,
  output logic [${w - 1}:0] y
);
  assign y = s ? {a[${count - 1}:0], a[${w - 1}:$count]} : a;
endmodule
''';
  }
}
