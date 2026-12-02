; Benchmark: integer matrix multiply and divide (core level; road_to_ghz.md
; 570). C = A x B for 12 x 12 matrices of words, then each element of C
; divided by 7 and its remainder summed: multiplies used soon after, the
; divider. R1 = the sum of the quotients, R2 = the sum of the remainders.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
.define N 12
_start:
    LOAD32  R15, 0x00010000
    ; A at 0x9000, B at 0x9400: a[k] = k * 3 + 1, b[k] = k * 5 + 2
    LDI     R10, 0x9000
    LDI     R11, 0x9400
    LDI     R2, 144
    LD      R3, 1
    LD      R4, 2
_gen:
    ST32    (R10++), R3
    ST32    (R11++), R4
    ADD     R3, 3
    ADD     R4, 5
    SUB     R2, 1
    BBRA.NZ R2, _gen
    ; C at 0x9800
    LDI     R13, 0x9800
    LDI     R5, 0x9000          ; row i of A
    LD      R6, N               ; i
_row:
    LDI     R7, 0x9400          ; column j of B
    LD      R8, N               ; j
_col:
    LD      R10, R5             ; A[i][k]
    LD      R11, R7             ; B[k][j]
    LD      R9, N               ; k
    LD      R1, 0
_dot:
    LD32    R3, (R10++)
    LD32    R4, (R11)
    ADD     R11, 15             ; down a column: 48 bytes
    ADD     R11, 15
    ADD     R11, 15
    ADD     R11, 3
    MULL    R3, R4
    ADD     R1, R3
    SUB     R9, 1
    BBRA.NZ R9, _dot
    ST32    (R13++), R1
    ADD     R7, 4
    SUB     R8, 1
    JUMP.NZ R8, _col
    ADD     R5, 15              ; next row of A: 48 bytes
    ADD     R5, 15
    ADD     R5, 15
    ADD     R5, 3
    SUB     R6, 1
    JUMP.NZ R6, _row
    ; divide each by 7
    LDI     R13, 0x9800
    LDI     R9, 144
    LD      R1, 0
    LD      R2, 0
_div:
    LD32    R3, (R13++)
    LD      R4, R3
    DIV     R3, 7
    MOD     R4, 7
    ADD     R1, R3
    ADD     R2, R4
    SUB     R9, 1
    BBRA.NZ R9, _div
    HALT
