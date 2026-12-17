; The sieve by hand (Road to fast Action, 1.2): the same work as
; apps/bench/sieve.act, 600 flags on the stack and the bounds check kept on
; every store, with the locals in R5 to R10: what the compiler could reach.
; R1 = the primes below 600 (109). make bench-action runs it beside
; sieve.act. (Not in apps/bench itself, so make bench-ghz's set stays.)
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LDI     R14, 600
    SUB     R15, R14
    LD      R7, R15          ; base
    LDI     R6, 600          ; n
    ; for i in 0..n: flags[i] = 1
    LD      R5, 0
    LD      R1, 1
_fill:
    LD      R11, R5
    SLT     R11, R6
    FBRA.NZ R11, _ok1
    JUMP    _bad
_ok1:
    LD      R12, R7
    ADD     R12, R5
    ST8     (R12), R1
    ADD     R5, 1
    LD      R11, R5
    SLT     R11, R6
    BBRA.NZ R11, _fill
    ST8     (R7), R0
    LD      R12, R7
    ADD     R12, 1
    ST8     (R12), R0
    LD      R9, 0            ; c
    LD      R8, 2            ; i
_outer:
    LD      R11, R8
    SLT     R11, R6
    FBRA.NZ R11, _ok2
    JUMP    _done
_ok2:
    LD      R12, R7
    ADD     R12, R8
    LD8     R1, (R12)
    FBRA.Z  R1, _next
    ADD     R9, 1
    LD      R5, R8
    ADD     R5, R8           ; j = i + i
_inner:
    LD      R11, R5
    SLT     R11, R6          ; j < n (and the bounds check)
    FBRA.Z  R11, _next
    LD      R12, R7
    ADD     R12, R5
    ST8     (R12), R0
    ADD     R5, R8
    JUMP    _inner
_next:
    ADD     R8, 1
    JUMP    _outer
_done:
    LD      R1, R9
    HALT
_bad:
    TRAP    15
