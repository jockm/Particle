; ==============================================================================
; File: lib/c/crt0_lib.asm
; ParticleMan position-independent library/driver startup
; (ll2pasm --type library | --type driver).
;
; Builds with -D PM_MOD_BASE=<addr> (twice for pm_image.py link).
; Expects ll2pasm to emit _pm_dispatch and _pm_exports before __pm_image_end.
; ==============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

.ifndef PM_MOD_BASE
.define PM_MOD_BASE 0x00001000
.endif

.ifndef PM_LIB_KIND
.define PM_LIB_KIND PmKindLibrary
.endif

.org PM_MOD_BASE

_pm_lib_start:
    .word PmImageMagic                                  ; 0:  'PART'
    BRA   _pm_dispatch                                  ; 4:  EntryBranch (4 bytes)
    .half PmImageFormatVersion                          ; 8:  FormatVersion
    .half PM_LIB_KIND                                   ; 10: Kind (library or driver)
    .word 0                                             ; 12: CapsRequired
    .half PmAbiVersion                                  ; 16: AbiVersion
    .half 0                                             ; 18: Flags
    .word __pm_image_end - PM_MOD_BASE                  ; 20: Size
    .word __bss_end - __bss_start                       ; 24: BssBytes
    .word 4096                                          ; 28: StackBytes
    .word 0                                             ; 32: LoadAddress (0 = PIC)
    .word _pm_dispatch - PM_MOD_BASE                    ; 36: Entry
    .word _pm_lib_name - PM_MOD_BASE                    ; 40: Name
    .word _pm_exports - PM_MOD_BASE                     ; 44: Exports
    .word 0                                             ; 48: Imports
    .word 0                                             ; 52: Relocs
    .half 1                                             ; 56: LibVersionMajor
    .half 0                                             ; 58: LibVersionMinor
    .word 0                                             ; 60: HeaderChecksum
    .word 0                                             ; 64: FileChecksum

.align 4
_pm_lib_name:
    .byte 0x63, 0x6C, 0x69, 0x62, 0, 0, 0, 0 ; "clib"
