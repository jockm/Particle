; =============================================================================
; File: apps/particleman/os/boot_host.asm
; A stand-in for StubOS's last step (boot_and_memory.md, 4.3), until StubOS
; exists: PARTICLE.OS is already at PmBootPoint (psim --load); if its first
; word is 'PART', jump to PmBootPoint + 4; otherwise TRAP 15. The OS ends
; the run with its own TRAP 0, its status in R1.
; =============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

.org TRAP_TABLE_BASE
_vector_reset:
    LOAD32  R13, PmBootPoint
    LD32    R1, (R13)
    LOAD32  R2, PmImageMagic
    BNE     R1, R2, _not_an_os
    ADD     R13, 4
    JMP     R13, R0                             ; Boot: no return
_not_an_os:
    TRAP    15
