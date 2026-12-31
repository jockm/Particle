; ==============================================================================
; File: lib/c/crt0_bare.asm
; Bare-metal startup code for Particle C programs (ll2pasm --type bare).
;
; Memory layout:
;   0x0000 - 0x00FF : Zero page
;   0x0100 - 0x01FF : Direct-stride vector table (16 slots x 16 bytes)
;   0x0200+         : _unexpected_trap, _crt0_start, program code and data
;   STACK_TOP       : Full-descending stack (default 0x00010000, 64 KiB)
; ==============================================================================

.include "lib/vectors.inc"

.ifndef STACK_TOP
.define STACK_TOP 0x00010000
.endif

    VECTOR_TABLE _crt0_start

_crt0_start:
    ; Set up full-descending stack pointer (R15 / SP)
    LDI     R14, (STACK_TOP >> 16) & 0xFFFF
    PUSH8   R14, (STACK_TOP >> 8) & 0xFF
    PUSH8   R14, STACK_TOP & 0xFF
    LD      R15, R14

    ; Zero BSS section if present (__bss_start < __bss_end)
    LOAD_R14_32 __bss_start
    LD      R1, R14
    LOAD_R14_32 __bss_end
    LD      R2, R14
    LD      R3, R0
_crt0_zero_bss:
    LD      R11, R1
    SLT     R11, R2
    BRA.Z   R11, _crt0_bss_done
    ST32    (R1), R3
    ADD     R1, 4
    BRA     _crt0_zero_bss
_crt0_bss_done:

    ; Call C main() -> return value in R1
    LOAD_R14_32 main
    JMP     R14, R14

    ; Halt cleanly with exit code 0 (psim prints R1)
    TRAP    0
