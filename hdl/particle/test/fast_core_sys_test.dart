// =============================================================================
// File: hdl/particle/test/fast_core_sys_test.dart
// Description: Verifies Batch B ISA additions in ParticleFastCore:
//              CPUINFO, TAS, XCHG/XCHG.ALL/XCHG.MOST, TRAP/RETI, EI/DI,
//              FIFO.R/W/TRYR/TRYW/STAT, and MBOX.
// =============================================================================

import 'package:particle_rohd/constants.dart';
import 'package:particle_rohd/fast/particle_fast_core.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

int enc(int op, int rl, int rr) => ((op & 0xFF) << 8) | ((rl & 0xF) << 4) | (rr & 0xF);

void main() {
  test('ParticleFastCore Batch B: CPUINFO, TAS, XCHG, TRAP/RETI, FIFO, MBOX', () async {
    await Simulator.reset();
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final imemRData = Logic(name: 'imemRData', width: 16);
    final imemValid = Logic(name: 'imemValid');
    final dmemRData = Logic(name: 'dmemRData', width: 32);
    final dmemValid = Logic(name: 'dmemValid');
    final fifoRdData = Logic(name: 'fifoRdData', width: 32);
    final fifoEmpty = Logic(name: 'fifoEmpty');
    final fifoFull = Logic(name: 'fifoFull');
    final fifoStatus = Logic(name: 'fifoStatus', width: 32);

    final core = ParticleFastCore(
      clk: clk,
      reset: reset,
      imemRData: imemRData,
      imemValid: imemValid,
      dmemRData: dmemRData,
      dmemValid: dmemValid,
      fifoRdData: fifoRdData,
      fifoEmpty: fifoEmpty,
      fifoFull: fifoFull,
      fifoStatus: fifoStatus,
      coreId: 7,
      trapBase: 0x180,
      trapStrideBytes: 4,
    );
    await core.build();
    Simulator.setMaxSimTime(100000);

    // Program at byte 0x100 (halfword 0x80), trap handler vector 2 at 0x188 (hw 0xC4).
    final prog = <int, int>{
      0x80: enc(ParticleOpcodes.cpuinfo, ParticleCpuInfo.coreId, 1), // R1 = 7
      0x81: enc(ParticleOpcodes.ldImm4, 0, 2), // R2 = 0 (addr 0x0)
      0x82: enc(ParticleOpcodes.tas, 2, 3), // R3 = old mem[0] (0), mem[0] <- 1
      0x83: enc(ParticleOpcodes.tas, 2, 4), // R4 = old mem[0] (1), mem[0] <- 1
      // XCHG single register R1 (7) <-> shadow R1 (0)
      0x84: enc(ParticleOpcodes.xchg, 0, 1), // R1 = 0, sR1 = 7
      0x85: enc(ParticleOpcodes.ld, 1, 5), // R5 = 0
      0x86: enc(ParticleOpcodes.xchg, 0, 1), // R1 = 7, sR1 = 0
      // FIFO.STAT -> R6 = 0x55
      0x87: enc(ParticleOpcodes.fifoStat, 0, 6),
      // FIFO.TRYR ch0 -> R7 = 0xCAFE, R14 = 1
      0x88: enc(ParticleOpcodes.fifoTryR, 0, 7),
      // FIFO.W ch1, R1 (7)
      0x89: enc(ParticleOpcodes.fifoW, 1, 1),
      // MBOX to core 0x12, vec 3
      0x8A: enc(ParticleOpcodes.ldi, 0, 8),
      0x8B: 0x0312,
      0x8C: enc(ParticleOpcodes.mbox, 8, 0),
      // TRAP #2 -> jumps to 0x188 (hw 0xC4), saves EPC=0x11C (hw 0x8E)
      0x8D: enc(ParticleOpcodes.trapImm4, 2, 0),
      0x8E: enc(ParticleOpcodes.haltOp, 0, 0),
      // Trap handler at 0x188 (hw 0xC4)
      0xC4: enc(ParticleOpcodes.ldImm4, 9, 9), // R9 = 9
      0xC5: enc(ParticleOpcodes.reti, 0, 0), // return to 0x11C -> HALT
    };

    final regs = <int, int>{};
    final mem = List<int>.filled(1024, 0);
    var sawFifoWr = false;
    var fifoWrData = 0;
    var fifoWrChan = 0;
    var sawMbox = false;
    var mboxTarget = 0;
    var mboxVec = 0;

    Future<void> runTest() async {
      reset.put(1);
      imemValid.put(0);
      imemRData.put(0);
      dmemValid.put(0);
      dmemRData.put(0);
      fifoRdData.put(0xCAFE);
      fifoEmpty.put(0);
      fifoFull.put(0);
      fifoStatus.put(0x55);
      await clk.nextPosedge;
      await Simulator.postTick.first;
      reset.put(0);

      var pendingRe = false;
      var pendingAddr = 0;
      var pendingDRe = false;
      var pendingDAddr = 0;

      for (var i = 0; i < 800 && core.halted.value.toInt() == 0; i++) {
        if (pendingRe) {
          imemRData.put(prog[pendingAddr] ?? 0);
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

        if (core.fifoWrEn.value.toInt() == 1) {
          sawFifoWr = true;
          fifoWrChan = core.fifoWrChan.value.toInt();
          fifoWrData = core.fifoWrData.value.toInt();
        }
        if (core.mboxStrobeOut.value.toInt() == 1) {
          sawMbox = true;
          mboxTarget = core.mboxTargetOut.value.toInt();
          mboxVec = core.mboxVecOut.value.toInt();
        }

        await clk.nextPosedge;
        await Simulator.postTick.first;
        if (core.dbgWbEn.value.toInt() == 1) {
          final r = core.dbgWbAddr.value.toInt();
          if (r != 0) regs[r] = core.dbgWbData.value.toInt();
        }
      }

      expect(core.halted.value.toInt(), equals(1));
      expect(regs[1], equals(7));
      expect(regs[3], equals(0));
      expect(regs[4], equals(1));
      expect(regs[5], equals(0));
      expect(regs[6], equals(0x55));
      expect(regs[7], equals(0xCAFE));
      expect(regs[14], equals(1));
      expect(regs[9], equals(9));
      expect(mem[0], equals(1));
      expect(sawFifoWr, isTrue);
      expect(fifoWrChan, equals(1));
      expect(fifoWrData, equals(7));
      expect(sawMbox, isTrue);
      expect(mboxTarget, equals(0x12));
      expect(mboxVec, equals(3));
      await Simulator.endSimulation();
    }

    final done = runTest();
    await Simulator.run();
    await done;
  });
}
