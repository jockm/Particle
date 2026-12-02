; Benchmark: CRC-32, bit by bit (core level; road_to_ghz.md 570).
; 512 bytes ((i * 13) & 255), the reflected polynomial 0xEDB88320: shifts
; and a branch on each bit that goes either way. R1 = the CRC.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LDI     R10, 0x9000
    LDI     R2, 512
    LD      R3, 0
_gen:
    ST8     (R10++), R3
    ADD     R3, 13
    SUB     R2, 1
    BBRA.NZ R2, _gen
    LOAD32  R12, 0xEDB88320
    LD      R1, 0
    NOT     R1                  ; crc = 0xFFFFFFFF
    LDI     R10, 0x9000
    LDI     R2, 512
_byte:
    LD8     R4, (R10++)
    XOR     R1, R4
    LD      R5, 8
_bit:
    LD      R6, R1
    AND     R6, 1
    SHIFTR  R1, 1
    FBRA.Z  R6, _skip
    XOR     R1, R12
_skip:
    SUB     R5, 1
    BBRA.NZ R5, _bit
    SUB     R2, 1
    BBRA.NZ R2, _byte
    NOT     R1
    HALT
