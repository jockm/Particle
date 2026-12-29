/* Minimal bare-metal hello world for Particle (psim channel 0 console). */

#include "particle_bare.h"

int main(void) {
  particle_puts("Hello from bare-metal Particle!\n");
  return 0;
}
