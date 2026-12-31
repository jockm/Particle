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

    /* Real variadic snprintf crossing R1..R4 into stack args */
    int m = snprintf(buf, sizeof(buf), "%s %d 0x%04x %c %u %-5s 100%%",
                     "VA", -7, 0xABu, 'Z', 99u, "ok");
    const char *want2 = "VA -7 0x00ab Z 99 ok    100%";
    if (m != (int)strlen(want2)) return 3;
    if (strcmp(buf, want2) != 0) return 4;

    /* Test sprintf + zero-padded decimal + uppercase hex */
    int k = sprintf(buf, "SUM=%d HEX=%X PAD=%05d", 55, 0xBEEFu, 42);
    const char *want3 = "SUM=55 HEX=BEEF PAD=00042";
    if (k != (int)strlen(want3)) return 5;
    if (strcmp(buf, want3) != 0) return 6;

    return 0;
}
