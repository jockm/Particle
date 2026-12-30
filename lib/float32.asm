; ==============================================================================
; File: lib/float32.asm
; Project: Particle RISC Architecture
; Description: Full IEEE 754 binary32 soft-float library in pure Particle
;              assembly for cores without hardware FPU32 (CPUINFO_HAS_FPU32).
;              Supports subnormals, +0/-0, +Inf/-Inf, sNaN/qNaN (canonical
;              0x7FC00000), and round-to-nearest-ties-to-even (RNE).
;
; Calling convention:
;   Arguments: R1 (a), R2 (b)
;   Return:    R1
;   Callee-saved registers R5..R10 and SP (R15) are preserved.
; ==============================================================================
.ifndef _PARTICLE_FLOAT32_ASM_
.define _PARTICLE_FLOAT32_ASM_ 1

.include "common.inc"

; ------------------------------------------------------------------------------
; __fneg32(R1 = a) -> R1 = -a (flips sign bit, preserves NaN payload)
; ------------------------------------------------------------------------------
__fneg32:
    PUSH32  R14
    LOAD32  R11, 0x80000000
    XOR     R1, R11
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fabs32(R1 = a) -> R1 = |a| (clears sign bit)
; ------------------------------------------------------------------------------
__fabs32:
    PUSH32  R14
    LOAD32  R11, 0x7FFFFFFF
    AND     R1, R11
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __feq32(R1 = a, R2 = b) -> R1 = (a == b) ? 1 : 0  (-0.0 == +0.0, NaN -> 0)
; ------------------------------------------------------------------------------
__feq32:
    PUSH32  R14
    LOAD32  R11, 0x7FFFFFFF
    LOAD32  R12, 0x7F800000
    ; Check NaN(a): (a & 0x7FFFFFFF) > 0x7F800000
    LD      R3, R1
    AND     R3, R11
    LD      R4, R12
    SLT     R4, R3              ; R4 = (0x7F800000 < |a|)
    JUMP.NZ R4, _feq_false
    ; Check NaN(b)
    LD      R13, R2
    AND     R13, R11
    LD      R4, R12
    SLT     R4, R13             ; R4 = (0x7F800000 < |b|)
    JUMP.NZ R4, _feq_false
    ; Both zero? (|a| | |b|) == 0
    LD      R4, R3
    OR      R4, R13
    JUMP.Z  R4, _feq_true
    ; Exact bitwise equality
    SEQ     R1, R2
    POP32   R14
    RRET
_feq_true:
    LD      R1, 1
    POP32   R14
    RRET
_feq_false:
    LD      R1, 0
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __flt32(R1 = a, R2 = b) -> R1 = (a < b) ? 1 : 0  (NaN -> 0, -0.0 < +0.0 -> 0)
; ------------------------------------------------------------------------------
__flt32:
    PUSH32  R14
    LOAD32  R11, 0x7FFFFFFF
    LOAD32  R12, 0x7F800000
    LD      R3, R1
    AND     R3, R11
    LD      R4, R12
    SLT     R4, R3
    JUMP.NZ R4, _flt_false
    LD      R13, R2
    AND     R13, R11
    LD      R4, R12
    SLT     R4, R13
    JUMP.NZ R4, _flt_false
    ; Both zero -> false
    LD      R4, R3
    OR      R4, R13
    JUMP.Z  R4, _flt_false
    ; Convert sign-magnitude to ordered signed int:
    ; if negative: key = 0x80000000 - |x| (actually ~|x| | 0x80000000) -> use NEG
    ; Better: if x < 0, x_ord = 0x80000000 - x_unsigned; wait:
    ; For negative x (bit31=1), x_ord = 0x7FFFFFFF - (x & 0x7FFFFFFF) (inverted)
    ; Actually simpler: signed compare of sign-magnitude:
    ;   if bit31 == 1: map to -(x & 0x7FFFFFFF) in two's complement!
    ;   Since |x| <= 0x7F800000 < 0x80000000, -|x| never overflows s32!
    ;   For +0.0: +0; for -0.0: 0. Both equal!
    LD      R4, R1
    JUMP.N  R4, _flt_neg_a
    LD      R1, R3
    JUMP    _flt_chk_b
_flt_neg_a:
    NEG     R3
    LD      R1, R3
_flt_chk_b:
    LD      R4, R2
    JUMP.N  R4, _flt_neg_b
    LD      R2, R13
    JUMP    _flt_cmp
_flt_neg_b:
    NEG     R13
    LD      R2, R13
_flt_cmp:
    SSLT    R1, R2
    POP32   R14
    RRET
_flt_false:
    LD      R1, 0
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fle32(R1 = a, R2 = b) -> R1 = (a <= b) ? 1 : 0 (NaN -> 0, -0.0 <= +0.0 -> 1)
; ------------------------------------------------------------------------------
__fle32:
    PUSH32  R14
    LOAD32  R11, 0x7FFFFFFF
    LOAD32  R12, 0x7F800000
    LD      R3, R1
    AND     R3, R11
    LD      R4, R12
    SLT     R4, R3
    JUMP.NZ R4, _fle_false
    LD      R13, R2
    AND     R13, R11
    LD      R4, R12
    SLT     R4, R13
    JUMP.NZ R4, _fle_false
    LD      R4, R3
    OR      R4, R13
    JUMP.Z  R4, _fle_true
    LD      R4, R1
    JUMP.N  R4, _fle_neg_a
    LD      R1, R3
    JUMP    _fle_chk_b
_fle_neg_a:
    NEG     R3
    LD      R1, R3
_fle_chk_b:
    LD      R4, R2
    JUMP.N  R4, _fle_neg_b
    LD      R2, R13
    JUMP    _fle_cmp
_fle_neg_b:
    NEG     R13
    LD      R2, R13
_fle_cmp:
    SSLE    R1, R2
    POP32   R14
    RRET
_fle_true:
    LD      R1, 1
    POP32   R14
    RRET
_fle_false:
    LD      R1, 0
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fmin32(R1 = a, R2 = b) -> R1 = minNum(a, b) (IEEE 754-2008)
; ------------------------------------------------------------------------------
__fmin32:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    LD      R5, R1
    LD      R6, R2
    LOAD32  R11, 0x7FFFFFFF
    LOAD32  R12, 0x7F800000
    LD      R3, R5
    AND     R3, R11
    LD      R4, R12
    SLT     R4, R3              ; R4 = isNaN(a)
    LD      R13, R6
    AND     R13, R11
    LD      R11, R12
    SLT     R11, R13            ; R11 = isNaN(b)
    LD      R12, R4
    AND     R12, R11
    JUMP.NZ R12, _fmin_nan
    LD      R12, R4
    JUMP.Z  R12, _fmin_chk_b
    LD      R1, R6
    JUMP    _fmin_done
_fmin_chk_b:
    LD      R12, R11
    JUMP.Z  R12, _fmin_neither_nan
    LD      R1, R5
    JUMP    _fmin_done
_fmin_neither_nan:
    ; Both zero? -0.0 wins
    LD      R12, R3
    OR      R12, R13
    JUMP.Z  R12, _fmin_zeros
    LD      R1, R5
    LD      R2, R6
    RCALL   __flt32
    JUMP.Z  R1, _fmin_ret_b
    LD      R1, R5
    JUMP    _fmin_done
_fmin_zeros:
    LD      R1, R5
    OR      R1, R6              ; sign bit is 1 if either is -0.0
    JUMP    _fmin_done
_fmin_ret_b:
    LD      R1, R6
    JUMP    _fmin_done
_fmin_nan:
    LOAD32  R1, 0x7FC00000
_fmin_done:
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fmax32(R1 = a, R2 = b) -> R1 = maxNum(a, b) (IEEE 754-2008)
; ------------------------------------------------------------------------------
__fmax32:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    LD      R5, R1
    LD      R6, R2
    LOAD32  R11, 0x7FFFFFFF
    LOAD32  R12, 0x7F800000
    LD      R3, R5
    AND     R3, R11
    LD      R4, R12
    SLT     R4, R3              ; R4 = isNaN(a)
    LD      R13, R6
    AND     R13, R11
    LD      R11, R12
    SLT     R11, R13            ; R11 = isNaN(b)
    LD      R12, R4
    AND     R12, R11
    JUMP.NZ R12, _fmax_nan
    LD      R12, R4
    JUMP.Z  R12, _fmax_chk_b
    LD      R1, R6
    JUMP    _fmax_done
_fmax_chk_b:
    LD      R12, R11
    JUMP.Z  R12, _fmax_neither_nan
    LD      R1, R5
    JUMP    _fmax_done
_fmax_neither_nan:
    LD      R12, R3
    OR      R12, R13
    JUMP.Z  R12, _fmax_zeros
    LD      R1, R5
    LD      R2, R6
    RCALL   __flt32
    JUMP.NZ R1, _fmax_ret_b
    LD      R1, R5
    JUMP    _fmax_done
_fmax_zeros:
    LD      R1, R5
    AND     R1, R6              ; sign bit is 0 if either is +0.0
    JUMP    _fmax_done
_fmax_ret_b:
    LD      R1, R6
    JUMP    _fmax_done
_fmax_nan:
    LOAD32  R1, 0x7FC00000
_fmax_done:
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; Internal helper: __f32_pack_rne
;   Packs a 24+3 bit normalized-or-subnormal significand with round-to-nearest-
;   ties-to-even (RNE).
;   Inputs:
;     R1 = sign (0 or 0x80000000)
;     R2 = biased exponent (for 24-bit sig in bits 23..0; may be <= 0 or >= 255)
;     R3 = significand shifted left by 3 (bits 26..3 = sig24, bit 2 = G, bit 1 = R, bit 0 = S)
;   Output:
;     R1 = packed IEEE 754 binary32
; ------------------------------------------------------------------------------
; __f32_pack_scaled is the same for a product or a quotient, whose significand
; always has its top bit set. With exponent 0 that is a subnormal which isn't
; in its place yet: one more to the right (with an exponent below 0 the
; routine below does it).
__f32_pack_scaled:
    LD      R11, R2
    JUMP.NZ R11, __f32_pack_rne
    LD      R11, R3
    AND     R11, 1              ; what goes out stays as sticky
    SHIFTR  R3, 1
    OR      R3, R11
__f32_pack_rne:
    PUSH32  R14
    ; If R3 == 0 -> return signed zero
    LD      R11, R3
    JUMP.Z  R11, _pack_ret_zero
    ; Handle underflow / subnormals:
    ;   exp == 0: already subnormal-aligned (weight 2^-149), round directly
    ;   exp > 0:  normal, round directly
    ;   exp < 0:  shift right by (1 - exp) with sticky
    LD      R4, R2
    JUMP.Z  R4, _pack_do_round
    JUMP.P  R4, _pack_norm_ok
    ; exp <= 0: need shift = 1 - exp
    LD      R11, 1
    SUB     R11, R2             ; R11 = 1 - exp (>= 1)
    LDI     R12, 31
    SLT     R12, R11            ; if shift > 31, everything goes to sticky
    JUMP.NZ R12, _pack_underflow_tiny
    ; Shift R3 right by R11, preserving sticky bit of shifted-out bits
    LDI     R12, 32
    SUB     R12, R11
    LD      R13, R3
    SHIFTL  R13, R12            ; shifted-out bits
    SHIFTR  R3, R11
    LD      R12, R13
    JUMP.Z  R12, _pack_sub_exp0
    OR      R3, 1
_pack_sub_exp0:
    LD      R2, 0
    JUMP    _pack_do_round
_pack_underflow_tiny:
    ; Entire magnitude is < 0.25 ulp of min subnormal -> rounds to 0
    JUMP    _pack_ret_zero
_pack_norm_ok:
    ; Do RNE rounding: round up if (GRS > 4) or (GRS == 4 and LSB == 1)
_pack_do_round:
    LD      R11, R3
    AND     R11, 7              ; GRS
    SHIFTR  R3, 3               ; sig (bits 23..0 for normal, 22..0 for subnormal)
    LD      R12, 4
    SLT     R12, R11            ; GRS > 4 ?
    JUMP.NZ R12, _pack_round_inc
    LD      R12, 4
    SEQ     R12, R11            ; GRS == 4 ?
    JUMP.Z  R12, _pack_after_round
    LD      R12, R3
    AND     R12, 1              ; LSB == 1 ?
    JUMP.Z  R12, _pack_after_round
_pack_round_inc:
    ADD     R3, 1
    ; Check carry-out:
    ; If subnormal (exp == 0) and R3 == 0x00800000 -> exp becomes 1 (smallest normal!)
    LD      R11, R2
    JUMP.NZ R11, _pack_chk_norm_carry
    LOAD32  R12, 0x00800000
    LD      R11, R3
    SEQ     R11, R12
    JUMP.Z  R11, _pack_after_round
    LD      R2, 1
    JUMP    _pack_after_round
_pack_chk_norm_carry:
    LOAD32  R12, 0x01000000
    LD      R11, R3
    SEQ     R11, R12
    JUMP.Z  R11, _pack_after_round
    SHIFTR  R3, 1
    ADD     R2, 1
_pack_after_round:
    ; Check overflow: exp >= 255 -> Inf
    LDI     R11, 255
    LD      R12, R2
    SLT     R12, R11            ; exp < 255 ?
    JUMP.Z  R12, _pack_ret_inf
    ; Pack: sign | (exp << 23) | (sig & 0x7FFFFF)
    LOAD32  R11, 0x007FFFFF
    AND     R3, R11
    LDI     R11, 23
    SHIFTL  R2, R11
    OR      R1, R2
    OR      R1, R3
    POP32   R14
    RRET
_pack_ret_inf:
    LOAD32  R11, 0x7F800000
    OR      R1, R11
    POP32   R14
    RRET
_pack_ret_zero:
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fsub32(R1 = a, R2 = b) -> R1 = a - b
; ------------------------------------------------------------------------------
__fsub32:
    ; Flip sign bit of R2 without clobbering R14 (tail-call to __fadd32)
    LD      R11, 1
    LDI     R12, 31
    SHIFTL  R11, R12
    XOR     R2, R11
    JUMP    __fadd32

; ------------------------------------------------------------------------------
; __fadd32(R1 = a, R2 = b) -> R1 = a + b (full IEEE 754 binary32, RNE)
; ------------------------------------------------------------------------------
__fadd32:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10

    LD      R5, R1              ; a
    LD      R6, R2              ; b
    LOAD32  R11, 0x7FFFFFFF
    LD      R3, R5
    AND     R3, R11             ; |a|
    LD      R4, R6
    AND     R4, R11             ; |b|
    LOAD32  R12, 0x7F800000

    ; Special cases: NaN
    LD      R11, R12
    SLT     R11, R3
    JUMP.NZ R11, _fadd_ret_nan
    LD      R11, R12
    SLT     R11, R4
    JUMP.NZ R11, _fadd_ret_nan

    ; Special cases: Inf
    LD      R11, R3
    SEQ     R11, R12
    JUMP.Z  R11, _fadd_a_not_inf
    LD      R11, R4
    SEQ     R11, R12
    JUMP.Z  R11, _fadd_ret_a         ; Inf + finite = Inf
    ; Inf + Inf: opposite signs -> NaN
    LD      R11, R5
    XOR     R11, R6
    JUMP.N  R11, _fadd_ret_nan
    JUMP    _fadd_ret_a
_fadd_a_not_inf:
    LD      R11, R4
    SEQ     R11, R12
    JUMP.NZ R11, _fadd_ret_b         ; finite + Inf = Inf

    ; Special cases: Zero
    LD      R11, R3
    JUMP.NZ R11, _fadd_a_not_zero
    LD      R11, R4
    JUMP.NZ R11, _fadd_ret_b         ; 0 + b = b
    ; Both zero: (+0)+(-0) = +0 in RNE, (-0)+(-0) = -0
    AND     R5, R6
    LD      R1, R5
    JUMP    _fadd_done
_fadd_a_not_zero:
    LD      R11, R4
    JUMP.Z  R11, _fadd_ret_a         ; a + 0 = a

    ; Ensure |a| >= |b| (swap if |a| < |b|)
    LD      R11, R3
    SLT     R11, R4
    JUMP.Z  R11, _fadd_ordered
    LD      R11, R5
    LD      R5, R6
    LD      R6, R11
    LD      R11, R3
    LD      R3, R4
    LD      R4, R11
_fadd_ordered:
    ; Unpack a -> sign R7, exp R8, sig R9 (shifted left 3: bits 26..3)
    LOAD32  R11, 0x80000000
    LD      R7, R5
    AND     R7, R11             ; signA
    LDI     R12, 23
    LD      R8, R3
    SHIFTR  R8, R12             ; expA (0..254)
    LOAD32  R11, 0x007FFFFF
    LD      R9, R3
    AND     R9, R11             ; fracA
    LD      R11, R8
    JUMP.NZ R11, _fadd_a_norm
    LD      R8, 1               ; subnormal effective biased exp = 1
    JUMP    _fadd_unpack_b
_fadd_a_norm:
    LOAD32  R11, 0x00800000
    OR      R9, R11
_fadd_unpack_b:
    ; Unpack b -> exp R10, sig R4 (reused), diff sign in R13
    LDI     R12, 23
    LD      R10, R4
    SHIFTR  R10, R12            ; expB
    LOAD32  R11, 0x007FFFFF
    AND     R4, R11             ; fracB
    LD      R11, R10
    JUMP.NZ R11, _fadd_b_norm
    LD      R10, 1
    JUMP    _fadd_aligned_prep
_fadd_b_norm:
    LOAD32  R11, 0x00800000
    OR      R4, R11
_fadd_aligned_prep:
    ; Shift both significands left by 3 for G/R/S
    SHIFTL  R9, 3
    SHIFTL  R4, 3
    ; Compute exponent difference d = expA - expB (>= 0)
    LD      R11, R8
    SUB     R11, R10            ; d
    JUMP.Z  R11, _fadd_aligned
    LDI     R12, 27
    SLT     R12, R11            ; d > 27 ?
    JUMP.Z  R12, _fadd_shift_b
    ; b is tiny compared to a -> sticky = 1
    LD      R4, 1
    JUMP    _fadd_aligned
_fadd_shift_b:
    LDI     R12, 32
    SUB     R12, R11
    LD      R13, R4
    SHIFTL  R13, R12            ; shifted-out bits
    SHIFTR  R4, R11
    LD      R11, R13
    JUMP.Z  R11, _fadd_aligned
    OR      R4, 1
_fadd_aligned:
    ; Same or opposite sign?
    LD      R13, R5
    XOR     R13, R6
    JUMP.N  R13, _fadd_sub_mag
    ; Same sign: add magnitudes
    ADD     R9, R4
    ; Check carry out (bit 27 set: >= 0x08000000)
    LOAD32  R11, 0x08000000
    LD      R12, R9
    AND     R12, R11
    JUMP.Z  R12, _fadd_pack
    LD      R12, R9
    AND     R12, 1              ; sticky bit lost
    SHIFTR  R9, 1
    OR      R9, R12
    ADD     R8, 1
    JUMP    _fadd_pack
_fadd_sub_mag:
    ; Opposite sign: |a| >= |b|, so R9 >= R4
    SUB     R9, R4
    JUMP.Z  R9, _fadd_ret_poszero   ; exact cancellation in RNE -> +0.0
    ; Normalize left until bit 26 set (or exp == 1)
    CLZ     R11, R9             ; 0..31; target is CLZ == 5 (bit 26 = 0x04000000)
    LD      R12, R11
    SUB     R12, 5
    JUMP.Z  R12, _fadd_pack
    JUMP.N  R12, _fadd_pack
    ; Limit shift so R8 stays >= 1
    LD      R13, R8
    SUB     R13, 1              ; max shift = expA - 1
    LD      R11, R13
    SLT     R11, R12            ; maxShift < needShift ?
    JUMP.Z  R11, _fadd_lshift_ok
    LD      R12, R13
_fadd_lshift_ok:
    SHIFTL  R9, R12
    SUB     R8, R12
    ; Check if still subnormal (bit 26 clear and exp == 1 -> exp = 0)
    LOAD32  R11, 0x04000000
    LD      R12, R9
    AND     R12, R11
    JUMP.NZ R12, _fadd_pack
    LD      R8, 0
_fadd_pack:
    ; If exp == 1 and bit 26 (implicit 1) is clear, value is subnormal (exp = 0)
    LD      R11, R8
    LD      R12, 1
    SEQ     R11, R12
    JUMP.Z  R11, _fadd_pack_call
    LOAD32  R11, 0x04000000
    LD      R12, R9
    AND     R12, R11
    JUMP.NZ R12, _fadd_pack_call
    LD      R8, 0
_fadd_pack_call:
    LD      R1, R7
    LD      R2, R8
    LD      R3, R9
    RCALL   __f32_pack_rne
    JUMP    _fadd_done
_fadd_ret_poszero:
    LD      R1, 0
    JUMP    _fadd_done
_fadd_ret_nan:
    LOAD32  R1, 0x7FC00000
    JUMP    _fadd_done
_fadd_ret_a:
    LD      R1, R5
    JUMP    _fadd_done
_fadd_ret_b:
    LD      R1, R6
_fadd_done:
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fmul32(R1 = a, R2 = b) -> R1 = a * b (full IEEE 754 binary32, RNE)
; ------------------------------------------------------------------------------
__fmul32:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10

    LD      R5, R1
    LD      R6, R2
    LOAD32  R11, 0x80000000
    LD      R7, R5
    XOR     R7, R6
    AND     R7, R11             ; result sign
    LOAD32  R11, 0x7FFFFFFF
    LD      R3, R5
    AND     R3, R11             ; |a|
    LD      R4, R6
    AND     R4, R11             ; |b|
    LOAD32  R12, 0x7F800000

    ; NaN checks
    LD      R11, R12
    SLT     R11, R3
    JUMP.NZ R11, _fmul_ret_nan
    LD      R11, R12
    SLT     R11, R4
    JUMP.NZ R11, _fmul_ret_nan

    ; Inf / Zero checks
    LD      R11, R3
    SEQ     R11, R12            ; a is Inf
    JUMP.Z  R11, _fmul_a_not_inf
    LD      R11, R4
    JUMP.Z  R11, _fmul_ret_nan       ; Inf * 0 = NaN
    JUMP    _fmul_ret_inf
_fmul_a_not_inf:
    LD      R11, R4
    SEQ     R11, R12            ; b is Inf
    JUMP.Z  R11, _fmul_neither_inf
    LD      R11, R3
    JUMP.Z  R11, _fmul_ret_nan       ; 0 * Inf = NaN
    JUMP    _fmul_ret_inf
_fmul_neither_inf:
    LD      R11, R3
    JUMP.Z  R11, _fmul_ret_zero
    LD      R11, R4
    JUMP.Z  R11, _fmul_ret_zero

    ; Unpack a -> exp R8, normalized 24-bit sig R9 (bit 23 = 1)
    LDI     R12, 23
    LD      R8, R3
    SHIFTR  R8, R12
    LOAD32  R11, 0x007FFFFF
    LD      R9, R3
    AND     R9, R11
    LD      R11, R8
    JUMP.NZ R11, _fmul_a_norm
    ; Normalize subnormal a
    CLZ     R11, R9
    SUB     R11, 8              ; shift left so bit 23 is set
    SHIFTL  R9, R11
    LD      R8, 1
    SUB     R8, R11
    JUMP    _fmul_unpack_b
_fmul_a_norm:
    LOAD32  R11, 0x00800000
    OR      R9, R11
_fmul_unpack_b:
    ; Unpack b -> exp R10, normalized 24-bit sig R4
    LDI     R12, 23
    LD      R10, R4
    SHIFTR  R10, R12
    LOAD32  R11, 0x007FFFFF
    AND     R4, R11
    LD      R11, R10
    JUMP.NZ R11, _fmul_b_norm
    CLZ     R11, R4
    SUB     R11, 8
    SHIFTL  R4, R11
    LD      R10, 1
    SUB     R10, R11
    JUMP    _fmul_do_mul
_fmul_b_norm:
    LOAD32  R11, 0x00800000
    OR      R4, R11
_fmul_do_mul:
    ; Exponent: expA + expB - 127
    ADD     R8, R10
    LDI     R11, 127
    SUB     R8, R11
    ; Exact 48-bit product of two 24-bit numbers: (R12:R11) = R9 * R4
    LD      R11, R9
    MULL    R11, R4             ; low 32
    LD      R12, R9
    MULH    R12, R4             ; high 16 (in bits 15..0)
    ; Align product so bit 46 (if no carry) -> bit 26 (24-bit sig + 3 GRS bits):
    ; Shift right by 20 bits! If bit 47 (R12 bit 15) is set, shift right by 21 and exp++.
    LDI     R13, 0x8000
    LD      R10, R12
    AND     R10, R13
    JUMP.Z  R10, _fmul_no_carry
    ; Bit 47 set: shift right by 21
    LD      R10, 11
    SHIFTL  R12, R10
    LDI     R10, 21
    LD      R13, R11
    SHIFTR  R13, R10
    OR      R12, R13            ; sig24 + GRS in R12
    LOAD32  R13, 0x001FFFFF     ; bottom 21 bits sticky mask
    AND     R11, R13
    JUMP.Z  R11, _fmul_carry_ns
    OR      R12, 1
_fmul_carry_ns:
    ADD     R8, 1
    JUMP    _fmul_pack
_fmul_no_carry:
    ; Bit 46 set: shift right by 20
    LD      R10, 12
    SHIFTL  R12, R10
    LDI     R10, 20
    LD      R13, R11
    SHIFTR  R13, R10
    OR      R12, R13
    LOAD32  R13, 0x000FFFFF     ; bottom 20 bits sticky mask
    AND     R11, R13
    JUMP.Z  R11, _fmul_pack
    OR      R12, 1
_fmul_pack:
    LD      R1, R7
    LD      R2, R8
    LD      R3, R12
    RCALL   __f32_pack_scaled
    JUMP    _fmul_done
_fmul_ret_zero:
    LD      R1, R7
    JUMP    _fmul_done
_fmul_ret_inf:
    LOAD32  R11, 0x7F800000
    LD      R1, R7
    OR      R1, R11
    JUMP    _fmul_done
_fmul_ret_nan:
    LOAD32  R1, 0x7FC00000
_fmul_done:
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fdiv32(R1 = a, R2 = b) -> R1 = a / b (full IEEE 754 binary32, RNE)
; ------------------------------------------------------------------------------
__fdiv32:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10

    LD      R5, R1
    LD      R6, R2
    LOAD32  R11, 0x80000000
    LD      R7, R5
    XOR     R7, R6
    AND     R7, R11             ; result sign
    LOAD32  R11, 0x7FFFFFFF
    LD      R3, R5
    AND     R3, R11             ; |a|
    LD      R4, R6
    AND     R4, R11             ; |b|
    LOAD32  R12, 0x7F800000

    ; NaN checks
    LD      R11, R12
    SLT     R11, R3
    JUMP.NZ R11, _fdiv_ret_nan
    LD      R11, R12
    SLT     R11, R4
    JUMP.NZ R11, _fdiv_ret_nan

    ; Inf / Zero checks
    LD      R11, R3
    SEQ     R11, R12
    JUMP.Z  R11, _fdiv_a_not_inf
    LD      R11, R4
    SEQ     R11, R12
    JUMP.NZ R11, _fdiv_ret_nan       ; Inf / Inf = NaN
    JUMP    _fdiv_ret_inf       ; Inf / finite = Inf
_fdiv_a_not_inf:
    LD      R11, R4
    SEQ     R11, R12
    JUMP.NZ R11, _fdiv_ret_zero      ; finite / Inf = 0
    LD      R11, R4
    JUMP.NZ R11, _fdiv_b_not_zero
    LD      R11, R3
    JUMP.Z  R11, _fdiv_ret_nan       ; 0 / 0 = NaN
    JUMP    _fdiv_ret_inf       ; nonzero / 0 = Inf
_fdiv_b_not_zero:
    LD      R11, R3
    JUMP.Z  R11, _fdiv_ret_zero      ; 0 / nonzero = 0

    ; Unpack a -> exp R8, normalized 24-bit sig R9
    LDI     R12, 23
    LD      R8, R3
    SHIFTR  R8, R12
    LOAD32  R11, 0x007FFFFF
    LD      R9, R3
    AND     R9, R11
    LD      R11, R8
    JUMP.NZ R11, _fdiv_a_norm
    CLZ     R11, R9
    SUB     R11, 8
    SHIFTL  R9, R11
    LD      R8, 1
    SUB     R8, R11
    JUMP    _fdiv_unpack_b
_fdiv_a_norm:
    LOAD32  R11, 0x00800000
    OR      R9, R11
_fdiv_unpack_b:
    ; Unpack b -> exp R10, normalized 24-bit sig R4
    LDI     R12, 23
    LD      R10, R4
    SHIFTR  R10, R12
    LOAD32  R11, 0x007FFFFF
    AND     R4, R11
    LD      R11, R10
    JUMP.NZ R11, _fdiv_b_norm
    CLZ     R11, R4
    SUB     R11, 8
    SHIFTL  R4, R11
    LD      R10, 1
    SUB     R10, R11
    JUMP    _fdiv_do_div
_fdiv_b_norm:
    LOAD32  R11, 0x00800000
    OR      R4, R11
_fdiv_do_div:
    ; exp = expA - expB + 127
    SUB     R8, R10
    LDI     R11, 127
    ADD     R8, R11
    ; Ensure sigA >= sigB (else shift sigA left by 1, exp--)
    LD      R11, R9
    SLT     R11, R4
    JUMP.Z  R11, _fdiv_loop_init
    SHIFTL  R9, 1
    SUB     R8, 1
_fdiv_loop_init:
    ; Compute 26 quotient bits (24 sig + G + R) into R12, remainder in R9
    LD      R12, 0              ; quotient
    LDI     R10, 26             ; loop count
_fdiv_loop:
    SHIFTL  R12, 1
    LD      R11, R9
    SLT     R11, R4             ; rem < denom ?
    JUMP.NZ R11, _fdiv_skip_sub
    SUB     R9, R4
    OR      R12, 1
_fdiv_skip_sub:
    SHIFTL  R9, 1
    SUB     R10, 1
    JUMP.NZ R10, _fdiv_loop
    ; Shift quotient left 1 and set sticky bit if remainder != 0
    SHIFTL  R12, 1
    LD      R11, R9
    JUMP.Z  R11, _fdiv_pack
    OR      R12, 1
_fdiv_pack:
    LD      R1, R7
    LD      R2, R8
    LD      R3, R12
    RCALL   __f32_pack_scaled
    JUMP    _fdiv_done
_fdiv_ret_zero:
    LD      R1, R7
    JUMP    _fdiv_done
_fdiv_ret_inf:
    LOAD32  R11, 0x7F800000
    LD      R1, R7
    OR      R1, R11
    JUMP    _fdiv_done
_fdiv_ret_nan:
    LOAD32  R1, 0x7FC00000
_fdiv_done:
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fsqrt32(R1 = a) -> R1 = sqrt(a) (full IEEE 754 binary32, RNE)
; ------------------------------------------------------------------------------
__fsqrt32:
    PUSH32  R14
    PUSH32  R5
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10

    LD      R5, R1
    ; Zero (preserves sign: sqrt(-0) = -0, sqrt(+0) = +0)
    LOAD32  R11, 0x7FFFFFFF
    LD      R3, R5
    AND     R3, R11
    JUMP.Z  R3, _fsqrt_done         ; R1 already holds input zero
    ; Negative or NaN -> canonical qNaN
    LD      R11, R5
    JUMP.N  R11, _fsqrt_ret_nan
    LOAD32  R12, 0x7F800000
    LD      R11, R12
    SLT     R11, R3
    JUMP.NZ R11, _fsqrt_ret_nan
    ; +Inf -> +Inf
    LD      R11, R3
    SEQ     R11, R12
    JUMP.NZ R11, _fsqrt_done

    ; Unpack -> unbiased exp R8, normalized 24-bit sig R9
    LDI     R12, 23
    LD      R8, R3
    SHIFTR  R8, R12
    LOAD32  R11, 0x007FFFFF
    LD      R9, R3
    AND     R9, R11
    LD      R11, R8
    JUMP.NZ R11, _fsqrt_norm
    CLZ     R11, R9
    SUB     R11, 8
    SHIFTL  R9, R11
    LD      R8, 1
    SUB     R8, R11
    JUMP    _fsqrt_unbias
_fsqrt_norm:
    LOAD32  R11, 0x00800000
    OR      R9, R11
_fsqrt_unbias:
    LDI     R11, 127
    SUB     R8, R11             ; unbiased exponent
    ; If unbiased exponent is odd, shift sig left 1 and exp--
    LD      R11, R8
    AND     R11, 1
    JUMP.Z  R11, _fsqrt_even_exp
    SHIFTL  R9, 1
    SUB     R8, 1
_fsqrt_even_exp:
    ASHIFTR R8, 1
    LDI     R11, 127
    ADD     R8, R11             ; result biased exponent
    ; Digit-by-digit restoring square root:
    ; We want 26 root bits (24 sig + G + R) from R9 (24 or 25 bits at binary point 23).
    ; Form 64-bit radicand in (R9:R10) = R9 << (52 - 23) = R9 << 29
    ; Wait: R9 has bit 23 or 24 set. Shifting left 29 puts bit 52 or 53 set -> root has 27 bits!
    ; Actually compute bit-by-bit in 26 iterations using 32-bit rem (R6), root (R7), bit (R10):
    ; Start with radicand shifted so top 2 bits are in R9[25:24]:
    ;   R9 is already in [24:0] (or [23:0]); 26 iterations consume 2 bits per iteration.
    LD      R6, 0               ; remainder
    LD      R7, 0               ; root
    LDI     R10, 26             ; bits to produce (24 sig + G + R)
    ; Align bits [24:23] of sig to [31:30] (works for both even and odd exp)
    LDI     R11, 7
    SHIFTL  R9, R11
    LD      R4, 0               ; low 32 bits of radicand (all zero)
_fsqrt_loop:
    ; Bring down top 2 bits of (R9:R4) into R6
    LDI     R11, 30
    LD      R12, R9
    SHIFTR  R12, R11
    SHIFTL  R6, 2
    OR      R6, R12
    ; Shift (R9:R4) left by 2
    SHIFTL  R9, 2
    LD      R12, R4
    SHIFTR  R12, R11
    OR      R9, R12
    SHIFTL  R4, 2
    ; Trial = (root << 2) | 1
    LD      R12, R7
    SHIFTL  R12, 2
    OR      R12, 1
    SHIFTL  R7, 1
    LD      R11, R6
    SLT     R11, R12            ; rem < trial ?
    JUMP.NZ R11, _fsqrt_skip
    SUB     R6, R12
    OR      R7, 1
_fsqrt_skip:
    SUB     R10, 1
    JUMP.NZ R10, _fsqrt_loop
    ; Sticky bit if remainder != 0 or remaining radicand != 0
    SHIFTL  R7, 1
    OR      R6, R9
    OR      R6, R4
    JUMP.Z  R6, _fsqrt_pack
    OR      R7, 1
_fsqrt_pack:
    LD      R1, 0
    LD      R2, R8
    LD      R3, R7
    RCALL   __f32_pack_rne
    JUMP    _fsqrt_done
_fsqrt_ret_nan:
    LOAD32  R1, 0x7FC00000
_fsqrt_done:
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fcvt_s_w(R1 = s32) -> R1 = f32 (RNE)
; ------------------------------------------------------------------------------
__fcvt_s_w:
    JUMP.Z  R1, _fcvt_sw_zero
    PUSH32  R14
    LOAD32  R11, 0x80000000
    LD      R2, R1
    AND     R2, R11             ; sign
    LD      R11, R1
    JUMP.N  R11, _fcvt_sw_neg
    LD      R3, R1
    JUMP    _fcvt_sw_common
_fcvt_sw_neg:
    NEG     R1
    LD      R3, R1
_fcvt_sw_common:
    LD      R1, R2
    LD      R2, R3
    RCALL   _fcvt_u32_with_sign
    POP32   R14
_fcvt_sw_zero:
    RRET

; ------------------------------------------------------------------------------
; __fcvt_s_wu(R1 = u32) -> R1 = f32 (RNE)
; ------------------------------------------------------------------------------
__fcvt_s_wu:
    JUMP.Z  R1, _fcvt_swu_zero
    PUSH32  R14
    LD      R2, R1
    LD      R1, 0
    RCALL   _fcvt_u32_with_sign
    POP32   R14
_fcvt_swu_zero:
    RRET

; Internal: R1 = sign (0 or 0x80000000), R2 = nonzero u32 magnitude -> R1 = f32
_fcvt_u32_with_sign:
    PUSH32  R14
    CLZ     R11, R2             ; leading zeros (0..31)
    ; Unbiased exponent = 31 - clz; biased = 158 - clz
    LDI     R12, 158
    SUB     R12, R11            ; biased exp
    ; We want MSB at bit 26 (24 sig + 3 GRS).
    ; Currently MSB is at bit (31 - clz).
    ; If clz >= 5: shift left by (clz - 5).
    ; If clz < 5: shift right by (5 - clz) with sticky!
    LD      R13, R11
    SLT     R13, 5              ; clz < 5 ?
    JUMP.NZ R13, _fcvt_u32_rshift
    SUB     R11, 5
    SHIFTL  R2, R11
    LD      R3, R2
    LD      R2, R12
    RCALL   __f32_pack_rne
    POP32   R14
    RRET
_fcvt_u32_rshift:
    LD      R13, 5
    SUB     R13, R11            ; shift = 5 - clz (1..5)
    LDI     R4, 32
    SUB     R4, R13
    LD      R11, R2
    SHIFTL  R11, R4             ; shifted-out bits
    SHIFTR  R2, R13
    LD      R4, R11
    JUMP.Z  R4, _fcvt_u32_ns
    OR      R2, 1
_fcvt_u32_ns:
    LD      R3, R2
    LD      R2, R12
    RCALL   __f32_pack_rne
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fcvt_w_s(R1 = f32) -> R1 = signed s32 (RTZ, saturating on overflow/NaN)
; ------------------------------------------------------------------------------
__fcvt_w_s:
    PUSH32  R14
    LOAD32  R11, 0x7FFFFFFF
    LD      R3, R1
    AND     R3, R11             ; |x|
    LOAD32  R12, 0x7F800000
    LD      R11, R12
    SLT     R11, R3             ; NaN ?
    JUMP.NZ R11, _fcvt_ws_max
    ; exp = (|x| >> 23) - 127
    LDI     R12, 23
    LD      R2, R3
    SHIFTR  R2, R12
    LDI     R11, 127
    SUB     R2, R11             ; unbiased exp
    JUMP.N  R2, _fcvt_ws_zero       ; |x| < 1.0 -> 0
    ; If exp >= 31 -> saturate
    LDI     R11, 31
    LD      R12, R2
    SSLT    R12, R11            ; exp < 31 ?
    JUMP.Z  R12, _fcvt_ws_sat
    ; sig = (frac | 0x00800000)
    LOAD32  R11, 0x007FFFFF
    AND     R3, R11
    LOAD32  R11, 0x00800000
    OR      R3, R11
    LDI     R11, 23
    LD      R12, R2
    SSLT    R12, R11            ; exp < 23 ?
    JUMP.NZ R12, _fcvt_ws_rshift
    SUB     R2, R11
    SHIFTL  R3, R2
    JUMP    _fcvt_ws_sign
_fcvt_ws_rshift:
    SUB     R11, R2
    SHIFTR  R3, R11
_fcvt_ws_sign:
    LD      R11, R1
    JUMP.N  R11, _fcvt_ws_neg
    LD      R1, R3
    POP32   R14
    RRET
_fcvt_ws_neg:
    NEG     R3
    LD      R1, R3
    POP32   R14
    RRET
_fcvt_ws_sat:
    LD      R11, R1
    JUMP.N  R11, _fcvt_ws_min
_fcvt_ws_max:
    LOAD32  R1, 0x7FFFFFFF
    POP32   R14
    RRET
_fcvt_ws_min:
    LOAD32  R1, 0x80000000
    POP32   R14
    RRET
_fcvt_ws_zero:
    LD      R1, 0
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; __fcvt_wu_s(R1 = f32) -> R1 = unsigned u32 (RTZ, saturating on overflow/NaN)
; ------------------------------------------------------------------------------
__fcvt_wu_s:
    PUSH32  R14
    LOAD32  R11, 0x7FFFFFFF
    LD      R3, R1
    AND     R3, R11
    LOAD32  R12, 0x7F800000
    LD      R11, R12
    SLT     R11, R3             ; NaN -> 0xFFFFFFFF
    JUMP.NZ R11, _fcvt_wus_max
    LD      R11, R1
    JUMP.N  R11, _fcvt_wus_zero      ; negative -> 0
    LDI     R12, 23
    LD      R2, R3
    SHIFTR  R2, R12
    LDI     R11, 127
    SUB     R2, R11
    JUMP.N  R2, _fcvt_wus_zero
    LDI     R11, 32
    LD      R12, R2
    SSLT    R12, R11            ; exp < 32 ?
    JUMP.Z  R12, _fcvt_wus_max
    LOAD32  R11, 0x007FFFFF
    AND     R3, R11
    LOAD32  R11, 0x00800000
    OR      R3, R11
    LDI     R11, 23
    LD      R12, R2
    SSLT    R12, R11
    JUMP.NZ R12, _fcvt_wus_rshift
    SUB     R2, R11
    SHIFTL  R3, R2
    LD      R1, R3
    POP32   R14
    RRET
_fcvt_wus_rshift:
    SUB     R11, R2
    SHIFTR  R3, R11
    LD      R1, R3
    POP32   R14
    RRET
_fcvt_wus_max:
    LOAD32  R1, 0xFFFFFFFF
    POP32   R14
    RRET
_fcvt_wus_zero:
    LD      R1, 0
    POP32   R14
    RRET

.endif
