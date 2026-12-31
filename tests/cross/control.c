int fib(int n) {
    if (n <= 1) return n;
    return fib(n - 1) + fib(n - 2);
}

int fact(int n) {
    int acc = 1;
    for (int i = 2; i <= n; i++) {
        acc = acc * i;
    }
    return acc;
}

int pick(int x) {
    switch (x) {
        case 1: return 10;
        case 2: return 20;
        case 3: return 30;
        default: return 99;
    }
}

int main(void) {
    if (fib(10) != 55) return 1;
    if (fact(6) != 720) return 2;
    if (pick(1) != 10) return 3;
    if (pick(2) != 20) return 4;
    if (pick(3) != 30) return 5;
    if (pick(7) != 99) return 6;
    return 0;
}
