; Benchmark: chase a linked list (core level; road_to_ghz.md 570).
; Builds 256 nodes of [value, next] in a scrambled order (next index
; (i * 37 + 1) & 255), then walks 4096 nodes: each step loads the next
; pointer and uses it at once. R1 = the sum of the values walked.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LDI     R11, 0xA000         ; the nodes, 8 bytes each
    LD      R3, 0               ; i
    LDI     R9, 256
_build:
    LD      R4, R3
    SHIFTL  R4, 3
    ADD     R4, R11             ; node i
    LD      R6, R3
    ADD     R6, R3
    ADD     R6, R3              ; value 3 * i
    ST32    (R4++), R6
    LD      R7, R3
    LDI     R12, 37
    MULL    R7, R12
    ADD     R7, 1
    LDI     R12, 255
    AND     R7, R12
    SHIFTL  R7, 3
    ADD     R7, R11             ; node (i * 37 + 1) & 255
    ST32    (R4), R7
    ADD     R3, 1
    SUB     R9, 1
    JUMP.NZ R9, _build
    LD      R10, R11
    LDI     R2, 4096
    LD      R1, 0
_walk:
    LD32    R4, (R10++)         ; the value
    ADD     R1, R4
    LD32    R10, (R10)          ; the next node
    SUB     R2, 1
    BBRA.NZ R2, _walk
    HALT
