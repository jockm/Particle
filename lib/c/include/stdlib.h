#ifndef _PARTICLE_STDLIB_H
#define _PARTICLE_STDLIB_H

#include "stddef.h"

void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *ptr, size_t size);
void  free(void *ptr);

long   strtol(const char *s, char **endptr, int base);
unsigned long strtoul(const char *s, char **endptr, int base);
double strtod(const char *s, char **endptr);
int    atoi(const char *s);
double atof(const char *s);
char  *itoa(int value, char *str, int base);

void  *bsearch(const void *key, const void *base, size_t nmemb, size_t size,
               int (*compar)(const void *, const void *));
void   qsort(void *base, size_t nmemb, size_t size,
             int (*compar)(const void *, const void *));

char  *getenv(const char *name);
int    system(const char *cmd);

#define RAND_MAX 0x7FFFFFFF
#define MB_CUR_MAX 1

int    abs(int x);
int    rand(void);
void   srand(unsigned int seed);
long   random(void);
void   srandom(unsigned int seed);

int    mbtowc(wchar_t *pwc, const char *s, size_t n);
int    wctomb(char *s, wchar_t wc);

void   exit(int status);
void   abort(void);

#endif
