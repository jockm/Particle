/* ParticleMan OS call trampoline (TRAP 1).
 *
 * Signature:
 *   PmCallResult pmOsCall(uint32_t call, uint32_t a2, const void *buf, uint32_t len);
 *
 * ABI registers match ParticleMan TRAP 1 directly:
 *   In:  R1 = call, R2 = a2, R3 = buf, R4 = len
 *   Out: R1 = result, R2 = err
 */

  .text
  .globl pmOsCall
pmOsCall:
  trap 1
  rret
