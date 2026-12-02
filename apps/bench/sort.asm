; Benchmark: insertion sort (core level; road_to_ghz.md 570).
; Sorts 160 pseudo-random words (a linear congruential generator) in place:
; data-dependent branches, loads and stores. R1 = 1 if the result is in
; order, R2 = the sum of the words.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LDI     R13, 0x9000         ; the array
    LD      R10, R13
    LDI     R2, 160
    LOAD32  R11, 1103515245
    LDI     R12, 12345
    LD      R3, 1
_gen:
    MULL    R3, R11
    ADD     R3, R12
    LD      R4, R3
    SHIFTR  R4, 8
    ST32    (R10++), R4
    SUB     R2, 1
    BBRA.NZ R2, _gen
    ; insertion sort
    LD      R10, R13
    ADD     R10, 4              ; p = &a[1]
    LDI     R9, 159
_outer:
    LD      R11, R10            ; q = p
    LD32    R4, (R11)           ; key
_inner:
    LD      R6, R11
    SUB     R6, R13
    FBRA.Z  R6, _place          ; q == &a[0]
    LD      R12, R11
    LD32    R7, (--R12)         ; t = q[-1]
    LD      R6, R4
    SLT     R6, R7              ; key < t
    FBRA.Z  R6, _place
    ST32    (R11), R7
    LD      R11, R12
    BBRA    _inner
_place:
    ST32    (R11), R4
    ADD     R10, 4
    SUB     R9, 1
    JUMP.NZ R9, _outer
    ; check and sum
    LD      R10, R13
    LD32    R3, (R10++)
    LD      R2, R3
    LD      R1, 1
    LDI     R9, 159
_check:
    LD32    R4, (R10++)
    ADD     R2, R4
    LD      R6, R4
    SLT     R6, R3              ; this < previous: out of order
    FBRA.Z  R6, _ok
    LD      R1, 0
_ok:
    LD      R3, R4
    SUB     R9, 1
    BBRA.NZ R9, _check
    HALT
