#ifndef PARTICLEMAN_OS_H
#define PARTICLEMAN_OS_H

/* ParticleMan OS call numbers (matching lib/particleman/abi/abi.inc). */
#define PM_CALL_GET_ARGS      0x202
#define PM_CALL_GET_ENV       0x303
#define PM_CALL_CONSOLE_WRITE 0x108
#define PM_CALL_CONSOLE_READ  0x209
#define PM_CALL_OPEN          0x110
#define PM_CALL_CLOSE         0x11
#define PM_CALL_READ          0x212
#define PM_CALL_WRITE         0x113
#define PM_CALL_POSITION      0x14
#define PM_CALL_RELOCATE      0x15

/* PmCallOpen R2 flags (matching lib/particleman/abi/abi.inc). */
#define PM_OPEN_CREATE        1
#define PM_OPEN_CONTAINER     2
#define PM_OPEN_TRUNCATE      4
#define PM_OPEN_APPEND        8

/* Raw TRAP 1 helpers implemented in lib/c/crt0_pm.asm. */
extern int pm_os_call(int call, int a2, int a3, int a4);
extern int pm_os_call_err(int call, int a2, int a3, int a4, int *err_out);

static inline int pm_write(const char *buf, int len) {
    return pm_os_call(PM_CALL_CONSOLE_WRITE, 0, (int)buf, len);
}

static inline int pm_puts(const char *s) {
    int n = 0;
    while (s[n] != 0) n++;
    return pm_write(s, n);
}

#endif
