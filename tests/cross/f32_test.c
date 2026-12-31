int main(void) {
    volatile float a = 3.5f;
    volatile float b = 2.0f;

    float sum = a + b;
    if (sum != 5.5f) return 1;

    float diff = a - b;
    if (diff != 1.5f) return 2;

    float prod = a * b;
    if (prod != 7.0f) return 3;

    float quot = a / b;
    if (quot != 1.75f) return 4;

    float neg = -a;
    if (neg != -3.5f) return 5;

    if (!(a > b)) return 6;
    if (a < b) return 7;

    int i = (int)prod;
    if (i != 7) return 8;

    float back = (float)42;
    if (back != 42.0f) return 9;

    return 0;
}
