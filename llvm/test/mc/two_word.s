; RUN: llvm-mc -triple=particle-none-elf -show-encoding < %s | FileCheck %s

; 2-word (32-bit, little-endian: Word 0 at PC, Word 1 at PC + 2)
; CHECK: ldi r1, 4660       ; encoding: [0x01,0x07,0x34,0x12]
ldi r1, 0x1234
; CHECK: ldis r2, -256      ; encoding: [0x02,0x08,0x00,0xff]
ldis r2, -256
; CHECK: lea r3, 16         ; encoding: [0x03,0x09,0x10,0x00]
lea r3, 16
; CHECK: bextr r1, r2, 4, 8 ; encoding: [0x12,0x8d,0x04,0x01]
bextr r1, r2, 4, 8
; CHECK: sbextr r1, r2, 20, 12 ; encoding: [0x12,0x8d,0x94,0x81]
sbextr r1, r2, 20, 12
; CHECK: bra 8              ; encoding: [0x00,0xcc,0x08,0x00]
bra 8
; CHECK: bra.z r1, -4       ; encoding: [0x10,0xbc,0xfc,0xff]
bra.z r1, -4
; CHECK: beq r1, r2, 6      ; encoding: [0x12,0xce,0x06,0x00]
beq r1, r2, 6
; CHECK: bne r1, r2, 6      ; encoding: [0x12,0xcf,0x06,0x00]
bne r1, r2, 6
