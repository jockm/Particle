int main(void) {
    unsigned long long a = 0x123456789ABCDEF0ULL;
    unsigned long long b = 0x0000000100000020ULL;

    unsigned long long s = a + b;
    if (s != 0x123456799ABCDF10ULL) return 1;

    unsigned long long d = a - b;
    if (d != 0x123456779ABCDED0ULL) return 2;

    unsigned long long x = 1000000ULL;
    unsigned long long y = 1000000ULL;
    if ((x * y) != 1000000000000ULL) return 3;

    unsigned long long and_v = a & 0xFFFFFFFF00000000ULL;
    if (and_v != 0x1234567800000000ULL) return 4;

    if ((long long)(-5) >= (long long)5) return 5;
    if ((unsigned long long)100 <= (unsigned long long)50) return 6;

    long long neg32 = -42;
    if (neg32 != -42LL) return 7;

    unsigned int lo = (unsigned int)(a & 0xFFFFFFFFULL);
    if (lo != 0x9ABCDEF0u) return 8;

    return 0;
}
