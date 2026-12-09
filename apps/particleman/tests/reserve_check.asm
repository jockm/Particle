; apps/particleman/tests/reserve_check.asm
; Checks pasm's .reserve (make test-particleman-abi): the labels on a
; .reserve line get room after the image (__image_end), in the order of the
; lines and rounded up to a word, wherever the line is; the code after it
; does not move; and nothing is added to the image. A wrong address runs a
; TRAP 15, which psim reports as a failure.

.include "lib/common.inc"

.org 0x00000100
    LOAD32  R2, __image_end
    LOAD32  R1, _first
    SUB     R1, R2
    BRA.NZ  R1, Fail            ; _first: the image's end
_first: .reserve 5              ; In the middle of the code
    LOAD32  R1, _second
    SUB     R1, R2
    SUB     R1, 8
    BRA.NZ  R1, Fail            ; _second: 5 bytes rounded up to 8 after it
    LOAD32  R1, _third
    SUB     R1, R2
    SUB     R1, 12
    BRA.NZ  R1, Fail            ; _third: after _second's word
    LOAD32  R1, _second         ; The room works as memory
    LOAD32  R3, 0x12345678
    ST32    (R1), R3
    LD32    R4, (R1)
    SUB     R4, R3
    BRA.NZ  R4, Fail
    LOAD32  R1, End             ; Nothing after End is in the image
    ADD     R1, 3
    SHIFTR  R1, 2
    SHIFTL  R1, 2
    SUB     R1, R2
    BRA.NZ  R1, Fail
    TRAP    0
Fail:
    TRAP    15
_second: .reserve 4
_third: .reserve 0
End:
