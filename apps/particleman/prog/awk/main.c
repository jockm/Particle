/* ParticleMan standalone runner for onetrueawk/awk (apps/particleman/prog/awk/main.c).
 * third_party/awk/main.c is compiled with -Dmain=awk_main so the submodule stays untouched. */

extern int awk_main(int argc, char *argv[]);

int main(void) {
    char *argv[3];
    argv[0] = "awk";
    argv[1] = "BEGIN { s = 0; for (i = 1; i <= 10; i++) s += i; exit s }";
    argv[2] = 0;
    return awk_main(2, argv);
}
