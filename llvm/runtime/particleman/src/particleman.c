/* Native ParticleMan C API wrappers backed by pmOsCall (TRAP 1). */

#include "particleman.h"

static uint32_t pmStrLen(const char *s) {
  uint32_t n = 0;
  while (s && s[n] != '\0') {
    ++n;
  }
  return n;
}

static uint32_t pmTimeoutBits(uint32_t ms) {
  if (ms > PmReadMsMost) {
    ms = PmReadMsMost;
  }
  return PmReadTimed | (ms << PmReadMsShift);
}

uint32_t pmPrint(const char *s) {
  PmCallResult r = pmOsCall(PmCallConsoleWrite, 0, s, pmStrLen(s));
  return r.result;
}

PmCallResult pmWrite(const void *buf, uint32_t n) {
  return pmOsCall(PmCallConsoleWrite, 0, buf, n);
}

PmCallResult pmRead(void *buf, uint32_t len) {
  return pmOsCall(PmCallConsoleRead, 0, buf, len);
}

PmCallResult pmReadKeys(void *buf, uint32_t len) {
  return pmOsCall(PmCallConsoleRead, PmReadKeys, buf, len);
}

PmCallResult pmReadWithin(void *buf, uint32_t len, uint32_t ms) {
  return pmOsCall(PmCallConsoleRead, pmTimeoutBits(ms), buf, len);
}

PmCallResult pmReadKeysWithin(void *buf, uint32_t len, uint32_t ms) {
  return pmOsCall(PmCallConsoleRead, PmReadKeys | pmTimeoutBits(ms), buf, len);
}

PmCallResult pmConsoleMode(uint32_t mode) {
  return pmOsCall(PmCallConsoleMode, mode, 0, 0);
}

int pmInputGiven(void) {
  return (pmConsoleMode(PmConsoleAsk).result & PmConsoleGivenIn) != 0;
}

int pmOutputGiven(void) {
  return (pmConsoleMode(PmConsoleAsk).result & PmConsoleGivenOut) != 0;
}

PmCallResult pmArgs(void *buf, uint32_t len) {
  return pmOsCall(PmCallGetArgs, 0, buf, len);
}

PmCallResult pmGetEnv(const char *name, uint8_t *buf, uint32_t len) {
  uint32_t n = pmStrLen(name);
  if (n > len) {
    PmCallResult err = {0, PmErrBadArgument};
    return err;
  }
  for (uint32_t i = 0; i < n; ++i) {
    buf[i] = (uint8_t)name[i];
  }
  return pmOsCall(PmCallGetEnv, n, buf, len);
}

uint32_t pmSetEnv(const void *buf, uint32_t nameLen, uint32_t totalLen) {
  if (nameLen > totalLen) {
    return PmErrBadArgument;
  }
  return pmOsCall(PmCallSetEnv, nameLen, buf, totalLen).err;
}

PmCallResult pmEnvList(void *buf, uint32_t len) {
  return pmOsCall(PmCallEnvList, 0, buf, len);
}

PmCallResult pmOpen(const char *path, uint32_t flags) {
  return pmOsCall(PmCallOpen, flags, path, pmStrLen(path));
}

uint32_t pmClose(uint32_t handle) {
  return pmOsCall(PmCallClose, handle, 0, 0).err;
}

PmCallResult pmReadFile(uint32_t handle, void *buf, uint32_t len) {
  return pmOsCall(PmCallRead, handle, buf, len);
}

PmCallResult pmReadFileWithin(uint32_t handle, void *buf, uint32_t len, uint32_t ms) {
  return pmOsCall(PmCallRead, (handle & (PmReadTimed - 1u)) | pmTimeoutBits(ms), buf, len);
}

PmCallResult pmWriteFile(uint32_t handle, const void *buf, uint32_t n) {
  return pmOsCall(PmCallWrite, handle, buf, n);
}

PmCallResult pmPosition(uint32_t handle) {
  return pmOsCall(PmCallPosition, handle, 0, 0);
}

PmCallResult pmRelocate(uint32_t handle, uint32_t to) {
  return pmOsCall(PmCallRelocate, handle, (const void *)(uintptr_t)to, 0);
}

PmCallResult pmReadEntry(uint32_t handle, void *buf, uint32_t len) {
  return pmOsCall(PmCallReadEntry, handle, buf, len);
}

PmCallResult pmMeta(const char *path, uint8_t *buf, uint32_t len) {
  uint32_t n = pmStrLen(path);
  if (n > len) {
    PmCallResult err = {0, PmErrBadArgument};
    return err;
  }
  for (uint32_t i = 0; i < n; ++i) {
    buf[i] = (uint8_t)path[i];
  }
  return pmOsCall(PmCallMeta, n, buf, len);
}

uint32_t pmDelete(const char *path) {
  return pmOsCall(PmCallDelete, 0, path, pmStrLen(path)).err;
}

uint32_t pmRename(const char *from, const char *to) {
  uint8_t scratch[528];
  uint32_t flen = pmStrLen(from);
  uint32_t tlen = pmStrLen(to);
  if (flen + tlen + 2 > sizeof(scratch)) {
    return PmErrBadArgument;
  }
  uint32_t at = 0;
  for (uint32_t i = 0; i < flen; ++i) {
    scratch[at++] = (uint8_t)from[i];
  }
  scratch[at++] = 0;
  for (uint32_t i = 0; i < tlen; ++i) {
    scratch[at++] = (uint8_t)to[i];
  }
  scratch[at++] = 0;
  return pmOsCall(PmCallRename, 0, scratch, at).err;
}

uint32_t pmMakeDir(const char *path) {
  PmCallResult r = pmOpen(path, PmOpenCreate | PmOpenContainer);
  if (r.err != DeviceErrNone) {
    return r.err;
  }
  return pmClose(r.result);
}

uint32_t pmChangeDir(const char *path) {
  return pmOsCall(PmCallChangeDir, 0, path, pmStrLen(path)).err;
}

PmCallResult pmGetDir(void *buf, uint32_t len) {
  return pmOsCall(PmCallGetDir, 0, buf, len);
}

PmCallResult pmRun(const char *cmdline, uint32_t flags) {
  return pmOsCall(PmCallRun, flags, cmdline, pmStrLen(cmdline));
}

PmCallResult pmWait(uint32_t pid) {
  return pmOsCall(PmCallWait, pid, 0, 0);
}

uint32_t pmKill(uint32_t pid, uint32_t flags) {
  return pmOsCall(PmCallKill, pid, (const void *)(uintptr_t)flags, 0).err;
}

PmCallResult pmProcesses(void *buf, uint32_t len) {
  return pmOsCall(PmCallProcesses, 0, buf, len);
}

PmCallResult pmPipe(void) {
  return pmOsCall(PmCallPipe, 0, 0, 0);
}

uint32_t pmSleep(uint32_t ms) {
  return pmOsCall(PmCallSleep, ms, 0, 0).err;
}

uint32_t pmYield(void) {
  return pmOsCall(PmCallYield, 0, 0, 0).err;
}

PmCallResult pmGetTime(void *buf, uint32_t len) {
  return pmOsCall(PmCallGetTime, 0, buf, len);
}

PmCallResult pmSystem(void *buf, uint32_t len) {
  return pmOsCall(PmCallSystem, 0, buf, len);
}

PmCallResult pmLogRead(void *buf, uint32_t len, uint32_t flags) {
  return pmOsCall(PmCallLogRead, flags, buf, len);
}

uint32_t pmWindow(const char *title) {
  return pmOsCall(PmCallWindow, 0, title, pmStrLen(title)).err;
}

uint32_t pmWindowClose(void) {
  return pmOsCall(PmCallWindowClose, 0, 0, 0).err;
}

uint32_t pmReboot(uint32_t flags, uint32_t waitMs) {
  return pmOsCall(PmCallReboot, flags, (const void *)(uintptr_t)waitMs, 0).err;
}
