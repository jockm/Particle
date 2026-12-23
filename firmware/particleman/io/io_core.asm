; =============================================================================
; File: firmware/particleman/io/io_core.asm
; Project: Particle RISC Architecture, ParticleMan
; Description: The I/O core's datagram service (Documentation/ParticleMan/
;              network.md, 11.1; contracts.md, The I/O core). It passes
;              messages between the network device (PmChanIoDevice: the MAC;
;              in psim the cluster file's udp_device) and core 0
;              (PmChanIoCore0):
;              * a datagram from the device goes to core 0, after an MBOX on
;                PmVectorNotify with PmNotifyKindDatagram: the notify comes
;                first, so core 0 is reading while the words come (a
;                datagram is longer than a channel holds, and core 0 may be
;                asleep in WAIT);
;              * a datagram from core 0 goes to the device;
;              * a Config from core 0 sets the board's addresses, and the I/O
;                core answers with a Status, notified the same way;
;              * every TickMs (the Config's; 0 for none) it notifies core 0
;                with PmNotifyKindTick (PM-637), until the per-core timer.
;                The I/O core has no timer either: it counts the cycles of
;                its idle polls (IdleCycles each), so a tick is late by the
;                time it spends passing messages.
;              Anything else is dropped and counted, and so is a datagram
;              from the device before the first Config (the board has no
;              address yet). It runs for ever, polling both channels.
;              It is built for the lean I/O core (boot_and_memory.md 5.3):
;              assembled with --no-long-branches, no shadow bank, no
;              multiplier or divider, no WAIT, no stack and no DRAM.
; Registers: R8 the device's channel, R9 core 0's, R10 a message's words
; after its header, R11 the cycles left to the next tick, R12 the cycles
; between ticks (0: no ticks); R1-R7, R13 and R14 scratch. RCALL keeps the return
; address in R14 (no stack is used). Writes to core 0 wait while its channel is
; full (TO_CORE0); the device takes every write.
; =============================================================================

; The I/O core has no shadow bank (boot_and_memory.md 5.3)
.define NO_SHADOW_BANK
.include "lib/vectors.inc"
.include "lib/particleman/abi/abi.inc"

    VECTOR_TABLE _main

; The cycles of one idle turn of the poll loop, both channels empty
; (measured in psim: make test-particleman-psim's tick test)
.define IdleCycles 10

_main:
    LD      R8, PmChanIoDevice
    LD      R9, PmChanIoCore0
    LD      R11, 0
    LD      R12, 0

_poll:
    FIFO.STAT R1, R8
    AND     R1, 1                       ; Empty?
    FBRA.Z  R1, _fromDevice
    FIFO.STAT R1, R9
    AND     R1, 1
    FBRA.NZ R1, _pollAgain
    JUMP    _fromCore0
_pollAgain:
    FBRA.Z  R12, _pollIdle              ; No ticks
    SUB     R11, IdleCycles
    FBRA.N  R11, _tickDue
_pollIdle:
    BBRA    _poll
_tickDue:
    ADD     R11, R12                    ; The next one, counted from this one
    LD      R1, PmNotifyKindTick
    RCALL   _notifyKind
    JUMP    _poll

; R1 = a header just read; R10 = the words after it (address, ports, payload)
.macro WORDS_AFTER
    LDI     R2, PmNetBytesMask
    LD      R10, R1
    AND     R10, R2
    ADD     R10, 3
    SHIFTR  R10, 2
    ADD     R10, PmNetHeaderWords - 1
.endmacro

; Writes a word to core 0, waiting while its channel is full: a FIFO.W to a
; full channel is dropped (particle_spec.md, FIFO.W). Changes R14.
.macro TO_CORE0 reg, again
%again:
    FIFO.TRYW %reg, R9
    BBRA.Z  R14, %again
.endmacro

; R1 = the kind of the header in R1
.macro KIND_OF
    SHIFTR  R1, PmNetKindShift
    AND     R1, PmNetKindMask
.endmacro

; ---------------- From the device ----------------
_fromDevice:
    FIFO.R  R1, R8
    LD      R7, R1                      ; The header, kept
    WORDS_AFTER
    KIND_OF
    LD      R2, PmNetKindDatagram
    SEQ     R2, R1
    FBRA.NZ R2, _isDatagram
    JUMP    _dropFromDevice
_isDatagram:
    LDI     R13, _configured
    LD32    R2, (R13)                   ; 0 until a Config
    FBRA.NZ R2, _isConfigured
    JUMP    _dropFromDevice
_isConfigured:
    RCALL   _notify                     ; First: core 0 reads as they come
    TO_CORE0 R7, _w1
    ; The words, 4 at a time (kernel.md 6.6, rule 1): the first pass enters
    ; part way, 4 - (words % 4) copies in (0 for none), 6 bytes each
    LD      R2, 0
    SUB     R2, R10
    AND     R2, 3
    LD      R13, R2
    SHIFTL  R2, 1
    SHIFTL  R13, 2
    ADD     R2, R13
    LDI     R13, _toCore0
    ADD     R2, R13
    ADD     R10, 3                      ; Passes (there is at least one word)
    SHIFTR  R10, 2
    JMP     R2, R0
_toCore0:
    FIFO.R  R1, R8
    TO_CORE0 R1, _w2
    FIFO.R  R1, R8
    TO_CORE0 R1, _w2b
    FIFO.R  R1, R8
    TO_CORE0 R1, _w2c
    FIFO.R  R1, R8
    TO_CORE0 R1, _w2d
    SUB     R10, 1
    BBRA.NZ R10, _toCore0
    JUMP    _poll
_dropFromDevice:
    FIFO.R  R1, R8
    SUB     R10, 1
    BBRA.NZ R10, _dropFromDevice
    RCALL   _countDropped
    JUMP    _poll

; ---------------- From core 0 ----------------
_fromCore0:
    FIFO.R  R1, R9
    LD      R7, R1
    WORDS_AFTER
    KIND_OF
    LD      R2, PmNetKindDatagram
    SEQ     R2, R1
    FBRA.NZ R2, _datagramOut
    LD      R2, PmNetKindConfig
    SEQ     R2, R1
    FBRA.Z  R2, _dropFromCore0
    JUMP    _config
_dropFromCore0:
    FIFO.R  R1, R9
    SUB     R10, 1
    BBRA.NZ R10, _dropFromCore0
    RCALL   _countDropped
    JUMP    _poll

_datagramOut:
    FIFO.W  R7, R8
    LD      R2, 0                       ; 4 at a time, as _toCore0: 4 bytes a copy
    SUB     R2, R10
    AND     R2, 3
    SHIFTL  R2, 2
    LDI     R13, _toDevice
    ADD     R2, R13
    ADD     R10, 3
    SHIFTR  R10, 2
    JMP     R2, R0
_toDevice:
    FIFO.R  R1, R9
    FIFO.W  R1, R8
    FIFO.R  R1, R9
    FIFO.W  R1, R8
    FIFO.R  R1, R9
    FIFO.W  R1, R8
    FIFO.R  R1, R9
    FIFO.W  R1, R8
    SUB     R10, 1
    BBRA.NZ R10, _toDevice
    JUMP    _poll

; A Config: the address and ports words are skipped; the payload's first
; PmNetConfigBytes go into _config, any more are skipped, and a field it
; doesn't reach is 0. Then the ticks, and a Status.
_config:
    FIFO.R  R1, R9                      ; The address: not used
    FIFO.R  R1, R9                      ; The ports: not used
    SUB     R10, 2
    LDI     R13, _config_words
    LD      R6, PmNetConfigBytes / 4
_configClear:
    ST32    (R13), R0
    ADD     R13, 4
    SUB     R6, 1
    BBRA.NZ R6, _configClear
    LDI     R13, _config_words
    LD      R6, PmNetConfigBytes / 4
_configWord:
    FBRA.Z  R10, _ticks
    FIFO.R  R1, R9
    SUB     R10, 1
    BBRA.Z  R6, _configWord             ; Past the layout: skipped
    ST32    (R13), R1
    ADD     R13, 4
    SUB     R6, 1
    BBRA    _configWord

; The cycles between ticks: TickMs times the clock in kHz (the cycles in a
; ms), by adding, as the I/O core has no multiplier. The first tick comes a
; whole period after the Config.
_ticks:
    LDI     R13, _config_words + PmNetConfigTickMsOffset
    LD32    R6, (R13)
    CPUINFO R2, CPUINFO_CLOCK_KHZ
    LD      R12, 0
    FBRA.Z  R6, _ticksSet
_ticksAdd:
    ADD     R12, R2
    SUB     R6, 1
    BBRA.NZ R6, _ticksAdd
_ticksSet:
    LD      R11, R12

; A Status to core 0 (after the Config is marked as given): link up (psim's device is always up), the address in use,
; and the datagrams dropped since the last Status
_status:
    LDI     R13, _configured
    LD      R1, 1
    ST32    (R13), R1
    RCALL   _notify                     ; First, as for a datagram
    LDI     R1, PmNetStatusBytes | (PmNetKindStatus << PmNetKindShift)
    TO_CORE0 R1, _w3
    LD      R1, 0
    ; No remote address
    TO_CORE0 R1, _w4
    ; No ports
    TO_CORE0 R1, _w5
    LD      R1, 1
    ; Link up
    TO_CORE0 R1, _w6
    ; The address in use: myip, or without it the host's own, 127.0.0.1, as
    ; psim's device is a socket there (io_net.asm asks for one by DHCP)
    LDI     R13, _config_words
    LD32    R1, (R13)
    FBRA.NZ R1, _statusIp
    LOAD32  R1, 0x0100007F
_statusIp:
    TO_CORE0 R1, _w7
    LDI     R13, _dropped
    LD32    R1, (R13)
    ; Dropped
    TO_CORE0 R1, _w8
    LD      R1, 0
    ST32    (R13), R1
    JUMP    _poll

; Core 0: a message is coming on its channel (_notify), or the kind in R1
; (_notifyKind). MBOX names core 0 and the vector itself, so the cluster's
; default MBOX target doesn't matter.
_notify:
    LD      R1, PmNotifyKindDatagram
_notifyKind:
    LDI     R2, PmVectorNotify << 8     ; Core 0 in bits 7:0
    MBOX    R1, R2
    RRET

_countDropped:
    LDI     R13, _dropped
    LD32    R1, (R13)
    ADD     R1, 1
    ST32    (R13), R1
    RRET

    .align  4
; The board's addresses, as the last Config gave them (the PmNetConfig layout)
_config_words:
    .word   0, 0, 0, 0, 0, 0
; Datagrams dropped since the last Status
_dropped:
    .word   0
; 1 once core 0 has sent a Config (myip may be 0, as in psim)
_configured:
    .word   0
