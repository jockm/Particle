#include "ctype.h"
#include "stdlib.h"
#include "string.h"

static const char *g_keywords[4] = { "PRINT", "LET", "IF", NULL };
static const int g_vals[3] = { 10, 20, 12 };

int main(void) {
    /* Verify global [N x ptr] and [N x i32] initializer tables */
    if (strcmp(g_keywords[0], "PRINT") != 0) return 1;
    if (strcmp(g_keywords[2], "IF") != 0) return 2;
    if (g_keywords[3] != NULL) return 3;
    if ((g_vals[0] + g_vals[1] + g_vals[2]) != 42) return 4;

    /* Verify ctype.h */
    if (!isalpha('A') || !isdigit('7') || !isspace(' ')) return 5;
    if (toupper('m') != 'M' || tolower('Z') != 'z') return 6;

    /* Verify free-list calloc/realloc/free + coalescing */
    char *a = (char *)calloc(16, 1);
    if (a == NULL || a[0] != 0 || a[15] != 0) return 7;
    strcpy(a, "basic");
    char *b = (char *)malloc(32);
    if (b == NULL) return 8;
    a = (char *)realloc(a, 64);
    if (a == NULL || strcmp(a, "basic") != 0) return 9;
    free(a);
    free(b);
    /* After freeing both, a large allocation should succeed by coalescing */
    char *c = (char *)malloc(128);
    if (c == NULL) return 10;
    free(c);

    return 0;
}
