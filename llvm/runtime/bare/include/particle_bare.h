/* Bare-metal hardware helper header for Particle (particle-none-elf). */

#ifndef PARTICLE_BARE_H
#define PARTICLE_BARE_H

#include <stdint.h>

/* CPUINFO item indices (particle_spec.md 4.10). */
#define CPUINFO_ID        0
#define CPUINFO_VERSION   1
#define CPUINFO_CORE_ID   2
#define CPUINFO_TCM_BYTES 3
#define CPUINFO_CLOCK_KHZ 4
#define CPUINFO_COUNTS    5
#define CPUINFO_CAPS0     6
#define CPUINFO_CAPS1     7

/* Network Interface and conductor MMIO addresses (SPEC.md 2). */
#define NI_FLUSH          ((volatile uint32_t *)0xFFFFFF00u)
#define NI_MBOX_VALUE     ((volatile uint32_t *)0xFFFFFF04u)
#define NI_MBOX_SOURCE    ((volatile uint32_t *)0xFFFFFF08u)
#define NI_CONFIG         ((volatile uint32_t *)0xFFFFFF0Cu)
#define NI_RESET          ((volatile uint32_t *)0xFFFFFF10u)
#define CONSOLE_DATA      ((volatile uint32_t *)0xF0000050u)
#define CONSOLE_STATUS    ((volatile uint32_t *)0xF0000054u)

static inline void particle_fifo_write(uint32_t ch, uint32_t val) {
  __asm__ volatile("fifo.w %0, %1" : : "r"(val), "r"(ch));
}

static inline uint32_t particle_fifo_read(uint32_t ch) {
  uint32_t val;
  __asm__ volatile("fifo.r %0, %1" : "=r"(val) : "r"(ch));
  return val;
}

static inline uint32_t particle_fifo_stat(uint32_t ch) {
  uint32_t val;
  __asm__ volatile("fifo.stat %0, %1" : "=r"(val) : "r"(ch));
  return val;
}

static inline void particle_mbox_send(uint32_t val, uint32_t core_and_vec) {
  __asm__ volatile("mbox %0, %1" : : "r"(val), "r"(core_and_vec));
}

static inline void particle_ei(void) {
  __asm__ volatile("ei" : : : "memory");
}

static inline void particle_di(void) {
  __asm__ volatile("di" : : : "memory");
}

static inline void particle_wait(void) {
  __asm__ volatile("wait" : : : "memory");
}

static inline void particle_halt(void) {
  __asm__ volatile("halt" : : : "memory");
}

static inline void particle_putc(char c) {
  particle_fifo_write(0, (uint32_t)(uint8_t)c);
}

static inline void particle_puts(const char *s) {
  while (*s) {
    particle_putc(*s++);
  }
}

#endif /* PARTICLE_BARE_H */
