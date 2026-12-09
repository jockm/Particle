; =============================================================================
; File: apps/particleman/psim/io_service_core0.asm
; Core 0 of the I/O service test (make test-particleman-psim), with
; firmware/particleman/io/io_core.asm as the I/O core:
;   1. sends a message of an unknown kind (the I/O core drops it) and a Config;
;   2. waits for the notify, and checks the Status: link up, the address it
;      configured, at least one message dropped;
;   3. waits for the notify of a datagram from the host, and sends it back
;      unchanged. Then TRAP 0.
; Each notify must be PmNotifyKindDatagram from the I/O core (core 1). Any
; mistake is TRAP 15, and then nothing is echoed: io_service_test.py fails.
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

; The address core 0 configures: 192.168.1.2
.define TestMyIp 0x0201A8C0

    RESET_SLOT _main
    TRAP_SLOT_UNEXPECTED 1
    TRAP_SLOT_BRANCH PmVectorNotify, _notify
    TRAP_SLOT_UNEXPECTED 3
    TRAP_SLOT_UNEXPECTED 4
    TRAP_SLOT_UNEXPECTED 5
    TRAP_SLOT_UNEXPECTED 6
    TRAP_SLOT_UNEXPECTED 7
    TRAP_SLOT_UNEXPECTED 8
    TRAP_SLOT_UNEXPECTED 9
    TRAP_SLOT_UNEXPECTED 10
    TRAP_SLOT_UNEXPECTED 11
    TRAP_SLOT_UNEXPECTED 12
    TRAP_SLOT_UNEXPECTED 13
    TRAP_SLOT_UNEXPECTED 14
    TRAP_SLOT_UNEXPECTED 15
    UNEXPECTED_TRAP_ROUTINE

; The notify: R10 counts them; R11 = the value, R12 = the sender
_notify:
    LDIS    R11, NI_MBOX_VALUE
    LD32    R11, (R11)
    LDIS    R12, NI_MBOX_SOURCE
    LD32    R12, (R12)
    ADD     R10, 1
    RETI

; Checks the last notify: R10 must be %count, the value a datagram's, from core 1
.macro CHECK_NOTIFY count
    LD      R7, R10
    SUB     R7, %count
    BNE     R7, R0, _bad
    LD      R7, R11
    SUB     R7, PmNotifyKindDatagram
    BNE     R7, R0, _bad
    LD      R7, R12
    SUB     R7, 1
    BNE     R7, R0, _bad
.endmacro

; Reads a word from core 0's channel (R2) and checks it is %value (in R6)
.macro EXPECT_WORD value
    FIFO.R  R1, R2
    LOAD32  R6, %value
    BNE     R1, R6, _bad
.endmacro

_main:
    LD      R10, 0
    LD      R2, PmChanCore0Io

    ; 1. A message of kind 0 (not a kind), 4 payload bytes: dropped
    LD      R1, 4
    FIFO.W  R1, R2
    FIFO.W  R0, R2
    FIFO.W  R0, R2
    FIFO.W  R0, R2

    ; A Config: myip, netmask, gateway, the MAC
    LDI     R1, PmNetConfigBytes | (PmNetKindConfig << PmNetKindShift)
    FIFO.W  R1, R2
    FIFO.W  R0, R2                      ; No remote address
    FIFO.W  R0, R2                      ; No ports
    LOAD32  R1, TestMyIp
    FIFO.W  R1, R2
    LOAD32  R1, 0x00FFFFFF              ; 255.255.255.0
    FIFO.W  R1, R2
    LOAD32  R1, 0x0101A8C0              ; 192.168.1.1
    FIFO.W  R1, R2
    LOAD32  R1, 0x00005402              ; 02:54:00:...
    FIFO.W  R1, R2
    LOAD32  R1, 0x00000100              ; ...:00:01
    FIFO.W  R1, R2
    FIFO.W  R0, R2                      ; TickMs: no ticks

    ; 2. The Status
    WAIT
    CHECK_NOTIFY 1
    EXPECT_WORD PmNetStatusBytes | (PmNetKindStatus << PmNetKindShift)
    EXPECT_WORD 0                       ; No remote address
    EXPECT_WORD 0                       ; No ports
    EXPECT_WORD 1                       ; Link up
    EXPECT_WORD TestMyIp
    FIFO.R  R1, R2                      ; Dropped: the kind-0 message, and
    BEQ     R1, R0, _bad                ; any datagram before the Config

    ; 3. A datagram, echoed
    WAIT
    CHECK_NOTIFY 2
    FIFO.R  R1, R2                      ; The header
    LD      R6, R1
    LD      R7, R1
    SHIFTR  R7, PmNetKindShift
    AND     R7, PmNetKindMask
    SUB     R7, PmNetKindDatagram
    BNE     R7, R0, _bad
    LDI     R5, PmNetBytesMask
    LD      R4, R1
    AND     R4, R5
    ADD     R4, 3
    SHIFTR  R4, 2
    ADD     R4, PmNetHeaderWords - 1    ; The words after the header
    FIFO.W  R6, R2
_echo:
    FIFO.R  R1, R2
    FIFO.W  R1, R2
    SUB     R4, 1
    BBRA.NZ R4, _echo
    TRAP    0
_bad:
    TRAP    15
