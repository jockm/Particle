; ==============================================================================
; File: lib/c/rt_i64.asm
; 64-bit integer shift and div/mod helpers for ll2pasm.
; Calling convention:
;   In : R1:R2 = a (lo:hi), R3:R4 = b (lo:hi) [shifts use R3 & 63]
;   Out: R1:R2 = result (lo:hi)
; Preserves R10 (FP) and R5-R9 (callee-saved).
; ==============================================================================

; ---- __ll_shl64: R1:R2 <<= (R3 & 63) ----
__ll_shl64:
    LDI     R11, 0x3F
    AND     R3, R11
_ll_shl64_loop:
    BRA.Z   R3, _ll_shl64_done
    LD      R11, R1
    SHIFTR  R11, 15
    SHIFTR  R11, 15
    SHIFTR  R11, 1          ; carry = a.lo >> 31
    SHIFTL  R1, 1           ; a.lo <<= 1
    SHIFTL  R2, 1           ; a.hi <<= 1
    OR      R2, R11         ; a.hi |= carry
    SUB     R3, 1
    BRA     _ll_shl64_loop
_ll_shl64_done:
    RRET

; ---- __ll_lshr64: R1:R2 >>= (R3 & 63) (unsigned) ----
__ll_lshr64:
    LDI     R11, 0x3F
    AND     R3, R11
_ll_lshr64_loop:
    BRA.Z   R3, _ll_lshr64_done
    LD      R11, R2
    AND     R11, 1
    SHIFTL  R11, 15
    SHIFTL  R11, 15
    SHIFTL  R11, 1          ; carry = (a.hi & 1) << 31
    SHIFTR  R1, 1           ; a.lo >>= 1
    OR      R1, R11         ; a.lo |= carry
    SHIFTR  R2, 1           ; a.hi >>= 1
    SUB     R3, 1
    BRA     _ll_lshr64_loop
_ll_lshr64_done:
    RRET

; ---- __ll_ashr64: R1:R2 >>>= (R3 & 63) (signed) ----
__ll_ashr64:
    LDI     R11, 0x3F
    AND     R3, R11
_ll_ashr64_loop:
    BRA.Z   R3, _ll_ashr64_done
    LD      R11, R2
    AND     R11, 1
    SHIFTL  R11, 15
    SHIFTL  R11, 15
    SHIFTL  R11, 1          ; carry = (a.hi & 1) << 31
    SHIFTR  R1, 1           ; a.lo >>= 1
    OR      R1, R11         ; a.lo |= carry
    ASHIFTR R2, 1           ; a.hi >>>= 1
    SUB     R3, 1
    BRA     _ll_ashr64_loop
_ll_ashr64_done:
    RRET

; ---- __ll_udivmod64: unsigned restoring division ----
; In : R1:R2 = dividend (n), R3:R4 = divisor (d)
; Out: R1:R2 = quotient (q), R3:R4 = remainder (r)
__ll_udivmod64:
    ST32    (--R15), R5
    ST32    (--R15), R6
    ST32    (--R15), R7
    ST32    (--R15), R8
    ST32    (--R15), R9
    ST32    (--R15), R14

    ; Check d == 0 -> q = 0xFFFFFFFFFFFFFFFF, r = n
    LD      R11, R3
    OR      R11, R4
    BRA.NZ  R11, _ll_udiv_go
    LD      R3, R1
    LD      R4, R2
    LD      R1, -1
    LD      R2, -1
    BRA     _ll_udiv_ret

_ll_udiv_go:
    ; R5:R6 = remainder (0)
    ; R7:R8 = divisor (saved from R3:R4)
    ; R1:R2 = dividend (shifted left into R5:R6, q shifted into LSB of R1:R2)
    ; R9    = loop counter (64)
    LD      R5, R0
    LD      R6, R0
    LD      R7, R3
    LD      R8, R4
    LDI     R9, 64

_ll_udiv_loop:
    ; Shift (R5:R6 : R1:R2) left by 1 bit
    LD      R11, R1
    SHIFTR  R11, 15
    SHIFTR  R11, 15
    SHIFTR  R11, 1          ; n_hi_bit = n.lo >> 31
    SHIFTL  R1, 1
    LD      R12, R2
    SHIFTR  R12, 15
    SHIFTR  R12, 15
    SHIFTR  R12, 1          ; top_bit = n.hi >> 31
    SHIFTL  R2, 1
    OR      R2, R11

    LD      R11, R5
    SHIFTR  R11, 15
    SHIFTR  R11, 15
    SHIFTR  R11, 1          ; r_carry = r.lo >> 31
    SHIFTL  R5, 1
    OR      R5, R12
    SHIFTL  R6, 1
    OR      R6, R11

    ; Compare r (R5:R6) >= d (R7:R8)
    LD      R11, R6
    SEQ     R11, R8
    BRA.Z   R11, _ll_udiv_cmphi
    LD      R11, R5
    SLT     R11, R7         ; if r.lo < d.lo -> skip sub
    BRA.NZ  R11, _ll_udiv_next
    BRA     _ll_udiv_sub
_ll_udiv_cmphi:
    LD      R11, R6
    SLT     R11, R8         ; if r.hi < d.hi -> skip sub
    BRA.NZ  R11, _ll_udiv_next

_ll_udiv_sub:
    ; r -= d
    LD      R12, R5
    SLT     R12, R7         ; borrow
    SUB     R5, R7
    SUB     R6, R8
    SUB     R6, R12
    ; Set q bit 0 (in R1)
    OR      R1, 1

_ll_udiv_next:
    SUB     R9, 1
    BRA.NZ  R9, _ll_udiv_loop

    LD      R3, R5          ; r.lo
    LD      R4, R6          ; r.hi

_ll_udiv_ret:
    LD32    R14, (R15++)
    LD32    R9, (R15++)
    LD32    R8, (R15++)
    LD32    R7, (R15++)
    LD32    R6, (R15++)
    LD32    R5, (R15++)
    RRET

__ll_udiv64:
    ST32    (--R15), R14
    LOAD_R14_32 __ll_udivmod64
    JMP     R14, R14
    LD32    R14, (R15++)
    RRET

__ll_urem64:
    ST32    (--R15), R14
    LOAD_R14_32 __ll_udivmod64
    JMP     R14, R14
    LD      R1, R3
    LD      R2, R4
    LD32    R14, (R15++)
    RRET

; Helper: negate R1:R2 (two's complement)
__ll_neg64_r12:
    NOT     R1
    NOT     R2
    ADD     R1, 1
    LD      R11, R1
    SEQ     R11, R0
    ADD     R2, R11
    RRET

__ll_sdiv64:
    ST32    (--R15), R5
    ST32    (--R15), R14
    ; Sign of result = (a.hi ^ b.hi) >> 31
    LD      R5, R2
    XOR     R5, R4
    SHIFTR  R5, 15
    SHIFTR  R5, 15
    SHIFTR  R5, 1
    ; If a < 0, negate a
    LD      R11, R2
    BRA.N   R11, _ll_sdiv_nega
    BRA     _ll_sdiv_chkb
_ll_sdiv_nega:
    LOAD_R14_32 __ll_neg64_r12
    JMP     R14, R14
_ll_sdiv_chkb:
    ; If b < 0, negate b
    LD      R11, R4
    BRA.N   R11, _ll_sdiv_negb
    BRA     _ll_sdiv_call
_ll_sdiv_negb:
    NOT     R3
    NOT     R4
    ADD     R3, 1
    LD      R11, R3
    SEQ     R11, R0
    ADD     R4, R11
_ll_sdiv_call:
    LOAD_R14_32 __ll_udivmod64
    JMP     R14, R14
    BRA.Z   R5, _ll_sdiv_done
    LOAD_R14_32 __ll_neg64_r12
    JMP     R14, R14
_ll_sdiv_done:
    LD32    R14, (R15++)
    LD32    R5, (R15++)
    RRET

__ll_srem64:
    ST32    (--R15), R5
    ST32    (--R15), R14
    ; Sign of remainder = sign of dividend (a.hi >> 31)
    LD      R5, R2
    SHIFTR  R5, 15
    SHIFTR  R5, 15
    SHIFTR  R5, 1
    LD      R11, R2
    BRA.N   R11, _ll_srem_nega
    BRA     _ll_srem_chkb
_ll_srem_nega:
    LOAD_R14_32 __ll_neg64_r12
    JMP     R14, R14
_ll_srem_chkb:
    LD      R11, R4
    BRA.N   R11, _ll_srem_negb
    BRA     _ll_srem_call
_ll_srem_negb:
    NOT     R3
    NOT     R4
    ADD     R3, 1
    LD      R11, R3
    SEQ     R11, R0
    ADD     R4, R11
_ll_srem_call:
    LOAD_R14_32 __ll_udivmod64
    JMP     R14, R14
    LD      R1, R3
    LD      R2, R4
    BRA.Z   R5, _ll_srem_done
    LOAD_R14_32 __ll_neg64_r12
    JMP     R14, R14
_ll_srem_done:
    LD32    R14, (R15++)
    LD32    R5, (R15++)
    RRET
