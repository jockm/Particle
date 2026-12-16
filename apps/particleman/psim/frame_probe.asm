; =============================================================================
; File: apps/particleman/psim/frame_probe.asm
; The probe of psim's frame device (PM-700; make test-particleman-psim): on a
; core with the device on channel 0, in the MAC's frame format (boards.md 3.3:
; a header word, then the frame's bytes after two bytes of padding, four to a
; word, the first in bits 31:24). It asks for 10.0.2.2 by ARP as 02:00:00:00:
; 00:10, 10.0.2.15, and checks that the host answers it; then it sends back
; the first UDP datagram that arrives, its Ethernet and IP addresses and its
; UDP ports swapped (so the IP checksum still holds), and stops (TRAP 0).
; A wrong ARP answer stops it with TRAP 15.
; =============================================================================

.include "lib/vectors.inc"

.define FrameChannel 0
.define Buf 0x1400                      ; a frame's words

    VECTOR_TABLE _main

_main:
    LD      R2, FrameChannel
    ; ---- The ARP request: 42 bytes, 11 words ----
    LDI     R1, 42
    FIFO.W  R1, R2
    LOAD32  R10, _arp_request
    LDI     R4, 11
_arp_out:
    LD32    R1, (R10)
    FIFO.W  R1, R2
    ADD     R10, 4
    SUB     R4, 1
    BBRA.NZ R4, _arp_out
    ; ---- The answer: opcode 2, from the host's MAC, 02:00:00:00:00:02 ----
    RCALL   _read_frame                 ; R5: the length
    LOAD32  R10, Buf + 20               ; Word 5: the opcode in bits 15:0
    LD32    R1, (R10)
    LOAD32  R3, 0xFFFF
    AND     R1, R3
    SUB     R1, 2
    FBRA.Z  R1, _ok1
    TRAP    15
_ok1:
    ADD     R10, 4                      ; Word 6: the sender's MAC, bytes 0-3
    LD32    R1, (R10)
    LOAD32  R3, 0x02000000
    SUB     R1, R3
    FBRA.Z  R1, _ok2
    TRAP    15
_ok2:
    ADD     R10, 4                      ; Word 7: bytes 4 and 5 in bits 31:16
    LD32    R1, (R10)
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    SUB     R1, 2
    FBRA.Z  R1, _ok3
    TRAP    15
_ok3:
    ; ---- The first UDP datagram, sent back ----
    RCALL   _read_frame                 ; R5: the length
    LOAD32  R10, Buf
    LD32    R6, (R10)                   ; w0: pad pad d0 d1
    ADD     R10, 4
    LD32    R7, (R10)                   ; w1: d2 d3 d4 d5
    ADD     R10, 4
    LD32    R8, (R10)                   ; w2: s0 s1 s2 s3
    ADD     R10, 4
    LD32    R9, (R10)                   ; w3: s4 s5 type
    LOAD32  R10, Buf
    LD      R1, R8                      ; new w0: 0 0 s0 s1
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    ST32    (R10), R1
    ADD     R10, 4
    LD      R1, R8                      ; new w1: s2 s3 s4 s5
    SHIFTL  R1, 8
    SHIFTL  R1, 8
    LD      R3, R9
    SHIFTR  R3, 8
    SHIFTR  R3, 8
    OR      R1, R3
    ST32    (R10), R1
    ADD     R10, 4
    LD      R1, R6                      ; new w2: d0 d1 d2 d3
    SHIFTL  R1, 8
    SHIFTL  R1, 8
    LD      R3, R7
    SHIFTR  R3, 8
    SHIFTR  R3, 8
    OR      R1, R3
    ST32    (R10), R1
    ADD     R10, 4
    LD      R1, R7                      ; new w3: d4 d5 type
    SHIFTL  R1, 8
    SHIFTL  R1, 8
    LOAD32  R3, 0xFFFF
    AND     R9, R3
    OR      R1, R9
    ST32    (R10), R1
    LOAD32  R10, Buf + 28               ; w7 and w8: the IP addresses
    LD32    R6, (R10)
    ADD     R10, 4
    LD32    R7, (R10)
    ST32    (R10), R6
    SUB     R10, 4
    ST32    (R10), R7
    ADD     R10, 8                      ; w9: the ports
    LD32    R1, (R10)
    LD      R3, R1
    SHIFTL  R1, 8
    SHIFTL  R1, 8
    SHIFTR  R3, 8
    SHIFTR  R3, 8
    OR      R1, R3
    ST32    (R10), R1
    ; Out: the length, then ceil((length + 2) / 4) words
    FIFO.W  R5, R2
    LD      R4, R5
    ADD     R4, 5
    SHIFTR  R4, 2
    LOAD32  R10, Buf
_echo_out:
    LD32    R1, (R10)
    FIFO.W  R1, R2
    ADD     R10, 4
    SUB     R4, 1
    BBRA.NZ R4, _echo_out
    TRAP    0

; Reads a frame from the device into Buf: R5 its length (no FCS). Uses R1,
; R4 and R10, and keeps R14 (the return address).
_read_frame:
    FIFO.R  R1, R2                      ; The header: words in 31:16
    LDI     R4, 0xFFFF                  ; (LDI, not LOAD32: that uses R14,
    LD      R5, R1                      ; the return address)
    AND     R5, R4
    SHIFTR  R1, 8
    SHIFTR  R1, 8
    LD      R4, R1
    LDI     R10, Buf
_read_word:
    FIFO.R  R1, R2
    ST32    (R10), R1
    ADD     R10, 4
    SUB     R4, 1
    BBRA.NZ R4, _read_word
    RRET

; The ARP request: who has 10.0.2.2? Tell 10.0.2.15 (02:00:00:00:00:10)
    .align  4
_arp_request:
    .word   0x0000FFFF
    .word   0xFFFFFFFF
    .word   0x02000000
    .word   0x00100806
    .word   0x00010800
    .word   0x06040001
    .word   0x02000000
    .word   0x00100A00
    .word   0x020F0000
    .word   0x00000000
    .word   0x0A000202
