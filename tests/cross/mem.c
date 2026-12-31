int g_init = 7;
int g_bss;
int g_arr[5];

int sum6(int a, int b, int c, int d, int e, int f) {
    return a + b + c + d + e + f;
}

int double_it(int x) { return x * 2; }

int apply(int (*fn)(int), int x) {
    return fn(x);
}

int main(void) {
    if (g_init != 7) return 1;
    if (g_bss != 0) return 2;
    g_bss = 13;
    if (g_bss != 13) return 3;

    for (int i = 0; i < 5; i++) {
        g_arr[i] = i * 3;
    }
    int sum = 0;
    for (int i = 0; i < 5; i++) {
        sum += g_arr[i];
    }
    if (sum != 30) return 4;

    if (sum6(1, 2, 3, 4, 5, 6) != 21) return 5;
    if (apply(double_it, 21) != 42) return 6;
    return 0;
}
