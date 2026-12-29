/* Bare-metal recursive Fibonacci test (checks calling convention & stack). */

#include "particle_bare.h"

static uint32_t fib(uint32_t n) {
  if (n <= 1) {
    return n;
  }
  return fib(n - 1) + fib(n - 2);
}

int main(void) {
  uint32_t r = fib(10); /* 55 */
  return (r == 55) ? 0 : 1;
}
