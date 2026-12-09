; =============================================================================
; File: apps/particleman/psim/io_tick_core0.asm
; Core 0 of the I/O core's tick test (make test-particleman-psim, PM-637),
; with firmware/particleman/io/io_core.asm as the I/O core:
;   1. sends a Config with TickMs = TestTickMs, and reads the Status;
;   2. waits for TestTicks notifies of PmNotifyKindTick from the I/O core;
;   3. sends a Config with TickMs = 0, reads the Status, then TRAP 0 with
;      R1 = 0x600D.
; Any other notify, or one from another core, is TRAP 15. psim's cycle count
; at the end is about TestTicks * TestTickMs ms at the I/O core's clock: the
; test checks it, which checks IdleCycles in io_core.asm.
; =============================================================================

.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

.define TestTickMs 2
.define TestTicks  3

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

; The notify: R10 counts the ticks, R9 the datagram notifies (the Status's);
; anything else is a failure
_notify:
    LDIS    R11, NI_MBOX_VALUE
    LD32    R11, (R11)
    LDIS    R12, NI_MBOX_SOURCE
    LD32    R12, (R12)
    SUB     R12, 1
    BNE     R12, R0, _bad
    LD      R12, R11
    SUB     R12, PmNotifyKindTick
    BNE     R12, R0, _notDatagram
    ADD     R10, 1
    RETI
_notDatagram:
    SUB     R11, PmNotifyKindDatagram
    BNE     R11, R0, _bad
    ADD     R9, 1
    RETI

; A Config with TickMs = %ms; then its Status, read and dropped
.macro CONFIG ms, again, status
    LDI     R1, PmNetConfigBytes | (PmNetKindConfig << PmNetKindShift)
    FIFO.W  R1, R2
    FIFO.W  R0, R2                      ; No remote address
    FIFO.W  R0, R2                      ; No ports
    LD      R3, PmNetConfigTickMsOffset / 4
%again:
    FIFO.W  R0, R2                      ; The addresses and the MAC: 0
    SUB     R3, 1
    BBRA.NZ R3, %again
    LDI     R1, %ms
    FIFO.W  R1, R2                      ; TickMs
    LD      R3, PmNetHeaderWords + PmNetStatusBytes / 4
%status:
    FIFO.R  R1, R2
    SUB     R3, 1
    BBRA.NZ R3, %status
.endmacro

_main:
    LD      R9, 0
    LD      R10, 0
    LD      R2, PmChanCore0Io
    CONFIG  TestTickMs, _c1, _s1
_wait:
    WAIT
    LD      R1, R10
    SUB     R1, TestTicks
    BNE     R1, R0, _wait
    CONFIG  0, _c2, _s2
    LOAD32  R1, 0x600D
    TRAP    0
_bad:
    TRAP    15
