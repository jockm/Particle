// =============================================================================
// File: hdl/particle/test/fast_isa_diff_test.dart
// Description: Differential ISA test for ParticleFastCore vs psim on
//              test/isa/*.asm. Compares R1..R15 and checked memory areas.
// =============================================================================

import 'dart:io';

import 'package:particle_rohd/fast/particle_fast_core.dart';
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

import 'isa_diff_test.dart' show assemble, runPsim, h;

const _programs = [
  '00_smoke.asm',
  '01_alu.asm',
  '02_shift_bit.asm',
  '03_muldiv.asm',
  '04_mem_modes.asm',
  '05_branches.asm',
  '06_imm.asm',
  '08_regs.asm',
  '14_long_branches.asm',
  '16_bextr_jtbl.asm',
  '17_halt.asm',
  '19_cpuinfo.asm',
];

Future<List<String>> compareFast(File source, Directory workDir) async {
  final text = source.readAsStringSync();
  final areas = [
    for (final m in RegExp(r';\s*check-memory:\s*(0x[0-9A-Fa-f]+|\d+)\s+(\d+)')
        .allMatches(text))
      (
        int.parse(m.group(1)!.replaceFirst('0x', ''),
            radix: m.group(1)!.startsWith('0x') ? 16 : 10),
        int.parse(m.group(2)!),
      ),
  ];
  final maxM = RegExp(r';\s*max-cycles:\s*(\d+)').firstMatch(text);
  final maxCycles = maxM == null ? 4000 : int.parse(maxM.group(1)!);

  final binary = assemble(source, workDir);
  final name = source.uri.pathSegments.last.replaceAll('.asm', '');
  final ref = runPsim('${workDir.path}/$name.bin', maxCycles, areas, [
    '--mem-size', '65536',
    '--clock-khz', '50000',
    '--core-id', '0',
  ]);

  // Load binary into 64 KiB byte-addressed memory starting at 0x100
  // (pasm outputs starting at TRAP_TABLE_BASE = 0x100).
  final mem = List<int>.filled(65536, 0);
  for (var i = 0; i < binary.length && 0x100 + i < mem.length; i++) {
    mem[0x100 + i] = binary[i];
  }
  int readHalf(int halfAddr) {
    final a = (halfAddr << 1) & 0xFFFE;
    return mem[a] | (mem[a + 1] << 8);
  }
  int readWord(int wordAddr) {
    final a = (wordAddr << 2) & 0xFFFC;
    return mem[a] |
        (mem[a + 1] << 8) |
        (mem[a + 2] << 16) |
        (mem[a + 3] << 24);
  }
  void writeWordMasked(int wordAddr, int data, int mask) {
    final a = (wordAddr << 2) & 0xFFFC;
    for (var b = 0; b < 4; b++) {
      final bm = (mask >> (b * 8)) & 0xFF;
      if (bm != 0) {
        final dv = (data >> (b * 8)) & 0xFF;
        mem[a + b] = (mem[a + b] & ~bm) | (dv & bm);
      }
    }
  }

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
    imemAddrWidth: 15,
    dmemAddrWidth: 14,
    coreId: 0,
    tcmBytes: 65536,
    trapBase: 0x100,
    trapStrideBytes: 16,
  );
  await core.build();

  // Track architectural registers from WB (plus shadow-bank mirror for XCHG*).
  final regs = List<int>.filled(16, 0);
  final shadow = List<int>.filled(16, 0);
  // Generous cycle cap since ParticleFastCore uses ~7 cycles/instr in FSM form.
  final hwBudget = maxCycles * 4;

  Future<void> runTest() async {
    reset.put(1);
    imemRData.put(0);
    imemValid.put(0);
    dmemRData.put(0);
    dmemValid.put(0);
    await clk.nextPosedge;
    await Simulator.postTick.first;
    reset.put(0);

    var pendingRe = false;
    var pendingAddr = 0;
    var pendingDRe = false;
    var pendingDAddr = 0;
    var lastPc = -1;
    var samePcRetires = 0;
    var prevPc = 0x100;

    for (var i = 0; i < hwBudget && core.halted.value.toInt() == 0; i++) {
      if (pendingRe) {
        imemRData.put(readHalf(pendingAddr));
        imemValid.put(1);
      } else {
        imemValid.put(0);
      }
      pendingRe = core.imemRe.value.toInt() == 1;
      pendingAddr = core.imemAddr.value.toInt();

      if (core.dmemWe.value.toInt() == 1) {
        writeWordMasked(
          core.dmemAddr.value.toInt(),
          core.dmemWData.value.toInt(),
          core.dmemWMask.value.toInt(),
        );
      }
      if (pendingDRe) {
        dmemRData.put(readWord(pendingDAddr));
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
        if (r != 0) regs[r] = core.dbgWbData.value.toInt() & 0xFFFFFFFF;
      }
      if (core.retireValid.value.toInt() == 1) {
        final retiredHw = readHalf(prevPc >> 1);
        final retiredOp = (retiredHw >> 8) & 0xFF;
        final retiredRr = (retiredHw >> 4) & 0xF;
        if (retiredOp == 0xD0 && retiredRr != 0) {
          final tmp = regs[retiredRr];
          regs[retiredRr] = shadow[retiredRr];
          shadow[retiredRr] = tmp;
        } else if (retiredOp == 0xD1) {
          for (var r = 1; r < 16; r++) {
            final tmp = regs[r];
            regs[r] = shadow[r];
            shadow[r] = tmp;
          }
        } else if (retiredOp == 0xD2) {
          for (var r = 1; r < 15; r++) {
            final tmp = regs[r];
            regs[r] = shadow[r];
            shadow[r] = tmp;
          }
        }
        final pcNow = core.pc.value.toInt();
        prevPc = pcNow;
        if (pcNow == lastPc) {
          samePcRetires++;
          if (samePcRetires >= 3) break; // tight self-loop end marker
        } else {
          lastPc = pcNow;
          samePcRetires = 0;
        }
      }
    }
    await Simulator.endSimulation();
  }

  Simulator.setMaxSimTime(hwBudget * 20);
  final done = runTest();
  await Simulator.run();
  await done;

  final diffs = <String>[];
  for (var i = 1; i < 16; i++) {
    if (regs[i] != ref.regs[i]) {
      diffs.add('R$i: hw ${h(regs[i])}, psim ${h(ref.regs[i])}');
    }
  }
  for (final (addr, len) in areas) {
    for (var i = 0; i < len; i++) {
      final hwb = mem[addr + i];
      final pb = ref.memory[addr]![i];
      if (hwb != pb) {
        diffs.add('mem[${h(addr + i)}]: hw 0x${hwb.toRadixString(16)}, psim 0x${pb.toRadixString(16)}');
      }
    }
  }
  return diffs;
}

void main() {
  final workDir = Directory.systemTemp.createTempSync('fast_isa_diff_');
  tearDownAll(() {
    if (workDir.existsSync()) workDir.deleteSync(recursive: true);
  });

  for (final file in _programs) {
    test('fast diff: $file', () async {
      final src = File('test/isa/$file');
      final diffs = await compareFast(src, workDir);
      expect(diffs, isEmpty, reason: '$file mismatches:\n  ${diffs.join('\n  ')}');
    });
  }
}
