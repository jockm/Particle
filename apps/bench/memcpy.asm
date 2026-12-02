; Benchmark: memset and memcpy (core level; road_to_ghz.md 570).
; Four times: set 2 KiB, copy it as words through the pointer modes, copy
; it as bytes, and sum the copy. R1 = the last sum.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LD      R5, 4
_round:
    ; memset 0x9000..0x97FF to a pattern that changes each round
    LDI     R10, 0x9000
    LDI     R2, 512
    LD      R3, R5
    LDI     R12, 0x0101
    MULL    R3, R12
_set:
    ST32    (R10++), R3
    ADD     R3, R5
    SUB     R2, 1
    BBRA.NZ R2, _set
    ; word copy to 0xA000
    LDI     R10, 0x9000
    LDI     R11, 0xA000
    LDI     R2, 512
_wcopy:
    LD32    R4, (R10++)
    ST32    (R11++), R4
    SUB     R2, 1
    BBRA.NZ R2, _wcopy
    ; byte copy to 0xB000
    LDI     R10, 0xA000
    LDI     R11, 0xB000
    LDI     R2, 2048
_bcopy:
    LD8     R4, (R10++)
    ST8     (R11++), R4
    SUB     R2, 1
    BBRA.NZ R2, _bcopy
    ; sum the copy
    LDI     R10, 0xB000
    LDI     R2, 512
    LD      R1, 0
_sum:
    LD32    R4, (R10++)
    ADD     R1, R4
    SUB     R2, 1
    BBRA.NZ R2, _sum
    SUB     R5, 1
    JUMP.NZ R5, _round
    HALT
