static int helper_scale(int x) {
    return x * 2;
}

int add(int a, int b) {
    return a + b;
}

int sum5(int a, int b, int c, int d, int e) {
    return a + b + c + d + helper_scale(e);
}

int sub_val(int a, int b) {
    return a - b;
}
