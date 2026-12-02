; Benchmark: sum an array (core level; road_to_ghz.md 570).
; Fills 512 words, then sums them 8 times: a tight loop of a load used at
; once and a counted backward branch. R1 = the sum of the last pass.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LDI     R10, 0x9000
    LDI     R2, 512
    LD      R3, 3
_fill:
    ST32    (R10++), R3
    ADD     R3, 7
    SUB     R2, 1
    BBRA.NZ R2, _fill
    LD      R5, 8
_pass:
    LDI     R10, 0x9000
    LDI     R2, 512
    LD      R1, 0
_sum:
    LD32    R4, (R10++)
    ADD     R1, R4
    SUB     R2, 1
    BBRA.NZ R2, _sum
    SUB     R5, 1
    BBRA.NZ R5, _pass
    HALT
