//act:build llvm && (macos || linux)

/* What `os` needs of the C library that differs between macOS and Linux: the
 * numbers of the flags and the errors, and the layouts of its structures
 * (AT-718). os_posix.act declares these functions. Those that can fail give
 * -1, and action_os_error() then says what it was. The simple calls are here
 * too, so that a program can have a function called `close` of its own. */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

/* ------------------------------------------------------------- the errors */

uint32_t action_os_error(void) { return (uint32_t)errno; }

/* Problem in os.act */
enum { NONE, NOT_FOUND, EXISTS, NOT_EMPTY, DENIED, NO_SPACE, NO_MEMORY, IN_USE,
       UNSUPPORTED, INTERRUPTED, TIMED_OUT, BAD_ARGUMENT, TOO_LONG, FAILED,
       IS_DIRECTORY, READ_ONLY };

uint32_t action_os_problem(uint32_t code) {
    if (code == ENOTEMPTY) return NOT_EMPTY;
    if (code == ENOTSUP || code == EOPNOTSUPP) return UNSUPPORTED;
    switch (code) {
        case 0: return NONE;
        case ENOENT: return NOT_FOUND;
        case EEXIST: return EXISTS;
        case EACCES: case EPERM: return DENIED;
        case EROFS: return READ_ONLY;
        case ENOSPC: case EDQUOT: return NO_SPACE;
        case ENOMEM: return NO_MEMORY;
        case EBUSY: case ETXTBSY: return IN_USE;
        case ENOSYS: case ENOTTY: return UNSUPPORTED;
        case EINTR: return INTERRUPTED;
        case ETIMEDOUT: return TIMED_OUT;
        case EINVAL: case EBADF: case ENOTDIR: case ESPIPE: return BAD_ARGUMENT;
        case EISDIR: return IS_DIRECTORY;
        case ENAMETOOLONG: case E2BIG: case ERANGE: return TOO_LONG;
        default: return FAILED;
    }
}

/* -------------------------------------------------------------- the files */

int32_t action_os_open(const char *path, uint32_t flags) {
    int how = (flags & 3) == 3 ? O_RDWR : (flags & 2) ? O_WRONLY : O_RDONLY;
    if (flags & 4) how |= O_CREAT;
    if (flags & 8) how |= O_TRUNC;
    if (flags & 16) how |= O_APPEND;
    int fd;
    do fd = open(path, how | O_CLOEXEC, 0666); while (fd < 0 && errno == EINTR);
    return fd;
}

int64_t action_os_read(uint32_t fd, void *to, uint64_t size) {
    ssize_t n;
    do n = read((int)fd, to, size); while (n < 0 && errno == EINTR);
    return n;
}

/* 1 when there is something to read, or the end; 0 when nothing came in time.
 * select, as poll doesn't work for every terminal on macOS */
static int comes(int fd, uint32_t milliseconds) {
    if (fd < 0 || fd >= FD_SETSIZE) {
        errno = EBADF;
        return -1;
    }
    for (;;) {
        fd_set set;
        FD_ZERO(&set);
        FD_SET(fd, &set);
        struct timeval time = {milliseconds / 1000, (int)(milliseconds % 1000) * 1000};
        int n = select(fd + 1, &set, NULL, NULL, &time);
        if (n >= 0 || errno != EINTR) return n;
    }
}

int64_t action_os_readWithin(uint32_t fd, void *to, uint64_t size, uint32_t milliseconds) {
    int n = comes((int)fd, milliseconds);
    if (n < 0) return -1;
    if (n == 0) {
        errno = ETIMEDOUT;
        return -1;
    }
    return action_os_read(fd, to, size);
}

int64_t action_os_write(uint32_t fd, const void *from, uint64_t size) {
    ssize_t n;
    do n = write((int)fd, from, size); while (n < 0 && errno == EINTR);
    return n;
}

int64_t action_os_seek(uint32_t fd, uint64_t to) { return lseek((int)fd, (off_t)to, SEEK_SET); }

int32_t action_os_close(uint32_t fd) { return close((int)fd); }

int32_t action_os_remove(const char *path) { return unlink(path); }

int32_t action_os_rename(const char *from, const char *to) { return rename(from, to); }

/* ------------------------------------------------------------ the console */

/* How the terminal was before raw mode. It is put back when the program ends,
 * also when a signal ends it. */
static struct termios normal_mode;
static volatile sig_atomic_t is_raw;

static void put_back(void) {
    if (!is_raw) return;
    is_raw = 0;
    tcsetattr(0, TCSADRAIN, &normal_mode);
}

static void put_back_and_end(int signal_number) {
    put_back();
    signal(signal_number, SIG_DFL);
    raise(signal_number);
}

/* The mode it had, 1 for raw */
int32_t action_os_consoleMode(uint32_t mode) {
    static int ready;
    int had = is_raw;
    if (mode > 1) {
        errno = EINVAL;
        return -1;
    }
    if (!isatty(0)) {
        errno = ENOTTY;
        return -1;
    }
    if (mode == 0) put_back();
    if (mode == 0 || had) return had;
    if (tcgetattr(0, &normal_mode) != 0) return -1;
    if (!ready) {
        ready = 1;
        atexit(put_back);
        int ends[] = {SIGINT, SIGTERM, SIGHUP, SIGQUIT};
        for (unsigned i = 0; i < sizeof ends / sizeof *ends; i++) {
            /* One that the program itself ignores or takes stays so */
            struct sigaction now, ours = {0};
            sigaction(ends[i], NULL, &now);
            ours.sa_handler = put_back_and_end;
            if (now.sa_handler == SIG_DFL) sigaction(ends[i], &ours, NULL);
        }
    }
    struct termios raw = normal_mode;
    raw.c_lflag &= ~(tcflag_t)(ICANON | ECHO | ISIG | IEXTEN);
    raw.c_iflag &= ~(tcflag_t)IXON;
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    if (tcsetattr(0, TCSADRAIN, &raw) != 0) return -1;
    is_raw = 1;
    return 0;
}

/* -------------------------------------------------------- the directories */

/* Info in os.act */
struct info { uint32_t size, kind, modified; };

int32_t action_os_stat(const char *path, struct info *to) {
    struct stat s;
    if (stat(path, &s) != 0) return -1;
    to->size = (uint64_t)s.st_size > UINT32_MAX ? UINT32_MAX : (uint32_t)s.st_size;
    to->kind = S_ISREG(s.st_mode) ? 0 : S_ISDIR(s.st_mode) ? 1 : S_ISCHR(s.st_mode) || S_ISBLK(s.st_mode) ? 2 : 3;
    to->modified = (uint32_t)s.st_mtime;
    return 0;
}

/* Copies a text with its end; -1 when it doesn't fit */
static int32_t give(const char *text, char *out, uint32_t capacity) {
    size_t n = strlen(text);
    if (n >= capacity) {
        errno = ERANGE;
        return -1;
    }
    memcpy(out, text, n + 1);
    return 0;
}

uint64_t action_os_openDir(const char *path) { return (uint64_t)(uintptr_t)opendir(path); }

int32_t action_os_closeDir(uint64_t dir) { return closedir((DIR *)(uintptr_t)dir); }

/* 1 for an entry, 0 at the end */
int32_t action_os_nextEntry(uint64_t dir, char *out, uint32_t capacity) {
    for (;;) {
        errno = 0;
        struct dirent *e = readdir((DIR *)(uintptr_t)dir);
        if (!e) return errno == 0 ? 0 : -1;
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0) continue;
        return give(e->d_name, out, capacity) == 0 ? 1 : -1;
    }
}

int32_t action_os_currentDir(char *out, uint32_t capacity) { return getcwd(out, capacity) ? 0 : -1; }

int32_t action_os_makeDir(const char *path) { return mkdir(path, 0777); }

int32_t action_os_removeDir(const char *path) { return rmdir(path); }

int32_t action_os_changeDir(const char *path) { return chdir(path); }

/* ----------------------------------------- the environment, the arguments */

/* 1 when it is set, 0 when it isn't */
int32_t action_os_getEnv(const char *name, char *out, uint32_t capacity) {
    const char *value = getenv(name);
    if (!value) return 0;
    return give(value, out, capacity) == 0 ? 1 : -1;
}

/* Both C libraries call this before main, with main's parameters */
static int arg_count;
static char **arg_list;
__attribute__((constructor)) static void keep_args(int count, char **list) {
    arg_count = count;
    arg_list = list;
}

uint32_t action_os_argCount(void) { return (uint32_t)arg_count; }

int32_t action_os_arg(uint32_t i, char *out, uint32_t capacity) { return give(arg_list[i], out, capacity); }

/* --------------------------------------------- this program, other programs */

void action_os_exit(uint32_t status) { exit((int)status); }

static char **run_args;
static uint32_t run_count, run_room;

int32_t action_os_addArg(const char *arg) {
    if (run_count + 1 >= run_room) {
        uint32_t room = run_room ? run_room * 2 : 16;
        char **more = realloc(run_args, room * sizeof *more);
        if (!more) return -1;
        run_args = more;
        run_room = room;
    }
    run_args[run_count++] = (char *)arg;
    run_args[run_count] = NULL;
    return 0;
}

/* Runs the program with the arguments that were added, the first of them its
 * name, and waits. Gives its exit status, or 128 and the signal that ended
 * it. The strings are still the caller's. */
int32_t action_os_run(uint32_t in, uint32_t out, uint32_t err) {
    posix_spawn_file_actions_t files;
    /* Copies above 2 first: in, out and err may be each other's numbers */
    int from[3] = {(int)in, (int)out, (int)err}, copy[3] = {-1, -1, -1};
    int problem = 0, status = 0;
    pid_t child;
    if (posix_spawn_file_actions_init(&files) != 0) return -1;
    for (int i = 0; i < 3 && !problem; i++) {
        if (from[i] == i) continue;
        copy[i] = fcntl(from[i], F_DUPFD_CLOEXEC, 3);
        if (copy[i] < 0) problem = errno;
        else problem = posix_spawn_file_actions_adddup2(&files, copy[i], i);
    }
    if (!problem) problem = posix_spawnp(&child, run_args[0], &files, NULL, run_args, environ);
    posix_spawn_file_actions_destroy(&files);
    for (int i = 0; i < 3; i++) if (copy[i] >= 0) close(copy[i]);
    run_count = 0;
    if (problem) {
        errno = problem;
        return -1;
    }
    while (waitpid(child, &status, 0) < 0) if (errno != EINTR) return -1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

void action_os_forgetArgs(void) { run_count = 0; }

/* ---------------------------------------------------------------- the time */

uint64_t action_os_now(void) {
    struct timeval t;
    gettimeofday(&t, NULL);
    return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_usec / 1000;
}
