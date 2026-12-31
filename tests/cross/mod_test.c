static const int g_base = 8;

static int add_scaled(int a, int b) {
    return a + b * 2;
}

int ModuleMain(void) {
    return g_base + add_scaled(10, 12);
}
