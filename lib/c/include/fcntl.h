#ifndef _PARTICLE_FCNTL_H
#define _PARTICLE_FCNTL_H

#define O_RDONLY 0
#define O_WRONLY 1
#define O_RDWR   2
#define O_CREAT  0x40
#define O_TRUNC  0x200
#define O_APPEND 0x400

#define F_GETFD    1
#define F_SETFD    2
#define FD_CLOEXEC 1

static inline int fcntl(int fd, int cmd, ...) { (void)fd; (void)cmd; return 0; }

#endif
