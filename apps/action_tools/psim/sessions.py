"""Made-up sessions of p4db, psim's debugger, for port_test.py: the same commands
are given to both, and both must answer the same. What isn't tried, as the Dart
one's answer is no example: a number that 32 bits can't hold, a space before a
command, and w to an address that isn't even or not in memory, for which the
Dart one lets the program take a trap. A session in which a ring loses a credit
isn't compared: the Dart one ends there with an exception.

  sessions.py DART ACTION COMPILER WORK_DIR [SESSIONS]

runs only these. Standard library only.
"""

import random
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import made_up  # noqa: E402
from porting import difference, report, right_bytes  # noqa: E402

COMMANDS = 60                   # In a session
WITH_SOURCE = ["apps/tools/psim/test/debug/steps.act", "apps/tools/psim/test/debug/vars.act"]
NETWORKS = ["apps/act/csp/l4_farm.act", "apps/act/csp/l4_forms.act"]
NUMBERS = ["0", "1", "2", "3", "7", "16", "100", "0x100", "0x108", "0x180", "0x1F0", "0x200", "0x201", "0x7FFC", "0xFFFC",
           "0x10000", "0xFFFFFE00", "0xZ", "x", "1.5"]
WORDS = ["0x100", "0x180", "0x1F0", "512", "0x3F8", "64", "x"]
COUNTS = ["0", "1", "5", "17", "0x40", "200", "-1", "x", "1.5"]   # A big one never ends
WHAT_ELSE = ["foo", "HELP", "Help s", "?", "help", "help n", "help next", "help q", "help zz", "R", "r  ", "set 0x200 5", "S 2",
             "exitt", "step 2 3", "print", "p", "b", "w", "wh", "wb", "m", "switch", "calls x", "calls 99", "calls -1", "delete 99",
             "delete x", "break nowhere", "break nowhere.act:3", "list nowhere", "list 9999", "break 9999", "break :5", "break a:b"]


def words_of(source):
    """The names in a source file, and how many lines it has."""
    text = re.sub(r"//.*", "", Path(source).read_text())
    return sorted(set(re.findall(r"[A-Za-z_]\w*(?:\.\w+)?", text))), text.count("\n")


def plain(r):
    n = r.choice(NUMBERS)
    return r.choice([
        "r", "r", "s", f"s {r.randrange(1, 30)}", f"s {r.choice(COUNTS)}", "c", f"b {n}", f"b 0x{0x100 + 2 * r.randrange(200):X}", f"m {n}",
        f"m {n} {r.choice(COUNTS)}", f"w {r.choice(WORDS)} {r.choice(NUMBERS)} {r.choice(NUMBERS)}",
        f"wh {r.choice(WORDS)} 0x{r.randrange(65536):X}", f"wb {n} {r.randrange(256)} {r.choice(NUMBERS)}", "cores", "fifo",
        f"switch {r.choice('0123x')}", "si", f"stepi {r.randrange(1, 9)}", "", "step", "locals", r.choice(WHAT_ELSE)])


def with_source(r, names, lines, file):
    name = r.choice(names)
    part = r.choice(["", "", "", f"[{r.randrange(5)}]", ".len", ".x", ".capacity", f"[{r.choice(names)}]", ".", "[", "[0].x", "->", "]"])
    line = r.randrange(1, lines + 4)
    return r.choice([
        "step", "s", f"s {r.randrange(1, 9)}", "next", "n", f"n {r.randrange(1, 9)}", "out", "o", "continue", "c", "", "", "locals", "locals",
        f"print {name}{part}", f"p {name}{part}", f"p {name}{part}", f"p {name} {part}", f"break {name}", f"b {line}", f"b {file}:{line}",
        f"break {Path(file).name}:{line}", f"b {line}", "break", "delete", f"delete {r.randrange(1, 5)}", "list", "l", f"list {line}",
        f"list {name}", "calls", "calls", f"calls {r.randrange(5)}", "stepi", "si 3", plain(r)])


def built(compiler, source, folder):
    out = folder / (Path(source).stem + ".bin")
    r = subprocess.run([compiler, "build", "--debug", source, "-o", str(out)], capture_output=True, text=True, check=False)
    return out if r.returncode == 0 else None


def sessions(compiler, folder, numbers):
    """Each as its arguments and what is typed."""
    folder.mkdir(parents=True, exist_ok=True)
    made = []
    sources = WITH_SOURCE + [str(p) for p in sorted(Path("apps/act/test").glob("[!.]*.act"))][::6]
    for source in sources + NETWORKS:
        out = built(compiler, source, folder)
        if out is not None:
            made.append((source, ["-C", str(out.with_suffix(".json"))] if source in NETWORKS else [str(out)], *words_of(source)))
    given = []
    for n in numbers:
        r = random.Random(n)
        kind = n % 4
        count = r.randrange(5, COMMANDS)
        if kind == 0:
            data, options = made_up.instructions(n) if r.randrange(2) else made_up.arithmetic(n)
            file = folder / f"s{n}.bin"
            file.write_bytes(data)
            args, typed = [str(file), *options], [plain(r) for _ in range(count)]
        elif kind == 1 and n % 8 == 1:
            _, args, _ = made_up.cluster(n, folder)
            args, typed = args[:2], [plain(r) for _ in range(count)]
        else:
            source, args, names, lines = r.choice(made)
            typed = [with_source(r, names, lines, source) for _ in range(count)]
        if n % 16 == 0:
            args = args[1:] if args[0] != "-C" else args
        given.append(([*args, "--max-cycles", "50000", "--debug"], "\n".join([*typed, *r.choice([["q"], ["exit", "r"], []])]) + "\n"))
    return given


def both_say(dart, action, compiler, folder, numbers):
    """Exit status 0 when both answer every session the same."""
    given = sessions(compiler, folder, numbers)
    took = [0.0, 0.0]

    def both(one):
        args, typed = one
        said = []
        for i, tool in enumerate((dart, action)):
            t = time.time()
            r = subprocess.run([tool, *args], input=typed.encode(), capture_output=True, check=False, timeout=300)
            took[i] += time.time() - t
            said.append(b"%d\n" % r.returncode + (r.stdout if i else right_bytes(r.stdout)) + r.stderr)
        return args, typed, said

    different = []
    with ThreadPoolExecutor() as pool:
        for n, (args, typed, (want, got)) in zip(numbers, pool.map(both, given)):
            if want != got and not (want.startswith(b"255\n") and b"ring: core" in want):
                (folder / f"differs{n}.txt").write_text(typed)
                different.append((" ".join(args) + f" < {folder}/differs{n}.txt", difference(want, got)))
    return report(f"{len(given)} sessions of the debugger made up", different, sum(t.count("\n") for _, t in given), "commands")


if __name__ == "__main__":
    if len(sys.argv) not in (5, 6):
        sys.exit(__doc__)
    sys.exit(both_say(*sys.argv[1:4], Path(sys.argv[4]), range(int(sys.argv[5]) if len(sys.argv) == 6 else 400)))
