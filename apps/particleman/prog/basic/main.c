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
    if (rc != MB_FUNC_OK) {
        int pos = 0;
        unsigned short row = 0, col = 0;
        mb_error_e err = mb_get_last_error(bas, 0, &pos, &row, &col);
        return (rc << 16) | ((int)err << 8) | (pos & 0xFF);
    }
    rc = mb_run(bas, false);
    if (rc != MB_FUNC_OK) {
        int pos = 0;
        unsigned short row = 0, col = 0;
        mb_error_e err = mb_get_last_error(bas, 0, &pos, &row, &col);
        return 0x80000000 | (rc << 16) | ((int)err << 8) | (pos & 0xFF);
    }

    mb_value_t val;
    val.type = MB_DT_NIL;
    val.value.integer = 0;
    if (mb_get_value_by_name(bas, NULL, "S", &val) != MB_FUNC_OK) {
        return 0x70000001;
    }
    int got = (val.type == MB_DT_INT) ? (int)val.value.integer
            : (val.type == MB_DT_REAL) ? (int)val.value.float_point
            : -999;

    mb_close(&bas);
    mb_dispose();
    return (got == 55) ? 0 : (0x60000000 | (val.type << 16) | (got & 0xFFFF));
}
