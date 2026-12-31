#include "include/stdio.h"
#include "particleman_os.h"

static FILE g_stdin  = { 0, 0, 0 };
static FILE g_stdout = { 1, 0, 0 };
static FILE g_stderr = { 2, 0, 0 };

FILE *stdin  = &g_stdin;
FILE *stdout = &g_stdout;
FILE *stderr = &g_stderr;

int putchar(int c) {
    char ch = (char)c;
    pm_write(&ch, 1);
    return (int)(unsigned char)ch;
}

int puts(const char *s) {
    int n = pm_puts(s);
    putchar('\n');
    return n + 1;
}

int fputc(int c, FILE *f) {
    (void)f;
    return putchar(c);
}

int fputs(const char *s, FILE *f) {
    (void)f;
    return pm_puts(s);
}

int fgetc(FILE *f) {
    char ch = 0;
    int n = pm_os_call(PM_CALL_CONSOLE_READ, 0, (int)&ch, 1);
    if (n <= 0) {
        if (f != NULL) f->eof = 1;
        return EOF;
    }
    return (int)(unsigned char)ch;
}

char *fgets(char *buf, int size, FILE *f) {
    if (buf == NULL || size <= 0) return NULL;
    int i = 0;
    while (i + 1 < size) {
        int c = fgetc(f);
        if (c == EOF) {
            if (i == 0) return NULL;
            break;
        }
        buf[i++] = (char)c;
        if (c == '\n') break;
    }
    buf[i] = 0;
    return buf;
}

int vprintf(const char *fmt, va_list ap) {
    (void)ap;
    return pm_puts(fmt);
}

int printf(const char *fmt, ...) {
    return pm_puts(fmt);
}

int fprintf(FILE *f, const char *fmt, ...) {
    (void)f;
    return pm_puts(fmt);
}

int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap) {
    (void)ap;
    size_t i = 0;
    while (fmt[i] != 0) {
        if (i + 1 < n) buf[i] = fmt[i];
        i++;
    }
    if (n > 0) {
        size_t end = i < n - 1 ? i : n - 1;
        buf[end] = 0;
    }
    return (int)i;
}

int snprintf(char *buf, size_t n, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int r = vsnprintf(buf, n, fmt, ap);
    va_end(ap);
    return r;
}

int vsprintf(char *buf, const char *fmt, va_list ap) {
    return vsnprintf(buf, 4096, fmt, ap);
}

int sprintf(char *buf, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int r = vsprintf(buf, fmt, ap);
    va_end(ap);
    return r;
}

int pm_fmt_u32(char *out, size_t cap, unsigned int val, unsigned int base, int upper) {
    const char *digits = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    char tmp[16];
    size_t n = 0;
    if (base < 2 || base > 16) base = 10;
    if (val == 0) {
        tmp[n++] = '0';
    } else {
        while (val > 0 && n < 16) {
            tmp[n++] = digits[val % base];
            val /= base;
        }
    }
    size_t pos = 0;
    while (n > 0) {
        n--;
        if (pos + 1 < cap) out[pos] = tmp[n];
        pos++;
    }
    if (cap > 0) {
        size_t end = pos < cap - 1 ? pos : cap - 1;
        out[end] = 0;
    }
    return (int)pos;
}

int pm_fmt_s32(char *out, size_t cap, int val) {
    size_t pos = 0;
    unsigned int mag;
    if (val < 0) {
        if (pos + 1 < cap) out[pos] = '-';
        pos++;
        mag = (unsigned int)(0 - val);
    } else {
        mag = (unsigned int)val;
    }
    char num[16];
    int n = pm_fmt_u32(num, sizeof(num), mag, 10, 0);
    for (int i = 0; i < n; i++) {
        if (pos + 1 < cap) out[pos] = num[i];
        pos++;
    }
    if (cap > 0) {
        size_t end = pos < cap - 1 ? pos : cap - 1;
        out[end] = 0;
    }
    return (int)pos;
}

int pm_vfmt(char *out, size_t cap, const char *fmt, const unsigned int *args, size_t nargs) {
    size_t pos = 0;
    size_t ai = 0;
    for (size_t i = 0; fmt[i] != 0; i++) {
        if (fmt[i] != '%' || fmt[i + 1] == 0) {
            if (pos + 1 < cap) out[pos] = fmt[i];
            pos++;
            continue;
        }
        i++;
        char spec = fmt[i];
        if (spec == '%') {
            if (pos + 1 < cap) out[pos] = '%';
            pos++;
        } else if (spec == 'c' && ai < nargs) {
            char ch = (char)args[ai++];
            if (pos + 1 < cap) out[pos] = ch;
            pos++;
        } else if (spec == 's' && ai < nargs) {
            const char *s = (const char *)args[ai++];
            for (size_t j = 0; s[j] != 0; j++) {
                if (pos + 1 < cap) out[pos] = s[j];
                pos++;
            }
        } else if (spec == 'd' && ai < nargs) {
            char num[16];
            int n = pm_fmt_s32(num, sizeof(num), (int)args[ai++]);
            for (int j = 0; j < n; j++) {
                if (pos + 1 < cap) out[pos] = num[j];
                pos++;
            }
        } else if ((spec == 'u' || spec == 'x' || spec == 'X') && ai < nargs) {
            char num[16];
            unsigned int base = (spec == 'u') ? 10u : 16u;
            int upper = (spec == 'X') ? 1 : 0;
            int n = pm_fmt_u32(num, sizeof(num), args[ai++], base, upper);
            for (int j = 0; j < n; j++) {
                if (pos + 1 < cap) out[pos] = num[j];
                pos++;
            }
        }
    }
    if (cap > 0) {
        size_t end = pos < cap - 1 ? pos : cap - 1;
        out[end] = 0;
    }
    return (int)pos;
}

int pm_print_fmt(const char *fmt, const unsigned int *args, size_t nargs) {
    char buf[256];
    int n = pm_vfmt(buf, sizeof(buf), fmt, args, nargs);
    int sent = n < 255 ? n : 255;
    pm_write(buf, sent);
    return sent;
}
