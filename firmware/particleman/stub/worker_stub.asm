; ==============================================================================
; File: firmware/particleman/stub/worker_stub.asm
; The ParticleMan worker stub: the small resident program on every worker core
; that loads and runs programs (Documentation/ParticleMan/kernel.md, 6.4;
; contracts.md, "Vectors and exits").
;
; Phase 2: standalone. There is no core 0 yet, so at reset the stub runs the
; program already in memory at PmWorkerProgramBase (psim's --load), and when it
; ends prints its exit status on channel 0 and halts:
;
;     build/tools/psim --no-exit-on-reset \
;         --load build/particleman/prog_return.prg@0x1000 \
;         build/particleman/worker_stub.bin
;
; Phase 6 replaces the printing with the PmCallExit report to core 0, and the
; reset path with waiting for a load command (contracts.md, "Talking to core 0").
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

; ------------------------------------------------------------------------------
; The vector table. The stub owns every vector. A slot changes no register
; before it branches, so a TRAP's R1-R4 reach the stub unchanged and R14 holds
; its return address.
; ------------------------------------------------------------------------------
.org PmVectorTableBase
    FBRA    PmStubReset                 ; 0: reset, or a program's exit (TRAP 0)
.org PmVectorTableBase + PmVectorOsCall * PmVectorStride
    FBRA    PmStubOsCall                ; 1: an OS call (TRAP 1)
    PmStubTrapSlot 2                    ; PmVectorNotify: no core 0 yet
    PmStubTrapSlot 3                    ; PmVectorStop: no core 0 yet
    PmStubTrapSlot 4
    PmStubTrapSlot 5
    PmStubTrapSlot 6
    PmStubTrapSlot 7
    PmStubTrapSlot 8
    PmStubTrapSlot 9
    PmStubTrapSlot 10
    PmStubTrapSlot 11
    PmStubTrapSlot 12
    PmStubTrapSlot 13
    PmStubTrapSlot 14                   ; misaligned access
    PmStubTrapSlot 15                   ; undefined opcode (psim ends a TRAP 15 itself)

; ------------------------------------------------------------------------------
; The stub's code. The two short-branch targets of the vector slots come first,
; so FBRA reaches them.
; ------------------------------------------------------------------------------
.org PmWorkerStubBase

; TRAP 1: an OS call. R1 is the call, R2-R4 its arguments; the result goes in
; R1 and the error in R2. Standalone, the stub knows no calls.
PmStubOsCall:
    LD      R1, 0
    LDI     R2, PmErrBadCall
    JMP     R14, R0                     ; back after the TRAP

; A trap with no handler: R13 is its vector.
PmStubTrapExit:
    LDI     R1, PmExitTrapBase
    OR      R1, R13
    BRA     PmStubProgramExited

; Vector 0. With the startup marker set it is the program's exit, its status in
; R1; otherwise it is a reset.
PmStubReset:
    LDI     R13, PmStubZeroPageBase + PmStubZpStartupMarkerOffset
    LD32    R12, (R13)
    LOAD32  R11, PmStartupMarker
    SEQ     R12, R11
    BRA.NZ  R12, PmStubProgramExited

; A reset: clear the stub's words before HeapStart, then run the program in
; memory. HeapStart is the loader's (PM-620): standalone, whatever was loaded
; there (a test preloads it), and 0 after a power-on.
PmStubColdStart:
    LDI     R13, PmStubZeroPageBase
    LD      R12, PmStubZpHeapStartOffset / 4
PmStubClearZeroPage:
    ST32    (R13++), R0
    SUB     R12, 1
    BRA.NZ  R12, PmStubClearZeroPage

    ; A program image at PmWorkerProgramBase?
    LDI     R10, PmWorkerProgramBase
    LD32    R12, (R10)
    LOAD32  R11, PmImageMagic
    SEQ     R12, R11
    BRA.Z   R12, PmStubNoProgram

    ; Running: the state, then the startup marker (decision B)
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateRunning
    ST32    (R13), R12
    LDI     R13, PmStubZeroPageBase + PmStubZpStartupMarkerOffset
    LOAD32  R12, PmStartupMarker
    ST32    (R13), R12

    ; The program's stack: the top of this core's memory
    CPUINFO R15, CPUINFO_TCM_BYTES

    ; Call its entry: the image's start + the header's Entry field. Its startup
    ; code ends with TRAP 0, which comes back through vector 0; if it returned
    ; instead, R1 is the status all the same.
    LDI     R13, PmWorkerProgramBase + PmImageEntryOffset
    LD32    R12, (R13)
    ADD     R12, R10
    JMP     R12, R14

; The program has ended; R1 is its exit status.
PmStubProgramExited:
    LDI     R13, PmStubZeroPageBase + PmStubZpStartupMarkerOffset
    ST32    (R13), R0                   ; clear the marker first
    LDI     R13, PmStubZeroPageBase + PmStubZpExitStatusOffset
    ST32    (R13), R1
    LDI     R13, PmStubZeroPageBase + PmStubZpStateOffset
    LD      R12, PmStubStateStopping
    ST32    (R13), R12

    ; Standalone: print "exit 0x" and the status in 8 hex digits, then halt.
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
    LD      R14, 0x30                   ; '0'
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

; No image at PmWorkerProgramBase: print "no program" and fail.
PmStubNoProgram:
    PmStubPutChar 0x6E                  ; n
    PmStubPutChar 0x6F                  ; o
    PmStubPutChar 0x20                  ; (space)
    PmStubPutChar 0x70                  ; p
    PmStubPutChar 0x72                  ; r
    PmStubPutChar 0x6F                  ; o
    PmStubPutChar 0x67                  ; g
    PmStubPutChar 0x72                  ; r
    PmStubPutChar 0x61                  ; a
    PmStubPutChar 0x6D                  ; m
    PmStubPutChar 0x0A                  ; newline
    TRAP    15
