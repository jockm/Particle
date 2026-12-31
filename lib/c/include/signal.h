#ifndef _PARTICLE_SIGNAL_H
#define _PARTICLE_SIGNAL_H

typedef int sig_atomic_t;
typedef void (*sig_handler_t)(int);

#define SIG_DFL ((sig_handler_t)0)
#define SIG_IGN ((sig_handler_t)1)
#define SIG_ERR ((sig_handler_t)-1)

#define SIGINT  2
#define SIGILL  4
#define SIGABRT 6
#define SIGFPE  8
#define SIGSEGV 11
#define SIGPIPE 13
#define SIGTERM 15

sig_handler_t signal(int sig, sig_handler_t handler);

#endif
