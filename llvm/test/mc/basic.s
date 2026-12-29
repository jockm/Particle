; RUN: llvm-mc -triple=particle-none-elf -show-encoding < %s | FileCheck %s

; CHECK: ld r0, r0          ; encoding: [0x00,0x00]
nop
; CHECK: ld r1, 5           ; encoding: [0x15,0x01]
ld r1, 5
; CHECK: ld r2, -3          ; encoding: [0x23,0x03]
ld r2, -3
; CHECK: ld r14, 200        ; encoding: [0xc8,0x02]
ld r14, 200
; CHECK: add r1, r2         ; encoding: [0x12,0x40]
add r1, r2
; CHECK: sub r3, 4          ; encoding: [0x34,0x45]
sub r3, 4
; CHECK: neg r4             ; encoding: [0x40,0x48]
neg r4
; CHECK: ld32 r1, (r2)      ; encoding: [0x12,0x30]
ld32 r1, (r2)
; CHECK: st32 (--sp), r14   ; encoding: [0xfe,0x38]
st32 (--sp), lr
; CHECK: ld32 r14, (sp++)   ; encoding: [0xef,0x32]
ld32 lr, (sp++)
; CHECK: jtbl r1, 4         ; encoding: [0x11,0x81]
jtbl r1, 4
; CHECK: trap 15            ; encoding: [0x0f,0xa3]
trap 15
; CHECK: reti               ; encoding: [0x00,0xe3]
reti
; CHECK: ei                 ; encoding: [0x00,0xe8]
ei
; CHECK: di                 ; encoding: [0x00,0xe9]
di
; CHECK: wait               ; encoding: [0x00,0xea]
wait
; CHECK: halt               ; encoding: [0x00,0xeb]
halt
; CHECK: cpuinfo r1, 6      ; encoding: [0x16,0xec]
cpuinfo r1, 6
