; =============================================================================
; File: apps/particleman/tests/library_host.asm
; The host for the library tests (make test-particleman-libraries): it calls
; each export of lib_calls, placed at PmLibraryAt (a pasm define), through
; the library's dispatcher, as a program that imports it will, and checks
; every result. All right: TRAP 0 with 0x600D in R1. Wrong: TRAP 15 with the
; number of the failed check in R1.
; =============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

; Given with -D; the default is for pasm_lint, which pbuild runs without the -D
.ifndef PmLibraryAt
.define PmLibraryAt 0x2000
.endif

; Calls export `index` with its arguments already in R1-R4 (and on the stack):
; R12 is the index, and the call goes through the image's entry branch, which
; is the dispatcher
.macro CALL_EXPORT index
    LOAD32  R13, PmLibraryAt + PmImageEntryBranchOffset
    LDI     R12, %index
    JMP     R13, R14
.endmacro

; Fails unless R1 is `value`
.macro EXPECT_R1 value
    LDI     R13, %value
    BNE     R1, R13, _fail
.endmacro

.org TRAP_TABLE_BASE
_vector_reset:
    LOAD32  R15, 0x00010000             ; The stack

    ; Check 1: add(40, 2), two arguments
    LD      R10, 1
    LDI     R1, 40
    LD      R2, 2
    CALL_EXPORT 0
    EXPECT_R1 42

    ; Check 2: sum5(1, 2, 3, 4, 5), the fifth argument on the stack: the caller
    ; reserves its word below the stack pointer, and releases it after the call
    LD      R10, 2
    SUB     R15, 4
    LD      R13, 5
    ST32    (R15), R13
    LD      R1, 1
    LD      R2, 2
    LD      R3, 3
    LD      R4, 4
    CALL_EXPORT 1
    ADD     R15, 4
    EXPECT_R1 55

    ; Checks 3 and 4: count(), twice, the library's own global
    LD      R10, 3
    CALL_EXPORT 2
    EXPECT_R1 1
    LD      R10, 4
    CALL_EXPORT 2
    EXPECT_R1 2

    ; Check 5: scaled(6, 7), through the library's table of function values
    LD      R10, 5
    LD      R1, 6
    LD      R2, 7
    CALL_EXPORT 3
    EXPECT_R1 84

    ; Check 6: an index past the last export returns PmErrBadCall in R2
    LD      R10, 6
    CALL_EXPORT 4
    EXPECT_R1 0
    LDI     R13, PmErrBadCall
    BNE     R2, R13, _fail

    LDI     R1, 0x600D
    TRAP    0                           ; All right: psim shows R1

_fail:
    LD      R1, R10                     ; The failed check
    TRAP    15
