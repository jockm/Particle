; RUN: llc -mtriple=particle-none-elf < %s | FileCheck %s

; CHECK-LABEL: pick_zero:
; CHECK: bra.z
; CHECK: jmp r14, r0
define i32 @pick_zero(i32 %x) {
  %c = icmp eq i32 %x, 0
  br i1 %c, label %is_zero, label %nonzero

is_zero:
  ret i32 42

nonzero:
  ret i32 %x
}

; CHECK-LABEL: call_helper:
; CHECK: rjump
declare i32 @helper(i32 %a)

define i32 @call_helper(i32 %a) {
  %r = call i32 @helper(i32 %a)
  ret i32 %r
}
