; ==============================================================================
; File: apps/asm/fpu/fpu32_hw_test.asm
; Description: Comprehensive IEEE 754 binary32 test for XTRA FPU32 + FMA
;              in psim (--fpu32-fma). Ends with TRAP 0 and R1 = 0 on pass,
;              or R1 = failing test number (1..N) on failure.
; ==============================================================================
.org 0x0100
    JUMP    _start

.org 0x01E0
    ; Vector 14: misalignment fault handler (used by test 22)
    LD      R10, 14
    ADD     R14, 4              ; skip faulting 4-byte FLW
    JMP     R14, R0

.org 0x0200
.include "common.inc"

.align 4
_f_vals:
    .float  1.5, 2.25, -3.5, 0.0, -0.0, inf, -inf, nan

.macro CHECK_EQ reg, expected, id
    LOAD32  R13, %expected
    LD      R12, %reg
    SEQ     R12, R13
    JUMP.NZ R12, _ok_%id
    LDI     R1, %id
    TRAP    15
_ok_%id:
.endmacro

_start:
    LOAD32  R15, 0x00010000

    ; Test 1: CPUINFO CAPS0 reports XTRA | FPU32 | FPU32_FMA
    CPUINFO R2, CPUINFO_CAPS0
    LOAD32  R3, (CPUINFO_HAS_XTRA | CPUINFO_HAS_FPU32 | CPUINFO_HAS_FPU32_FMA)
    AND     R2, R3
    SEQ     R2, R3
    CHECK_EQ R2, 1, 1

    ; Test 2: FLW / .float / FMV.X.W (1.5 = 0x3FC00000)
    LEA     R5, _f_vals
    FLW     F1, 0(R5)           ; 1.5
    FLW     F2, 4(R5)           ; 2.25
    FLW     F3, 8(R5)           ; -3.5
    FMV.X.W R2, F1
    CHECK_EQ R2, 0x3FC00000, 2

    ; Test 3: FADD.S (1.5 + 2.25 = 3.75 = 0x40700000)
    FADD.S  F4, F1, F2
    FMV.X.W R2, F4
    CHECK_EQ R2, 0x40700000, 3

    ; Test 4: FSUB.S (1.5 - 2.25 = -0.75 = 0xBF400000)
    FSUB.S  F4, F1, F2
    FMV.X.W R2, F4
    CHECK_EQ R2, 0xBF400000, 4

    ; Test 5: FMUL.S (1.5 * -3.5 = -5.25 = 0xC0A80000)
    FMUL.S  F4, F1, F3
    FMV.X.W R2, F4
    CHECK_EQ R2, 0xC0A80000, 5

    ; Test 6: FDIV.S (2.25 / 1.5 = 1.5 = 0x3FC00000)
    FDIV.S  F4, F2, F1
    FMV.X.W R2, F4
    CHECK_EQ R2, 0x3FC00000, 6

    ; Test 7: FSQRT.S (sqrt(2.25) = 1.5 = 0x3FC00000)
    FSQRT.S F4, F2
    FMV.X.W R2, F4
    CHECK_EQ R2, 0x3FC00000, 7

    ; Test 8: FNEG.S / FABS.S / FSGNJ.S
    FNEG.S  F4, F1
    FMV.X.W R2, F4
    CHECK_EQ R2, 0xBFC00000, 8
    FABS.S  F5, F3
    FMV.X.W R2, F5
    CHECK_EQ R2, 0x40600000, 9
    FSGNJ.S F5, F1, F3          ; +1.5 with sign of -3.5 -> -1.5
    FMV.X.W R2, F5
    CHECK_EQ R2, 0xBFC00000, 10

    ; Test 11: FMIN.S / FMAX.S with -0.0 and +0.0
    FLW     F6, 12(R5)          ; +0.0
    FLW     F7, 16(R5)          ; -0.0
    FMIN.S  F8, F6, F7
    FMV.X.W R2, F8
    CHECK_EQ R2, 0x80000000, 11
    FMAX.S  F8, F6, F7
    FMV.X.W R2, F8
    CHECK_EQ R2, 0x00000000, 12

    ; Test 13: FEQ.S (-0.0 == +0.0 -> 1), FLT.S, FLE.S
    FEQ.S   R2, F6, F7
    CHECK_EQ R2, 1, 13
    FLT.S   R2, F3, F1          ; -3.5 < 1.5 -> 1
    CHECK_EQ R2, 1, 14
    FLE.S   R2, F7, F6          ; -0.0 <= +0.0 -> 1
    CHECK_EQ R2, 1, 15

    ; Test 16: FCLASS.S (+0 = 0x10, -0 = 0x08, +Inf = 0x80, qNaN = 0x200)
    FCLASS.S R2, F6
    CHECK_EQ R2, 0x10, 16
    FCLASS.S R2, F7
    CHECK_EQ R2, 0x08, 17
    FLW     F8, 20(R5)          ; +Inf
    FCLASS.S R2, F8
    CHECK_EQ R2, 0x80, 18
    FLW     F9, 28(R5)          ; qNaN
    FCLASS.S R2, F9
    CHECK_EQ R2, 0x200, 19

    ; Test 20: FCVT.S.W / FCVT.W.S / FCVT.WU.S
    LDI     R3, 42
    FCVT.S.W F10, R3
    FMV.X.W R2, F10
    CHECK_EQ R2, 0x42280000, 20 ; 42.0
    FCVT.W.S R2, F3, RTZ        ; -3.5 -> -3
    CHECK_EQ R2, 0xFFFFFFFD, 21

    ; Test 22: FLW misaligned raises Vector 14
    LD      R10, 0
    ADD     R5, 2               ; misaligned by 2
    FLW     F0, 0(R5)
    SUB     R5, 2
    CHECK_EQ R10, 14, 22

    ; Test 23: FMADD.S (1.5 * 2.25 + (-3.5) = 3.375 - 3.5 = -0.125 = 0xBE000000)
    FMADD.S F11, F1, F2, F3
    FMV.X.W R2, F11
    CHECK_EQ R2, 0xBE000000, 23

    ; Test 24: FMSUB.S (1.5 * 2.25 - (-3.5) = 3.375 + 3.5 = 6.875 = 0x40DC0000)
    FMSUB.S F11, F1, F2, F3
    FMV.X.W R2, F11
    CHECK_EQ R2, 0x40DC0000, 24

    ; Test 25: Subnormal arithmetic (min subnormal + min subnormal = 0x00000002)
    LD      R3, 1
    FMV.W.X F12, R3
    FADD.S  F13, F12, F12
    FMV.X.W R2, F13
    CHECK_EQ R2, 0x00000002, 25

    ; Test 26: Static rounding mode RTZ on 1.0 / 3.0 = 0x3EAAAAAB in RNE vs 0x3EAAAAAA in RTZ
    LOAD32  R3, 0x3F800000      ; 1.0
    LOAD32  R4, 0x40400000      ; 3.0
    FMV.W.X F12, R3
    FMV.W.X F13, R4
    FDIV.S  F14, F12, F13, RNE
    FMV.X.W R2, F14
    CHECK_EQ R2, 0x3EAAAAAB, 26
    FDIV.S  F14, F12, F13, RTZ
    FMV.X.W R2, F14
    CHECK_EQ R2, 0x3EAAAAAA, 27

    ; Test 28: FWRCSR / FRDCSR clears sticky flags; 1.0 / 0.0 sets DZ (0x40)
    FWRCSR  R0, R0
    FDIV.S  F14, F12, F6        ; 1.0 / +0.0 -> +Inf, DZ
    FRDCSR  R2
    CHECK_EQ R2, 0x40, 28

    ; All passed!
    LD      R1, 0
    TRAP    0
