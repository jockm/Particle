; apps/particleman/kernel/prog_kill.asm
; prog_kill's three cases that need an instruction of their own.

; asm void MaskedLoop(): MBOX traps masked, forever (a stop can't reach it)
_MaskedLoop:
    DI
_maskedLoopAgain:
    BBRA    _maskedLoopAgain

; asm void LastTrap(): a trap with no handler, its last instruction, so the PC
; in its report is OddRead's first
_LastTrap:
    TRAP    9

; asm u32 OddRead(): a word read at an odd address: fault 14
_OddRead:
    LDI     R2, 0x1001
    LD32    R1, (R2)
    RRET
