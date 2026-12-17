; conflicts: what direct-mapped caches with 16-byte lines and 4 KiB each
; (ParticleManCaches) must get right, checked against psim
; (hdl/particleman/test/caches_test.dart):
;   * data 4 KiB apart, at the same index: each load replaces the other's line;
;     stores write through, so what is read back is what was written
;   * code 4 KiB apart, at the same index, calling each other
;   * a two-word instruction across a line's end (its second word in the
;     next line), run when that line isn't there
;   * TAS on a line that isn't there: the old value, then the new one
;   * code rewritten after it ran from the cache, then run again
; check-memory: 0x8000 48
; check-memory: 0x9000 16
; check-memory: 0xA000 16
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    ; data at the same index, 4 KiB apart
    LDI     R10, 0x8000
    LDI     R11, 0x9000
    LDI     R12, 0xA000
    LD      R1, 1
    LD      R2, 2
    LD      R3, 3
    LD      R6, 12
_data:
    ST32    (R10), R1
    ST32    (R11), R2
    ST32    (R12), R3
    LD32    R4, (R10)
    LD32    R5, (R11)
    ADD     R4, R5
    LD32    R5, (R12)
    ADD     R4, R5
    ADD     R1, R4
    ADD     R2, 1
    ADD     R3, R1
    SUB     R6, 1
    BBRA.NZ R6, _data
    LDI     R10, 0x8004
    ST32    (R10++), R1
    ST32    (R10++), R2
    ST32    (R10++), R3
    ; code 4 KiB apart, calling each other
    LD      R7, 0
    LD      R6, 5
_calls:
    LDI     R14, _far1
    JMP     R14, R13
    LDI     R14, _far2
    JMP     R14, R13
    SUB     R6, 1
    BBRA.NZ R6, _calls
    ST32    (R10++), R7
    ; TAS on a line not there (0x8100 hasn't been touched)
    LDI     R12, 0x8100
    LD      R8, 9
    TAS     (R12), R8       ; R8 = 0 (the old value), memory = 9
    LD32    R9, (R12)       ; 9
    ADD     R9, R8
    ST32    (R10++), R9
    ; a two-word instruction across a line's end
    LDI     R14, _cross
    JMP     R14, R13
_back:
    ST32    (R10++), R5
    ; code rewritten after it ran: _patch adds 1, then 7
    LD      R7, 0
    LDI     R14, _patch
    JMP     R14, R13
    LDI     R12, _new
    LD16    R1, (R12)
    LDI     R12, _patch
    ST16    (R12), R1
    LDI     R14, _patch
    JMP     R14, R13
    ST32    (R10++), R7
_halt:
    BBRA    _halt

.org 0x0400
_far1:
    ADD     R7, 3
    JMP     R13, R0
.org 0x0500
_patch:
    ADD     R7, 1
    JMP     R13, R0
_new:
    ADD     R7, 7
.org 0x0600
    LD      R0, 0
    LD      R0, 0
    LD      R0, 0
    LD      R0, 0
    LD      R0, 0
    LD      R0, 0
    LD      R0, 0
_cross:
    LDI     R5, 0x1234      ; at 0x60E: its second word is at 0x610
    LDI     R14, _back
    JMP     R14, R0
.org 0x1400
_far2:
    ADD     R7, 5
    JMP     R13, R0
