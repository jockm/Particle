#ifndef _PARTICLE_STDIO_H
#define _PARTICLE_STDIO_H

#include "stddef.h"

int putchar(int c);
int puts(const char *s);

/* Minimal ParticleMan formatting helpers over a buffer or pm_write (TRAP 1). */
int pm_fmt_u32(char *out, size_t cap, unsigned int val, unsigned int base, int upper);
int pm_fmt_s32(char *out, size_t cap, int val);

/* Minimal printf-style formatter with up to 4 arguments (no va_arg needed). */
int pm_vfmt(char *out, size_t cap, const char *fmt, const unsigned int *args, size_t nargs);
int pm_print_fmt(const char *fmt, const unsigned int *args, size_t nargs);

#endif
