; Back-to-back dependences a pipelined core has to forward or wait for:
; ALU chains, load-use, pointer updates used at once, TAS, FIFO results and
; status used at once, store then load; code that patches itself a few
; instructions ahead (ParticleCpuCore has fetched up to two ahead; the GHz
; core refetches after any store into its window: ghz_core_test.dart patches
; the very next instruction); loads and stores in the instruction memory
; (ParticleGhzCore's window)
; check-memory: 0x8000 64
; check-memory: 0x7F00 16
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    ; ALU chain: every instruction uses the one before
    LD      R1, 3
    ADD     R1, R1          ; 6
    ADD     R1, R1          ; 12
    SUB     R1, 1           ; 11
    SHIFTL  R1, 2           ; 44
    LD      R2, R1
    ADD     R2, R1          ; 88
    ; load-use, and a load through a pointer updated just before
    LDI     R10, 0x8000
    ST32    (R10++), R2
    ST32    (R10++), R1
    ST32    (R10++), R10    ; the updated pointer
    LDI     R10, 0x8000
    LD32    R3, (R10++)
    ADD     R3, R3          ; load-use: 176
    LD32    R4, (R10++)
    LD32    R5, (R10)       ; through the pointer just updated
    ADD     R5, R4          ; 0x8008 + 44
    LD32    R6, (R10--)
    LD32    R7, (--R10)     ; back to 0x8000
    ADD     R7, R6
    ; store then load at once, every size
    LDI     R11, 0x8020
    LDI     R12, 0x1234
    ST16    (R11), R12
    LD16    R8, (R11)
    ST8     (R11), R8
    LD32    R9, (R11)
    ADD     R9, R8
    ; a summing loop with a load-use in it
    LDI     R10, 0x8000
    LD      R6, 3
    LD      R13, 0
_sum:
    LD32    R4, (R10++)
    ADD     R13, R4
    SUB     R6, 1
    BBRA.NZ R6, _sum
    ST32    (R11), R13
    ; TAS used at once
    LD      R4, 7
    TAS     (R11), R4       ; R4 = the sum
    ADD     R4, 1
    LD32    R12, (R11)      ; 7
    ADD     R12, R4
    ST32    (R11++), R12
    ; FIFO data and status used at once
    LD      R1, 3
    FIFO.W  R12, R1
    FIFO.R  R2, R1
    ADD     R2, 1
    FIFO.TRYW R2, R1
    ADD     R14, R14        ; status 1 -> 2
    LD      R3, R14
    FIFO.STAT R5, R1
    ADD     R5, R3
    FIFO.TRYR R6, R1
    ADD     R6, R14
    ST32    (R11++), R6
    ST32    (R11++), R5
    ; code patches itself: copy _src over _dst, then run _dst
    LDI     R10, _src
    LD16    R1, (R10)       ; a load from the instruction memory
    LDI     R10, _dst
    ST16    (R10), R1       ; a store into code four instructions ahead
    LD      R15, 0
    LD      R15, 0
    LD      R15, 0
    LD      R15, 0
_dst:
    LD      R9, 1           ; replaced by LD R9, 7
    ADD     R9, R9          ; 14
    ; data in the instruction memory: store, load back, use
    LDI     R10, 0x7F00
    ST32    (R10++), R9
    ST16    (R10++), R9
    ST8     (R10), R2
    LDI     R10, 0x7F00
    LD32    R1, (R10++)
    ADD     R1, R1
    LD16    R2, (R10++)
    ADD     R2, R1
    LD8     R3, (R10)
    ADD     R3, R2
    ; jumps through registers just loaded
    LDI     R10, 0x8020
    LDI     R12, _jt
    ST32    (R10), R12
    LD32    R12, (R10)
    JMP     R12, R13        ; R13 = link
    LD      R15, 15
_jt:
    LD      R15, 0
_halt:
    BBRA    _halt
_src:
    LD      R9, 7
