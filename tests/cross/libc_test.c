#include "string.h"
#include "stdlib.h"
#include "stdint.h"

/* Simple CRC32 (IEEE 802.3 polynomial 0xEDB88320). */
static uint32_t crc32_compute(const uint8_t *data, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint32_t)data[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = (uint32_t)-(int32_t)(crc & 1u);
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }
    return ~crc;
}

int main(void) {
    char buf[32];
    memset(buf, 'X', 16);
    buf[16] = 0;
    if (strlen(buf) != 16) return 1;
    if (buf[0] != 'X' || buf[15] != 'X') return 2;

    strcpy(buf, "Particle");
    if (strlen(buf) != 8) return 3;
    if (strcmp(buf, "Particle") != 0) return 4;
    if (strncmp(buf, "Part", 4) != 0) return 5;

    /* Overlapping memmove (forward shift) */
    memmove(buf + 2, buf, 9);
    if (strcmp(buf + 2, "Particle") != 0) return 6;

    /* Dynamic allocation from repo-owned bump allocator */
    char *p = (char *)malloc(16);
    if (p == NULL) return 7;
    memcpy(p, "Hello", 6);
    if (memcmp(p, "Hello", 6) != 0) return 8;
    free(p);

    /* Known CRC32("123456789") == 0xCBF43926 */
    const char *digits = "123456789";
    if (crc32_compute((const uint8_t *)digits, 9) != 0xCBF43926u) return 9;

    return 0;
}
