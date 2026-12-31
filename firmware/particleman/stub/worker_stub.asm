; ==============================================================================
; File: firmware/particleman/stub/worker_stub.asm
; The ParticleMan worker stub: the small resident program on every worker core
; that loads and runs programs (Documentation/ParticleMan/kernel.md, 6.4;
; contracts.md, "Talking to core 0").
;
; At reset:
;   * a program already in memory at PmWorkerProgramBase (psim's --load) is run
;     standalone, as in phase 2: its exit is printed on channel 0, then HALT.
;       build/tools/psim --no-exit-on-reset \
;           --load build/particleman/prog_return.prg@0x1000 \
;           build/particleman/worker_stub.bin
;     Built with -D PmStubNoStandalone, for the boards, it never looks:
;     DDR2 (and block RAM, across the button) keeps the last program there.
;     The boards copy this image from a ROM of 512 words, the 64 before
;     0x100 included: keep it to 1,792 bytes, or the ROM doubles.
;   * otherwise the stub waits for core 0 (phase 6): a Load notify, then the
;     image from PmChanWorkerOs. A program core 0 loaded reports its exit to
;     core 0 (PmCallExit), and its OS calls (TRAP 1) go to core 0: Request,
;     Grant, the request message, Reply, the reply message.
;
; Core 0 notifies first and then sends, so the stub is reading while a long
; message comes in: a FIFO.W to a full channel is dropped (particle_spec.md).
; The stub writes to core 0 with FIFO.TRYW for the same reason (PmStubPut).
;
; A program ends in one of three ways, and the exit status is:
;   main returns, or TRAP 0 with the startup marker set   R1
;   a trap the program has no handler for (vector n)       PmExitTrapBase | n
; ==============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

; Writes the byte `ch` to channel 0, the console.
.macro PmStubPutChar ch
    LD      R14, %ch
    FIFO.W  R14, R0
.endmacro

; Vector n with no handler: the program ends with PmExitTrapBase | n.
.macro PmStubTrapSlot n
.org PmVectorTableBase + (%n) * PmVectorStride
    LD      R13, %n
    FBRA    PmStubTrapExit
.endmacro

; Vector n of those free for programs (PmVectorFirstFree to PmVectorLastFree):
; a TRAP n, or an MBOX from another core. PmStubDispatch looks for the
; program's handler. R14 and R13 go on the stack: an MBOX may change nothing.
.macro PmStubFreeSlot n
.org PmVectorTableBase + (%n) * PmVectorStride
    PUSH32  R14
    PUSH32  R13
    LD      R13, %n
    FBRA    PmStubDispatch
.endmacro

; Writes `reg` to core 0's channel (R11), waiting while it is full. Changes R14.
.macro PmStubPut reg, again
%again:
    FIFO.TRYW %reg, R11
    BBRA.Z  R14, %again
.endmacro

; ------------------------------------------------------------------------------
; The vector table. The stub owns every vector. A slot changes no register
; before it branches, so a TRAP's R1-R4 reach the stub unchanged and R14 holds
; its return address (the free slots keep R13 and R14 on the stack).
; ------------------------------------------------------------------------------
.org PmVectorTableBase
    FBRA    PmStubReset                 ; 0: reset, or a program's exit (TRAP 0)
.org PmVectorTableBase + PmVectorOsCall * PmVectorStride
    FBRA    PmStubOsCall                ; 1: an OS call (TRAP 1)
.org PmVectorTableBase + PmVectorNotify * PmVectorStride
    FBRA    PmStubNotify                ; 2: an MBOX from core 0
.org PmVectorTableBase + PmVectorStop * PmVectorStride
    FBRA    PmStubStop                  ; 3: an MBOX from core 0: stop (kill)
    PmStubTrapSlot 4
    PmStubFreeSlot 5
    PmStubFreeSlot 6
    PmStubFreeSlot 7
    PmStubFreeSlot 8
    PmStubFreeSlot 9
    PmStubFreeSlot 10
    PmStubFreeSlot 11
    PmStubFreeSlot 12
    PmStubFreeSlot 13
    PmStubTrapSlot 14                   ; misaligned access
    PmStubTrapSlot 15                   ; undefined opcode (psim ends a TRAP 15 itself)

; ------------------------------------------------------------------------------
; The stub's code. The short-branch targets of the vector slots come first, so
; FBRA reaches them.
; ------------------------------------------------------------------------------
.org PmWorkerStubBase

PmStubOsCall:
    BRA     PmStubOsCallBody

PmStubDispatch:
    BRA     PmStubDispatchBody

; A trap with no handler: R13 is its vector. The debugger's part goes here too
; (firmware/particleman/kernel/debugger_part.inc), so its place is fixed.
.org PmStubTrapExitAt
PmStubTrapExit:
    LDI     R12, _exitPc                ; The fault's PC (after a TRAP n: the
    ST32    (R12), R14                  ; instruction after it), for the report
    LDI     R1, PmExitTrapBase
    OR      R1, R13
    BRA     PmStubProgramExited

; Vector 3: an MBOX from core 0 asking the program to stop (kill, PM-643).
; StopRequested is set. A program that checks for stops itself (StopWanted)
; carries on where it was, and sees it at its next safe point; one that
; doesn't is stopped now, if it is running its own code. In an OS call, or
; with no program, the stop waits: the end of the call (PmStubStopIfAsked)
; or the next load deals with it.
; Not in the shadow registers: a trap handler of the program may be using them.
PmStubStop:
    PUSH32  R1
    PUSH32  R2
    PUSH32  R3
    LDI     R2, PmStubZeroPageBase + PmStubZpStopRequestedOffset
    LD      R1, 1
    ST32    (R2), R1
    LDI     R2, PmStubZeroPageBase + PmStubZpStateOffset
    LD32    R1, (R2)
    LD      R3, PmStubStateRunning
    SEQ     R1, R3
    FBRA.Z  R1, PmStubStopLater
    LDI     R2, PmStubZeroPageBase + PmStubZpStopWantedOffset
    LD32    R1, (R2)
    FBRA.NZ R1, PmStubStopLater
    EI                                  ; The exit's report needs MBOX traps
    LDI     R1, PmExitStopped
    BRA     PmStubProgramExited
PmStubStopLater:
    POP32   R3
    POP32   R2
    POP32   R1
    RETI

; Vector 2: an MBOX from core 0. Its notify word goes into the zero page, where
; the stub waits for it (PmStubWaitNotify). The registers it uses are kept on
; the stack: the call may be a trap handler's, which has the program's
; registers in the shadow bank.
PmStubNotify:
    PUSH32  R1
    PUSH32  R2
    LDIS    R1, NI_MBOX_VALUE
    LD32    R1, (R1)
    LDI     R2, PmStubZeroPageBase + PmStubZpNotifyOffset
    ST32    (R2), R1
    POP32   R2
    POP32   R1
    RETI

; A vector free for programs: R13 = n, and the interrupted code's R13 and R14
; on the stack. When the program has a handler for it (HandlerTable: 16
; words, by vector), it runs with every register as it was, but for R14, which
; is still on the stack: the compiler's entry code takes it from there.
; Without one, a TRAP n ends the program, and an MBOX is dropped, as is one
; that comes when no program runs. The two come to the same vector: after a
; TRAP, R14 is just past it.
PmStubDispatchBody:
    LDI     R14, PmStubZeroPageBase + PmStubZpHandlerTableOffset
    LD32    R14, (R14)
    FBRA.Z  R14, PmStubNoHandler
    SHIFTL  R13, 2
    ADD     R14, R13
    SHIFTR  R13, 2
    LD32    R14, (R14)
    FBRA.Z  R14, PmStubNoHandler
    POP32   R13
    JMP     R14, R0
PmStubNoHandler:
    PUSH32  R12
    LD      R14, R15
    ADD     R14, 8
    LD32    R14, (R14)                  ; The interrupted code's R14
    LD      R12, R14                    ; A return address? Even, and in memory
    AND     R12, 1
    BRA.NZ  R12, PmStubDropMbox
    CPUINFO R12, CPUINFO_TCM_BYTES
    SLT     R12, R14
    BRA.NZ  R12, PmStubDropMbox
    SUB     R14, 2
    LD16    R14, (R14)
    LD      R12, R14                    ; TRAP n is 0xA300 | n
    LDI     R14, 0xA300
    OR      R14, R13
    SEQ     R12, R14
    BRA.Z   R12, PmStubDropMbox
    POP32   R12
    ADD     R15, 4
    POP32   R14
    BRA     PmStubTrapExit
PmStubDropMbox:
    POP32   R12
    POP32   R13
    POP32   R14
    RETI

; Vector 0. With the startup marker set it is the program's exit, its status in
; R1; otherwise it is a reset. MBOX traps are off until the stub waits for
; core 0 or runs a program: there may be no stack yet.
PmStubReset:
    DI
    LDI     R13, PmStubZeroPageBase + PmStubZpStartupMarkerOffset
    LD32    R12, (R13)
    LOAD32  R11, PmStartupMarker
    SEQ     R12, R11
    BRA.NZ  R12, PmStubProgramExited

; A reset: clear the stub's words before HeapStart, and the two after it, then
; run the program in memory, or wait for core 0. HeapStart is the loader's
; (PM-620): standalone, whatever was loaded there (a test preloads it), and 0
; after a power-on.
PmStubColdStart:
    LDI     R13, PmStubZeroPageBase
    LD      R12, PmStubZpHeapStartOffset / 4
PmStubClearZeroPage:
    ST32    (R13++), R0
    SUB     R12, 1
    BRA.NZ  R12, PmStubClearZeroPage
    LDI     R13, PmStubZeroPageBase + PmStubZpFromCore0Offset
    ST32    (R13++), R0
    ST32    (R13++), R0                 ; Notify
    ST32    (R13++), R0                 ; StopWanted
    ST32    (R13), R0                   ; StopRequested

.ifdef PmStubNoStandalone
    BRA     PmStubIdle                  ; An image there is an old one
.else
    ; A program image at PmWorkerProgramBase? Standalone, then
    LDI     R10, PmWorkerProgramBase
    LD32    R12, (R10)
    LOAD32  R11, PmImageMagic
    SEQ     R12, R11
    BRA.Z   R12, PmStubIdle

    ; The program's stack: the top of this core's memory
    CPUINFO R15, CPUINFO_TCM_BYTES
    EI

    ; Running: the state, then the startup marker (decision B)
    RCALL   PmStubMarkRunning

    ; Call its entry: the image's start + the header's Entry field. Its startup
    ; code ends with TRAP 0, which comes back through vector 0; if it returned
    ; instead, R1 is the status all the same.
    LDI     R13, PmWorkerProgramBase + PmImageEntryOffset
    LD32    R12, (R13)
    ADD     R12, R10
    JMP     R12, R14
    BRA     PmStubProgramExited
.endif

; The state Running, then the startup marker. Needs a stack. Changes R12,
; R13.
PmStubMarkRunning:
    PUSH32  R14                         ; LOAD32 changes it
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateRunning
    ST32    (R13), R12
    LDI     R13, PmStubZeroPageBase + PmStubZpStartupMarkerOffset
    LOAD32  R12, PmStartupMarker
    ST32    (R13), R12
    POP32   R14
    RRET

; ------------------------------------------------------------------------------
; Waiting for core 0
; ------------------------------------------------------------------------------

; Idle: wait for a Load notify (others are dropped), then load.
PmStubIdle:
    LDI     R15, PmWorkerProgramBase    ; The stub's stack, below the program
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateIdle
    ST32    (R13), R12
PmStubIdleWait:
    LD      R13, PmNotifyKindLoad
    RCALL   PmStubWaitNotify
    BRA     PmStubLoad

; Waits for a notify word of kind R13 from core 0 (others are dropped); R12 =
; it. MBOX traps are masked while the word is checked, so one that comes just
; then isn't lost: the WAIT ends at once, and EI takes it. Changes R11-R13.
PmStubWaitNotify:
    DI
    LDI     R11, PmStubZeroPageBase + PmStubZpNotifyOffset
    LD32    R12, (R11)
    FBRA.NZ R12, PmStubWaitGot
    WAIT
    EI
    BBRA    PmStubWaitNotify
PmStubWaitGot:
    ST32    (R11), R0                   ; Taken
    EI
    LD      R11, R12                    ; The kind: the low 8 bits
    SHIFTL  R11, 12
    SHIFTL  R11, 12
    SHIFTR  R11, 12
    SHIFTR  R11, 12
    SEQ     R11, R13
    BRA.Z   R11, PmStubWaitNotify       ; Another kind: dropped
    RRET

; MBOX core 0 on vector 2 with the notify word in R12. Changes R13.
PmStubNotifyCore0:
    LDI     R13, PmVectorNotify << 8    ; Core 0 in bits 7:0
    MBOX    R12, R13
    RRET

; R12 = the header word of a message to core 0 for call R1 and sequence R13.
; Changes R12, R13.
PmStubHeader:
    CPUINFO R12, CPUINFO_CORE_ID
    SHIFTL  R12, 8
    SHIFTL  R12, 8                      ; Core << 16
    OR      R12, R1                     ; | Call
    SHIFTL  R13, 12
    SHIFTL  R13, 12                     ; Seq << 24
    OR      R12, R13
    RRET

; ------------------------------------------------------------------------------
; Loading (contracts.md, "Loading a program"): the message(s) of PmCallLoad,
; the first starting with the PmLoad header, then the image's words straight
; into place; then the BSS zeroed, and the entry called. With PmLoadMore in
; its Flags (phase 9, step 1), another PmLoad follows on the channel, with no
; notify between: a library, or a word to patch (an import's slot, the heap's
; start); the last one starts the program, at its Entry and StackTop, which
; each repeats. HeapStart stays 0 (just after the program) unless one of them
; writes it.
; ------------------------------------------------------------------------------
PmStubLoad:
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateLoading
    ST32    (R13), R12
    LDI     R13, PmStubZeroPageBase + PmStubZpStopWantedOffset
    ST32    (R13++), R0                 ; A new program: no stop yet
    ST32    (R13), R0
    LDI     R13, PmStubZeroPageBase + PmStubZpHeapStartOffset
    ST32    (R13), R0                   ; The heap: after the program, unless set
PmStubLoadAgain:
    LD      R11, PmChanWorkerOs
    FIFO.R  R1, R11                     ; Header (PmCallLoad)
    FIFO.R  R12, R11                    ; Length: words, and More
    FIFO.R  R9, R11                     ; Address
    FIFO.R  R8, R11                     ; Size
    FIFO.R  R7, R11                     ; Entry
    FIFO.R  R6, R11                     ; BssBytes
    FIFO.R  R5, R11                     ; StackTop
    FIFO.R  R1, R11                     ; Flags: PmLoadMore
    LDI     R13, _loadFlags
    ST32    (R13), R1
    LD      R4, R9                      ; Where the next word goes
    LD      R3, PmLoadHeaderBytes / 4
    BRA     PmStubLoadMessage
PmStubLoadNext:
    FIFO.R  R1, R11                     ; The next message's header
    FIFO.R  R12, R11                    ; and length
    LD      R3, 0
PmStubLoadMessage:
    LD      R10, R12
    SHIFTR  R10, 15
    SHIFTR  R10, 15
    SHIFTR  R10, 1                      ; More (bit 31)
    LDI     R2, PmLenWordsMask
    AND     R12, R2
    SUB     R12, R3                     ; Image words in this message
    BRA.Z   R12, PmStubLoadDone
    LD      R2, 0                       ; Unrolled by 32 (kernel.md 6.6, rule
    SUB     R2, R12                     ; 1): the first pass enters part way,
    LDI     R13, 31                     ; 32 - (words % 32) copies in (0 for
    AND     R2, R13                     ; none), 4 bytes each
    SHIFTL  R2, 2
    LDI     R13, PmStubLoadCopy
    ADD     R2, R13
    ADD     R12, 15                     ; Passes
    ADD     R12, 15
    ADD     R12, 1
    SHIFTR  R12, 5
    JMP     R2, R0
PmStubLoadCopy:
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    FIFO.R  R1, R11
    ST32    (R4++), R1
    SUB     R12, 1
    BRA.NZ  R12, PmStubLoadCopy
PmStubLoadDone:
    BRA.NZ  R10, PmStubLoadNext

    ; The BSS: BssBytes of zeros after the image
    ADD     R6, 3
    SHIFTR  R6, 2
    FBRA.Z  R6, PmStubLoadBssDone
    LD      R4, R9
    ADD     R4, R8
PmStubLoadBss:
    ST32    (R4++), R0
    SUB     R6, 1
    BBRA.NZ R6, PmStubLoadBss
PmStubLoadBssDone:
    LDI     R13, _loadFlags             ; Another PmLoad to come?
    LD32    R13, (R13)
    BRA.NZ  R13, PmStubLoadAgain

    ; From core 0; running
    LDI     R13, PmStubZeroPageBase + PmStubZpFromCore0Offset
    LD      R12, 1
    ST32    (R13), R12
    RCALL   PmStubMarkRunning
    LD      R15, R5                     ; The stack: StackTop, or the top
    BRA.NZ  R15, PmStubLoadStack        ; of memory when it is 0
    CPUINFO R15, CPUINFO_TCM_BYTES
PmStubLoadStack:
    JMP     R7, R14                     ; The program; TRAP 0 comes back by vector 0
    BRA     PmStubProgramExited         ; A return: R1 is the status

; ------------------------------------------------------------------------------
; TRAP 1: an OS call. R1 is the call, R2-R4 its arguments; the result goes in
; R1 and the error in R2 (kernel.md, 6.3). R14 is the return address. R3-R10
; and R15 are kept; R11-R13 are changed. A call with PmCallOut sends the
; buffer at R3 (R4 bytes, or R2 for in-out); one with PmCallIn copies the
; reply's bytes into the buffer at R3 (R4 bytes of room) (PM-636).
; ------------------------------------------------------------------------------
PmStubOsCallBody:
    LDI     R13, PmStubZeroPageBase + PmStubZpFromCore0Offset
    LD32    R13, (R13)
    BRA.NZ  R13, PmStubOsCallCore0
    LD      R1, 0                       ; Standalone: no calls
    LDI     R2, PmErrBadCall
    JMP     R14, R0

PmStubOsCallCore0:
    PUSH32  R14
    PUSH32  R5                          ; R5-R10 are the program's: kept
    PUSH32  R6
    PUSH32  R7
    PUSH32  R8
    PUSH32  R9
    PUSH32  R10
    LDI     R13, _osCall                ; The call and its arguments, kept
    ST32    (R13++), R1
    ST32    (R13++), R2
    ST32    (R13++), R3
    ST32    (R13), R4
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateWaitingForOs
    ST32    (R13), R12
    ; The next sequence number
    LDI     R13, PmStubZeroPageBase + PmStubZpRequestSeqOffset
    LD32    R12, (R13)
    ADD     R12, 1
    LDI     R11, PmNotifyKindMask       ; 8 bits, as the kind's
    AND     R12, R11
    ST32    (R13), R12
    ; Request: kind | seq << 8 | call << 16
    LD      R11, R1
    SHIFTL  R11, 8
    SHIFTL  R11, 8
    SHIFTL  R12, 8
    OR      R12, R11
    OR      R12, PmNotifyKindRequest
    RCALL   PmStubNotifyCore0
    LD      R13, PmNotifyKindGrant
    RCALL   PmStubWaitNotify

    ; The request (PM-636): header, length, R2-R4, then an out buffer's
    ; bytes, packed into words; more messages if it is longer than a chunk
    LDI     R13, _osCall
    LD32    R1, (R13)
    LDI     R13, PmStubZeroPageBase + PmStubZpRequestSeqOffset
    LD32    R13, (R13)
    RCALL   PmStubHeader
    LD      R9, R12                     ; The header, for every message
    LDI     R13, _osArgs
    LD32    R2, (R13++)
    LD32    R5, (R13++)                 ; The buffer: R3
    LD32    R4, (R13)
    LD      R6, 0                       ; Bytes to send
    LDI     R13, PmCallOut
    LD      R12, R1
    AND     R12, R13
    BRA.Z   R12, .ocOutBytes
    LD      R6, R4                      ; Out: R4 bytes...
    LDI     R13, PmCallIn
    LD      R12, R1
    AND     R12, R13
    BRA.Z   R12, .ocOutBytes
    LD      R6, R2                      ; ...in-out: R2 bytes
.ocOutBytes:
    LD      R8, R6
    ADD     R8, 3
    SHIFTR  R8, 2                       ; Words to send
    LD      R11, PmChanWorkerOs
    ; The first message
    LDI     R7, PmChunkWords - 3
    LD      R13, R8
    SLE     R13, R7
    BRA.Z   R13, .ocFirstFull
    LD      R7, R8                      ; It all fits
.ocFirstFull:
    SUB     R8, R7                      ; Words left after this message
    LD      R12, R7
    ADD     R12, 3
    RCALL   PmStubMoreBit               ; R12 |= More when R8 isn't 0
    PmStubPut R9, .ocPutHeader
    PmStubPut R12, .ocPutLength
    LDI     R13, _osArgs
    LD32    R12, (R13++)
    PmStubPut R12, .ocPutA2
    LD32    R12, (R13++)
    PmStubPut R12, .ocPutA3
    LD32    R12, (R13)
    PmStubPut R12, .ocPutA4
.ocOutWords:
    BRA.Z   R7, .ocOutMessageDone
    RCALL   PmStubPackWord              ; R1 = the next bytes at R5 (R6 left)
    PmStubPut R1, .ocPutData
    SUB     R7, 1
    BRA     .ocOutWords
.ocOutMessageDone:
    BRA.Z   R8, .ocSent
    LDI     R7, PmChunkWords            ; The next message
    LD      R13, R8
    SLE     R13, R7
    BRA.Z   R13, .ocNextFull
    LD      R7, R8
.ocNextFull:
    SUB     R8, R7
    LD      R12, R7
    RCALL   PmStubMoreBit
    PmStubPut R9, .ocPutHeader2
    PmStubPut R12, .ocPutLength2
    BRA     .ocOutWords
.ocSent:

    ; The reply: header, length, result, error, then an in buffer's bytes
    ; (at most R4 of them, and R1 in all), in one or more messages
    LD      R13, PmNotifyKindReply
    RCALL   PmStubWaitNotify
    LDI     R13, _osArgs + 4
    LD32    R5, (R13++)                 ; Where the bytes go: R3
    LD32    R6, (R13)                   ; Its room: R4
    LD      R11, PmChanWorkerOs
    FIFO.R  R12, R11                    ; Header
    FIFO.R  R10, R11                    ; Length and More
    FIFO.R  R1, R11                     ; Result
    FIFO.R  R2, R11                     ; Error
    LDI     R13, _osResult
    ST32    (R13++), R1
    ST32    (R13), R2
    LD      R7, R1                      ; Bytes to place: the result...
    LDI     R13, PmCallIn
    LDI     R12, _osCall
    LD32    R12, (R12)
    AND     R12, R13
    BRA.NZ  R12, .ocIn
    LD      R7, 0                       ; ...none for a call without one
    LD      R6, 0
.ocIn:
    LD      R8, R10
    LDI     R13, PmLenWordsMask
    AND     R8, R13
    SUB     R8, PmReplyFixedWords       ; Words in this message
.ocInWords:
    BRA.Z   R8, .ocInMessageDone
    ; When the buffer is word-aligned and the message's words all fit, as
    ; room (R6) and as bytes still to come (R7), they go straight in, 32 at
    ; a time (kernel.md 6.6, rule 1: a file read's blocks)
    LD      R12, R5
    AND     R12, 3
    BRA.NZ  R12, .ocInSlow
    LD      R12, R8
    SHIFTL  R12, 2                      ; The message's bytes
    LD      R13, R6
    SLT     R13, R12
    BRA.NZ  R13, .ocInSlow
    LD      R13, R7
    SLT     R13, R12
    BRA.NZ  R13, .ocInSlow
    SUB     R6, R12
    SUB     R7, R12
    LD      R2, 0                       ; The first pass enters part way:
    SUB     R2, R8                      ; 32 - (words % 32) copies in (0 for
    LDI     R13, 31                     ; none), 4 bytes each
    AND     R2, R13
    SHIFTL  R2, 2
    LDI     R13, .ocInCopy
    ADD     R2, R13
    ADD     R8, 15                      ; Passes
    ADD     R8, 15
    ADD     R8, 1
    SHIFTR  R8, 5
    JMP     R2, R0
.ocInCopy:
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    FIFO.R  R1, R11
    ST32    (R5++), R1
    SUB     R8, 1
    BRA.NZ  R8, .ocInCopy
    BRA     .ocInMessageDone
.ocInSlow:
    FIFO.R  R1, R11
    RCALL   PmStubUnpackWord            ; Up to 4 bytes to (R5++), R6 room, R7 left
    SUB     R8, 1
    BRA     .ocInWords
.ocInMessageDone:
    SHIFTR  R10, 15
    SHIFTR  R10, 15
    SHIFTR  R10, 1                      ; More?
    BRA.Z   R10, .ocDone
    FIFO.R  R12, R11                    ; The next message's header
    FIFO.R  R10, R11
    LD      R8, R10
    LDI     R13, PmLenWordsMask
    AND     R8, R13
    BRA     .ocInWords
.ocDone:
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateRunning
    ST32    (R13), R12
    ; A stop that came during the call, for a program that doesn't check for
    ; stops itself: now, at a clean point (the reply all read)
    LDI     R13, PmStubZeroPageBase + PmStubZpStopRequestedOffset
    LD32    R12, (R13)
    BRA.Z   R12, .ocNoStop
    LDI     R13, PmStubZeroPageBase + PmStubZpStopWantedOffset
    LD32    R12, (R13)
    BRA.NZ  R12, .ocNoStop
    LDI     R1, PmExitStopped
    BRA     PmStubProgramExited
.ocNoStop:
    LDI     R13, _osResult
    LD32    R1, (R13++)
    LD32    R2, (R13)
    LDI     R13, _osArgs + 4            ; R3 and R4 as the program gave them
    LD32    R3, (R13++)
    LD32    R4, (R13)
    POP32   R10
    POP32   R9
    POP32   R8
    POP32   R7
    POP32   R6
    POP32   R5
    POP32   R14
    JMP     R14, R0                     ; Back after the TRAP

; R12 |= PmLenMore when R8 (words still to send) isn't 0. Changes R13.
PmStubMoreBit:
    FBRA.Z  R8, PmStubMoreDone
    LD      R13, 1
    SHIFTL  R13, 15
    SHIFTL  R13, 15
    SHIFTL  R13, 1                      ; Bit 31
    OR      R12, R13
PmStubMoreDone:
    RRET

; R1 = up to 4 bytes from (R5++), the first in the low byte, while R6 (bytes
; left) isn't 0; R6 counts them down. Changes R1-R3.
PmStubPackWord:
    LD      R1, 0
    LD      R3, 0                       ; The byte's shift
PmStubPackByte:
    FBRA.Z  R6, PmStubPackDone
    LD8     R2, (R5++)
    SHIFTL  R2, R3
    OR      R1, R2
    SUB     R6, 1
    ADD     R3, 8
    LD      R2, R3
    SUB     R2, 15
    SUB     R2, 15
    SUB     R2, 2                       ; 32: a whole word
    BBRA.NZ R2, PmStubPackByte
PmStubPackDone:
    RRET

; Stores the bytes of R1, low first, at (R5++), while R6 (room) and R7 (bytes
; left) aren't 0; counts both down. Changes R1-R3.
PmStubUnpackWord:
    LD      R3, 4
PmStubUnpackByte:
    FBRA.Z  R6, PmStubUnpackDone
    FBRA.Z  R7, PmStubUnpackDone
    ST8     (R5++), R1
    SHIFTR  R1, 8
    SUB     R6, 1
    SUB     R7, 1
    SUB     R3, 1
    BBRA.NZ R3, PmStubUnpackByte
PmStubUnpackDone:
    RRET

; ------------------------------------------------------------------------------
; The program has ended; R1 is its exit status.
; ------------------------------------------------------------------------------
PmStubProgramExited:
    LDI     R13, PmStubZeroPageBase + PmStubZpStartupMarkerOffset
    ST32    (R13), R0                   ; clear the marker first
    LDI     R13, PmStubZeroPageBase + PmStubZpHandlerTableOffset
    ST32    (R13), R0                   ; Its handlers go with it
    LDI     R13, PmStubZeroPageBase + PmStubZpExitStatusOffset
    ST32    (R13), R1
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateStopping
    ST32    (R13), R12
    LDI     R13, PmStubZeroPageBase + PmStubZpFromCore0Offset
    LD32    R13, (R13)
.ifdef PmStubNoStandalone
    BRA.Z   R13, PmStubIdle             ; Not from core 0: nobody to tell
.else
    BRA.Z   R13, PmStubPrintExit
.endif

    ; Loaded by core 0: report the exit (Exited, then the PmCallExit message
    ; when granted), then wait for the next load
    LDI     R15, PmWorkerProgramBase    ; The stub's own stack again
    LDI     R13, PmStubZeroPageBase + PmStubZpRequestSeqOffset
    LD32    R12, (R13)
    ADD     R12, 1
    LDI     R11, PmNotifyKindMask
    AND     R12, R11
    ST32    (R13), R12
    LD      R2, R12                     ; Seq, kept
    SHIFTL  R12, 8
    LDI     R11, PmCallExit << 8
    SHIFTL  R11, 8
    OR      R12, R11
    OR      R12, PmNotifyKindExited
    RCALL   PmStubNotifyCore0
    LD      R13, PmNotifyKindGrant
    RCALL   PmStubWaitNotify
    LD      R1, PmCallExit
    LD      R13, R2
    RCALL   PmStubHeader
    LD      R11, PmChanWorkerOs
    PmStubPut R12, .exPutHeader
    LD      R12, PmExitReportBytes / 4
    PmStubPut R12, .exPutLength
    LDI     R13, PmStubZeroPageBase + PmStubZpExitStatusOffset
    LD32    R12, (R13)
    PmStubPut R12, .exPutStatus
    LDI     R13, _exitPc                ; The PC, 0 but for a trap (PM-641)
    LD32    R12, (R13)
    ST32    (R13), R0
    PmStubPut R12, .exPutPc
    LDI     R13, PmStubZeroPageBase + PmStubZpFromCore0Offset
    ST32    (R13), R0
    BRA     PmStubIdle

.ifdef PmStubNoStandalone
.else
    ; Standalone: print "exit 0x" and the status in 8 hex digits, then halt.
PmStubPrintExit:
    PmStubPutChar 0x65                  ; e
    PmStubPutChar 0x78                  ; x
    PmStubPutChar 0x69                  ; i
    PmStubPutChar 0x74                  ; t
    PmStubPutChar 0x20                  ; (space)
    PmStubPutChar 0x30                  ; 0
    PmStubPutChar 0x78                  ; x
    LD      R10, R1
    LD      R9, 8
PmStubHexDigit:
    ROTL    R10, 4                      ; the next digit to the bottom
    LD      R12, R10
    AND     R12, 15
    LD      R11, R12
    SLT     R11, 10                     ; R11 = 1 for 0-9
    LDI     R14, 0x30                   ; '0'
    ADD     R12, R14
    BRA.NZ  R11, PmStubHexOut
    LD      R14, 0x07                   ; 'A' - '0' - 10: upper case, as psim prints
    ADD     R12, R14
PmStubHexOut:
    FIFO.W  R12, R0
    SUB     R9, 1
    BRA.NZ  R9, PmStubHexDigit
    PmStubPutChar 0x0A                  ; newline
    HALT
.endif

; ------------------------------------------------------------------------------
; The OS call in progress: the call, then its arguments
; ------------------------------------------------------------------------------
    .align  4
_loadFlags:
    .word   0
_exitPc:
    .word   0
_osCall:
    .word   0
_osArgs:
    .word   0, 0, 0
_osResult:
    .word   0, 0
