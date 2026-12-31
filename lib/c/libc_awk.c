/* Minimal ISO C99 / POSIX compatibility helpers for onetrueawk/awk on ParticleMan. */
#include "include/errno.h"
#include "include/locale.h"
#include "include/math.h"
#include "include/signal.h"
#include "include/setjmp.h"
#include "include/stddef.h"
#include "include/stdlib.h"
#include "include/string.h"
#include "include/time.h"

static char *g_empty_env[1] = { NULL };
char **environ = g_empty_env;

int setjmp(jmp_buf env) {
    (void)env;
    return 0;
}

void longjmp(jmp_buf env, int val) {
    (void)env;
    exit(val ? val : 1);
}

int errno = 0;

char *strerror(int errnum) {
    switch (errnum) {
    case 0:      return "ok";
    case ENOENT: return "no such file or directory";
    case EACCES: return "permission denied";
    case EINVAL: return "invalid argument";
    case ENOMEM: return "out of memory";
    case EDOM:   return "math domain error";
    case ERANGE: return "math range error";
    default:     return "error";
    }
}

int strncasecmp(const char *a, const char *b, size_t n) {
    for (size_t i = 0; i < n; i++) {
        unsigned char ca = (unsigned char)a[i];
        unsigned char cb = (unsigned char)b[i];
        if (ca >= 'A' && ca <= 'Z') ca += 32;
        if (cb >= 'A' && cb <= 'Z') cb += 32;
        if (ca != cb) return (int)ca - (int)cb;
        if (ca == 0) return 0;
    }
    return 0;
}

char *strdup(const char *s) {
    if (s == NULL) return NULL;
    size_t n = strlen(s) + 1;
    char *p = (char *)malloc(n);
    if (p != NULL) memcpy(p, s, n);
    return p;
}

unsigned long strtoul(const char *s, char **endptr, int base) {
    return (unsigned long)strtol(s, endptr, base);
}

void *bsearch(const void *key, const void *base, size_t nmemb, size_t size,
              int (*compar)(const void *, const void *)) {
    const unsigned char *b = (const unsigned char *)base;
    size_t lo = 0, hi = nmemb;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        const void *elem = b + mid * size;
        int cmp = compar(key, elem);
        if (cmp < 0) hi = mid;
        else if (cmp > 0) lo = mid + 1;
        else return (void *)elem;
    }
    return NULL;
}

static void swap_bytes(unsigned char *a, unsigned char *b, size_t size) {
    for (size_t i = 0; i < size; i++) {
        unsigned char t = a[i];
        a[i] = b[i];
        b[i] = t;
    }
}

void qsort(void *base, size_t nmemb, size_t size,
           int (*compar)(const void *, const void *)) {
    unsigned char *b = (unsigned char *)base;
    if (nmemb < 2 || size == 0) return;
    /* Simple in-place shell/insertion sort (tiny stack, fast on small tables). */
    for (size_t i = 1; i < nmemb; i++) {
        size_t j = i;
        while (j > 0 && compar(b + (j - 1) * size, b + j * size) > 0) {
            swap_bytes(b + (j - 1) * size, b + j * size, size);
            j--;
        }
    }
}

static struct lconv g_lconv = { ".", "", "" };

char *setlocale(int category, const char *locale) {
    (void)category;
    (void)locale;
    return "C";
}

struct lconv *localeconv(void) {
    return &g_lconv;
}

sig_handler_t signal(int sig, sig_handler_t handler) {
    (void)sig;
    (void)handler;
    return SIG_DFL;
}

char *getenv(const char *name) {
    (void)name;
    return NULL;
}

int system(const char *cmd) {
    (void)cmd;
    return -1;
}

int mbtowc(wchar_t *pwc, const char *s, size_t n) {
    if (s == NULL) return 0;
    if (n == 0) return -1;
    if (*s == 0) {
        if (pwc != NULL) *pwc = 0;
        return 0;
    }
    if (pwc != NULL) *pwc = (unsigned char)*s;
    return 1;
}

int wctomb(char *s, wchar_t wc) {
    if (s == NULL) return 0;
    if (wc < 0 || wc > 255) return -1;
    *s = (char)wc;
    return 1;
}

void srandom(unsigned int seed) { srand(seed); }
long random(void) { return (long)rand(); }

time_t time(time_t *t) {
    if (t != NULL) *t = 0;
    return 0;
}

double modf(double x, double *iptr) {
    double ip = (x >= 0.0) ? floor(x) : ceil(x);
    if (iptr != NULL) *iptr = ip;
    return x - ip;
}

double atan2(double y, double x) {
    if (x > 0.0) return atan(y / x);
    if (x < 0.0 && y >= 0.0) return atan(y / x) + 3.141592653589793;
    if (x < 0.0 && y < 0.0) return atan(y / x) - 3.141592653589793;
    if (y > 0.0) return 1.5707963267948966;
    if (y < 0.0) return -1.5707963267948966;
    return 0.0;
}

double frexp(double x, int *exp) {
    int e = 0;
    double ax = x < 0.0 ? -x : x;
    if (ax != 0.0) {
        while (ax >= 1.0) { ax *= 0.5; e++; }
        while (ax < 0.5)  { ax *= 2.0; e--; }
    }
    if (exp != NULL) *exp = e;
    return x < 0.0 ? -ax : ax;
}

double ldexp(double x, int exp) {
    while (exp > 0) { x *= 2.0; exp--; }
    while (exp < 0) { x *= 0.5; exp++; }
    return x;
}
