/* Native ParticleMan C API (mirrors lib/particleman/particleman/particleman.act). */

#ifndef PARTICLEMAN_H
#define PARTICLEMAN_H

#include "particleman_abi.h"
#include <stddef.h>
#include <stdint.h>

typedef struct {
  uint32_t result;
  uint32_t err;
} PmCallResult;

/* Low-level TRAP 1 entry point (implemented in particleman_calls.S). */
PmCallResult pmOsCall(uint32_t call, uint32_t a2, const void *buf, uint32_t len);

/* Console */
uint32_t pmPrint(const char *s);
PmCallResult pmWrite(const void *buf, uint32_t n);
PmCallResult pmRead(void *buf, uint32_t len);
PmCallResult pmReadKeys(void *buf, uint32_t len);
PmCallResult pmReadWithin(void *buf, uint32_t len, uint32_t ms);
PmCallResult pmReadKeysWithin(void *buf, uint32_t len, uint32_t ms);
PmCallResult pmConsoleMode(uint32_t mode);
int pmInputGiven(void);
int pmOutputGiven(void);

/* Arguments and environment */
PmCallResult pmArgs(void *buf, uint32_t len);
PmCallResult pmGetEnv(const char *name, uint8_t *buf, uint32_t len);
uint32_t pmSetEnv(const void *buf, uint32_t nameLen, uint32_t totalLen);
PmCallResult pmEnvList(void *buf, uint32_t len);

/* Files and directories */
PmCallResult pmOpen(const char *path, uint32_t flags);
uint32_t pmClose(uint32_t handle);
PmCallResult pmReadFile(uint32_t handle, void *buf, uint32_t len);
PmCallResult pmReadFileWithin(uint32_t handle, void *buf, uint32_t len, uint32_t ms);
PmCallResult pmWriteFile(uint32_t handle, const void *buf, uint32_t n);
PmCallResult pmPosition(uint32_t handle);
PmCallResult pmRelocate(uint32_t handle, uint32_t to);
PmCallResult pmReadEntry(uint32_t handle, void *buf, uint32_t len);
PmCallResult pmMeta(const char *path, uint8_t *buf, uint32_t len);
uint32_t pmDelete(const char *path);
uint32_t pmRename(const char *from, const char *to);
uint32_t pmMakeDir(const char *path);
uint32_t pmChangeDir(const char *path);
PmCallResult pmGetDir(void *buf, uint32_t len);

/* Processes, time, and system */
PmCallResult pmRun(const char *cmdline, uint32_t flags);
PmCallResult pmWait(uint32_t pid);
uint32_t pmKill(uint32_t pid, uint32_t flags);
PmCallResult pmProcesses(void *buf, uint32_t len);
PmCallResult pmPipe(void);
uint32_t pmSleep(uint32_t ms);
uint32_t pmYield(void);
PmCallResult pmGetTime(void *buf, uint32_t len);
PmCallResult pmSystem(void *buf, uint32_t len);
PmCallResult pmLogRead(void *buf, uint32_t len, uint32_t flags);
uint32_t pmWindow(const char *title);
uint32_t pmWindowClose(void);
uint32_t pmReboot(uint32_t flags, uint32_t waitMs);

#endif /* PARTICLEMAN_H */
