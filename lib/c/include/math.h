#ifndef _PARTICLE_MATH_H
#define _PARTICLE_MATH_H

float  fabsf(float x);
float  floorf(float x);
float  ceilf(float x);
float  sqrtf(float x);
float  powf(float x, float y);
float  fmodf(float x, float y);
float  sinf(float x);
float  cosf(float x);
float  tanf(float x);
float  asinf(float x);
float  acosf(float x);
float  atanf(float x);
float  expf(float x);
float  logf(float x);
float  log10f(float x);

double fabs(double x);
double floor(double x);
double ceil(double x);
double sqrt(double x);
double pow(double x, double y);
double fmod(double x, double y);
double sin(double x);
double cos(double x);
double tan(double x);
double asin(double x);
double acos(double x);
double atan(double x);
#ifndef HUGE_VAL
#define HUGE_VAL (__builtin_huge_val())
#endif
#ifndef INFINITY
#define INFINITY (__builtin_inff())
#endif
#ifndef NAN
#define NAN (__builtin_nanf(""))
#endif

#ifndef isnan
#define isnan(x) __builtin_isnan(x)
#endif
#ifndef isinf
#define isinf(x) __builtin_isinf(x)
#endif
#ifndef isfinite
#define isfinite(x) __builtin_isfinite(x)
#endif
#ifndef signbit
#define signbit(x) __builtin_signbit(x)
#endif

double modf(double x, double *iptr);
double atan2(double y, double x);
double frexp(double x, int *exp);
double ldexp(double x, int exp);

double exp(double x);
double log(double x);
double log10(double x);

#endif
