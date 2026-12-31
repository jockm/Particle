#ifndef _PARTICLE_SYS_STAT_H
#define _PARTICLE_SYS_STAT_H

#include "types.h"
struct stat {
    int st_mode;
    off_t st_size;
};
#define S_IFMT  0170000
#define S_IFDIR 0040000
#define S_IFREG 0100000
#define S_ISDIR(m) (((m) & S_IFMT) == S_IFDIR)
#define S_ISREG(m) (((m) & S_IFMT) == S_IFREG)
static inline int stat(const char *path, struct stat *buf) { (void)path; (void)buf; return -1; }

#endif
