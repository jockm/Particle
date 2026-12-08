; =============================================================================
; File: apps/particleman/psim/worker_boot.asm
; A worker of the reset test (make test-particleman-psim): it counts its boots
; in a word of its own memory, sends (its core id << 8) | count to core 0, and
; halts. Reset through NI_RESET, it boots from its image again: the count is
; 1 again, since its memory was loaded again.
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

    VECTOR_TABLE _main

_main:
    LOAD32  R13, _boots
    LD32    R1, (R13)
    ADD     R1, 1
    ST32    (R13), R1                   ; Boots, in this memory
    CPUINFO R2, CPUINFO_CORE_ID
    SHIFTL  R2, 8
    OR      R2, R1
    LD      R3, PmChanWorkerOs
    FIFO.W  R2, R3                      ; To core 0
    HALT                                ; Until core 0 resets it

    .align  4
_boots:
    .word   0
