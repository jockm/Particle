; ==============================================================================
; 64-bit integers: division, and shifts by a variable (AT-717)
; ==============================================================================
.ifndef _PARTICLE_INT64_ASM_
.define _PARTICLE_INT64_ASM_ 1

; The Action compiler adds this file to a program that uses one of these. The
; code is position-independent, so it is the same in a module.
;
; A 64-bit number is two registers, the low word first. Every routine takes
; its left side in R1:R2 and leaves its result there; the right side is in
; R3:R4, or in R3 for a shift. They change R3, R4 and R13, and keep R5 to R12.

    .align 4

    .global _i64_div
    .global _i64_mod
    .global _i64_sdiv
    .global _i64_smod
    .global _i64_shl
    .global _i64_shr
    .global _i64_sar

; ------------------------------------------------------------------------------
; _i64_div: R1:R2 = R1:R2 / R3:R4, unsigned; the remainder is in R3:R4
; By 0, the quotient is all ones and the remainder is the left side, as with
; DIV and MOD
; ------------------------------------------------------------------------------
_i64_div:
    LD      R13, R3
    OR      R13, R4
    FBRA.NZ R13, ._i64_div_go
    LD      R3, R1
    LD      R4, R2
    LD      R1, 0
    NOT     R1
    LD      R2, R1
    RRET
._i64_div_go:
    LD      R13, R2
    OR      R13, R4
    FBRA.NZ R13, ._i64_div_long
    ; Both are 32 bits
    LD      R13, R1
    DIV     R1, R3
    MOD     R13, R3
    LD      R3, R13
    RRET
._i64_div_long:
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10
    ; R5:R6 is what is left so far. By a number of 32 bits, the high word is
    ; divided first; by a bigger one, the high word of the quotient is 0
    LD      R5, R2
    LD      R6, 0
    LD      R2, 0
    FBRA.NZ R4, ._i64_div_start
    LD      R2, R5
    DIV     R2, R3
    MOD     R5, R3
._i64_div_start:
    LD      R7, 15
    ADD     R7, 15
    ADD     R7, 2               ; The 32 bits of the low word, one by one
._i64_div_loop:
    LD      R9, R6
    SSLT    R9, 0               ; The bit that goes out at the top
    SHIFTL  R6, 1
    LD      R13, R5
    SSLT    R13, 0
    OR      R6, R13
    SHIFTL  R5, 1
    LD      R13, R1
    SSLT    R13, 0
    OR      R5, R13             ; The next bit of the left side comes in
    SHIFTL  R1, 1
    LD      R13, R5
    SLT     R13, R3             ; The borrow of the low words
    LD      R8, R6
    SEQ     R8, R4
    AND     R8, R13
    LD      R10, R6
    SLT     R10, R4
    OR      R8, R10             ; Less than the right side
    XOR     R8, 1
    OR      R8, R9
    FBRA.Z  R8, ._i64_div_next
    SUB     R5, R3
    SUB     R6, R4
    SUB     R6, R13
    ADD     R1, 1               ; A bit of the quotient
._i64_div_next:
    SUB     R7, 1
    JUMP.NZ R7, ._i64_div_loop
    LD      R3, R5
    LD      R4, R6
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    RRET

; ------------------------------------------------------------------------------
; _i64_mod: R1:R2 = R1:R2 % R3:R4, unsigned
; ------------------------------------------------------------------------------
_i64_mod:
    PUSH32  R14
    RCALL   _i64_div
    LD      R1, R3
    LD      R2, R4
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; _i64_sdiv: R1:R2 = R1:R2 / R3:R4, signed; the remainder is in R3:R4, with
; the sign of the left side. The least number by -1 is itself
; ------------------------------------------------------------------------------
_i64_sdiv:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    LD      R5, R2
    SSLT    R5, 0               ; The left side is negative
    LD      R6, R4
    SSLT    R6, 0               ; The right side is
    LD      R13, R3
    OR      R13, R4
    FBRA.NZ R13, ._i64_sdiv_go
    LD      R5, 0               ; By 0: no signs to put back
    LD      R6, 0
    JUMP    ._i64_sdiv_plain
._i64_sdiv_go:
    FBRA.Z  R5, ._i64_sdiv_right
    NOT     R1
    NOT     R2
    ADD     R1, 1
    LD      R13, R1
    SEQ     R13, R0
    ADD     R2, R13
._i64_sdiv_right:
    FBRA.Z  R6, ._i64_sdiv_plain
    NOT     R3
    NOT     R4
    ADD     R3, 1
    LD      R13, R3
    SEQ     R13, R0
    ADD     R4, R13
._i64_sdiv_plain:
    RCALL   _i64_div
    XOR     R6, R5              ; The quotient is negative
    FBRA.Z  R6, ._i64_sdiv_rem
    NOT     R1
    NOT     R2
    ADD     R1, 1
    LD      R13, R1
    SEQ     R13, R0
    ADD     R2, R13
._i64_sdiv_rem:
    FBRA.Z  R5, ._i64_sdiv_done
    NOT     R3
    NOT     R4
    ADD     R3, 1
    LD      R13, R3
    SEQ     R13, R0
    ADD     R4, R13
._i64_sdiv_done:
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; _i64_smod: R1:R2 = R1:R2 % R3:R4, signed
; ------------------------------------------------------------------------------
_i64_smod:
    PUSH32  R14
    RCALL   _i64_sdiv
    LD      R1, R3
    LD      R2, R4
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; _i64_shl, _i64_shr, _i64_sar: R1:R2 shifted by R3, of which 0 to 63 count;
; _i64_sar keeps the sign
; ------------------------------------------------------------------------------
_i64_shl:
    LD      R13, 15
    SHIFTL  R13, 2
    ADD     R13, 3
    AND     R3, R13             ; 63
    FBRA.NZ R3, ._i64_shl_go
    RRET
._i64_shl_go:
    LD      R13, 15
    ADD     R13, 15
    ADD     R13, 2
    LD      R4, R3
    SLT     R4, R13
    FBRA.Z  R4, ._i64_shl_word
    SUB     R13, R3
    LD      R4, R1
    SHIFTR  R4, R13             ; What goes into the high word
    SHIFTL  R1, R3
    SHIFTL  R2, R3
    OR      R2, R4
    RRET
._i64_shl_word:
    SUB     R3, R13             ; By 32 or more
    LD      R2, R1
    LD      R1, 0
    SHIFTL  R2, R3
    RRET

_i64_shr:
    LD      R13, 15
    SHIFTL  R13, 2
    ADD     R13, 3
    AND     R3, R13             ; 63
    FBRA.NZ R3, ._i64_shr_go
    RRET
._i64_shr_go:
    LD      R13, 15
    ADD     R13, 15
    ADD     R13, 2
    LD      R4, R3
    SLT     R4, R13
    FBRA.Z  R4, ._i64_shr_word
    SUB     R13, R3
    LD      R4, R2
    SHIFTL  R4, R13             ; What goes into the low word
    SHIFTR  R1, R3
    SHIFTR  R2, R3
    OR      R1, R4
    RRET
._i64_shr_word:
    SUB     R3, R13             ; By 32 or more
    LD      R1, R2
    LD      R2, 0
    SHIFTR  R1, R3
    RRET

_i64_sar:
    LD      R13, 15
    SHIFTL  R13, 2
    ADD     R13, 3
    AND     R3, R13             ; 63
    FBRA.NZ R3, ._i64_sar_go
    RRET
._i64_sar_go:
    LD      R13, 15
    ADD     R13, 15
    ADD     R13, 2
    LD      R4, R3
    SLT     R4, R13
    FBRA.Z  R4, ._i64_sar_word
    SUB     R13, R3
    LD      R4, R2
    SHIFTL  R4, R13             ; What goes into the low word
    SHIFTR  R1, R3
    ASHIFTR R2, R3
    OR      R1, R4
    RRET
._i64_sar_word:
    SUB     R3, R13             ; By 32 or more
    LD      R1, R2
    SSLT    R2, 0
    NEG     R2                  ; The sign
    ASHIFTR R1, R3
    RRET

.endif
