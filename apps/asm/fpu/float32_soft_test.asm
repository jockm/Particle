; ==============================================================================
; File: apps/asm/fpu/float32_soft_test.asm
; Description: Test suite for lib/float32.asm on standard Particle (no FPU).
;              Ends with TRAP 0 and R1 = 0 on pass, or R1 = failing test ID.
; ==============================================================================
.org 0x0100
    JUMP    _start

.org 0x0200
.include "common.inc"
.include "float32.asm"

.macro CHECK_EQ reg, expected, id
    LOAD32  R13, %expected
    LD      R12, %reg
    SEQ     R12, R13
    JUMP.NZ R12, _sok_%id
    LDI     R1, %id
    TRAP    0
_sok_%id:
.endmacro

_start:
    LOAD32  R15, 0x00010000

    ; Test 1: 1.5 + 2.25 = 3.75 (0x40700000)
    LOAD32  R1, 0x3FC00000
    LOAD32  R2, 0x40100000
    RCALL   __fadd32
    CHECK_EQ R1, 0x40700000, 1

    ; Test 2: 1.5 - 2.25 = -0.75 (0xBF400000)
    LOAD32  R1, 0x3FC00000
    LOAD32  R2, 0x40100000
    RCALL   __fsub32
    CHECK_EQ R1, 0xBF400000, 2

    ; Test 3: 1.5 * -3.5 = -5.25 (0xC0A80000)
    LOAD32  R1, 0x3FC00000
    LOAD32  R2, 0xC0600000
    RCALL   __fmul32
    CHECK_EQ R1, 0xC0A80000, 3

    ; Test 4: 2.25 / 1.5 = 1.5 (0x3FC00000)
    LOAD32  R1, 0x40100000
    LOAD32  R2, 0x3FC00000
    RCALL   __fdiv32
    CHECK_EQ R1, 0x3FC00000, 4

    ; Test 5: 1.0 / 3.0 = 0x3EAAAAAB (RNE)
    LOAD32  R1, 0x3F800000
    LOAD32  R2, 0x40400000
    RCALL   __fdiv32
    CHECK_EQ R1, 0x3EAAAAAB, 5

    ; Test 6: sqrt(2.25) = 1.5 (0x3FC00000)
    LOAD32  R1, 0x40100000
    RCALL   __fsqrt32
    CHECK_EQ R1, 0x3FC00000, 6

    ; Test 7: subnormal + subnormal = 0x00000002
    LD      R1, 1
    LD      R2, 1
    RCALL   __fadd32
    CHECK_EQ R1, 0x00000002, 7

    ; Test 8: __feq32(-0.0, +0.0) == 1
    LOAD32  R1, 0x80000000
    LD      R2, 0
    RCALL   __feq32
    CHECK_EQ R1, 1, 8

    ; Test 9: __flt32(-3.5, 1.5) == 1
    LOAD32  R1, 0xC0600000
    LOAD32  R2, 0x3FC00000
    RCALL   __flt32
    CHECK_EQ R1, 1, 9

    ; Test 10: __fmin32(+0.0, -0.0) == -0.0
    LD      R1, 0
    LOAD32  R2, 0x80000000
    RCALL   __fmin32
    CHECK_EQ R1, 0x80000000, 10

    ; Test 11: __fmax32(+0.0, -0.0) == +0.0
    LD      R1, 0
    LOAD32  R2, 0x80000000
    RCALL   __fmax32
    CHECK_EQ R1, 0x00000000, 11

    ; Test 12: __fcvt_s_w(42) == 42.0 (0x42280000)
    LDI     R1, 42
    RCALL   __fcvt_s_w
    CHECK_EQ R1, 0x42280000, 12

    ; Test 13: __fcvt_w_s(-3.5) == -3 (0xFFFFFFFD)
    LOAD32  R1, 0xC0600000
    RCALL   __fcvt_w_s
    CHECK_EQ R1, 0xFFFFFFFD, 13

    ; Test 14: 1.0 / 0.0 == +Inf (0x7F800000)
    LOAD32  R1, 0x3F800000
    LD      R2, 0
    RCALL   __fdiv32
    CHECK_EQ R1, 0x7F800000, 14

    ; Test 15: sqrt(-1.0) == canonical qNaN (0x7FC00000)
    LOAD32  R1, 0xBF800000
    RCALL   __fsqrt32
    CHECK_EQ R1, 0x7FC00000, 15

    ; All passed!
    LD      R1, 0
    TRAP    0
