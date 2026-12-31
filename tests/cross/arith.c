int add(int a, int b) { return a + b; }
int sub(int a, int b) { return a - b; }
int mul(int a, int b) { return a * b; }
int sdiv_fn(int a, int b) { return a / b; }
int srem_fn(int a, int b) { return a % b; }
unsigned udiv_fn(unsigned a, unsigned b) { return a / b; }
unsigned urem_fn(unsigned a, unsigned b) { return a % b; }
int bit_ops(int a, int b) { return ((a & b) | (a ^ b)) + ((a << 2) - (b >> 1)); }

int main(void) {
    if (add(17, 25) != 42) return 1;
    if (sub(100, 58) != 42) return 2;
    if (mul(6, 7) != 42) return 3;
    if (sdiv_fn(-20, 3) != -6) return 4;
    if (srem_fn(-20, 3) != -2) return 5;
    if (udiv_fn(100u, 7u) != 14u) return 6;
    if (urem_fn(100u, 7u) != 2u) return 7;
    if (bit_ops(0x12, 0x0A) != (0x1A + (0x48 - 0x05))) return 8;
    return 0;
}
