/* ParticleMan worker program startup and 68-byte PmImageHeader placeholder.
 *
 * llvm/tools/elf2pm.py fills in EntryBranch, Size, BssBytes, LoadAddress,
 * Entry, and both Sum32 checksums after linking.
 */

  .section .pm_header, "ax"
  .globl __pm_image_header
__pm_image_header:
  .word 0x54524150           /* Magic: "PART" */
  .word 0x00000000           /* EntryBranch (patched by elf2pm.py) */
  .half 1                    /* PmImageFormatVersion */
  .half 2                    /* PmKindProgram */
  .word 0                    /* CapsRequired */
  .half 2                    /* PmAbiVersion */
  .half 0                    /* Flags */
  .word 0                    /* Size (patched by elf2pm.py) */
  .word 0                    /* BssBytes (patched by elf2pm.py) */
  .word 4096                 /* StackBytes */
  .word 0x00001000           /* PmWorkerProgramBase */
  .word 0                    /* Entry offset (patched by elf2pm.py) */
  .word 0                    /* NameOffset */
  .word 0                    /* ExportsOffset */
  .word 0                    /* ImportsOffset */
  .word 0                    /* RelocsOffset */
  .half 0                    /* LibVersionMajor */
  .half 0                    /* LibVersionMinor */
  .word 0                    /* HeaderChecksum (patched by elf2pm.py) */
  .word 0                    /* FileChecksum (patched by elf2pm.py) */

  .section .text.start, "ax"
  .globl _start
_start:
  /* Stub already zeroes BSS and sets R15 (SP) from PmLoadStackTop. */
  ld r1, 0
  ld r2, 0
  rcall main
  /* Exit back to worker stub with main's return value in R1. */
  trap 0
