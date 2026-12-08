; =============================================================================
; File: apps/particleman/psim/reset_core0.asm
; Core 0 of the reset test (make test-particleman-psim): the three workers
; (cores 2, 3 and 4) each report their first boot; then core 0 resets core 3
; through NI_RESET (PM-624), and core 3 must report a first boot again, its
; memory loaded again from its image.
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

    VECTOR_TABLE _main

_main:
    LD      R5, PmChanCore0Workers
    LD      R1, 0
    LD      R4, 3
_first:
    FIFO.R  R2, R5                      ; (core << 8) | boots, in any order
    ADD     R1, R2
    SUB     R4, 1
    BBRA.NZ R4, _first
    LDI     R3, ((2 + 3 + 4) << 8) + 3  ; Each core once, each its first boot
    SEQ     R3, R1
    FBRA.Z  R3, _bad
    LD      R2, 1
    SHIFTL  R2, 3                       ; Core 3's bit
    LDIS    R13, NI_RESET
    ST32    (R13), R2
    FIFO.R  R2, R5                      ; Core 3 again
    LDI     R3, (3 << 8) + 1            ; Its first boot again
    SEQ     R3, R2
    FBRA.Z  R3, _bad
    TRAP    0
_bad:
    TRAP    15
