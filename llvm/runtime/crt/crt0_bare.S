/* Bare-metal startup and direct-stride vector table for Particle.
 *
 * Vector table sits at 0x00000100 (16 bytes per vector, 16 vectors).
 * Vector 0 jumps to _start. All unhandled vectors record PC (0xF4) and
 * vector number (0xF8) and halt via TRAP 15.
 */

  .section .vectors, "ax"
  .globl __vector_table
__vector_table:
  .balign 16
  bra _start                 /* 0: Reset */
  .balign 16
  bra _unexpected_trap       /* 1: Inbound MBOX / user trap */
  .balign 16
  bra _unexpected_trap       /* 2 */
  .balign 16
  bra _unexpected_trap       /* 3 */
  .balign 16
  bra _unexpected_trap       /* 4 */
  .balign 16
  bra _unexpected_trap       /* 5 */
  .balign 16
  bra _unexpected_trap       /* 6 */
  .balign 16
  bra _unexpected_trap       /* 7 */
  .balign 16
  bra _unexpected_trap       /* 8 */
  .balign 16
  bra _unexpected_trap       /* 9 */
  .balign 16
  bra _unexpected_trap       /* 10 */
  .balign 16
  bra _unexpected_trap       /* 11 */
  .balign 16
  bra _unexpected_trap       /* 12 */
  .balign 16
  bra _unexpected_trap       /* 13 */
  .balign 16
  bra _unexpected_trap       /* 14: Misaligned access / odd PC */
  .balign 16
  bra _unexpected_trap       /* 15: Undefined / illegal opcode */

  .section .text.start, "ax"
  .globl _start
_start:
  /* Initialize stack pointer (R15). */
  lea r14, __stack_top
  ld r15, r14

  /* Zero .bss word by word (4-byte aligned in particle_bare.ld). */
  lea r1, __bss_start
  lea r2, __bss_end
1:
  ld r3, r1
  seq r3, r2
  bra.nz r3, 2f
  st32 (r1++), r0
  bra 1b
2:

  /* Call main(0, 0). */
  ld r1, 0
  ld r2, 0
  rcall main

  /* Exit with main's return value in R1. */
  trap 0

_unexpected_trap:
  ldi r13, 0x00F4
  st32 (r13), r14            /* Record faulting/return PC at 0x00F4 */
  trap 15
