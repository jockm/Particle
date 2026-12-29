/* Bare-metal async-trap mask/unmask smoke test. */

#include "particle_bare.h"

int main(void) {
  particle_di();
  particle_ei();
  return 0;
}
