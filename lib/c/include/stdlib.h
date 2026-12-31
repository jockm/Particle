#ifndef _PARTICLE_STDLIB_H
#define _PARTICLE_STDLIB_H

#include "stddef.h"

void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *ptr, size_t size);
void  free(void *ptr);

long   strtol(const char *s, char **endptr, int base);
double strtod(const char *s, char **endptr);
int    atoi(const char *s);
double atof(const char *s);
char  *itoa(int value, char *str, int base);

#define RAND_MAX 0x7FFFFFFF

int    abs(int x);
int    rand(void);
void   srand(unsigned int seed);

void   exit(int status);
void   abort(void);

#endif
