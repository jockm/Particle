; apps/particleman/mbox/mbox_sender.asm
; Core 1 of mbox_test.json: sends 1 to 3000 to core 0, the odd ones on MBOX
; vector 5 and the even ones on vector 2, with a pause of changing length
; between two (mbox_receiver.act).
.include "lib/vectors.inc"
    VECTOR_TABLE _main
_main:
    LDI     R2, 3000
    LD      R3, 1
_send:
    LD      R4, R3
    LD      R5, 1
    AND     R4, R5
    BRA.Z   R4, _even
    MBOX    R3, 5
    BRA     _sent
_even:
    MBOX    R3, 2
_sent:
    ADD     R3, 1
    LD      R4, R3
    LDI     R5, 0x7FF
    AND     R4, R5
    ADD     R4, 1
_pause:
    SUB     R4, 1
    BBRA.NZ R4, _pause
    SUB     R2, 1
    BRA.NZ  R2, _send
    LD      R1, 0
    TRAP    0
