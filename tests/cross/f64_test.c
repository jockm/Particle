/* Verify IEEE-754 f64 (double) arithmetic, comparisons, conversions,
 * and >24-bit integer precision on Particle via lib/c/f64_soft.c. */

int main(void) {
    /* Exact 53-bit precision: 2^24 + 1 = 16777217 (lost in f32!) */
    volatile double big = 16777216.0;
    volatile double one = 1.0;
    double sum = big + one;
    if ((int)sum != 16777217) return 1;

    /* Basic add/sub/mul/div */
    volatile double a = 3.5;
    volatile double b = 2.0;
    if ((a + b) != 5.5) return 2;
    if ((a - b) != 1.5) return 3;
    if ((a * b) != 7.0) return 4;
    if ((a / b) != 1.75) return 5;

    /* Negation and ordering */
    volatile double neg = -a;
    if (!(neg < 0.0)) return 6;
    if (!(a > b)) return 7;
    if (!(b < a)) return 8;
    if (!(a >= 3.5)) return 9;
    if (!(b <= 2.0)) return 10;

    /* Integer conversions */
    volatile int x = -42;
    double dx = (double)x;
    if ((int)dx != -42) return 11;

    /* f32 <-> f64 conversions */
    volatile float f = 1.25f;
    double df = (double)f;
    if ((float)df != 1.25f) return 12;

    return 0;
}
