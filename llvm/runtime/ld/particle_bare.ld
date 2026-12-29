/* Bare-metal linker script for Particle (particle-none-elf).
 *
 * Memory map (byte-addressed, little-endian):
 *   0x0000 - 0x00FF : Zero page (trap words at 0x00F4, 0x00F8)
 *   0x0100 - 0x01FF : Direct-stride vector table (16 vectors x 16 bytes)
 *   0x0200 +        : .text, .rodata, .data, .bss, then heap
 */

ENTRY(_start)

MEMORY {
  RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 128K
}

__stack_top = DEFINED(__stack_top) ? __stack_top : 0x00010000;

SECTIONS {
  .vectors 0x00000100 : ALIGN(16) {
    KEEP(*(.vectors))
  } > RAM

  .text 0x00000200 : ALIGN(4) {
    *(.text.start)
    *(.text .text.*)
    *(.rodata .rodata.*)
  } > RAM

  .init_array : ALIGN(4) {
    __init_array_start = .;
    KEEP(*(SORT(.init_array.*)))
    KEEP(*(.init_array))
    __init_array_end = .;
  } > RAM

  .data : ALIGN(4) {
    *(.data .data.*)
  } > RAM

  .bss (NOLOAD) : ALIGN(4) {
    __bss_start = .;
    *(.bss .bss.*)
    *(COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > RAM

  __heap_start = ALIGN(4);
}
