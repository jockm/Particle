/* ParticleMan worker program linker script (particle-particleman-elf).
 *
 * Worker memory map (SPEC.md 5):
 *   0x0000 - 0x0027 : Worker stub zero page (DO NOT TOUCH)
 *   0x0028 - 0x00F3 : Program fast globals (optional)
 *   0x1000 +        : 68-byte PmImageHeader, code, rodata, data, BSS, heap
 */

ENTRY(_start)

MEMORY {
  WORKER (rwx) : ORIGIN = 0x00001000, LENGTH = 8M - 4K
}

SECTIONS {
  .pm_header 0x00001000 : ALIGN(4) {
    KEEP(*(.pm_header))
  } > WORKER

  .text : ALIGN(4) {
    *(.text.start)
    *(.text .text.*)
    *(.rodata .rodata.*)
  } > WORKER

  .data : ALIGN(4) {
    *(.data .data.*)
  } > WORKER

  .bss (NOLOAD) : ALIGN(4) {
    __bss_start = .;
    *(.bss .bss.*)
    *(COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > WORKER

  __heap_start = ALIGN(4);
}
