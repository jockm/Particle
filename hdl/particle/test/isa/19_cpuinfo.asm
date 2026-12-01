; CPUINFO: every item, and unknown ones (0), into memory and registers;
; with the differential test's configurations the left-out features show in
; CAPS0, load overlap in its bit 9 and wide fetch in bit 10
; check-memory: 0x8000 64
.include "lib/vectors.inc"
    VECTOR_TABLE _start
_start:
    LDI     R10, 0x8000
    CPUINFO R1, CPUINFO_ID
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_VERSION
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_CORE_ID
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_TCM_BYTES
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_CLOCK_KHZ
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_COUNTS
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_CAPS0
    ST32    (R10++), R1
    CPUINFO R1, CPUINFO_CAPS1
    ST32    (R10++), R1
    CPUINFO R1, 8
    ST32    (R10++), R1
    CPUINFO R1, 15
    ST32    (R10++), R1
    ; into R0 (discarded), and straight into a register that is then used
    CPUINFO R0, CPUINFO_ID
    CPUINFO R2, CPUINFO_CLOCK_KHZ
    ADD     R2, 1
    CPUINFO R3, CPUINFO_ID
    LD8     R4, (R10)           ; a load, then CPUINFO (load overlap)
    CPUINFO R5, CPUINFO_VERSION
_halt:
    BBRA    _halt
