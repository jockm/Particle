#include "include/string.h"
#include "include/stdlib.h"

void *memcpy(void *dst, const void *src, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    unsigned char v = (unsigned char)c;
    for (size_t i = 0; i < n; i++) {
        d[i] = v;
    }
    return dst;
}

int memcmp(const void *a, const void *b, size_t n) {
    const unsigned char *p = (const unsigned char *)a;
    const unsigned char *q = (const unsigned char *)b;
    for (size_t i = 0; i < n; i++) {
        if (p[i] != q[i]) {
            return (int)p[i] - (int)q[i];
        }
    }
    return 0;
}

size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n] != 0) n++;
    return n;
}

int strcmp(const char *a, const char *b) {
    size_t i = 0;
    while (a[i] != 0 && a[i] == b[i]) i++;
    return (int)(unsigned char)a[i] - (int)(unsigned char)b[i];
}

int strncmp(const char *a, const char *b, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (a[i] != b[i]) return (int)(unsigned char)a[i] - (int)(unsigned char)b[i];
        if (a[i] == 0) return 0;
    }
    return 0;
}

char *strcpy(char *dst, const char *src) {
    size_t i = 0;
    while (src[i] != 0) {
        dst[i] = src[i];
        i++;
    }
    dst[i] = 0;
    return dst;
}

char *strncpy(char *dst, const char *src, size_t n) {
    size_t i = 0;
    while (i < n && src[i] != 0) {
        dst[i] = src[i];
        i++;
    }
    while (i < n) {
        dst[i] = 0;
        i++;
    }
    return dst;
}

/* First-fit free-list allocator with adjacent-block coalescing.
 * On ParticleMan (--type program, compiled with -DPARTICLE_PM_HEAP),
 * spans from pm_heap_start() up to (pm_tcm_bytes() - 65536). */
typedef struct HeapBlock {
    size_t size;              /* usable payload bytes (multiple of 4) */
    int free;                 /* 1 if free, 0 if allocated */
    struct HeapBlock *next;   /* next block in heap order */
    struct HeapBlock *prev;   /* previous block in heap order */
} HeapBlock;

#ifdef PARTICLE_PM_HEAP
extern unsigned int pm_heap_start(void);
extern unsigned int pm_tcm_bytes(void);
#else
#ifndef PARTICLE_HEAP_BYTES
#define PARTICLE_HEAP_BYTES 16384
#endif
static unsigned char g_heap[PARTICLE_HEAP_BYTES];
#endif

static HeapBlock *g_heap_head = NULL;
static HeapBlock *g_heap_rover = NULL;

static void heap_init(void) {
    if (g_heap_head != NULL) return;
#ifdef PARTICLE_PM_HEAP
    unsigned int start = (pm_heap_start() + 3u) & ~3u;
    unsigned int total = pm_tcm_bytes();
    unsigned int limit = (total > 65536u) ? (total - 65536u) : total;
    if (limit <= start + sizeof(HeapBlock) + 16u) return;
    g_heap_head = (HeapBlock *)start;
    g_heap_head->size = (limit - start) - sizeof(HeapBlock);
#else
    g_heap_head = (HeapBlock *)g_heap;
    g_heap_head->size = PARTICLE_HEAP_BYTES - sizeof(HeapBlock);
#endif
    g_heap_head->free = 1;
    g_heap_head->next = NULL;
    g_heap_head->prev = NULL;
    g_heap_rover = g_heap_head;
}

void *malloc(size_t size) {
    heap_init();
    if (g_heap_head == NULL) return NULL;
    size_t aligned = (size + 3u) & ~3u;
    if (aligned == 0) aligned = 4;

    HeapBlock *start = g_heap_rover ? g_heap_rover : g_heap_head;
    HeapBlock *cur = start;
    do {
        if (cur->free && cur->size >= aligned) {
            if (cur->size >= aligned + sizeof(HeapBlock) + 8u) {
                HeapBlock *rest = (HeapBlock *)((unsigned char *)cur + sizeof(HeapBlock) + aligned);
                rest->size = cur->size - aligned - sizeof(HeapBlock);
                rest->free = 1;
                rest->next = cur->next;
                rest->prev = cur;
                if (rest->next != NULL) rest->next->prev = rest;
                cur->size = aligned;
                cur->next = rest;
                g_heap_rover = rest;
            } else {
                g_heap_rover = cur->next ? cur->next : g_heap_head;
            }
            cur->free = 0;
            return (void *)((unsigned char *)cur + sizeof(HeapBlock));
        }
        cur = cur->next ? cur->next : g_heap_head;
    } while (cur != start);
    return NULL;
}

void free(void *ptr) {
    if (ptr == NULL) return;
    HeapBlock *blk = (HeapBlock *)((unsigned char *)ptr - sizeof(HeapBlock));
    blk->free = 1;
    /* O(1) coalesce with next and prev neighbors. */
    if (blk->next != NULL && blk->next->free) {
        HeapBlock *nxt = blk->next;
        if (g_heap_rover == nxt) g_heap_rover = blk;
        blk->size += sizeof(HeapBlock) + nxt->size;
        blk->next = nxt->next;
        if (blk->next != NULL) blk->next->prev = blk;
    }
    if (blk->prev != NULL && blk->prev->free) {
        HeapBlock *prv = blk->prev;
        if (g_heap_rover == blk) g_heap_rover = prv;
        prv->size += sizeof(HeapBlock) + blk->size;
        prv->next = blk->next;
        if (prv->next != NULL) prv->next->prev = prv;
        blk = prv;
    }
    if (g_heap_rover == NULL) g_heap_rover = blk;
}

void *calloc(size_t count, size_t size) {
    size_t total = count * size;
    void *p = malloc(total);
    if (p != NULL) memset(p, 0, total);
    return p;
}

void *realloc(void *ptr, size_t size) {
    if (ptr == NULL) return malloc(size);
    if (size == 0) {
        free(ptr);
        return NULL;
    }
    HeapBlock *blk = (HeapBlock *)((unsigned char *)ptr - sizeof(HeapBlock));
    if (blk->size >= size) return ptr;
    void *np = malloc(size);
    if (np == NULL) return NULL;
    memcpy(np, ptr, blk->size);
    free(ptr);
    return np;
}

/* ------------------------------------------------------ extra string/stdlib */

#include "include/ctype.h"

char *strcat(char *dst, const char *src) {
    size_t d = strlen(dst);
    strcpy(dst + d, src);
    return dst;
}

char *strncat(char *dst, const char *src, size_t n) {
    size_t d = strlen(dst);
    size_t i = 0;
    while (i < n && src[i] != 0) {
        dst[d + i] = src[i];
        i++;
    }
    dst[d + i] = 0;
    return dst;
}

char *strchr(const char *s, int c) {
    char ch = (char)c;
    while (*s != 0) {
        if (*s == ch) return (char *)s;
        s++;
    }
    return ch == 0 ? (char *)s : NULL;
}

char *strrchr(const char *s, int c) {
    char ch = (char)c;
    const char *last = NULL;
    while (*s != 0) {
        if (*s == ch) last = s;
        s++;
    }
    if (ch == 0) return (char *)s;
    return (char *)last;
}

char *strstr(const char *haystack, const char *needle) {
    if (*needle == 0) return (char *)haystack;
    for (size_t i = 0; haystack[i] != 0; i++) {
        size_t j = 0;
        while (needle[j] != 0 && haystack[i + j] == needle[j]) j++;
        if (needle[j] == 0) return (char *)(haystack + i);
    }
    return NULL;
}

int strcasecmp(const char *a, const char *b) {
    size_t i = 0;
    while (a[i] != 0 && tolower((unsigned char)a[i]) == tolower((unsigned char)b[i])) i++;
    return tolower((unsigned char)a[i]) - tolower((unsigned char)b[i]);
}

int abs(int x) { return x < 0 ? -x : x; }

static unsigned int g_rng_state = 1u;

void srand(unsigned int seed) { g_rng_state = seed ? seed : 1u; }

int rand(void) {
    g_rng_state = g_rng_state * 1103515245u + 12345u;
    return (int)((g_rng_state >> 1) & 0x7FFFFFFFu);
}

long strtol(const char *s, char **endptr, int base) {
    const char *p = s;
    while (isspace((unsigned char)*p)) p++;
    int neg = 0;
    if (*p == '-') { neg = 1; p++; }
    else if (*p == '+') p++;
    if (base == 0) {
        if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) { base = 16; p += 2; }
        else if (p[0] == '0') { base = 8; p++; }
        else base = 10;
    } else if (base == 16 && p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) {
        p += 2;
    }
    long val = 0;
    const char *start = p;
    while (*p != 0) {
        int d = -1;
        if (*p >= '0' && *p <= '9') d = *p - '0';
        else if (*p >= 'a' && *p <= 'f') d = *p - 'a' + 10;
        else if (*p >= 'A' && *p <= 'F') d = *p - 'A' + 10;
        if (d < 0 || d >= base) break;
        val = val * base + d;
        p++;
    }
    if (endptr != NULL) *endptr = (char *)(p == start ? s : p);
    return neg ? -val : val;
}

int atoi(const char *s) { return (int)strtol(s, NULL, 10); }

double strtod(const char *s, char **endptr) {
    const char *p = s;
    while (isspace((unsigned char)*p)) p++;
    int neg = 0;
    if (*p == '-') { neg = 1; p++; }
    else if (*p == '+') p++;
    float val = 0.0f;
    const char *start = p;
    while (*p >= '0' && *p <= '9') {
        val = val * 10.0f + (float)(*p - '0');
        p++;
    }
    if (*p == '.') {
        p++;
        float frac = 0.1f;
        while (*p >= '0' && *p <= '9') {
            val += (float)(*p - '0') * frac;
            frac *= 0.1f;
            p++;
        }
    }
    if (*p == 'e' || *p == 'E') {
        p++;
        int eneg = 0;
        if (*p == '-') { eneg = 1; p++; }
        else if (*p == '+') p++;
        int exp10 = 0;
        while (*p >= '0' && *p <= '9') {
            exp10 = exp10 * 10 + (*p - '0');
            p++;
        }
        float scale = 1.0f;
        for (int i = 0; i < exp10 && i < 38; i++) scale *= 10.0f;
        val = eneg ? (val / scale) : (val * scale);
    }
    if (endptr != NULL) *endptr = (char *)(p == start ? s : p);
    return (double)(neg ? -val : val);
}

double atof(const char *s) { return strtod(s, NULL); }

char *itoa(int value, char *str, int base) {
    if (base < 2 || base > 16) base = 10;
    char tmp[34];
    int i = 0;
    unsigned int mag;
    int neg = 0;
    if (value < 0 && base == 10) { neg = 1; mag = (unsigned int)(0 - value); }
    else mag = (unsigned int)value;
    if (mag == 0) tmp[i++] = '0';
    else {
        while (mag > 0) {
            unsigned int d = mag % (unsigned int)base;
            tmp[i++] = (char)(d < 10 ? ('0' + d) : ('a' + d - 10));
            mag /= (unsigned int)base;
        }
    }
    int pos = 0;
    if (neg) str[pos++] = '-';
    while (i > 0) str[pos++] = tmp[--i];
    str[pos] = 0;
    return str;
}

#ifdef PARTICLE_PM_HEAP
extern void pm_exit(int status);
#endif

void exit(int status) {
#ifdef PARTICLE_PM_HEAP
    pm_exit(status);
#endif
    (void)status;
    for (;;) {}
}

void abort(void) { exit(1); }
