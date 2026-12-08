; =============================================================================
; File: apps/particleman/psim/echo_core0.asm
; Core 0 of the echo test (make test-particleman-psim): it reads one datagram
; from the I/O core and sends it back where it came from, unchanged: the same
; remote address and ports, the same payload.
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

    VECTOR_TABLE _main

_main:
    LD      R2, PmChanCore0Io
    FIFO.R  R1, R2                      ; The header
    LD      R6, R1
    LDI     R5, PmNetKindMask << PmNetKindShift
    LDI     R4, PmNetKindDatagram
    SHIFTL  R4, PmNetKindShift
    LD      R7, R1
    AND     R7, R5                      ; Its kind
    SEQ     R7, R4
    FBRA.Z  R7, _bad                    ; Only a datagram is echoed
    LDI     R5, PmNetBytesMask
    LD      R4, R1
    AND     R4, R5                      ; The payload's bytes
    ADD     R4, 3
    SHIFTR  R4, 2
    ADD     R4, PmNetHeaderWords - 1    ; The words after the header
    FIFO.W  R6, R2                      ; The same header back
_echo:
    FIFO.R  R1, R2
    FIFO.W  R1, R2
    SUB     R4, 1
    BBRA.NZ R4, _echo
    TRAP    0
_bad:
    TRAP    15
