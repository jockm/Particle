#!/usr/bin/env python3
"""Writes the pad of prog_load (make test-particleman-load): an assembly file
with PadWords() and PadAt(i), and WORDS words of data in the image.

  load_pad.py WORDS OUT_ASM

Word i is pad_word(i); load_test.py works out the sum the same way.
"""

import sys


def pad_word(i):
    return (i * 2654435761 + 0x12345) & 0xFFFFFFFF


def main(argv):
    words = int(argv[0])
    lines = [
        "; Written by apps/particleman/kernel/load_pad.py: prog_load's pad",
        "",
        "; asm u32 PadWords()",
        "_PadWords:",
        f"    LDI     R1, {words}",
        "    RRET",
        "",
        "; asm u32 PadAt(u32 i): word i of the pad",
        "_PadAt:",
        "    SHIFTL  R1, 2",
        "    LDI     R2, _pad",
        "    ADD     R1, R2",
        "    LD32    R1, (R1)",
        "    RRET",
        "",
        "    .align 4",
        "_pad:",
    ]
    for at in range(0, words, 8):
        row = [f"0x{pad_word(i):08X}" for i in range(at, min(at + 8, words))]
        lines.append("    .word " + ", ".join(row))
    with open(argv[1], "w") as f:
        f.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
