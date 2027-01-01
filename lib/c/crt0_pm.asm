; ==============================================================================
; File: lib/c/crt0_pm.asm
; ParticleMan worker program startup code (ll2pasm --type program).
;
; Emits the 68-byte PmImageHeader at PmWorkerProgramBase (0x1000).
; The checksums at offsets 60 and 64 are left 0 for pm_image.py seal.
; BSS (__bss_start .. __bss_end) lives after __pm_image_end and is zeroed
; by the worker stub before calling _pm_entry.
; ==============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

.org PmWorkerProgramBase

_pm_image_start:
    .word PmImageMagic                                  ; 0:  'PART'
    BRA   _pm_entry                                     ; 4:  EntryBranch (4 bytes)
    .half PmImageFormatVersion                          ; 8:  FormatVersion
    .half PmKindProgram                                 ; 10: Kind (program)
    .word 0                                             ; 12: CapsRequired
    .half PmAbiVersion                                  ; 16: AbiVersion
    .half 0                                             ; 18: Flags
    .word __pm_image_end - PmWorkerProgramBase          ; 20: Size
    .word __bss_end - __bss_start                       ; 24: BssBytes
    .word 4096                                          ; 28: StackBytes
    .word PmWorkerProgramBase                           ; 32: LoadAddress
    .word _pm_entry - PmWorkerProgramBase               ; 36: Entry
    .word _pm_name - PmWorkerProgramBase                ; 40: Name
    .word 0                                             ; 44: Exports
    .word 0                                             ; 48: Imports
    .word 0                                             ; 52: Relocs
    .half 0                                             ; 56: LibVersionMajor
    .half 0                                             ; 58: LibVersionMinor
    .word 0                                             ; 60: HeaderChecksum
    .word 0                                             ; 64: FileChecksum

.align 4
_pm_name:
    .byte 0x63, 0x70, 0x72, 0x6F, 0x67, 0, 0, 0 ; "cprog"

.align 4
_pm_entry:
    ; Call C main() -> return value in R1
    LOAD_R14_32 main
    JMP     R14, R14

    ; Exit worker process via Vector 0 (with PmStartupMarker set)
    TRAP    0

; int pm_os_call(int call, int a2, int a3, int a4)
; Invokes TRAP 1 with R1=call, R2=a2, R3=a3, R4=a4; returns R1.
; Saves R14 because TRAP 1 overwrites R14 with the trap return PC.
.align 4
pm_os_call:
    ST32    (--R15), R14
    TRAP    1
    LD32    R14, (R15++)
    RRET

; int pm_os_call_err(int call, int a2, int a3, int a4, int *err_out)
; Invokes TRAP 1 with R1=call, R2=a2, R3=a3, R4=a4.
; Writes kernel error code (R2) to *err_out if non-NULL; returns R1.
.align 4
pm_os_call_err:
    LD32    R11, (R15)
    ST32    (--R15), R14
    ST32    (--R15), R11
    TRAP    1
    LD32    R11, (R15++)
    BRA.Z   R11, _pm_oce_no_err
    ST32    (R11), R2
_pm_oce_no_err:
    LD32    R14, (R15++)
    RRET

; unsigned int pm_heap_start(void)
; Returns the loader-provided HeapStart (PmStubZpHeapStartOffset) if non-zero,
; otherwise the 4-byte-aligned address immediately after __bss_end.
.align 4
pm_heap_start:
    ST32    (--R15), R14
    LD      R14, PmStubZeroPageBase + PmStubZpHeapStartOffset
    LD32    R1, (R14)
    BRA.NZ  R1, _pm_hs_done
    LOAD_R14_32 __bss_end
    LD      R1, R14
_pm_hs_done:
    LD32    R14, (R15++)
    RRET

; unsigned int pm_tcm_bytes(void)
; Returns this core's total memory size from CPUINFO_TCM_BYTES.
.align 4
pm_tcm_bytes:
    CPUINFO R1, CPUINFO_TCM_BYTES
    RRET

; void pm_exit(int status)
; Exits worker process via Vector 0 with status in R1.
.align 4
pm_exit:
    TRAP    0

; int setjmp(jmp_buf env)
; Saves R14 (return PC), R10 (FP), R15 (SP) into env (R1); returns 0.
.align 4
setjmp:
    ST32    (R1), R14
    ADD     R1, 4
    ST32    (R1), R10
    ADD     R1, 4
    ST32    (R1), R15
    LD      R1, R0
    RRET

; void longjmp(jmp_buf env, int val)
; Restores R14, R10, R15 from env (R1) and returns val (or 1 if 0).
.align 4
longjmp:
    LD      R11, R1
    LD      R1, R2
    BRA.NZ  R1, _pm_lj_ok
    LD      R1, 1
_pm_lj_ok:
    LD32    R14, (R11)
    ADD     R11, 4
    LD32    R10, (R11)
    ADD     R11, 4
    LD32    R15, (R11)
    RRET
