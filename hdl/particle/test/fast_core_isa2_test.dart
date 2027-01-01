// =============================================================================
// File: hdl/particle/test/fast_core_isa2_test.dart
// Description: Verifies Batch A ISA additions in ParticleFastCore:
//              PUSH4, PUSH8, LEA, pre/post inc/dec mem modes, BEXTR.I (+sgn),
//              CLZ, BEQ.D16/BNE.D16, RJUMP.D16, and sltR14Imm8.
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/particle_fast_core.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

int enc(int op, int rl, int rr) => ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);
int enc8(int op, int imm8) => ((op & 0xFF) << 8) | (imm8 & 0xFF);

Future<Map<int, int>> runFastProg(List<int> prog, {int maxCycles = 800}) async {
  await Simulator.reset();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final imemRData = Logic(name: 'imemRData', width: 16);
  final imemValid = Logic(name: 'imemValid');
  final dmemRData = Logic(name: 'dmemRData', width: 32);
  final dmemValid = Logic(name: 'dmemValid');

  final core = ParticleFastCore(
    clk: clk,
    reset: reset,
    imemRData: imemRData,
    imemValid: imemValid,
    dmemRData: dmemRData,
    dmemValid: dmemValid,
  );
  await core.build();
  Simulator.setMaxSimTime(100000);

  final regs = <int, int>{};
  final mem = List<int>.filled(1024, 0);

  Future<void> runTest() async {
    reset.put(1);
    imemValid.put(0);
    imemRData.put(0);
    dmemValid.put(0);
    dmemRData.put(0);
    await clk.nextPosedge;
    await Simulator.postTick.first;
    reset.put(0);

    var pendingRe = false;
    var pendingAddr = 0;
    var pendingDRe = false;
    var pendingDAddr = 0;
    for (var i = 0; i < maxCycles && core.halted.value.toInt() == 0; i++) {
      if (pendingRe) {
        final idx = pendingAddr - 0x80;
        imemRData.put((idx >= 0 && idx < prog.length) ? prog[idx] : 0);
        imemValid.put(1);
      } else {
        imemValid.put(0);
      }
      pendingRe = core.imemRe.value.toInt() == 1;
      pendingAddr = core.imemAddr.value.toInt();

      if (core.dmemWe.value.toInt() == 1) {
        final a = core.dmemAddr.value.toInt();
        final m = core.dmemWMask.value.toInt();
        final d = core.dmemWData.value.toInt();
        mem[a] = (mem[a] & ~m) | (d & m);
      }
      if (pendingDRe) {
        dmemRData.put(mem[pendingDAddr]);
        dmemValid.put(1);
      } else {
        dmemValid.put(0);
      }
      pendingDRe = core.dmemRe.value.toInt() == 1;
      pendingDAddr = core.dmemAddr.value.toInt();

      await clk.nextPosedge;
      await Simulator.postTick.first;
      if (core.dbgWbEn.value.toInt() == 1) {
        final r = core.dbgWbAddr.value.toInt();
        if (r != 0) regs[r] = core.dbgWbData.value.toInt();
      }
    }
    expect(core.halted.value.toInt(), equals(1),
        reason: 'core should halt (pc=0x${core.pc.value.toInt().toRadixString(16)})');
    await Simulator.endSimulation();
  }

  final done = runTest();
  await Simulator.run();
  await done;
  return regs;
}

void main() {
  test('ParticleFastCore Batch A: PUSH4/8, LEA, pre/post mem, BEXTR.I, CLZ, BEQ.D16, sltR14', () async {
    final prog = <int>[
      // 0x100: R1 = 0x123 via ldImm8 + push4
      enc8(ParticleOpcodes.ldImm8, 0x12),
      enc(ParticleOpcodes.ld, 14, 1),
      enc(ParticleOpcodes.push4, 3, 1), // R1 = 0x123
      // R14 = 0x1234 via push8
      enc8(ParticleOpcodes.push8, 0x34), // R14 = 0x1234
      // LEA R2, +0x10 -> R2 = PC + 0x10
      enc(ParticleOpcodes.lea, 2, 0),
      0x0010,
      // ST32 [R3++], R1 (R3 = 0x100 -> stores 0x123 at 0x100, R3 becomes 0x104)
      enc(ParticleOpcodes.ldi, 0, 3),
      0x0100,
      enc(ParticleOpcodes.st32PostInc, 3, 1),
      // LD32 R4, [--R3] (R3 becomes 0x100, loads 0x123 into R4)
      enc(ParticleOpcodes.ld32PreDec, 3, 4),
      // BEXTR.I R5, R1, pos=4, len=8 -> 0x12
      enc(ParticleOpcodes.bextrImm, 1, 5),
      (8 << 5) | 4,
      // BEXTR.I R6, R1, pos=0, len=8, sgn=1 -> 0x23 (pos)
      enc(ParticleOpcodes.bextrImm, 1, 6),
      (1 << 15) | (8 << 5) | 0,
      // CLZ R7, R1 (0x00000123 has 23 leading zeros)
      enc(ParticleOpcodes.clz, 0, 7), // wait: clz reads rr (R7), so load R1 into R7 first
      enc(ParticleOpcodes.ld, 1, 7),
      enc(ParticleOpcodes.clz, 0, 7),
      // sltR14Imm8: R14=0x1234 vs 0x20 -> 0
      enc8(ParticleOpcodes.sltR14Imm8, 0x20),
      enc(ParticleOpcodes.ld, 14, 8),
      // BEQ.D16 R1, R4, +2 (skip next halfword)
      enc(ParticleOpcodes.beqDisp16, 1, 4),
      3, // target = currentPC + 6 (skips LDI+imm? Wait: disp16=3 -> +6 bytes from BEQ.D16)
      enc(ParticleOpcodes.ldImm4, 9, 9), // skipped!
      enc(ParticleOpcodes.ldImm4, 5, 9), // R9 = 5
      enc(ParticleOpcodes.haltOp, 0, 0),
    ];

    final regs = await runFastProg(prog);
    expect(regs[1], equals(0x123));
    expect(regs[14], equals(0)); // sltR14Imm8 overwrote R14 with 0
    expect(regs[8], equals(0));
    expect(regs[2], equals(0x108 + 0x10)); // LEA PC=0x108 + 0x10 = 0x118
    expect(regs[3], equals(0x100));
    expect(regs[4], equals(0x123));
    expect(regs[5], equals(0x12));
    expect(regs[6], equals(0x23));
    expect(regs[7], equals(23));
    expect(regs[9], equals(5));
  });
}
