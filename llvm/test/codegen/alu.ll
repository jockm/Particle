; RUN: llc -mtriple=particle-none-elf < %s | FileCheck %s

; CHECK-LABEL: add_regs:
; CHECK: add r1, r2
; CHECK: jmp r14, r0
define i32 @add_regs(i32 %a, i32 %b) {
  %r = add i32 %a, %b
  ret i32 %r
}

; CHECK-LABEL: add_imm16:
; CHECK: ldi
; CHECK: add
define i32 @add_imm16(i32 %a) {
  %r = add i32 %a, 4660
  ret i32 %r
}

; CHECK-LABEL: bit_ops:
; CHECK: and r1, r2
; CHECK: or
; CHECK: xor
define i32 @bit_ops(i32 %a, i32 %b) {
  %x = and i32 %a, %b
  %y = or i32 %x, %a
  %z = xor i32 %y, %b
  ret i32 %z
}
