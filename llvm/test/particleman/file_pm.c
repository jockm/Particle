/* ParticleMan native-API file create / write / read / delete test. */

#include "particleman.h"

int main(void) {
  const char *path = "/boot/temp/llvm_test.txt";
  const char *msg = "particleman";
  uint8_t buf[32];

  PmCallResult h = pmOpen(path, PmOpenCreate);
  if (h.err != DeviceErrNone) {
    return 1;
  }
  PmCallResult w = pmWriteFile(h.result, msg, 11);
  pmClose(h.result);
  if (w.err != DeviceErrNone || w.result != 11) {
    pmDelete(path);
    return 2;
  }

  h = pmOpen(path, 0);
  if (h.err != DeviceErrNone) {
    pmDelete(path);
    return 3;
  }
  PmCallResult r = pmReadFile(h.result, buf, sizeof(buf));
  pmClose(h.result);
  pmDelete(path);
  if (r.err != DeviceErrNone || r.result != 11) {
    return 4;
  }
  return 0;
}
