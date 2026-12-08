; =============================================================================
; File: apps/particleman/kernel/oscall.asm
; asm u32 OsCallError(u32 call, u32 a2, u32 a3, u32 a4): TRAP 1 with the call
; in R1 and its arguments in R2-R4 (kernel.md, 6.3); the error, R2, is
; returned. TRAP sets R14, so the return address is kept on the stack.
; =============================================================================

.include "lib/common.inc"

_OsCallError:
    PUSH32  R14
    TRAP    1
    LD      R1, R2
    POP32   R14
    RRET

