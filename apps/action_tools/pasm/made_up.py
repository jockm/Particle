"""Assembly files made up for comparing the two pasm (port_test.py): programs
that assemble, of every instruction, directive and kind of expression, and
files with mistakes. The same number gives the same file."""

import random
import re

CONDITIONS = ["Z", "NZ", "N", "P"]
NEAR = ["FBRA", "BBRA"] + [f"{b}.{c}" for b in ("FBRA", "BBRA") for c in CONDITIONS]
FAR = ["BRA", "JUMP"] + [f"{b}.{c}" for b in ("BRA", "JUMP") for c in CONDITIONS]
THREE = ["FADD.S", "FSUB.S", "FMUL.S", "FDIV.S"]
SKIPPED = NEAR + FAR + ["BEQ", "BNE", "LEA", "RJUMP", "RCALL", "RET"]

DATA = [
    ".byte {b}, {b},{b}", ".byte 1", ".half {h}", ".half {h},{h}", ".word {w}", ".word {w}, L0, .x{n} + 4",
    ".float 1.5, -2, .5, 1., 1e10, 3.14159265", ".float nan, inf, -inf, +Infinity, 1e39, -1e-46, 16777217",
    ".float -0, 1.17549435e-38, 1e-40, 0.1, 123456789", '.asciz "text; with: marks, \\"x\\" \\\\"', '.string ""',
    '.asciz "\\n\\r\\t\\0\\\'\\q\\x41\\x4g\\x"', '.asciz "a" b "c"', ".asciz", '.ASCIZ "caf\u00e9 \u2014 \U0001f600"',
    ".align 4", ".align 2", ".align 16", ".align N3", ".global x", ".data", ".reserve 10",
    "R{n}a: .reserve N3 * 5", ".debug line 1 {n}", ".debug line 1 {n} inline again",
]

EXPRESSIONS = [
    "{a}", "{a}", "{a}", "0x{a:X}", "0b{a:b}", "{a} + 0", "({a})", "( {a} )", "-(-{a})", "~~{a}", "{a}*1", "{a} | 0",
    "{a} ^ 0", "({a} << 3) >> 3", "{a} + N3 - 3", "{a}+Minus+4", "{a} & 0xFFFF", "{a} - -0", "+{a}", "{a}%0x100000",
    "({a} * 7) / 7", "8 / 3 * 0 + {a}", "{a} + (10 - 3 - 7)", "0X{a:x}", "{a}\t+ 0", "Big - Big + {a}",
]

MISTAKES = [
    "ADD R1", "ADD R1, R2, R3", "ADD R1,", "ADD , R1", "ADD R16, R1", "ADD R1, 16", "ADD R1, -1", "ADD R1, nowhere",
    "ADD R1, nowhere + other", "ADD R1, (R2)", "ADD R1, (5)", "ADD R1, 5 +", "ADD R1, 5 5", "ADD R1, (5", "ADD R1, 5)",
    "ADD R1, R2 + 4", "ADD R1, nowhere + R2", "ADD R1, 1 / 0", "ADD R1, 1 % 0", "ADD R1, 1 << -1", "ADD R1, 4 @ 5",
    "ADD R1, 0x", "ADD R1, 0b12", "ADD R1, 99999999999999999999", "ADD R1, 0xFFFFFFFFFFFFFFFF", "SADD R1, 8",
    "FOO R1", "foo.bar", "FBRA.X R1, L0", "FBRA", "FBRA R1", "FBRA end", "BBRA end", "FBRA.Z R1, end", "BBRA.N R2, end",
    "FBRA.NZ R1, R2", "BBRA.P R14, end", "LD R1, 16", "LD R14, 256", "LD R14, -256", "LD R1", "LD R1, (R2)",
    "LD32 R1, R2", "LD32 (R1), R2", "ST32 R1, (R2)", "ST8 (R1), 5", "ST8 (R1 + 4), R2", "LD8 R1, ( ++ R2 )",
    "LD8 R1, (++R2++)", "ST16 (), R1", "PUSH4 R1, 16", "PUSH8 R1, 5", "PUSH8 R14, 256", "MULL R1, 16", "SMULH R1, 8",
    "BSET R1, 16", "BGET R1, -1", "SLT R1, 16", "SLT R14, 256", "SSLT R1, 8", "SSLT R14, 128", "SSLT R1, -16",
    "TAS R1, R2", "TAS (R1++), R2", "TRAP 16", "TRAP R1, 2", "MBOX R1, 16", "CPUINFO R1, 16", "FIFO.R R1, 5",
    "FIFO.W R20, 5", "FIFO.STAT R1, 1", "FIFO.TRYR R1, x", "FIFO.TRYW R1, 0", "JTBL", "JTBL R1, 3", "JTBL R1, 2, 3",
    "LDI R1", "LDI R1, 65536", "LDI R1, -1", "LDI , 5", "LDIS R1, -32769", "LDIS R1, 65536", "LDI R1, 2, 3",
    "LEA R1", "LEA R1, R2", "LEA R1, 0x100000", "BRA", "BRA R1", "BRA 0x1000001", "BRA 0x1000000", "BRA.Z R1",
    "BEQ R1, R2", "BNE R1, R2,", "BEQ R1, 5, L0", "RJUMP", "RJUMP L0", "RJUMP L0, R99", "RJUMP 0x1001, R14",
    "RJUMP 0x1000001, R14", "RJUMP 0x1000000, R1", "JUMP", "JUMP L0, L0", "JUMP 0x1001", "JUMP R1", "JUMP nowhere",
    "JUMP.Z L0", "JUMP.Z R1, 0x1001", "JUMP.NZ R44, L0", "JUMP.N R1, R2", "BEXTR R1", "BEXTR R1, R2, 3",
    "BEXTR R1, R2, 32, 1", "BEXTR R1, R2, 1, 32", "SBEXTR R1, R2, R3, 1", "SBEXTR R1, R2", "BEXTR R1, 5, 1, 2",
    "FADD.S F1, F2", "FADD.S F1, F2, R3", "FADD.S F1, F2, F3, up", "FADD.S F1, , F3", "FADD.S F16, F1, F1",
    "FMADD.S F1, F2, F3", "FSQRT.S F1", "FSQRT.S F1, F2, F3", "FLW F1", "FLW F1, R2", "FLW F1, 2(R2)",
    "FLW F1, 512(R2)", "FSW F1, -516(R2)", "FSW R1, 0(R2)", "FLW F1, 0(R2) ", "FLW F1, (4)(R2)", "FLW F1, 4(R2+1)",
    "FRDCSR", "FWRCSR R1", "FMV.W.X F1", "FMV.X.W F1, R1", "FCLASS.S R1", "FNEG.S F1", "FEQ.S R1, F2", "FMIN.S F1, F2",
    "FCVT.S.W F1", "FCVT.W.S R1, F1, nearest", "NOP 1", "HALT R1", "NOT", "NEG 5", "XCHG 1",
    ".byte 256", ".byte -129", ".byte", ".byte 1,", ".half 65536", ".half -32769, 5", ".word 0x100000000",
    ".word -0x80000001", ".float x", ".float 1.2.3", ".float", ".float 0x10", ".float NaN, 1e", ".unknown 5", ".",
    ".align 0", ".org -1", ".org 0x100000000", ".org nowhere", ".reserve -1", ".debug", ".debug nothing", ".debug line 1",
    ".debug line 1 2 again inline", '.debug file "x"', ".debug close", ".debug end 5", '.debug type 1 thing 4 0 0 "x"',
    "L0:", "R5:", "F3:", "sp:", "__image_end:", "TWO 1", "TWO", "TWO 1, 2, 3", "ONCE R99", "NEST R77", "FOREVER",
    ".define N3 5", ".define R1 5", ".define X1 nowhere", ".define X2 5 +", ".if nowhere\n.endif", ".if 1 +\n.endif",
    ".else", ".endif", ".endmacro", ".if 1", ".ifdef x", ".macro MAKES n\n.macro %n\n.endmacro\nMAKES M1", ".macro LOST a", '.include "nowhere.inc"', '.include "x',
    ".org 0x200\nNOP\n.org 0x201\nNOP", ".org 0x180\n.word 1\n.org 0x182\n.word 2\n.byte 1", ".byte 1\nNOP",
    'ADD R1, "x"', "caf\u00e9: ADD R1, caf\u00e9", "TWO %a, %b", ".IF 0\n.if nowhere\n.endif\n.endif",
]

START = """; made up
.define N3 3
.define Minus -4
.define Big 0x7FFFFFFFFFFFFFFF
.include "lib/common.inc"
.macro TWO a, b
    ADD R%a, R%b        ; %a
.ifdef HAS%a
    SUB R%b, %a
.else
.%skip: SUB R%a, 1
    BBRA.NZ R%a, .%skip
.endif
.endmacro
.macro ONCE r
.if N3 == 3
.endif
    NOT %r
.endmacro
.macro NEST n
    ONCE %n
    TWO 1, 2
.endmacro
.macro FOREVER
    FOREVER
.endmacro
.define HAS3
"""
START = START.replace(".if N3 == 3", ".if N3 - 3")


def forms(table):
    """{instruction: its forms}, from lib/tools/pasmlint/instructions.act."""
    text = table.read_text()

    def strings(name):
        part = text[text.index(name + "[Count]"):]
        return re.findall(r'"([^"]*)"', part[:part.index("};")])

    return dict(zip(strings("NAMES"), strings("FORMS"), strict=True))


class Maker:
    def __init__(self, number, table):
        self.r = random.Random(number)
        self.table = {n: f for n, f in table.items() if n not in SKIPPED and f != "-"}
        self.labels = 0
        self.lines = []
        self.far = self.r.random() < 0.3        # A program that not every branch reaches across

    def expression(self, value):
        if value < 0:
            return self.r.choice([str(value), f"0-{-value}", f"-({-value})", f"-0x{-value:X}", f"~{-value - 1}"])
        return self.r.choice(EXPRESSIONS).format(a=value)

    def cased(self, s):
        return self.r.choice([s, s, s, s.lower()])

    def operand(self, want):
        kind, *limits = want.split(":", 1)
        if kind == "R14":
            return self.cased("R14")
        if kind == "R":
            return self.cased(self.r.choice([f"R{self.r.randint(0, 15)}"] * 9 + ["SP"]))
        if kind == "(M)":
            return f"(R{self.r.randint(0, 15)})"
        if kind == "M":
            n = f"R{self.r.randint(0, 15)}"
            return self.r.choice([f"({n})", f"(++{n})", f"({n}++)", f"(--{n})", f"({n}--)", f"( {n} )", f"({n} ++)"])
        if kind == "F":
            return self.cased(f"F{self.r.randint(0, 15)}")
        if limits and "|" in limits[0]:
            return self.r.choice(limits[0].split("|"))
        low, high = (int(x) for x in limits[0].split(":")) if limits else (0, 60000)
        return self.expression(self.r.choice([low, high, self.r.randint(low, high)]))

    def instruction(self):
        name = self.r.choice(list(self.table))
        form = self.r.choice(self.table[name].split(";"))
        ops = [self.operand(w) for w in form.split(",")] if form else []
        if name in ("SLT", "SSLT") and len(ops) == 2 and ops[0].upper() in ("R14", "R1") and "V" in form:
            return self.cased(name) + " R2, 3"
        return self.cased(name) + " " + self.r.choice([", ", ",", " , "]).join(ops)

    def fpu(self):
        r = self.r
        f = [f"F{r.randint(0, 15)}" for _ in range(4)]
        g = [f"R{r.randint(0, 15)}" for _ in range(2)]
        rm = r.choice(["", ", RNE", ", rtz", ", RDN", ", RUP", ", RMM"])
        return r.choice([
            f"{r.choice(THREE)} {f[0]}, {f[1]}, {f[2]}{rm}", f"FSQRT.S {f[0]}, {f[1]}{rm}",
            f"{r.choice(['FMADD.S', 'FMSUB.S'])} " + ", ".join(f),
            f"{r.choice(['FMIN.S', 'FMAX.S', 'FSGNJ.S'])} {f[0]}, {f[1]}, {f[2]}",
            f"{r.choice(['FNEG.S', 'FABS.S'])} {f[0]}, {f[1]}", f"{r.choice(['FEQ.S', 'FLT.S', 'FLE.S'])} {g[0]}, {f[1]}, {f[2]}",
            f"FCLASS.S {g[0]}, {f[0]}", f"FCVT.S.W {f[0]}, {g[0]}{rm}", f"FCVT.S.WU {f[0]}, {g[0]}{rm}",
            f"FCVT.W.S {g[0]}, {f[0]}{rm}", f"FCVT.WU.S {g[0]}, {f[0]}{rm}", f"FRDCSR {g[0]}", f"FWRCSR {g[0]}, {g[1]}",
            f"FMV.W.X {f[0]}, {g[0]}", f"FMV.X.W {g[0]}, {f[0]}", f"FLW {f[0]}, {4 * r.randint(-128, 127)}({g[0]})",
            f"FSW {f[0]}, ({g[0]})", f"fsw {f[0].lower()}, N3 + 1 ( {g[0]} )",
        ])

    def branch(self):
        """A branch that reaches, with the label it goes to."""
        r = self.r
        reg = r.choice(["R1", "R7", "R14"])
        name = r.choice(NEAR + FAR + ["BEQ", "BNE", "LEA", "RJUMP", "RCALL"] + (["PICK"] if r.random() < 0.2 else []))
        if name == "PICK":
            return [r.choice(["FBRA.Z R1, R2", "BBRA.N R3, R4", "FBRA.P R5, SP", "RJUMP R1, R2", "RJUMP R14, R0"])]
        self.labels += 1
        label = f"B{self.labels}"
        if name == "LEA" and self.far:
            name = "RCALL"
        if name in ("RJUMP", "RCALL", "LEA") or name in FAR and r.random() < 0.5 and not (self.far and name[0] == "B"):
            label = f"L{r.randint(0, 9)}"
        op = f"{name} {reg}, {label}" if "." in name or name == "LEA" else f"{name} {label}"
        if name in ("BEQ", "BNE"):
            op = f"{name} {reg}, R3, {label}"
        if name == "RJUMP":
            op += r.choice([", R14", ", r14", ", R14" if self.far else ", R3"])
        if label[0] == "L":
            return [op]
        between = ["NOP"] * r.randint(0, 6)
        return [f"{label}:"] + between + [op] if name.startswith("BBRA") else [op] + between + [f"{label}: NOP"]

    def data(self):
        r = self.r
        d = r.choice(DATA).format(b=self.expression(r.randint(-128, 255)), h=self.expression(r.randint(-32768, 65535)),
                                  w=self.expression(r.randint(-2**31, 2**32 - 1)), n=len(self.lines))
        return [f"    {d}", "    .align 2"]

    def program(self):
        r = self.r
        for part in range(10):
            self.lines.append(f"L{part}:" + r.choice(["", " NOP", " .align 4", "M: ".replace("M", f"K{part}") + "NOP"]))
            for _ in range(r.randint(3, 40)):
                kind = r.random()
                if kind < 0.45:
                    self.lines.append("    " + self.instruction())
                elif kind < 0.6:
                    self.lines.append("    " + self.fpu())
                elif kind < 0.8:
                    self.lines += self.branch()
                elif kind < 0.9:
                    self.lines += self.data()
                    self.lines = [x.replace(f".x{len(self.lines) - 2}", ".local") for x in self.lines]
                else:
                    self.lines.append(r.choice(["TWO 1, 2", "TWO 3,4", "NEST R5", "  ONCE sp ; done", "RCALL L3",
                                                "LOAD32 R1, 0x12345678", ".if N3 & 1\n  NOP\n.else\n nonsense\n.endif",
                                                ".ifndef N3\n.macro X\n.else\n NOP\n.endif", "", "; only a comment"]))
            if self.far and r.random() < 0.3:
                self.lines.append(r.choice([".org 0x{:X}", ".align 0x{:X}"]).format(
                    r.choice([0x400, 0x8000, 0x20000]) if self.lines[-1] == "" else 0x2000 << part))
        tail = [".local: NOP", "end:", ".word end, __image_end", ".align 4"]
        return tail

    def text(self, lines):
        r = self.r
        newline = r.choice(["\n", "\n", "\r\n"])
        return newline.join((START + "\n".join(lines)).split("\n")) + r.choice(["", newline])


def good_file(number, table):
    m = Maker(number, table)
    tail = m.program()
    # An .org may not go back into what is there
    lines = [x for x in m.lines if not x.startswith(".org") or int(x[5:], 16) >= 0x8000]
    return m.text(lines + tail)


def bad_files(number, table):
    """A file with one mistake, or up to 40."""
    m = Maker(-number - 1, table)
    m.program()
    lines = m.lines[:m.r.randint(0, 60)] + ["L0:" if not any(x.startswith("L0:") for x in m.lines[:1]) else ""]
    for mistake in m.r.sample(MISTAKES, m.r.choice([1, 1, 2, 5, 40])):
        lines.insert(m.r.randint(0, len(lines)), m.r.choice(["", "  ", f"T{len(lines)}: "]) + mistake)
    return m.text([x for x in lines if ".local" not in x] + ["end: NOP"])


def one_mistake(place, table):
    """The mistake at a place of the list alone, in a macro when it is odd."""
    mistake = MISTAKES[place % len(MISTAKES)]
    lines = ["L0: NOP", "    " + mistake] if place < len(MISTAKES) else [
        ".macro BAD", "    NOP", "    " + mistake, ".endmacro", ".macro WORSE", "BAD", ".endmacro", "L0: NOP", "WORSE"]
    return Maker(place, table).text(lines + [".org 0x5000", "end: NOP"])
