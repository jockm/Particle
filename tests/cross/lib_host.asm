; Minimal host to verify a C-compiled ParticleMan PIC library (--type library).
; Tests exports 0 (add), 1 (sum5 with 5th arg on stack), 2 (sub_val),
; and out-of-range index 3 returning PmErrBadCall (32) in R2.

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

.ifndef PmLibraryAt
.define PmLibraryAt 0x2000
.endif

.macro CALL_EXPORT index
    LOAD32  R13, PmLibraryAt + PmImageEntryBranchOffset
    LDI     R12, %index
    JMP     R13, R14
.endmacro

.macro EXPECT_R1 value
    LDI     R13, %value
    BNE     R1, R13, _fail
.endmacro

.org TRAP_TABLE_BASE
_vector_reset:
    LOAD32  R15, 0x00010000

    ; Check 1: add(40, 2) == 42
    LD      R10, 1
    LDI     R1, 40
    LD      R2, 2
    CALL_EXPORT 0
    EXPECT_R1 42

    ; Check 2: sum5(1, 2, 3, 4, 5) == 1+2+3+4+10 == 20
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
    EXPECT_R1 20

    ; Check 3: sub_val(100, 58) == 42
    LD      R10, 3
    LDI     R1, 100
    LDI     R2, 58
    CALL_EXPORT 2
    EXPECT_R1 42

    ; Check 4: out-of-range export index 3 -> R1=0, R2=PmErrBadCall
    LD      R10, 4
    CALL_EXPORT 3
    EXPECT_R1 0
    LDI     R13, PmErrBadCall
    BNE     R2, R13, _fail

    LDI     R1, 0x600D
    TRAP    0

_fail:
    LD      R1, R10
    TRAP    15
