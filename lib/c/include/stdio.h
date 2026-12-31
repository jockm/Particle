#ifndef _PARTICLE_STDIO_H
#define _PARTICLE_STDIO_H

#include "stddef.h"
#include "stdarg.h"

#ifndef EOF
#define EOF (-1)
#endif

typedef struct _ParticleFile {
    int fd;
    int eof;
    int err;
} FILE;

extern FILE *stdin;
extern FILE *stdout;
extern FILE *stderr;

int putchar(int c);
int puts(const char *s);
int fputc(int c, FILE *f);
int fputs(const char *s, FILE *f);
int fgetc(FILE *f);
char *fgets(char *buf, int size, FILE *f);

int printf(const char *fmt, ...);
int vprintf(const char *fmt, va_list ap);
int fprintf(FILE *f, const char *fmt, ...);
int sprintf(char *buf, const char *fmt, ...);
int vsprintf(char *buf, const char *fmt, va_list ap);
int snprintf(char *buf, size_t n, const char *fmt, ...);
int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap);

/* Minimal ParticleMan formatting helpers over a buffer or pm_write (TRAP 1). */
int pm_fmt_u32(char *out, size_t cap, unsigned int val, unsigned int base, int upper);
int pm_fmt_s32(char *out, size_t cap, int val);

/* Minimal printf-style formatter with up to 4 arguments (no va_arg needed). */
int pm_vfmt(char *out, size_t cap, const char *fmt, const unsigned int *args, size_t nargs);
int pm_print_fmt(const char *fmt, const unsigned int *args, size_t nargs);

#endif
