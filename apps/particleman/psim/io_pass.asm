; =============================================================================
; File: apps/particleman/psim/io_pass.asm
; The I/O core of the echo test (make test-particleman-psim): it passes one
; message from the UDP device to core 0, then core 0's reply back to the
; device, and stops. Each message is a header word (its payload's bytes in bits
; 11:0), the remote address, the ports, then the payload in words (the PmNet
; group of particleman_abi.json).
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

; The channel of the UDP device (echo.json)
.define IoUdpChannel 2

    VECTOR_TABLE _main

_main:
    LOAD32  R15, 0x00010000             ; The stack
    LD      R2, IoUdpChannel            ; A datagram from the host...
    LD      R3, PmChanIoCore0           ; ...to core 0
    RCALL   _pass
    LD      R2, PmChanIoCore0           ; Core 0's reply...
    LD      R3, IoUdpChannel            ; ...to the host
    RCALL   _pass
    TRAP    0

; Copies one message from channel R2 to channel R3. Uses R1, R4, R5.
_pass:
    FIFO.R  R1, R2                      ; The header
    FIFO.W  R1, R3
    LDI     R5, PmNetBytesMask
    LD      R4, R1
    AND     R4, R5                      ; The payload's bytes
    ADD     R4, 3
    SHIFTR  R4, 2                       ; Its words
    ADD     R4, PmNetHeaderWords - 1    ; And the address and the ports
_pass_word:
    FIFO.R  R1, R2
    FIFO.W  R1, R3
    SUB     R4, 1
    BBRA.NZ R4, _pass_word
    RRET
