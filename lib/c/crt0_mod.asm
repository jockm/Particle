; ==============================================================================
; File: lib/c/crt0_mod.asm
; ParticleMan position-independent mini program startup (ll2pasm --type module).
;
; Builds with -D PM_MOD_BASE=<addr> (twice for pm_image.py link).
; Uses only PC-relative BRA and RCALL so LoadAddress is 0.
; ==============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

.ifndef PM_MOD_BASE
.define PM_MOD_BASE 0x00001000
.endif

.org PM_MOD_BASE

_pm_mod_start:
    .word PmImageMagic                                  ; 0:  'PART'
    BRA   _pm_mod_entry                                 ; 4:  EntryBranch (4 bytes)
    .half PmImageFormatVersion                          ; 8:  FormatVersion
    .half PmKindMiniProgram                             ; 10: Kind (mini program)
    .word 0                                             ; 12: CapsRequired
    .half PmAbiVersion                                  ; 16: AbiVersion
    .half 0                                             ; 18: Flags
    .word __pm_image_end - PM_MOD_BASE                  ; 20: Size
    .word __bss_end - __bss_start                       ; 24: BssBytes
    .word 4096                                          ; 28: StackBytes
    .word 0                                             ; 32: LoadAddress (0 = PIC)
    .word _pm_mod_entry - PM_MOD_BASE                   ; 36: Entry
    .word _pm_mod_name - PM_MOD_BASE                    ; 40: Name
    .word 0                                             ; 44: Exports
    .word 0                                             ; 48: Imports
    .word 0                                             ; 52: Relocs
    .half 0                                             ; 56: LibVersionMajor
    .half 0                                             ; 58: LibVersionMinor
    .word 0                                             ; 60: HeaderChecksum
    .word 0                                             ; 64: FileChecksum

.align 4
_pm_mod_name:
    .byte 0x63, 0x6D, 0x6F, 0x64, 0, 0, 0, 0 ; "cmod"

.align 4
_pm_mod_entry:
    ST32    (--R15), R14
    RCALL   ModuleMain
    LD32    R14, (R15++)
    RRET
