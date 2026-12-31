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

/* First-fit free-list allocator with adjacent-block coalescing. */
#ifndef PARTICLE_HEAP_BYTES
#define PARTICLE_HEAP_BYTES 16384
#endif

typedef struct HeapBlock {
    size_t size;              /* usable payload bytes (multiple of 4) */
    int free;                 /* 1 if free, 0 if allocated */
    struct HeapBlock *next;   /* next block in heap order */
} HeapBlock;

static unsigned char g_heap[PARTICLE_HEAP_BYTES];
static HeapBlock *g_heap_head = NULL;

static void heap_init(void) {
    if (g_heap_head != NULL) return;
    g_heap_head = (HeapBlock *)g_heap;
    g_heap_head->size = PARTICLE_HEAP_BYTES - sizeof(HeapBlock);
    g_heap_head->free = 1;
    g_heap_head->next = NULL;
}

void *malloc(size_t size) {
    heap_init();
    size_t aligned = (size + 3u) & ~3u;
    if (aligned == 0) aligned = 4;

    HeapBlock *cur = g_heap_head;
    while (cur != NULL) {
        if (cur->free && cur->size >= aligned) {
            if (cur->size >= aligned + sizeof(HeapBlock) + 8u) {
                HeapBlock *rest = (HeapBlock *)((unsigned char *)cur + sizeof(HeapBlock) + aligned);
                rest->size = cur->size - aligned - sizeof(HeapBlock);
                rest->free = 1;
                rest->next = cur->next;
                cur->size = aligned;
                cur->next = rest;
            }
            cur->free = 0;
            return (void *)((unsigned char *)cur + sizeof(HeapBlock));
        }
        cur = cur->next;
    }
    return NULL;
}

void free(void *ptr) {
    if (ptr == NULL) return;
    HeapBlock *blk = (HeapBlock *)((unsigned char *)ptr - sizeof(HeapBlock));
    blk->free = 1;
    /* Coalesce adjacent free blocks */
    HeapBlock *cur = g_heap_head;
    while (cur != NULL && cur->next != NULL) {
        if (cur->free && cur->next->free) {
            cur->size += sizeof(HeapBlock) + cur->next->size;
            cur->next = cur->next->next;
        } else {
            cur = cur->next;
        }
    }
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
