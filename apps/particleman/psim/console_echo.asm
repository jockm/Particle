; =============================================================================
; File: apps/particleman/psim/console_echo.asm
; The console input test (make test-particleman-psim): it reads bytes from
; channel 0, the host's input with --console-input, and writes each back to
; channel 0, the console, until a newline. Then TRAP 0, with the bytes read
; (the newline too) in R1.
; =============================================================================

.include "lib/vectors.inc"

    VECTOR_TABLE _main

_main:
    LD      R2, 0                       ; The console's channel
    LD      R1, 0                       ; Bytes read
    LD      R4, 10                      ; A newline
_next:
    FIFO.R  R3, R2                      ; Waits for the host
    FIFO.W  R3, R2
    ADD     R1, 1
    LD      R5, R3
    SEQ     R5, R4
    BBRA.Z  R5, _next
    TRAP    0
