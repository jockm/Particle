#include "stdio.h"
#include "string.h"

int main(void) {
    char buf[128];
    const char *name = "Particle";
    unsigned int args[5];
    args[0] = (unsigned int)name;
    args[1] = (unsigned int)-42;
    args[2] = 0xCAFEu;
    args[3] = (unsigned int)'!';
    args[4] = 12345u;

    int n = pm_vfmt(buf, sizeof(buf), "%s %d 0x%X %c %u 100%%", args, 5);
    const char *want = "Particle -42 0xCAFE ! 12345 100%";
    if (n != (int)strlen(want)) return 1;
    if (strcmp(buf, want) != 0) return 2;

    pm_print_fmt("%s %d 0x%X %c %u 100%%\n", args, 5);
    return 0;
}
