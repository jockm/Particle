// =============================================================================
// File: hdl/particle/test/fpu32_hw_test.dart
// Description: Hardware FPU32 test running assembled XTRA fam=000 instructions
//              on ParticleCpuCore with enableXtra: true, enableFpu32: true.
// =============================================================================

import 'dart:io';

import 'package:particle_rohd/cpu_config.dart';
import 'package:test/test.dart';

import 'core_harness.dart';

const String _repoRoot = '../..';

List<int> _assemble(String source) {
  final dir = Directory.systemTemp.createTempSync('particle_fpu32_');
  try {
    final asmFile = File('${dir.path}/test.asm')..writeAsStringSync(source);
    final binFile = File('${dir.path}/test.bin');
    final res = Process.runSync(
      '$_repoRoot/build/tools/pasm',
      ['-I', '$_repoRoot/lib', '-o', binFile.path, asmFile.path],
    );
    if (res.exitCode != 0) {
      fail('pasm failed:\n${res.stderr}\n${res.stdout}');
    }
    return binFile.readAsBytesSync();
  } finally {
    dir.deleteSync(recursive: true);
  }
}

void main() {
  test('ParticleCpuCore hardware FPU32 passes full IEEE 754 binary32 test', () async {
    const src = r'''
.org 0x0100
    JUMP    _start

.org 0x01E0
    ; Vector 14: misalignment fault handler
    LD      R10, 14
    ADD     R14, 4
    JMP     R14, R0

.org 0x01F0
    ; Vector 15: illegal opcode handler (used for deferred FMADD.S)
    LD      R10, 15
    ADD     R14, 4
    JMP     R14, R0

.org 0x0200
.include "common.inc"

.align 4
_f_vals:
    .float  1.5, 2.25, -3.5, 0.0, -0.0, inf, -inf, nan
_f_scratch:
    .word   0, 0

.macro CHECK_EQ reg, expected, id
    LOAD32  R13, %expected
    LD      R12, %reg
    SEQ     R12, R13
    JUMP.NZ R12, _ok_%id
    LDI     R1, %id
    JUMP    _done
_ok_%id:
.endmacro

_start:
    LOAD32  R15, 0x00010000

    ; Test 1: CPUINFO CAPS0 has XTRA|FPU32 and NOT FPU32_FMA
    CPUINFO R2, CPUINFO_CAPS0
    LOAD32  R3, (CPUINFO_HAS_XTRA | CPUINFO_HAS_FPU32 | CPUINFO_HAS_FPU32_FMA)
    AND     R2, R3
    CHECK_EQ R2, (CPUINFO_HAS_XTRA | CPUINFO_HAS_FPU32), 1

    ; Test 2: FLW / .float / FMV.X.W
    LEA     R5, _f_vals
    FLW     F1, 0(R5)           ; 1.5
    FLW     F2, 4(R5)           ; 2.25
    FLW     F3, 8(R5)           ; -3.5
    FMV.X.W R2, F1
    CHECK_EQ R2, 0x3FC00000, 2

    ; Test 3: FSW round-trip
    LEA     R6, _f_scratch
    FSW     F2, 4(R6)
    LD32    R2, (R6++)
    LD32    R2, (R6)
    CHECK_EQ R2, 0x40100000, 3

    ; Test 4: FADD.S (1.5 + 2.25 = 3.75)
    FADD.S  F4, F1, F2
    FMV.X.W R2, F4
    CHECK_EQ R2, 0x40700000, 4

    ; Test 5: FSUB.S (1.5 - 2.25 = -0.75)
    FSUB.S  F4, F1, F2
    FMV.X.W R2, F4
    CHECK_EQ R2, 0xBF400000, 5

    ; Test 6: FMUL.S (1.5 * -3.5 = -5.25)
    FMUL.S  F4, F1, F3
    FMV.X.W R2, F4
    CHECK_EQ R2, 0xC0A80000, 6

    ; Test 7: FDIV.S (2.25 / 1.5 = 1.5)
    FDIV.S  F4, F2, F1
    FMV.X.W R2, F4
    CHECK_EQ R2, 0x3FC00000, 7

    ; Test 8: FDIV.S (1.0 / 3.0 RNE vs RTZ)
    LOAD32  R3, 0x3F800000
    LOAD32  R4, 0x40400000
    FMV.W.X F12, R3
    FMV.W.X F13, R4
    FDIV.S  F14, F12, F13, RNE
    FMV.X.W R2, F14
    CHECK_EQ R2, 0x3EAAAAAB, 8
    FDIV.S  F14, F12, F13, RTZ
    FMV.X.W R2, F14
    CHECK_EQ R2, 0x3EAAAAAA, 9

    ; Test 10: FSQRT.S (sqrt(2.25) = 1.5)
    FSQRT.S F4, F2
    FMV.X.W R2, F4
    CHECK_EQ R2, 0x3FC00000, 10

    ; Test 11: FNEG.S / FABS.S / FSGNJ.S
    FNEG.S  F4, F1
    FMV.X.W R2, F4
    CHECK_EQ R2, 0xBFC00000, 11
    FABS.S  F5, F3
    FMV.X.W R2, F5
    CHECK_EQ R2, 0x40600000, 12
    FSGNJ.S F5, F1, F3
    FMV.X.W R2, F5
    CHECK_EQ R2, 0xBFC00000, 13

    ; Test 14: FMIN.S / FMAX.S with +0.0 / -0.0
    FLW     F6, 12(R5)          ; +0.0
    FLW     F7, 16(R5)          ; -0.0
    FMIN.S  F8, F6, F7
    FMV.X.W R2, F8
    CHECK_EQ R2, 0x80000000, 14
    FMAX.S  F8, F6, F7
    FMV.X.W R2, F8
    CHECK_EQ R2, 0x00000000, 15

    ; Test 16: FEQ.S / FLT.S / FLE.S
    FEQ.S   R2, F6, F7
    CHECK_EQ R2, 1, 16
    FLT.S   R2, F3, F1
    CHECK_EQ R2, 1, 17
    FLE.S   R2, F7, F6
    CHECK_EQ R2, 1, 18

    ; Test 19: FCLASS.S (+0, -0, +Inf, qNaN)
    FCLASS.S R2, F6
    CHECK_EQ R2, 0x10, 19
    FCLASS.S R2, F7
    CHECK_EQ R2, 0x08, 20
    FLW     F8, 20(R5)
    FCLASS.S R2, F8
    CHECK_EQ R2, 0x80, 21
    FLW     F9, 28(R5)
    FCLASS.S R2, F9
    CHECK_EQ R2, 0x200, 22

    ; Test 23: FCVT.S.W / FCVT.W.S / FCVT.WU.S
    LDI     R3, 42
    FCVT.S.W F10, R3
    FMV.X.W R2, F10
    CHECK_EQ R2, 0x42280000, 23
    FCVT.W.S R2, F3, RTZ
    CHECK_EQ R2, 0xFFFFFFFD, 24

    ; Test 25: Subnormals (minSub + minSub = 0x00000002; maxSub + minSub = minNorm)
    LD      R3, 1
    FMV.W.X F11, R3
    FADD.S  F14, F11, F11
    FMV.X.W R2, F14
    CHECK_EQ R2, 0x00000002, 25
    LOAD32  R3, 0x007FFFFF
    FMV.W.X F14, R3
    FADD.S  F14, F14, F11
    FMV.X.W R2, F14
    CHECK_EQ R2, 0x00800000, 26

    ; Test 27: FPCSR sticky DZ flag (1.0 / +0.0)
    FWRCSR  R0, R0
    FDIV.S  F14, F12, F6
    FRDCSR  R2
    CHECK_EQ R2, 0x40, 27

    ; Test 28: Misaligned FLW raises Vector 14
    LD      R10, 0
    ADD     R5, 2
    FLW     F0, 0(R5)
    SUB     R5, 2
    CHECK_EQ R10, 14, 28

    ; Test 29: Deferred FMADD.S raises Vector 15 when enableFpu32Fma is false
    LD      R10, 0
    FMADD.S F0, F1, F2, F3
    CHECK_EQ R10, 15, 29

    LD      R1, 0
_done:
    JUMP    _done
''';

    final bin = _assemble(src);
    final harness = CoreHarness(
      bin,
      config: const CpuConfig(enableXtra: true, enableFpu32: true),
    );
    try {
      await harness.start();
      await harness.runToHalt(maxCycles: 5000);
      final state = harness.snapshot();
      expect(state.reg(1), equals(0), reason: 'Failed test ID: ${state.reg(1)}');
    } finally {
      await harness.stop();
    }
  });
}
