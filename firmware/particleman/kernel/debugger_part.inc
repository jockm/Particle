; ==============================================================================
; File: firmware/particleman/kernel/debugger_part.inc
; The debugger's part on a worker (AT 6b.3; Documentation/ParticleMan/kernel.md,
; 6.7): a program that is debugged stops here. The kernel keeps this code in its
; own image and sends it to PmDebugPartBase of the worker with such a program,
; as another segment of the load, so the stub in the boards' ROM is as it was.
;
; Every address of its own is from PmDebugPartBase (DbgAt), and it is at most
; PmDebugRegs - PmDebugPartBase bytes.
;
; It is entered
;   * at its start, by the stub, as the program's entry: it puts itself in the
;     vectors, and the program is stopped before its first instruction;
;   * at PmDebugStepAt, by a JMP Rx, Rx after an instruction (lib/particleman/
;     step);
;   * by vectors 14 and 15: a breakpoint (TRAP 14) or a fault. R14 is where;
;   * by vector 4, an MBOX from core 0: a breakpoint to put in the program
;     while it runs. It changes no register.
;
; Stopped, it makes PmCallDebugged again and again: each time, the answer to
; the last command goes out, and the next command comes back. The call is the
; stub's, as any OS call, so a kill works as it does in any call.
; ==============================================================================

.macro DbgLoad reg, label
    LDI     %reg, %label - _KDebugPart + PmDebugPartBase
.endmacro

    .align  4
_KDebugPart:
    BRA     DbgStart                    ; PmDebugPartBase
    ; PmDebugStepAt. Only R13 is saved first, in the word at 0 (the stub's
    ; StartupMarker, whose value is known): no register is free
    ST32    (R0), R13
    LDI     R13, PmDebugRegs + 4
    ST32    (R13++), R1
    LD      R1, PmDebugWhyStep
    FBRA    DbgStop
DbgFault14:
    LDI     R13, PmDebugRegs + 4
    ST32    (R13++), R1
    LD      R1, PmVectorMisaligned
    FBRA    DbgStop
DbgFault15:
    LDI     R13, PmDebugRegs + 4
    ST32    (R13++), R1
    LD      R1, PmVectorUndefined

; The rest of the registers. R1 is why; R13 points past R1's place.
DbgStop:
    ST32    (R13++), R2
    ST32    (R13++), R3
    ST32    (R13++), R4
    ST32    (R13++), R5
    ST32    (R13++), R6
    ST32    (R13++), R7
    ST32    (R13++), R8
    ST32    (R13++), R9
    ST32    (R13++), R10
    ST32    (R13++), R11
    ST32    (R13++), R12
    LD32    R2, (R0)
    ST32    (R13++), R2                 ; R13
    ST32    (R13++), R14
    ST32    (R13), R15
    LDI     R13, PmDebugRegs
    ST32    (R13), R1
    LOAD32  R1, PmStartupMarker
    ST32    (R0), R1
    LDI     R15, PmDebugStackTop
    ; Why goes out first
    LD32    R1, (R13)
    LDI     R13, PmDebugBuffer
    ST32    (R13), R1
    LD      R2, 4

; R2 bytes of the buffer to core 0, and the next command from it
DbgAsk:
    LDI     R1, PmCallDebugged
    LDI     R3, PmDebugBuffer
    LDI     R4, PmDebugDataBytes + 12
    TRAP    PmVectorOsCall
    BRA.NZ  R2, DbgKilled
    LDI     R13, PmDebugBuffer
    LD32    R1, (R13++)                 ; The command
    LD32    R5, (R13++)                 ; The address
    LD32    R6, (R13++)                 ; The bytes
    LD      R2, 0
    BRA.Z   R1, DbgNotOurs
    SUB     R1, PmDebugCommandGo
    BRA.Z   R1, DbgGo
    SUB     R1, PmDebugCommandRead - PmDebugCommandGo
    BRA.Z   R1, DbgRead
DbgWrite:                               ; From R13, after the three words
    BRA.Z   R6, DbgAsk
    LD8     R1, (R13++)
    ST8     (R5++), R1
    SUB     R6, 1
    BBRA    DbgWrite
DbgRead:
    LD      R2, R6
    LDI     R13, PmDebugBuffer
DbgReadByte:
    BRA.Z   R6, DbgAsk
    LD8     R1, (R5++)
    ST8     (R13++), R1
    SUB     R6, 1
    BBRA    DbgReadByte

; The program is asked to stop. One that checks for that itself can't here, so
; it is stopped as any other, at the end of the next call.
DbgKilled:
    LDI     R13, PmStubZeroPageBase + PmStubZpStopWantedOffset
    ST32    (R13), R0
    LD      R2, 0
    BRA     DbgAsk

; Nobody debugs this program (the one that did has ended, or this is the next
; program on the worker): a fault ends it, as the stub says it
DbgNotOurs:
    LDI     R13, PmDebugRegs + 56
    LD32    R14, (R13++)
    LD32    R15, (R13)
    LDI     R13, PmDebugRegs
    LD32    R13, (R13)
    BRA     _KDebugPart + PmStubTrapExitAt - PmDebugPartBase

; On at R5, with the registers in PmDebugRegs. No register is free for the
; address, so it goes into the branch at the end.
DbgGo:
    DbgLoad R13, DbgGoTo
    LD      R1, R5
    SUB     R1, R13
    SHIFTR  R1, 1                       ; In halfwords
    ADD     R13, 2
    ST16    (R13), R1
    LDI     R13, PmDebugRegs + 56
    LD32    R14, (R13++)
    LD32    R15, (R13)
    LDI     R13, PmDebugRegs + 4
    LD32    R1, (R13++)
    LD32    R2, (R13++)
    LD32    R3, (R13++)
    LD32    R4, (R13++)
    LD32    R5, (R13++)
    LD32    R6, (R13++)
    LD32    R7, (R13++)
    LD32    R8, (R13++)
    LD32    R9, (R13++)
    LD32    R10, (R13++)
    LD32    R11, (R13++)
    LD32    R12, (R13++)
    LD32    R13, (R13)
DbgGoTo:
    BRA     DbgGoTo

; The program's entry. The vectors' code goes in place of the stub's.
DbgStart:
    DbgLoad R13, DbgSlots
    LDI     R12, PmVectorTableBase + PmVectorPatch * PmVectorStride
    LD32    R1, (R13++)
    ST32    (R12++), R1
    LD32    R1, (R13++)
    ST32    (R12), R1
    LDI     R12, PmVectorTableBase + PmVectorMisaligned * PmVectorStride
    LD32    R1, (R13++)
    ST32    (R12++), R1
    LD32    R1, (R13++)
    ST32    (R12), R1
    LDI     R12, PmVectorTableBase + PmVectorUndefined * PmVectorStride
    LD32    R1, (R13++)
    ST32    (R12++), R1
    LD32    R1, (R13)
    ST32    (R12), R1
    LDI     R13, PmDebugRegs + 4
    LD      R1, PmDebugWhyStart
    ST32    (R13++), R1
    BRA     DbgStop

; Vector 4, with R1 and R2 on the stack: the address is in the MBOX's value,
; which has bit 0 set for the last one
DbgPatch:
    PUSH32  R3
    PUSH32  R13
    LDIS    R1, NI_MBOX_VALUE
    LD32    R1, (R1)
    LD      R3, R1
    AND     R3, 1
    SUB     R1, R3
    LDI     R2, PmDebugStop
    ST16    (R1), R2
    FBRA.Z  R3, DbgPatched
    LD      R2, PmNotifyKindPatched
    LDI     R13, PmVectorNotify << 8    ; Core 0 in bits 7:0
    MBOX    R2, R13
DbgPatched:
    POP32   R13
    POP32   R3
    POP32   R2
    POP32   R1
    RETI

; What goes in the vectors' slots, two words each. Their branches are from
; where they will be.
    .align  4
DbgSlots:
    PUSH32  R1
    PUSH32  R2
    .half   0xCC00
    .half   (DbgPatch - _KDebugPart + PmDebugPartBase - PmVectorTableBase - PmVectorPatch * PmVectorStride - 4) / 2
    ST32    (R0), R13
    LD      R0, R0
    .half   0xCC00
    .half   (DbgFault14 - _KDebugPart + PmDebugPartBase - PmVectorTableBase - PmVectorMisaligned * PmVectorStride - 4) / 2
    ST32    (R0), R13
    LD      R0, R0
    .half   0xCC00
    .half   (DbgFault15 - _KDebugPart + PmDebugPartBase - PmVectorTableBase - PmVectorUndefined * PmVectorStride - 4) / 2
    .align  4
_KDebugPartEnd:

; asm u32 HwDebugPart(): where the part is. asm u32 HwDebugPartBytes()
_HwDebugPart:
    LEA     R1, _KDebugPart
    RRET
_HwDebugPartBytes:
    LDI     R1, _KDebugPartEnd - _KDebugPart
    RRET

; asm u32 HwPatched(u32 cores): the cores (a bit each) whose breakpoints are
; there (_KNotify), of which `cores` are forgotten
_HwPatched:
    LEA     R2, _kPatched
    DI
    LD32    R3, (R2)
    LD      R4, R3
    NOT     R1
    AND     R4, R1
    ST32    (R2), R4
    EI
    LD      R1, R3
    RRET
    .align  4
_kPatched:
    .word   0
