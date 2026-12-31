//act:build llvm && windows

/* Windows host shim for lib/std/os (os_windows.act).
 * Implements the same action_os_* surface as os_posix.c using Win32 APIs,
 * including direct process spawning via CreateProcessA with no shell wrapper. */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static uint32_t last_err = 0;

/* ------------------------------------------------------------- the errors */

uint32_t action_os_error(void) { return last_err; }

/* Problem in os.act */
enum { NONE, NOT_FOUND, EXISTS, NOT_EMPTY, DENIED, NO_SPACE, NO_MEMORY, IN_USE,
       UNSUPPORTED, INTERRUPTED, TIMED_OUT, BAD_ARGUMENT, TOO_LONG, FAILED,
       IS_DIRECTORY, READ_ONLY };

uint32_t action_os_problem(uint32_t code) {
    switch (code) {
        case 0: return NONE;
        case ERROR_FILE_NOT_FOUND:
        case ERROR_PATH_NOT_FOUND: return NOT_FOUND;
        case ERROR_FILE_EXISTS:
        case ERROR_ALREADY_EXISTS: return EXISTS;
        case ERROR_DIR_NOT_EMPTY: return NOT_EMPTY;
        case ERROR_ACCESS_DENIED: return DENIED;
        case ERROR_WRITE_PROTECT: return READ_ONLY;
        case ERROR_DISK_FULL:
        case ERROR_HANDLE_DISK_FULL: return NO_SPACE;
        case ERROR_NOT_ENOUGH_MEMORY:
        case ERROR_OUTOFMEMORY: return NO_MEMORY;
        case ERROR_SHARING_VIOLATION:
        case ERROR_LOCK_VIOLATION: return IN_USE;
        case ERROR_NOT_SUPPORTED:
        case ERROR_CALL_NOT_IMPLEMENTED: return UNSUPPORTED;
        case ERROR_OPERATION_ABORTED: return INTERRUPTED;
        case ERROR_TIMEOUT:
        case WAIT_TIMEOUT: return TIMED_OUT;
        case ERROR_INVALID_PARAMETER:
        case ERROR_INVALID_HANDLE:
        case ERROR_INVALID_NAME: return BAD_ARGUMENT;
        case ERROR_FILENAME_EXCED_RANGE:
        case ERROR_BUFFER_OVERFLOW: return TOO_LONG;
        default: return FAILED;
    }
}

/* ----------------------------------------------------- fd handle table */

/* Small table mapping uint32_t file indices (0=stdin, 1=stdout, 2=stderr)
 * to Win32 HANDLE values. */
#define MAX_HANDLES 256
static HANDLE handle_table[MAX_HANDLES];
static int handles_ready = 0;

static void init_handles(void) {
    if (handles_ready) return;
    handle_table[0] = GetStdHandle(STD_INPUT_HANDLE);
    handle_table[1] = GetStdHandle(STD_OUTPUT_HANDLE);
    handle_table[2] = GetStdHandle(STD_ERROR_HANDLE);
    for (int i = 3; i < MAX_HANDLES; i++) handle_table[i] = INVALID_HANDLE_VALUE;
    handles_ready = 1;
}

static HANDLE get_handle(uint32_t fd) {
    init_handles();
    if (fd >= MAX_HANDLES) return INVALID_HANDLE_VALUE;
    return handle_table[fd];
}

static int32_t alloc_handle(HANDLE h) {
    init_handles();
    for (int i = 3; i < MAX_HANDLES; i++) {
        if (handle_table[i] == INVALID_HANDLE_VALUE) {
            handle_table[i] = h;
            return i;
        }
    }
    last_err = ERROR_TOO_MANY_OPEN_FILES;
    return -1;
}

/* -------------------------------------------------------------- the files */

int32_t action_os_open(const char *path, uint32_t flags) {
    DWORD access = 0;
    if (flags & 1) access |= GENERIC_READ;
    if (flags & 2) access |= GENERIC_WRITE;
    if (access == 0) access = GENERIC_READ;

    DWORD disp = OPEN_EXISTING;
    if ((flags & 4) && (flags & 8)) disp = CREATE_ALWAYS;
    else if (flags & 4) disp = OPEN_ALWAYS;
    else if (flags & 8) disp = TRUNCATE_EXISTING;

    HANDLE h = CreateFileA(
        path,
        access,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        disp,
        FILE_ATTRIBUTE_NORMAL,
        NULL
    );
    if (h == INVALID_HANDLE_VALUE) {
        last_err = GetLastError();
        return -1;
    }
    if (flags & 16) {
        LARGE_INTEGER zero;
        zero.QuadPart = 0;
        SetFilePointerEx(h, zero, NULL, FILE_END);
    }
    int32_t fd = alloc_handle(h);
    if (fd < 0) {
        CloseHandle(h);
        return -1;
    }
    return fd;
}

int64_t action_os_read(uint32_t fd, void *to, uint64_t size) {
    HANDLE h = get_handle(fd);
    if (h == INVALID_HANDLE_VALUE) {
        last_err = ERROR_INVALID_HANDLE;
        return -1;
    }
    DWORD want = size > 0x7FFFFFFFu ? 0x7FFFFFFFu : (DWORD)size;
    DWORD got = 0;
    if (!ReadFile(h, to, want, &got, NULL)) {
        DWORD e = GetLastError();
        if (e == ERROR_BROKEN_PIPE) return 0;
        last_err = e;
        return -1;
    }
    return (int64_t)got;
}

int64_t action_os_write(uint32_t fd, const void *from, uint64_t size) {
    HANDLE h = get_handle(fd);
    if (h == INVALID_HANDLE_VALUE) {
        last_err = ERROR_INVALID_HANDLE;
        return -1;
    }
    DWORD want = size > 0x7FFFFFFFu ? 0x7FFFFFFFu : (DWORD)size;
    DWORD put = 0;
    if (!WriteFile(h, from, want, &put, NULL)) {
        last_err = GetLastError();
        return -1;
    }
    return (int64_t)put;
}

int64_t action_os_seek(uint32_t fd, uint64_t to) {
    HANDLE h = get_handle(fd);
    if (h == INVALID_HANDLE_VALUE) {
        last_err = ERROR_INVALID_HANDLE;
        return -1;
    }
    LARGE_INTEGER pos, res;
    pos.QuadPart = (LONGLONG)to;
    if (!SetFilePointerEx(h, pos, &res, FILE_BEGIN)) {
        last_err = GetLastError();
        return -1;
    }
    return (int64_t)res.QuadPart;
}

int32_t action_os_close(uint32_t fd) {
    if (fd < 3 || fd >= MAX_HANDLES) return 0;
    HANDLE h = handle_table[fd];
    handle_table[fd] = INVALID_HANDLE_VALUE;
    if (h == INVALID_HANDLE_VALUE) return 0;
    if (!CloseHandle(h)) {
        last_err = GetLastError();
        return -1;
    }
    return 0;
}

int32_t action_os_remove(const char *path) {
    if (!DeleteFileA(path)) {
        last_err = GetLastError();
        return -1;
    }
    return 0;
}

int32_t action_os_rename(const char *from, const char *to) {
    if (!MoveFileExA(from, to, MOVEFILE_REPLACE_EXISTING)) {
        last_err = GetLastError();
        return -1;
    }
    return 0;
}

/* -------------------------------------------------------- the directories */

struct info { uint32_t size, kind, modified; };

static uint32_t filetime_to_unix(const FILETIME *ft) {
    ULARGE_INTEGER uli;
    uli.LowPart = ft->dwLowDateTime;
    uli.HighPart = ft->dwHighDateTime;
    /* 100ns ticks between 1601-01-01 and 1970-01-01 */
    const uint64_t EPOCH_DIFF = 116444736000000000ULL;
    if (uli.QuadPart < EPOCH_DIFF) return 0;
    return (uint32_t)((uli.QuadPart - EPOCH_DIFF) / 10000000ULL);
}

int32_t action_os_stat(const char *path, struct info *to) {
    WIN32_FILE_ATTRIBUTE_DATA data;
    if (!GetFileAttributesExA(path, GetFileExInfoStandard, &data)) {
        last_err = GetLastError();
        return -1;
    }
    uint64_t sz = ((uint64_t)data.nFileSizeHigh << 32) | data.nFileSizeLow;
    to->size = sz > UINT32_MAX ? UINT32_MAX : (uint32_t)sz;
    to->kind = (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ? 1 : 0;
    to->modified = filetime_to_unix(&data.ftLastWriteTime);
    return 0;
}

static int32_t give(const char *text, char *out, uint32_t capacity) {
    size_t n = strlen(text);
    if (n >= capacity) {
        last_err = ERROR_BUFFER_OVERFLOW;
        return -1;
    }
    memcpy(out, text, n + 1);
    return 0;
}

struct win_dir {
    HANDLE find;
    WIN32_FIND_DATAA data;
    int has_first;
};

uint64_t action_os_openDir(const char *path) {
    size_t n = strlen(path);
    char *pat = (char *)malloc(n + 4);
    if (!pat) {
        last_err = ERROR_OUTOFMEMORY;
        return 0;
    }
    memcpy(pat, path, n);
    if (n > 0 && pat[n - 1] != '\\' && pat[n - 1] != '/') pat[n++] = '\\';
    pat[n++] = '*';
    pat[n] = '\0';

    struct win_dir *d = (struct win_dir *)malloc(sizeof(*d));
    if (!d) {
        free(pat);
        last_err = ERROR_OUTOFMEMORY;
        return 0;
    }
    d->find = FindFirstFileA(pat, &d->data);
    free(pat);
    if (d->find == INVALID_HANDLE_VALUE) {
        last_err = GetLastError();
        free(d);
        return 0;
    }
    d->has_first = 1;
    return (uint64_t)(uintptr_t)d;
}

int32_t action_os_closeDir(uint64_t dir) {
    struct win_dir *d = (struct win_dir *)(uintptr_t)dir;
    if (!d) return 0;
    if (d->find != INVALID_HANDLE_VALUE) FindClose(d->find);
    free(d);
    return 0;
}

int32_t action_os_nextEntry(uint64_t dir, char *out, uint32_t capacity) {
    struct win_dir *d = (struct win_dir *)(uintptr_t)dir;
    if (!d) {
        last_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    for (;;) {
        if (!d->has_first) {
            if (!FindNextFileA(d->find, &d->data)) {
                DWORD e = GetLastError();
                if (e == ERROR_NO_MORE_FILES) return 0;
                last_err = e;
                return -1;
            }
        }
        d->has_first = 0;
        if (strcmp(d->data.cFileName, ".") == 0 || strcmp(d->data.cFileName, "..") == 0) {
            continue;
        }
        return give(d->data.cFileName, out, capacity) == 0 ? 1 : -1;
    }
}

int32_t action_os_currentDir(char *out, uint32_t capacity) {
    DWORD n = GetCurrentDirectoryA(capacity, out);
    if (n == 0 || n >= capacity) {
        last_err = n == 0 ? GetLastError() : ERROR_BUFFER_OVERFLOW;
        return -1;
    }
    return 0;
}

int32_t action_os_makeDir(const char *path) {
    if (!CreateDirectoryA(path, NULL)) {
        last_err = GetLastError();
        return -1;
    }
    return 0;
}

int32_t action_os_removeDir(const char *path) {
    if (!RemoveDirectoryA(path)) {
        last_err = GetLastError();
        return -1;
    }
    return 0;
}

int32_t action_os_changeDir(const char *path) {
    if (!SetCurrentDirectoryA(path)) {
        last_err = GetLastError();
        return -1;
    }
    return 0;
}

/* ----------------------------------------- the environment, the arguments */

int32_t action_os_getEnv(const char *name, char *out, uint32_t capacity) {
    DWORD n = GetEnvironmentVariableA(name, out, capacity);
    if (n == 0) {
        DWORD e = GetLastError();
        if (e == ERROR_ENVVAR_NOT_FOUND) return 0;
        last_err = e;
        return -1;
    }
    if (n >= capacity) {
        last_err = ERROR_BUFFER_OVERFLOW;
        return -1;
    }
    return 1;
}

extern int __argc;
extern char **__argv;

uint32_t action_os_argCount(void) { return (uint32_t)__argc; }

int32_t action_os_arg(uint32_t i, char *out, uint32_t capacity) {
    if ((int)i >= __argc) {
        last_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    return give(__argv[i], out, capacity);
}

/* --------------------------------------------- this program, other programs */

void action_os_exit(uint32_t status) { ExitProcess((UINT)status); }

static const char **run_args = NULL;
static uint32_t run_count = 0, run_room = 0;

int32_t action_os_addArg(const char *arg) {
    if (run_count + 1 >= run_room) {
        uint32_t room = run_room ? run_room * 2 : 16;
        const char **more = (const char **)realloc(run_args, room * sizeof(*more));
        if (!more) {
            last_err = ERROR_OUTOFMEMORY;
            return -1;
        }
        run_args = more;
        run_room = room;
    }
    run_args[run_count++] = arg;
    run_args[run_count] = NULL;
    return 0;
}

void action_os_forgetArgs(void) { run_count = 0; }

/* Quotes a single argument for Windows CreateProcessA command-line parsing. */
static size_t append_quoted(char *dst, size_t pos, size_t cap, const char *arg) {
    int need_quote = (arg[0] == '\0');
    for (const char *p = arg; *p; p++) {
        if (*p == ' ' || *p == '\t' || *p == '"') { need_quote = 1; break; }
    }
    if (!need_quote) {
        for (const char *p = arg; *p; p++) {
            if (pos + 1 < cap) dst[pos] = *p;
            pos++;
        }
        return pos;
    }
    if (pos + 1 < cap) dst[pos] = '"';
    pos++;
    for (const char *p = arg; *p; p++) {
        size_t bs = 0;
        while (*p == '\\') { bs++; p++; }
        if (*p == '\0') {
            for (size_t k = 0; k < bs * 2; k++) {
                if (pos + 1 < cap) dst[pos] = '\\';
                pos++;
            }
            break;
        } else if (*p == '"') {
            for (size_t k = 0; k < bs * 2 + 1; k++) {
                if (pos + 1 < cap) dst[pos] = '\\';
                pos++;
            }
            if (pos + 1 < cap) dst[pos] = '"';
            pos++;
        } else {
            for (size_t k = 0; k < bs; k++) {
                if (pos + 1 < cap) dst[pos] = '\\';
                pos++;
            }
            if (pos + 1 < cap) dst[pos] = *p;
            pos++;
        }
    }
    if (pos + 1 < cap) dst[pos] = '"';
    pos++;
    return pos;
}

int32_t action_os_run(uint32_t in, uint32_t out, uint32_t err) {
    if (run_count == 0) {
        last_err = ERROR_INVALID_PARAMETER;
        return -1;
    }
    size_t cap = 4096;
    char *cmdline = (char *)malloc(cap);
    if (!cmdline) {
        run_count = 0;
        last_err = ERROR_OUTOFMEMORY;
        return -1;
    }
    size_t pos = 0;
    for (uint32_t i = 0; i < run_count; i++) {
        if (i > 0) {
            if (pos + 1 < cap) cmdline[pos] = ' ';
            pos++;
        }
        pos = append_quoted(cmdline, pos, cap, run_args[i]);
    }
    if (pos >= cap) {
        free(cmdline);
        run_count = 0;
        last_err = ERROR_BUFFER_OVERFLOW;
        return -1;
    }
    cmdline[pos] = '\0';

    STARTUPINFOA si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = get_handle(in);
    si.hStdOutput = get_handle(out);
    si.hStdError = get_handle(err);

    BOOL ok = CreateProcessA(
        NULL,
        cmdline,
        NULL,
        NULL,
        TRUE,
        0,
        NULL,
        NULL,
        &si,
        &pi
    );
    free(cmdline);
    run_count = 0;
    if (!ok) {
        last_err = GetLastError();
        return -1;
    }
    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exit_code = 0;
    GetExitCodeProcess(pi.hProcess, &exit_code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int32_t)exit_code;
}

/* ---------------------------------------------------------------- the time */

uint64_t action_os_now(void) {
    FILETIME ft;
    GetSystemTimeAsFileTime(&ft);
    ULARGE_INTEGER uli;
    uli.LowPart = ft.dwLowDateTime;
    uli.HighPart = ft.dwHighDateTime;
    const uint64_t EPOCH_DIFF = 116444736000000000ULL;
    if (uli.QuadPart < EPOCH_DIFF) return 0;
    return (uli.QuadPart - EPOCH_DIFF) / 10000ULL;
}
