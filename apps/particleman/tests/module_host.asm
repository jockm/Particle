; =============================================================================
; File: apps/particleman/tests/module_host.asm
; The host for the module tests (make test-particleman-modules): it calls the
; mini program placed at PmModuleAt (a pasm define) through its entry branch,
; then ends the run with TRAP 0, so psim shows ModuleMain's result in R1.
; =============================================================================

.include "lib/common.inc"
.include "lib/particleman/abi/abi.inc"

; Given with -D; the default is for pasm_lint, which pbuild runs without the -D
.ifndef PmModuleAt
.define PmModuleAt 0x2000
.endif

.org TRAP_TABLE_BASE
_vector_reset:
    LOAD32  R15, 0x00010000                         ; The stack
    LOAD32  R13, PmModuleAt + PmImageEntryBranchOffset
    JMP     R13, R14                                ; Call the module; it returns with RRET
    TRAP    0                                       ; End the run: psim shows R1
