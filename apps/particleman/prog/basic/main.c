/* ParticleMan text-only MY-BASIC runner (apps/particleman/prog/basic/main.c).
 * Built with: ll2pasm --type program (uses third_party/my_basic/core/my_basic.c). */

#include "my_basic.h"
#include "stdio.h"
#include "stdlib.h"
#include "string.h"

int main(void) {
    struct mb_interpreter_t *bas = NULL;
    mb_init();
    if (mb_open(&bas) != MB_FUNC_OK) return 1;

    const char *prog =
        "s = 0\n"
        "for i = 1 to 10\n"
        "  s = s + i\n"
        "next i\n"
        "print \"SUM=\"; s\n";

    int rc = mb_load_string(bas, prog, true);
    if (rc != MB_FUNC_OK && rc != MB_FUNC_IGNORE) {
        return 100 + rc;
    }
    rc = mb_run(bas, false);
    if (rc != MB_FUNC_OK && rc != MB_FUNC_IGNORE) {
        return 200 + rc;
    }

    mb_close(&bas);
    mb_dispose();
    return 0;
}
