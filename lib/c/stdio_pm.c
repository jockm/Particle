#include "include/stdio.h"
#include "particleman_os.h"

static FILE g_stdin  = { 0, 0, 0, -1 };
static FILE g_stdout = { 1, 0, 0, -1 };
static FILE g_stderr = { 2, 0, 0, -1 };

FILE *stdin  = &g_stdin;
FILE *stdout = &g_stdout;
FILE *stderr = &g_stderr;

#define PM_MAX_FILES FOPEN_MAX
static FILE g_files[PM_MAX_FILES];
static int  g_file_used[PM_MAX_FILES];

static int pm_is_console(FILE *f) {
    return f == NULL || f == stdin || f == stdout || f == stderr;
}

static int pm_write_file(FILE *f, const char *buf, int len) {
    if (len <= 0) return 0;
    if (pm_is_console(f)) return pm_write(buf, len);
    int err = 0;
    int n = pm_os_call_err(PM_CALL_WRITE, f->fd, (int)buf, len, &err);
    if (err != 0) {
        f->err = 1;
        return 0;
    }
    return n;
}

static int pm_puts_file(FILE *f, const char *s) {
    int n = 0;
    while (s[n] != 0) n++;
    return pm_write_file(f, s, n);
}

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
    char ch = (char)c;
    int n = pm_write_file(f, &ch, 1);
    if (n <= 0) return EOF;
    return (int)(unsigned char)ch;
}

int putc(int c, FILE *f) {
    return fputc(c, f);
}

int fputs(const char *s, FILE *f) {
    return pm_puts_file(f, s);
}

int fgetc(FILE *f) {
    if (f != NULL && f->pushback >= 0) {
        int c = f->pushback;
        f->pushback = -1;
        return c;
    }
    char ch = 0;
    int err = 0;
    int n;
    if (pm_is_console(f)) {
        n = pm_os_call_err(PM_CALL_CONSOLE_READ, 0, (int)&ch, 1, &err);
    } else {
        n = pm_os_call_err(PM_CALL_READ, f->fd, (int)&ch, 1, &err);
    }
    if (err != 0) {
        if (f != NULL) f->err = 1;
        return EOF;
    }
    if (n <= 0) {
        if (f != NULL) f->eof = 1;
        return EOF;
    }
    return (int)(unsigned char)ch;
}

int getc(FILE *f) {
    return fgetc(f);
}

int ungetc(int c, FILE *f) {
    if (f == NULL || c == EOF) return EOF;
    f->pushback = (unsigned char)c;
    f->eof = 0;
    return f->pushback;
}

int feof(FILE *f) {
    return (f != NULL) ? f->eof : 1;
}

int ferror(FILE *f) {
    return (f != NULL) ? f->err : 0;
}

void clearerr(FILE *f) {
    if (f != NULL) { f->eof = 0; f->err = 0; }
}

int fflush(FILE *f) {
    (void)f;
    return 0;
}

int fileno(FILE *f) {
    return (f != NULL) ? f->fd : -1;
}

static int pm_open_flags(const char *mode) {
    int flags = 0;
    if (mode == NULL) return 0;
    if (mode[0] == 'w') flags = PM_OPEN_CREATE | PM_OPEN_TRUNCATE;
    else if (mode[0] == 'a') flags = PM_OPEN_CREATE | PM_OPEN_APPEND;
    return flags;
}

FILE *fopen(const char *path, const char *mode) {
    if (path == NULL || path[0] == 0) return NULL;
    int slot = -1;
    for (int i = 0; i < PM_MAX_FILES; i++) {
        if (!g_file_used[i]) { slot = i; break; }
    }
    if (slot < 0) return NULL;
    int len = 0;
    while (path[len] != 0) len++;
    int err = 0;
    int h = pm_os_call_err(PM_CALL_OPEN, pm_open_flags(mode), (int)path, len, &err);
    if (err != 0 || h < 0) return NULL;
    g_file_used[slot] = 1;
    g_files[slot].fd = h;
    g_files[slot].eof = 0;
    g_files[slot].err = 0;
    g_files[slot].pushback = -1;
    return &g_files[slot];
}

int fclose(FILE *f) {
    if (pm_is_console(f)) return 0;
    int err = 0;
    (void)pm_os_call_err(PM_CALL_CLOSE, f->fd, 0, 0, &err);
    for (int i = 0; i < PM_MAX_FILES; i++) {
        if (&g_files[i] == f) {
            g_file_used[i] = 0;
            break;
        }
    }
    f->fd = -1;
    return (err != 0) ? EOF : 0;
}

size_t fread(void *ptr, size_t size, size_t nmemb, FILE *f) {
    if (ptr == NULL || size == 0 || nmemb == 0 || f == NULL) return 0;
    size_t want = size * nmemb;
    size_t got = 0;
    unsigned char *dst = (unsigned char *)ptr;
    if (f->pushback >= 0 && want > 0) {
        dst[got++] = (unsigned char)f->pushback;
        f->pushback = -1;
    }
    while (got < want) {
        int err = 0;
        int n;
        int rem = (int)(want - got);
        if (pm_is_console(f)) {
            n = pm_os_call_err(PM_CALL_CONSOLE_READ, 0, (int)(dst + got), rem, &err);
        } else {
            n = pm_os_call_err(PM_CALL_READ, f->fd, (int)(dst + got), rem, &err);
        }
        if (err != 0) { f->err = 1; break; }
        if (n <= 0) { f->eof = 1; break; }
        got += (size_t)n;
        if (pm_is_console(f)) break;
    }
    return got / size;
}

size_t fwrite(const void *ptr, size_t size, size_t nmemb, FILE *f) {
    if (ptr == NULL || size == 0 || nmemb == 0) return 0;
    size_t total = size * nmemb;
    int n = pm_write_file(f, (const char *)ptr, (int)total);
    if (n <= 0) return 0;
    return (size_t)n / size;
}

FILE *popen(const char *cmd, const char *mode) {
    (void)cmd; (void)mode;
    return NULL;
}

int pclose(FILE *f) {
    (void)f;
    return -1;
}

FILE *freopen(const char *path, const char *mode, FILE *f) {
    if (f != NULL && !pm_is_console(f)) fclose(f);
    return fopen(path, mode);
}

int fseek(FILE *f, long offset, int whence) {
    if (pm_is_console(f)) return -1;
    int target = (int)offset;
    if (whence == SEEK_CUR) {
        long cur = ftell(f);
        if (cur < 0) return -1;
        target = (int)(cur + offset);
    } else if (whence == SEEK_END) {
        return -1;
    }
    int err = 0;
    (void)pm_os_call_err(PM_CALL_RELOCATE, f->fd, target, 0, &err);
    if (err != 0) { f->err = 1; return -1; }
    f->eof = 0;
    f->pushback = -1;
    return 0;
}

long ftell(FILE *f) {
    if (pm_is_console(f)) return -1;
    int err = 0;
    int pos = pm_os_call_err(PM_CALL_POSITION, f->fd, 0, 0, &err);
    if (err != 0) { f->err = 1; return -1; }
    return (long)pos;
}

void rewind(FILE *f) {
    if (f == NULL) return;
    if (!pm_is_console(f)) (void)fseek(f, 0, SEEK_SET);
    f->eof = 0;
    f->err = 0;
    f->pushback = -1;
}

int vfprintf(FILE *f, const char *fmt, va_list ap) {
    char buf[512];
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    int sent = n < (int)sizeof(buf) ? n : (int)sizeof(buf) - 1;
    pm_write_file(f, buf, sent);
    return n;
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

static int pm_emit_ch(char *buf, size_t n, size_t pos, char ch) {
    if (pos + 1 < n) buf[pos] = ch;
    return 1;
}

static int pm_fmt_f32(char *out, size_t cap, float val, int prec) {
    size_t pos = 0;
    if (prec < 0) prec = 6;
    if (prec > 6) prec = 6;
    if (val < 0.0f) {
        pos += (size_t)pm_emit_ch(out, cap, pos, '-');
        val = -val;
    }
    unsigned int ipart = (unsigned int)val;
    float frac = val - (float)ipart;
    char num[16];
    int in = pm_fmt_u32(num, sizeof(num), ipart, 10, 0);
    for (int i = 0; i < in; i++) {
        pos += (size_t)pm_emit_ch(out, cap, pos, num[i]);
    }
    if (prec > 0) {
        pos += (size_t)pm_emit_ch(out, cap, pos, '.');
        for (int i = 0; i < prec; i++) {
            frac *= 10.0f;
            int d = (int)frac;
            if (d < 0) d = 0;
            if (d > 9) d = 9;
            pos += (size_t)pm_emit_ch(out, cap, pos, (char)('0' + d));
            frac -= (float)d;
        }
    }
    if (cap > 0) out[pos < cap - 1 ? pos : cap - 1] = 0;
    return (int)pos;
}

int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap) {
    size_t pos = 0;
    if (fmt == NULL) {
        if (n > 0) buf[0] = 0;
        return 0;
    }
    for (size_t i = 0; fmt[i] != 0; i++) {
        if (fmt[i] != '%') {
            pos += (size_t)pm_emit_ch(buf, n, pos, fmt[i]);
            continue;
        }
        i++;
        if (fmt[i] == 0) break;

        /* Flags */
        int left = 0, zero_pad = 0, plus = 0, space = 0;
        while (fmt[i] == '-' || fmt[i] == '+' || fmt[i] == ' ' || fmt[i] == '#' || fmt[i] == '0') {
            if (fmt[i] == '-') left = 1;
            else if (fmt[i] == '+') plus = 1;
            else if (fmt[i] == ' ') space = 1;
            else if (fmt[i] == '0') zero_pad = 1;
            i++;
        }
        if (left) zero_pad = 0;

        /* Width */
        int width = 0;
        if (fmt[i] == '*') {
            width = va_arg(ap, int);
            if (width < 0) { left = 1; width = -width; zero_pad = 0; }
            i++;
        } else {
            while (fmt[i] >= '0' && fmt[i] <= '9') {
                width = width * 10 + (fmt[i] - '0');
                i++;
            }
        }

        /* Precision */
        int prec = -1;
        if (fmt[i] == '.') {
            i++;
            if (fmt[i] == '*') {
                prec = va_arg(ap, int);
                i++;
            } else {
                prec = 0;
                while (fmt[i] >= '0' && fmt[i] <= '9') {
                    prec = prec * 10 + (fmt[i] - '0');
                    i++;
                }
            }
        }

        /* Length modifier */
        int is_long = 0;
        while (fmt[i] == 'l' || fmt[i] == 'h' || fmt[i] == 'z') {
            if (fmt[i] == 'l') is_long++;
            i++;
        }
        (void)is_long;

        char spec = fmt[i];
        if (spec == 0) break;

        if (spec == '%') {
            pos += (size_t)pm_emit_ch(buf, n, pos, '%');
        } else if (spec == 'c') {
            char ch = (char)va_arg(ap, int);
            int pad = width - 1;
            if (!left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
            pos += (size_t)pm_emit_ch(buf, n, pos, ch);
            if (left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
        } else if (spec == 's') {
            const char *s = va_arg(ap, const char *);
            if (s == NULL) s = "(null)";
            int slen = 0;
            while (s[slen] != 0 && (prec < 0 || slen < prec)) slen++;
            int pad = width - slen;
            if (!left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
            for (int k = 0; k < slen; k++) pos += (size_t)pm_emit_ch(buf, n, pos, s[k]);
            if (left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
        } else if (spec == 'd' || spec == 'i') {
            int val = va_arg(ap, int);
            char num[16];
            int nlen = 0;
            char sign = 0;
            unsigned int mag;
            if (val < 0) {
                sign = '-';
                mag = (unsigned int)(0 - val);
            } else {
                if (plus) sign = '+';
                else if (space) sign = ' ';
                mag = (unsigned int)val;
            }
            nlen = pm_fmt_u32(num, sizeof(num), mag, 10, 0);
            int total = nlen + (sign ? 1 : 0);
            int pad = width - total;
            char pch = zero_pad ? '0' : ' ';
            if (!left && !zero_pad) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
            if (sign) pos += (size_t)pm_emit_ch(buf, n, pos, sign);
            if (!left && zero_pad) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, pch); }
            for (int k = 0; k < nlen; k++) pos += (size_t)pm_emit_ch(buf, n, pos, num[k]);
            if (left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
        } else if (spec == 'u' || spec == 'x' || spec == 'X' || spec == 'o' || spec == 'p') {
            unsigned int val = va_arg(ap, unsigned int);
            unsigned int base = (spec == 'u') ? 10u : (spec == 'o') ? 8u : 16u;
            int upper = (spec == 'X') ? 1 : 0;
            char num[16];
            int nlen = pm_fmt_u32(num, sizeof(num), val, base, upper);
            int prefix = (spec == 'p') ? 2 : 0;
            int pad = width - (nlen + prefix);
            char pch = zero_pad ? '0' : ' ';
            if (!left && !zero_pad) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
            if (prefix) {
                pos += (size_t)pm_emit_ch(buf, n, pos, '0');
                pos += (size_t)pm_emit_ch(buf, n, pos, 'x');
            }
            if (!left && zero_pad) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, pch); }
            for (int k = 0; k < nlen; k++) pos += (size_t)pm_emit_ch(buf, n, pos, num[k]);
            if (left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
        } else if (spec == 'f' || spec == 'g' || spec == 'G' || spec == 'e' || spec == 'E') {
            union { unsigned int u; float f; } cvt;
            cvt.u = va_arg(ap, unsigned int);
            char num[48];
            int nlen = pm_fmt_f32(num, sizeof(num), cvt.f, prec);
            int pad = width - nlen;
            if (!left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
            for (int k = 0; k < nlen; k++) pos += (size_t)pm_emit_ch(buf, n, pos, num[k]);
            if (left) { while (pad-- > 0) pos += (size_t)pm_emit_ch(buf, n, pos, ' '); }
        }
    }
    if (n > 0) {
        size_t end = pos < n - 1 ? pos : n - 1;
        buf[end] = 0;
    }
    return (int)pos;
}

int vprintf(const char *fmt, va_list ap) {
    char buf[512];
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    int sent = n < 511 ? n : 511;
    pm_write(buf, sent);
    return n;
}

int printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int r = vprintf(fmt, ap);
    va_end(ap);
    return r;
}

int fprintf(FILE *f, const char *fmt, ...) {
    (void)f;
    va_list ap;
    va_start(ap, fmt);
    int r = vprintf(fmt, ap);
    va_end(ap);
    return r;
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
