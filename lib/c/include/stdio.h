#ifndef _PARTICLE_STDIO_H
#define _PARTICLE_STDIO_H

#include "stddef.h"
#include "stdarg.h"

#ifndef EOF
#define EOF (-1)
#endif
#ifndef FOPEN_MAX
#define FOPEN_MAX 16
#endif
#ifndef FILENAME_MAX
#define FILENAME_MAX 256
#endif
#ifndef BUFSIZ
#define BUFSIZ 1024
#endif

typedef struct _ParticleFile {
    int fd;
    int eof;
    int err;
    int pushback;
} FILE;

extern FILE *stdin;
extern FILE *stdout;
extern FILE *stderr;

int putchar(int c);
int puts(const char *s);
int fputc(int c, FILE *f);
int putc(int c, FILE *f);
int fputs(const char *s, FILE *f);
int fgetc(FILE *f);
int getc(FILE *f);
int ungetc(int c, FILE *f);
char *fgets(char *buf, int size, FILE *f);

int feof(FILE *f);
int ferror(FILE *f);
void clearerr(FILE *f);
int fflush(FILE *f);
int fileno(FILE *f);

FILE *fopen(const char *path, const char *mode);
int fclose(FILE *f);
size_t fread(void *ptr, size_t size, size_t nmemb, FILE *f);
size_t fwrite(const void *ptr, size_t size, size_t nmemb, FILE *f);
FILE *popen(const char *cmd, const char *mode);
int pclose(FILE *f);
FILE *freopen(const char *path, const char *mode, FILE *f);
int fseek(FILE *f, long offset, int whence);
long ftell(FILE *f);
void rewind(FILE *f);

#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2

int printf(const char *fmt, ...);
int vprintf(const char *fmt, va_list ap);
int fprintf(FILE *f, const char *fmt, ...);
int vfprintf(FILE *f, const char *fmt, va_list ap);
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
