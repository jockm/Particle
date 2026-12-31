"""Assembly files made up for comparing the two pasm_lint (port_test.py):
every instruction with every kind of operand, and random lines of everything
the linter looks at. The same number gives the same file."""

import random
import re

OPERANDS = [
    "", "R1", "R1, R2", "R1, R2, R3", "R1 R2", "R1, 5", "R1, 99999", "R1, -3", "R14, 200", "R14, -200", "R1, label",
    "label", "5", "(R1), R2", "R1, (R2)", "(R1++), R2", "R1, (--R2)", "R16, R1", "R1,", "R1, 1 + 2", "SP, 4", "R0",
    "R0, 1", "R15, 6", "sp, 8", "r15 , 0x7", "R1, R2, 3, 4", "R14, R2, 32, 4", "R3, 3", "R3, 6", "R14, R0", "R14, R14",
    "undefined_one", "R2, .no", "(R1 + R2), R3", "R1, (label)", "( R1 ), R2", "(++R1), R2", "(R1 ++), R2", "R1, R2 + 4",
    "R1, 0b101", "R1, 0x", "R1, - 4", "R1, --4", "R1, +0x10", "R1, 9999999999999999999", "R1, 0xFFFFFFFFFFFFFFFF",
    "R1, back", "back", "(--R15), R1", "R1, (R15++)", "R1, (R14)", "R14", "R1, R14", "(R14++), R1", "(R1), R14", ", R1",
    "R1, , R2", "_x.y", "1abc",
]

DIRECTIVES = [
    ".byte 1", ".byte 1,2,3", ".byte 300, -200, -128, 255", ".half 70000, 5, -40000", ".half 1", ".word 1,2",
    ".word .L1, 3", ".align 4", ".align 2", '.ascii "ab"', '.ascii "a\\"b;c"', '.asciz "x\\x41\\101z"', '.asciz "q',
    '.string "a" "b"', ".space 3", ".space N, 2", ".zero 4", ".skip 1", ".float 1.5", ".org 0x400", ".BYTE 1", ".Half 2",
    ".define X# 5", ".equ Y#, 6", "Z# .equ 7", ".define", '.include "nofile.inc"', '.include "lib/common.inc"',
    ".include 'common.inc'", ".include common.inc", ".macro M# a, b", ".endmacro", ".endm", ".global x", ".",
]

STATEMENTS = [
    "PUSH32 R1", "POP32 R1", "RRET", "JMP R14, R0", "LD32 (--R15), R2", "LD32 R2, (R15++)", "RCALL a#", "RCALL out#",
    "RCALL X#", "LOAD16 R1, 5", "LOAD32 R14, 5", "LD R2, R14", "FBRA .L#", "BBRA .L#", "JUMP.Z R1, .L#",
    "BEQ R1, R2, .L#", "JUMP a#", "RETI", "FIFO.TRYR R1, R2", "M# 1, 2", "M# 1", "m#", "ADD R14, R2", "LD8 R14, (R14)",
    "ADD R15, 8", "NOP", "TRAP 1", "LD  R1 , (r14 ++)", "FBRA.Z R1,a#", "RJUMP .L#, R3", "RJUMP R1, R14",
    "BEXTR R14, R2, 1, 2", "LEA R14, X#",
]

COMMENTS = [
    "", "", "", "", "", "", " ; a comment", "; pasm-disable-line", " ; pasm-disable-line range, syntax",
    " ; pasm-disable-next-line", " ; pasm-disable-next-line undefined-symbol because", " ; pasm-disable", " ; pasm-enable",
    " ; pasm-disable stack-balance , range", " ; xpasm-disable pasm-disable-lines", " ; pasm-enable pasm-disable",
]

LABELS = ["", "", "", "", "", "a#: ", ".L#: ", "._x#: ", "a#: .L#: ", "a#:b#:", ".L#:", "lbl : ", "1#: "]


def instructions(table):
    """The names in lib/tools/pasmlint/instructions.act."""
    text = table.read_text()
    text = text[text.index("NAMES[Count]"):]
    return re.findall(r'"([A-Z0-9.]+)"', text[:text.index("};")])


def every_instruction(names):
    lines = [".org 0x200", "start:", "back:"]
    for name in names + ["FOO", "ld", "JUMP.z"]:
        lines += [f"    {name} {ops}".rstrip() for ops in OPERANDS]
    return "\n".join(lines + ["label:", "    NOP"]) + "\n"


def random_file(number, names):
    r = random.Random(number)

    def numbered(s):
        return re.sub("#", lambda _: str(r.randint(0, 6)), s)

    lines = []
    if r.random() < 0.1:
        lines.append("; pasm-disable-file " + r.choice(["", "range", "syntax, register stuff"]))
    for _ in range(r.randint(5, 400)):
        kind = r.random()
        if kind < 0.25:
            code = numbered(r.choice(DIRECTIVES))
        elif kind < 0.75:
            code = numbered(r.choice(STATEMENTS))
        elif kind < 0.9:
            code = r.choice(names) + " " + r.choice(OPERANDS)
        else:
            code = ""
        if r.random() < 0.03:
            code = "".join(r.choice(' ;"\\.:,()+-RS15px\tA_') for _ in range(r.randint(1, 14)))
        if r.random() < 0.1:
            code = code.swapcase()
        lines.append(r.choice(["", "  ", "\t"]) + numbered(r.choice(LABELS)) + code + numbered(r.choice(COMMENTS)))
    return r.choice(["\n", "\n", "\r\n"]).join(lines) + r.choice(["", "\n"])
