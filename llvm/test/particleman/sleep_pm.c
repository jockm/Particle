/* ParticleMan native-API sleep and time smoke test. */

#include "particleman.h"

int main(void) {
  uint8_t t[PmTimeBytes];
  PmCallResult r = pmGetTime(t, sizeof(t));
  if (r.err != DeviceErrNone) {
    return 1;
  }
  if (pmSleep(50) != DeviceErrNone) {
    return 2;
  }
  return 0;
}
