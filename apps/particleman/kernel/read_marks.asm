; apps/particleman/kernel/read_marks.asm
; prog_read's marks: psim's --core-stats stops at each (their addresses come
; from pbuild --symbols), so the test measures what lies between them.

; asm void ReadStart(): the file read begins
_ReadStart:
    RRET

; asm void ReadEnd(): it has ended
_ReadEnd:
    RRET
