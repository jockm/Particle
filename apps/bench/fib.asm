; Benchmark: recursive Fibonacci (core level; road_to_ghz.md 570).
; fib(17), each call through RCALL and RRET with the link and arguments on
; the stack: calls, returns and stack traffic. R1 = fib(17) = 1597.
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LOAD32  R15, 0x00010000
    LD      R1, 15
    ADD     R1, 2
    RCALL   _fib
    HALT

; R1 = fib(R1)
_fib:
    LD      R6, R1
    SLT     R6, 2
    FBRA.Z  R6, _rec
    RRET
_rec:
    PUSH32  R14
    PUSH32  R1
    SUB     R1, 1
    RCALL   _fib                ; fib(n - 1)
    POP32   R2                  ; n
    PUSH32  R1
    LD      R1, R2
    SUB     R1, 2
    RCALL   _fib                ; fib(n - 2)
    POP32   R2
    ADD     R1, R2
    POP32   R14
    RRET
