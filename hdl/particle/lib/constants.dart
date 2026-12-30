// =============================================================================
// File: hdl/particle/lib/constants.dart
// Architecture: Particle 32-bit RISC Core
// Description: Architectural constants, widths, opcodes, and ALU operation codes.
// =============================================================================

abstract class ParticleWidths {
  static const int word = 32;
  static const int inst = 16;
  static const int halfWord = 16;
  static const int byte = 8;
  static const int regAddr = 4;
  static const int trapVector = 4;
  static const int fifoChan = 2;
  static const int byteEnable = 4;
}

abstract class ParticleVectors {
  static const int reset = 0;
  static const int mboxStrobe = 1;
  static const int trapMin = 2;
  static const int trapMax = 13;
  static const int alignFault = 14;
  static const int illegalInstruction = 15;
}

abstract class AluOps {
  static const int add = 0;
  static const int sub = 1;
  static const int and = 2;
  static const int or = 3;
  static const int xor = 4;
  static const int shiftl = 5;
  static const int shiftr = 6;
  static const int ashiftr = 7;
  static const int rotl = 8;
  static const int rotr = 9;
  static const int clz = 10;
  static const int bextr = 11;
  static const int bset = 12;
  static const int bclr = 13;
  static const int binv = 14;
  static const int bget = 15;
  static const int slt = 16;
  static const int sslt = 17;
  static const int not = 18;
  static const int nez = 19;
  static const int neg = 20;
  static const int rev32 = 21;
  static const int seq = 22;
  static const int sne = 23;
  static const int sle = 24;
  static const int ssle = 25;
  static const int sext8 = 26;
  static const int sext16 = 27;
  static const int sbextr = 28; // BEXTR, sign-extended from the field's top bit
}

abstract class ParticleOpcodes {
  // 4.1 Loads & Immediates (0x00 - 0x08)
  static const int ld = 0x00;
  static const int ldImm4 = 0x01;
  static const int ldImm8 = 0x02;
  static const int ldNegImm4 = 0x03;
  static const int ldNegImm8 = 0x04;
  static const int push4 = 0x05;
  static const int push8 = 0x06;
  static const int ldi = 0x07;
  static const int ldis = 0x08;
  static const int lea = 0x09; // 2-word: Rl <- PC + sext(disp16), bytes

  // 4.2 Memory Loads & Stores (0x10 - 0x39)
  static const int ld8 = 0x10;
  static const int ld8PreInc = 0x11;
  static const int ld8PostInc = 0x12;
  static const int ld8PreDec = 0x13;
  static const int ld8PostDec = 0x14;
  static const int st8 = 0x15;
  static const int st8PreInc = 0x16;
  static const int st8PostInc = 0x17;
  static const int st8PreDec = 0x18;
  static const int st8PostDec = 0x19;

  static const int ld16 = 0x20;
  static const int ld16PreInc = 0x21;
  static const int ld16PostInc = 0x22;
  static const int ld16PreDec = 0x23;
  static const int ld16PostDec = 0x24;
  static const int st16 = 0x25;
  static const int st16PreInc = 0x26;
  static const int st16PostInc = 0x27;
  static const int st16PreDec = 0x28;
  static const int st16PostDec = 0x29;

  static const int ld32 = 0x30;
  static const int ld32PreInc = 0x31;
  static const int ld32PostInc = 0x32;
  static const int ld32PreDec = 0x33;
  static const int ld32PostDec = 0x34;
  static const int st32 = 0x35;
  static const int st32PreInc = 0x36;
  static const int st32PostInc = 0x37;
  static const int st32PreDec = 0x38;
  static const int st32PostDec = 0x39;

  // 4.3 Unsigned & Signed Arithmetic (0x40 - 0x57)
  static const int add = 0x40;
  static const int sub = 0x41;
  static const int div = 0x42;
  static const int mod = 0x43;
  static const int addImm4 = 0x44;
  static const int subImm4 = 0x45;
  static const int divImm4 = 0x46;
  static const int modImm4 = 0x47;
  static const int neg = 0x48;

  static const int sadd = 0x50;
  static const int ssub = 0x51;
  static const int sdiv = 0x52;
  static const int smod = 0x53;
  static const int saddImm4 = 0x54;
  static const int ssubImm4 = 0x55;
  static const int sdivImm4 = 0x56;
  static const int smodImm4 = 0x57;

  // 4.4 Logic, Shifts, Sign-Extension & Inversions (0x60 - 0x73)
  static const int shiftL = 0x60;
  static const int sext8 = 0x61;
  static const int shiftR = 0x62;
  static const int ashiftR = 0x63;
  static const int rotL = 0x64;
  static const int rotR = 0x65;
  static const int andOp = 0x66;
  static const int orOp = 0x67;
  static const int xorOp = 0x68;
  static const int shiftLImm4 = 0x69;
  static const int sext16 = 0x6A;
  static const int shiftRImm4 = 0x6B;
  static const int ashiftRImm4 = 0x6C;
  static const int rotLImm4 = 0x6D;
  static const int rotRImm4 = 0x6E;
  static const int andImm4 = 0x6F;
  static const int orImm4 = 0x70;
  static const int xorImm4 = 0x71;
  static const int notOp = 0x72;
  static const int nezOp = 0x73;

  // 4.5 Multipliers (0x78 - 0x7F)
  static const int mull = 0x78;
  static const int mulh = 0x79;
  static const int smulh = 0x7A;
  static const int mulhsu = 0x7B;
  static const int mullImm4 = 0x7C;
  static const int mulhImm4 = 0x7D;
  static const int smulhImm4 = 0x7E;
  static const int mulhsuImm4 = 0x7F;

  // 4.6 Bit Manipulation & System Operations (0x80 - 0x8B)
  static const int bextr = 0x80;
  static const int jtbl = 0x81;
  static const int clz = 0x82;
  static const int bset = 0x83;
  static const int bsetImm4 = 0x84;
  static const int bclr = 0x85;
  static const int bclrImm4 = 0x86;
  static const int binv = 0x87;
  static const int binvImm4 = 0x88;
  static const int bget = 0x89;
  static const int bgetImm4 = 0x8A;
  static const int tas = 0x8B;
  static const int rev32 = 0x8C;
  // 2-word: Rr <- Rl[pos +: len], pos = imm[4:0], len = imm[9:5], imm[15]
  // sign-extends (SBEXTR)
  static const int bextrImm = 0x8D;

  // 4.7 Relational Comparisons (0x90 - 0x99)
  static const int slt = 0x90;
  static const int sltImm4 = 0x91;
  static const int sltNegImm4 = 0x92;
  static const int sltR14Imm8 = 0x93;
  static const int sltR14NegImm8 = 0x94;
  static const int sslt = 0x95;
  static const int seq = 0x9A;
  static const int sne = 0x9B;
  static const int sle = 0x9C;
  static const int ssle = 0x9D;
  static const int ssltImm4 = 0x96;
  static const int ssltNegImm4 = 0x97;
  static const int ssltR14Imm8 = 0x98;
  static const int ssltR14NegImm8 = 0x99;

  // 4.8 Control Flow & Hardware Synchronization (0xA0 - 0xA4)
  static const int jmp = 0xA0;
  static const int rjump = 0xA1;
  static const int trapR = 0xA2;
  static const int trapImm4 = 0xA3;
  static const int branch = 0xA4;

  // 4.9 Forward Branches (0xB0 - 0xBB)
  static const int fbraImm8 = 0xB0;
  static const int fbraZR = 0xB1;
  static const int fbraNR = 0xB2;
  static const int fbraPR = 0xB3;
  static const int fbraZImm4 = 0xB4;
  static const int fbraNImm4 = 0xB5;
  static const int fbraPImm4 = 0xB6;
  static const int fbraZImm8 = 0xB7;
  static const int fbraNImm8 = 0xB8;
  static const int fbraPImm8 = 0xB9;
  static const int fbraNZImm4 = 0xBA;
  static const int fbraNZImm8 = 0xBB;

  // 4.10 Backward Branches (0xC0 - 0xCB)
  static const int bbraImm8 = 0xC0;
  static const int bbraZR = 0xC1;
  static const int bbraNR = 0xC2;
  static const int bbraPR = 0xC3;
  static const int bbraZImm4 = 0xC4;
  static const int bbraNImm4 = 0xC5;
  static const int bbraPImm4 = 0xC6;
  static const int bbraZImm8 = 0xC7;
  static const int bbraNImm8 = 0xC8;
  static const int bbraPImm8 = 0xC9;
  static const int bbraNZImm4 = 0xCA;
  static const int bbraNZImm8 = 0xCB;

  // 2-word PC-relative forms (item 13): the second word is a signed
  // displacement in halfwords from the instruction itself
  static const int braZDisp16 = 0xBC;
  static const int braNZDisp16 = 0xBD;
  static const int braNDisp16 = 0xBE;
  static const int braPDisp16 = 0xBF;
  static const int braDisp16 = 0xCC;
  static const int rjumpDisp16 = 0xCD; // Rl <- PC + 4
  static const int beqDisp16 = 0xCE;
  static const int bneDisp16 = 0xCF;

  // 4.11 Context Exchange (0xD0 - 0xD2)
  static const int xchg = 0xD0;
  static const int xchgAll = 0xD1;
  static const int xchgMost = 0xD2;
  // 0xD3 and 0xD4 (formerly RBASE) are reserved for future instructions and
  // are illegal (vector 15) until then

  // 4.12 Hardware Streaming FIFOs & Mailbox (0xE0 - 0xE9)
  static const int fifoR = 0xE0;
  static const int fifoW = 0xE1;
  static const int mboxR = 0xE2; // MBOX Rr, Rl: target core Rl[7:0], vector Rl[11:8]
  static const int reti = 0xE3; // return from an MBOX trap: PC <- EPC, unmask
  static const int fifoStat = 0xE4;
  static const int mbox = 0xE5;
  static const int fifoTryR = 0xE6;
  static const int fifoTryW = 0xE7;
  static const int ei = 0xE8; // enable the asynchronous traps (MBOX)
  static const int di = 0xE9; // disable the asynchronous traps (MBOX)
  static const int waitOp = 0xEA; // sleep until an MBOX is pending
  static const int haltOp = 0xEB; // sleep until reset
  static const int cpuinfo = 0xEC; // CPUINFO Rr, Imm4: what the core is

  /// The loads and stores that change their pointer register (pre/post
  /// increment and decrement): left out with `CpuConfig.enablePointerModes`.
  static const List<int> pointerModeOps = [
    ld8PreInc, ld8PostInc, ld8PreDec, ld8PostDec,
    st8PreInc, st8PostInc, st8PreDec, st8PostDec,
    ld16PreInc, ld16PostInc, ld16PreDec, ld16PostDec,
    st16PreInc, st16PostInc, st16PreDec, st16PostDec,
    ld32PreInc, ld32PostInc, ld32PreDec, ld32PostDec,
    st32PreInc, st32PostInc, st32PreDec, st32PostDec,
  ];

  /// The byte and halfword loads and stores: left out with
  /// `CpuConfig.enableSubword`.
  static const List<int> subwordOps = [
    ld8, ld8PreInc, ld8PostInc, ld8PreDec, ld8PostDec,
    st8, st8PreInc, st8PostInc, st8PreDec, st8PostDec,
    ld16, ld16PreInc, ld16PostInc, ld16PreDec, ld16PostDec,
    st16, st16PreInc, st16PostInc, st16PreDec, st16PostDec,
  ];

  /// The shadow-bank swaps: left out with `CpuConfig.enableShadowBank`.
  static const List<int> shadowOps = [xchg, xchgAll, xchgMost];

  /// The 2-word PC-relative instructions: left out with
  /// `CpuConfig.enableLongBranches`.
  static const List<int> longBranchOps = [
    braZDisp16, braNZDisp16, braNDisp16, braPDisp16,
    braDisp16, rjumpDisp16, beqDisp16, bneDisp16, lea,
  ];

  /// WAIT and HALT: left out with `CpuConfig.enableWaitHalt`.
  static const List<int> waitHaltOps = [waitOp, haltOp];

  /// The immediate BEXTR: left out with `CpuConfig.enableImmBextr`.
  static const List<int> immBextrOps = [bextrImm];

  /// The 2-word instructions: the second word is an immediate.
  static const List<int> twoWordOps = [ldi, ldis, ...longBranchOps, bextrImm];

  /// Every opcode in particle_spec.md. Any other opcode raises vector 15.
  static const List<int> all = [
    ld,
    ldImm4,
    ldImm8,
    ldNegImm4,
    ldNegImm8,
    push4,
    push8,
    ldi,
    ldis,
    lea,
    ld8,
    ld8PreInc,
    ld8PostInc,
    ld8PreDec,
    ld8PostDec,
    st8,
    st8PreInc,
    st8PostInc,
    st8PreDec,
    st8PostDec,
    ld16,
    ld16PreInc,
    ld16PostInc,
    ld16PreDec,
    ld16PostDec,
    st16,
    st16PreInc,
    st16PostInc,
    st16PreDec,
    st16PostDec,
    ld32,
    ld32PreInc,
    ld32PostInc,
    ld32PreDec,
    ld32PostDec,
    st32,
    st32PreInc,
    st32PostInc,
    st32PreDec,
    st32PostDec,
    add,
    sub,
    div,
    mod,
    addImm4,
    subImm4,
    divImm4,
    modImm4,
    neg,
    sadd,
    ssub,
    sdiv,
    smod,
    saddImm4,
    ssubImm4,
    sdivImm4,
    smodImm4,
    shiftL,
    sext8,
    shiftR,
    ashiftR,
    rotL,
    rotR,
    andOp,
    orOp,
    xorOp,
    shiftLImm4,
    sext16,
    shiftRImm4,
    ashiftRImm4,
    rotLImm4,
    rotRImm4,
    andImm4,
    orImm4,
    xorImm4,
    notOp,
    nezOp,
    mull,
    mulh,
    smulh,
    mulhsu,
    mullImm4,
    mulhImm4,
    smulhImm4,
    mulhsuImm4,
    bextr,
    jtbl,
    clz,
    bset,
    bsetImm4,
    bclr,
    bclrImm4,
    binv,
    binvImm4,
    bget,
    bgetImm4,
    tas,
    rev32,
    bextrImm,
    slt,
    sltImm4,
    sltNegImm4,
    sltR14Imm8,
    sltR14NegImm8,
    sslt,
    seq,
    sne,
    sle,
    ssle,
    ssltImm4,
    ssltNegImm4,
    ssltR14Imm8,
    ssltR14NegImm8,
    jmp,
    rjump,
    trapR,
    trapImm4,
    branch,
    fbraImm8,
    fbraZR,
    fbraNR,
    fbraPR,
    fbraZImm4,
    fbraNImm4,
    fbraPImm4,
    fbraZImm8,
    fbraNImm8,
    fbraPImm8,
    fbraNZImm4,
    fbraNZImm8,
    bbraImm8,
    bbraZR,
    bbraNR,
    bbraPR,
    bbraZImm4,
    bbraNImm4,
    bbraPImm4,
    bbraZImm8,
    bbraNImm8,
    bbraPImm8,
    bbraNZImm4,
    bbraNZImm8,
    braZDisp16,
    braNZDisp16,
    braNDisp16,
    braPDisp16,
    braDisp16,
    rjumpDisp16,
    beqDisp16,
    bneDisp16,
    xchg,
    xchgAll,
    xchgMost,
    fifoR,
    fifoW,
    fifoStat,
    mbox,
    fifoTryR,
    fifoTryW,
    mboxR,
    reti,
    ei,
    di,
    waitOp,
    haltOp,
    cpuinfo,
  ];

  /// XTRA 2-word (32-bit) escape prefix (Documentation/particle_spec.md, 4.11).
  /// Kept outside [all] so cores without enableXtra stay byte-identical.
  static const int xtra = 0xF0;
}

/// FPU32 sub-opcodes for XTRA fam = 000 (Documentation/particle_spec.md, 4.11).
abstract class Fpu32SubOps {
  static const int fadd = 0x00;
  static const int fsub = 0x01;
  static const int fmul = 0x02;
  static const int fdiv = 0x03;
  static const int fsqrt = 0x04;
  static const int fmin = 0x05;
  static const int fmax = 0x06;
  static const int fmadd = 0x07;
  static const int fmsub = 0x08;
  static const int fneg = 0x09;
  static const int fabs = 0x0A;
  static const int fsgnj = 0x0B;
  static const int feq = 0x0C;
  static const int flt = 0x0D;
  static const int fle = 0x0E;
  static const int fclass = 0x0F;
  static const int fcvtSW = 0x10;
  static const int fcvtSWu = 0x11;
  static const int fcvtWS = 0x12;
  static const int fcvtWuS = 0x13;
  static const int frdcsr = 0x14;
  static const int fwrcsr = 0x15;
  static const int fmvWX = 0x16;
  static const int fmvXW = 0x17;
  static const int flw = 0x18;
  static const int fsw = 0x19;
}

/// CPUINFO's items (Documentation/particle_spec.md, 4.10; `CPUINFO_*` in
/// lib/common.inc), and the values that don't come from CpuConfig.
class ParticleCpuInfo {
  static const int id = 0;
  static const int version = 1;
  static const int coreId = 2;
  static const int tcmBytes = 3;
  static const int clockKhz = 4;
  static const int counts = 5;
  static const int caps0 = 6;
  static const int caps1 = 7;

  /// "PART", with 'P' the low byte (so it reads "PART" once stored)
  static const int idValue = 0x54524150;

  /// The ISA's major version (31:16) and this implementation's minor
  /// version (15:0). psim reports the same (apps/tools/psim/lib/core.dart).
  static const int isaMajor = 1;
  static const int implMinor = 0;
  static const int versionValue = (isaMajor << 16) | implMinor;
}

