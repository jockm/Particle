struct Pair {
    int a;
    int b;
};

struct Mixed {
    char c;
    short s;
    int x;
};

int sum_pair(struct Pair *p) {
    return p->a + p->b;
}

int main(void) {
    struct Pair p = {15, 27};
    if (sum_pair(&p) != 42) return 1;

    struct Pair arr[3];
    for (int i = 0; i < 3; i++) {
        arr[i].a = i + 1;
        arr[i].b = (i + 1) * 10;
    }
    int total = 0;
    for (int i = 0; i < 3; i++) {
        total += sum_pair(&arr[i]);
    }
    if (total != 66) return 2;

    struct Mixed m;
    m.c = 5;
    m.s = 7;
    m.x = 30;
    if ((m.c + m.s + m.x) != 42) return 3;

    return 0;
}
