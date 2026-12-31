#ifndef PARTICLEMAN_OS_H
#define PARTICLEMAN_OS_H

/* ParticleMan OS call numbers (matching lib/particleman/abi/abi.inc). */
#define PM_CALL_GET_ARGS      0x202
#define PM_CALL_GET_ENV       0x303
#define PM_CALL_CONSOLE_WRITE 0x108
#define PM_CALL_CONSOLE_READ  0x209

/* Raw TRAP 1 helper implemented in lib/c/crt0_pm.asm. */
extern int pm_os_call(int call, int a2, int a3, int a4);

static inline int pm_write(const char *buf, int len) {
    return pm_os_call(PM_CALL_CONSOLE_WRITE, 0, (int)buf, len);
}

static inline int pm_puts(const char *s) {
    int n = 0;
    while (s[n] != 0) n++;
    return pm_write(s, n);
}

#endif
