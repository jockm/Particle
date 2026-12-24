; apps/particleman/shell/libs/tally/tally_odd.asm

; asm u32 TallyOddRead(): a word read at an odd address: fault 14
_TallyOddRead:
    LDI     R2, 0x1001
    LD32    R1, (R2)
    RRET
