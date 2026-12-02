; Benchmark: a bytecode interpreter (core level; road_to_ghz.md 570).
; A small accumulator machine dispatched with JTBL (8-byte entries, each
; op's handler inline or a branch to it), as an emulator's or a VM's inner
; loop is. Its program runs a few counted loops; the machine runs it 3
; times. R1 = the accumulator.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
.define OP_SETC 0   ; cnt = imm
.define OP_LDA  1   ; acc = imm
.define OP_ADDC 2   ; acc += cnt
.define OP_XORA 3   ; acc ^= imm
.define OP_DECC 4   ; cnt -= 1
.define OP_JNZC 5   ; if cnt != 0: pc -= imm
.define OP_SHLA 6   ; acc rotated left 1, plus 1
.define OP_END  7
_start:
    LOAD32  R15, 0x00010000
    LD      R5, 3
    LD      R1, 0
_run:
    LDI     R10, _code          ; the bytecode pc
_next:
    LD8     R9, (R10++)         ; op
    JTBL    R9, 8
    ; 0 SETC
    LD8     R2, (R10++)
    BBRA    _next
    NOP
    NOP
    ; 1 LDA
    LD8     R1, (R10++)
    BBRA    _next
    NOP
    NOP
    ; 2 ADDC
    ADD     R1, R2
    BBRA    _next
    NOP
    NOP
    ; 3 XORA
    LD8     R4, (R10++)
    XOR     R1, R4
    BBRA    _next
    NOP
    ; 4 DECC
    SUB     R2, 1
    BBRA    _next
    NOP
    NOP
    ; 5 JNZC
    LD8     R4, (R10++)
    FBRA.Z  R2, _jz
    SUB     R10, R4
    BBRA    _next
    ; 6 SHLA
    ROTL    R1, 1
    ADD     R1, 1
    BBRA    _next
    NOP
    ; 7 END
    SUB     R5, 1
    JUMP.NZ R5, _run
    HALT
    NOP
_jz:
    BBRA    _next

_code:
    .byte OP_LDA, 0
    .byte OP_SETC, 250
    .byte OP_ADDC, OP_XORA, 0x5A, OP_DECC, OP_JNZC, 6
    .byte OP_SETC, 120
    .byte OP_SHLA, OP_ADDC, OP_DECC, OP_JNZC, 5
    .byte OP_END
.align 2
