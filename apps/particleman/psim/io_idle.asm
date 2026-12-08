; =============================================================================
; File: apps/particleman/psim/io_idle.asm
; The I/O core of the reset test: nothing to do, so it halts.
; =============================================================================

.include "lib/vectors.inc"

    VECTOR_TABLE _main

_main:
    HALT
