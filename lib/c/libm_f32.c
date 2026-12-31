/* Compact pure-C IEEE-754 f32 math library for Particle.
 * Provides both *f and double-named entry points so my_basic.c links cleanly. */

#include "include/math.h"

static const float PI_F = 3.14159265f;
static const float HALF_PI_F = 1.57079633f;

float fabsf(float x) { return x < 0.0f ? -x : x; }

float floorf(float x) {
    int i = (int)x;
    if (x < (float)i) i--;
    return (float)i;
}

float ceilf(float x) {
    int i = (int)x;
    if (x > (float)i) i++;
    return (float)i;
}

float fmodf(float x, float y) {
    if (y == 0.0f) return 0.0f;
    int q = (int)(x / y);
    return x - (float)q * y;
}

float sqrtf(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 16; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

float expf(float x) {
    if (x < -20.0f) return 0.0f;
    if (x > 20.0f) x = 20.0f;
    float sum = 1.0f;
    float term = 1.0f;
    for (int i = 1; i <= 20; i++) {
        term = term * x / (float)i;
        sum += term;
    }
    return sum;
}

float logf(float x) {
    if (x <= 0.0f) return -1e30f;
    int k = 0;
    while (x > 1.5f) { x *= 0.5f; k++; }
    while (x < 0.75f) { x *= 2.0f; k--; }
    float y = (x - 1.0f) / (x + 1.0f);
    float y2 = y * y;
    float term = y;
    float sum = y;
    for (int i = 3; i <= 19; i += 2) {
        term *= y2;
        sum += term / (float)i;
    }
    return 2.0f * sum + (float)k * 0.69314718f;
}

float log10f(float x) { return logf(x) * 0.43429448f; }

float powf(float x, float y) {
    if (y == 0.0f) return 1.0f;
    if (x == 0.0f) return 0.0f;
    int iy = (int)y;
    if ((float)iy == y && iy >= 0 && iy <= 32) {
        float res = 1.0f;
        for (int i = 0; i < iy; i++) res *= x;
        return res;
    }
    if (x < 0.0f) return 0.0f;
    return expf(y * logf(x));
}

float sinf(float x) {
    float two_pi = 2.0f * PI_F;
    while (x > PI_F) x -= two_pi;
    while (x < -PI_F) x += two_pi;
    float x2 = x * x;
    float term = x;
    float sum = x;
    for (int i = 3; i <= 13; i += 2) {
        term = -term * x2 / (float)(i * (i - 1));
        sum += term;
    }
    return sum;
}

float cosf(float x) { return sinf(x + HALF_PI_F); }

float tanf(float x) {
    float c = cosf(x);
    if (fabsf(c) < 1e-6f) return 0.0f;
    return sinf(x) / c;
}

float atanf(float x) {
    int neg = 0;
    if (x < 0.0f) { x = -x; neg = 1; }
    int inv = 0;
    if (x > 1.0f) { x = 1.0f / x; inv = 1; }
    float x2 = x * x;
    float term = x;
    float sum = x;
    for (int i = 3; i <= 15; i += 2) {
        term = -term * x2;
        sum += term / (float)i;
    }
    if (inv) sum = HALF_PI_F - sum;
    return neg ? -sum : sum;
}

float asinf(float x) {
    if (x >= 1.0f) return HALF_PI_F;
    if (x <= -1.0f) return -HALF_PI_F;
    return atanf(x / sqrtf(1.0f - x * x));
}

float acosf(float x) { return HALF_PI_F - asinf(x); }

/* Double-named wrappers (ll2pasm treats fpext/fptrunc as f32 pass-through). */
double fabs(double x) { return (double)fabsf((float)x); }
double floor(double x) { return (double)floorf((float)x); }
double ceil(double x) { return (double)ceilf((float)x); }
double fmod(double x, double y) { return (double)fmodf((float)x, (float)y); }
double sqrt(double x) { return (double)sqrtf((float)x); }
double exp(double x) { return (double)expf((float)x); }
double log(double x) { return (double)logf((float)x); }
double log10(double x) { return (double)log10f((float)x); }
double pow(double x, double y) { return (double)powf((float)x, (float)y); }
double sin(double x) { return (double)sinf((float)x); }
double cos(double x) { return (double)cosf((float)x); }
double tan(double x) { return (double)tanf((float)x); }
double asin(double x) { return (double)asinf((float)x); }
double acos(double x) { return (double)acosf((float)x); }
double atan(double x) { return (double)atanf((float)x); }
