; =============================================================================
; File: apps/particleman/kernel/pmcalls.asm
; The OS calls the kernel's test programs use (phase 6, step 2), until the
; particleman package (phase 7). TRAP sets R14, so the return address is kept
; on the stack.
; =============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

; ---------------------------------------------------------------------------
; The phase 6, step 2 calls (PM-636): a buffer is R3 (its address) and R4
; (its bytes, or its room); the error (R2) is stored in the program's global
; `osError` (label _osError), the result (R1) returned. An Action open array
; arrives as two slots: its address, then its length.
; ---------------------------------------------------------------------------

; asm u32 PmWrite(u8 buf[], u32 n): console write of the first n bytes
_PmWrite:
    LD      R4, R3
    LD      R3, R1
    LDI     R1, PmCallConsoleWrite
    BRA     _pmTrap

; asm u32 PmPuts(string s, u32 n): console write of n bytes of a string
_PmPuts:
    LD      R4, R2
    LD      R3, R1
    LDI     R1, PmCallConsoleWrite
    BRA     _pmTrap

; asm u32 PmRead(u8 buf[], u32 room): console read
_PmRead:
    LD      R4, R3
    LD      R3, R1
    LDI     R1, PmCallConsoleRead
    BRA     _pmTrap

; asm u32 PmGetArgs(u8 buf[], u32 room)
_PmGetArgs:
    LD      R4, R3
    LD      R3, R1
    LDI     R1, PmCallGetArgs
    BRA     _pmTrap

; ---------------------------------------------------------------------------
; The file calls (phase 6, step 3)
; ---------------------------------------------------------------------------

; asm u32 PmOpen(string path, u32 n, u32 flags): the handle (PmOpen flags)
_PmOpen:
    LD      R4, R2                      ; The path's bytes
    LD      R2, R3                      ; The flags
    LD      R3, R1
    LDI     R1, PmCallOpen
    BRA     _pmTrap

; asm u32 PmClose(u32 h)
_PmClose:
    LD      R2, R1
    LDI     R1, PmCallClose
    BRA     _pmTrap

; asm u32 PmRelocate(u32 h, u32 to): the position it moved to
_PmRelocate:
    LD      R3, R2
    LD      R2, R1
    LDI     R1, PmCallRelocate
    BRA     _pmTrap

; asm u32 PmFileRead(u32 h, u8 buf[], u32 room): the bytes read
_PmFileRead:
    LD      R13, R1
    LD      R3, R2
    LD      R2, R13
    LDI     R1, PmCallRead
    BRA     _pmTrap

; asm u32 PmFileWrite(u32 h, u8 buf[], u32 n): the bytes written
_PmFileWrite:
    LD      R13, R1
    LD      R3, R2
    LD      R2, R13
    LDI     R1, PmCallWrite
    BRA     _pmTrap

; asm u32 PmReadEntry(u32 h, u8 buf[], u32 room): the entry's bytes (the
; PmEntry layout, the name, a NUL); 0 at the end
_PmReadEntry:
    LD      R13, R1
    LD      R3, R2
    LD      R2, R13
    LDI     R1, PmCallReadEntry
    BRA     _pmTrap

; asm u32 PmMeta(u8 buf[], u32 pathBytes, u32 room): the path in buf; the
; PmMetaInfo layout comes back in it
_PmMeta:
    LD      R2, R3
    LD      R3, R1
    LDI     R1, PmCallMeta
    BRA     _pmTrap

; asm u32 PmGetEnv(u8 buf[], u32 nameBytes, u32 room): the name in buf
_PmGetEnv:
    LD      R2, R3                      ; Bytes to send: the name's
    LD      R3, R1
    LDI     R1, PmCallGetEnv
    ; R4: the room, as given

_pmTrap:
    PUSH32  R14
    TRAP    1
    LDI     R13, _osError
    ST32    (R13), R2
    POP32   R14
    RRET

; asm u32 PmConsoleMode(u32 mode): the mode it had (PmConsole values)
_PmConsoleMode:
    LD      R2, R1
    LDI     R1, PmCallConsoleMode
    BRA     _pmTrap

; asm u32 PmKill(u32 core, u32 flags): 0, or 0 with osError set (PmKill flags)
_PmKill:
    LD      R3, R2
    LD      R2, R1
    LDI     R1, PmCallKill
    BRA     _pmTrap
