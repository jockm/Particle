#!/usr/bin/env python3
"""Runs LLDB on three small programs, and compares what it shows of them.

usage: lldb_test.py LLBUILD WORK_DIR

It builds and debugs them with `llbuild --debug`, so that is tested too. A
step that changes the language adds a line to values.act and to VALUES here
(Road to Action Tools, 8.3).

LLDB: the debugger (default: lldb). Without one the test is skipped.
Standard library only. Exit status 0 when all is as expected.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
TIMEOUT = 180

# Each command, and the texts that must come in its output, in this order
VALUES = [
    ("breakpoint set --name after", ["after"]),
    ("breakpoint set --name sum", ["sum"]),
    ("breakpoint set --name Point.move", ["Point.move"]),
    ("breakpoint set --file values.act --line {rows}", ["rows"]),
    ("breakpoint set --file values.act --line {end}", ["main"]),
    ("run", ["after(mode=IDLE)", "// mark: after"]),
    ("finish", ["Return value: (u8)", "= 7"]),
    ("continue", ["sum(list=length 5: 0, 10, 20, 30, 40, mode=STOP)"]),
    ("breakpoint set --file values.act --line {sum}", ["sum"]),
    ("continue", ["// mark: sum"]),
    ("frame variable", ["(u32[]) list = length 5: 0, 10, 20, 30, 40", "(Mode) mode = STOP", "(u32) total = 100"]),
    ("frame variable list[3]", ["= 30"]),
    ("expression list[4]", ["40"]),
    ("up", ["main"]),
    ("frame variable nums", ["(u32[]) nums = length 5: 0, 10, 20, 30, 40"]),
    ("continue", ["Point.move(this=", "dx=3)"]),
    ("frame variable *this", ["x = 9", "mode = RUN"]),
    ("breakpoint set --name largerByte", ["largerByte"]),
    ("continue", ["largerByte(left=65, right=66)"]),
    ("frame variable", ["(u8) left = 65", "(u8) right = 66"]),
    ("breakpoint set --file values.act --line {put}", ["Names.put"]),
    ("continue", ["Names.put(this=", "// mark: put"]),
    ("frame variable at value", ["(u32) at = 1", "(u16) value = 41"]),
    ("frame variable *this", [
        '(Names) *this', 'keys = length 2: empty, "Ann"', "values = length 2: 0, 41", "mode = RUN"]),
    ("breakpoint set --one-shot true --file values.act --line {each}", ["main"]),
    ("continue", ["// mark: each"]),
    ("thread step-over", ["values.act"]),
    ("frame variable *each", ["x = 0", "y = 6"]),
    ("breakpoint set --file values.act --line {areas}", ["areas"]),
    ("continue", ["areas(shapes=length 2: Square(side: 3, inner: Square(...)), empty, first=Square(side: 7", "// mark: areas"]),
    ("frame variable shapes first", [
        "(ref Shape[]) shapes = length 2: Square(side: 3, inner: Square(...)), empty",
        "(interface Shape *) first = Square(side: 7, inner: empty)"]),
    ("frame variable first->side shapes[0]", ["(u32) first->side = 7", "(ref Shape) shapes[0] = Square(side: 3"]),
    ("breakpoint set --file values.act --line {look}", ["look"]),
    ("continue", ["look(shape=Square(side: 7", "// mark: look"]),
    ("frame variable *square", ["(Square) *square", "side = 7"]),
    ("continue", ["// mark: rows"]),
    ("frame variable", [
        "(u32[][]) grid = length 2 x 3", "[2] = 0", "[2] = 5",
        '(string[][]) names = length 3 x 8: "", "two", ""',
        "(ref Point[]) points = length 2: empty, empty",
        "(s8[]) few = length 3: -2, 0, 0",
        "(bool) yes = true"]),
    ("frame variable grid[1][2]", ["= 5"]),
    ("frame variable names[1]", ['= "two"']),
    ("continue", ["// mark: end"]),
    ("frame variable nums mode level total e fine lost", [
        "(u32[]) nums = length 5: 0, 10, 20, 30, 40",
        "(Mode) mode = STOP", "(Level) level = LOW", "(u32) total = 100",
        "(Err) e = NotFound(line: 12, mode: STOP)", "(Err) fine = none", "(Err) lost = Lost()"]),
    ("frame variable e.line", ["= 12"]),
    ("frame variable b", [
        "items = length 3", "used = 0", "raw = 0, 0, 200, 0", '[1] = "two"',
        "more = length 2: empty, empty", 'note = "a \\"note\\"\\n"', "[0] = IDLE", "[1] = STOP"]),
    ("frame variable b.items[1].x", ["= -4"]),
    ("frame variable grid few words empty buf small wide half", [
        "[2] = 5", "few = -2, 0, 0", '(ref string[]) words = length 2: "one", empty',
        "(u32[]) empty = empty", 'buf = "abc"', "(u8) small = 66", "(u64) wide = 78187493530", "(f32) half = 0.5"]),
    ("frame variable *far", ["x = 4"]),
    ("frame variable three shape *frame", [
        "[0] = empty", "[1] = Square(side: 2, inner: empty)", "[2] = empty",
        "(interface Shape *) shape = Square(side: 7", "mode = IDLE", "two = Square(side: 5"]),
    ("target variable origin gMode table gHeap gShape", [
        "x = 1", "y = -2", "(Mode) gMode = RUN", "[2] = 3",
        "(u32[]) gHeap = length 12: 0, 0, 0, 0, 0, 0, 0, 0, ...", "gShape = Square(side: 6"]),
    ("expression handler(21)", ["(u32)", "42"]),
    ("continue", ["exited with status = 0"]),
]

FAILED = [
    ("run", ["// mark: pick"]),
    ("frame variable", ["(u32[]) list = length 4: 0, 0, 5, 0", "(u32) i = 7"]),
    ("up", ["main"]),
    ("frame variable args", ["length 3: ", '"one"', '"two words"']),
    ("continue", ["exited with status = 15"]),
]
COLLECTIONS = [
    ("breakpoint set --file collections.act --line {show}", ["show"]),
    ("breakpoint set --file collections.act --line {end}", ["main"]),
    ("run", ["// mark: show"]),
    ("frame variable *names *ages", [
        '(Names) *names = count 2: "one", "two"', '[0] = "one"', '[1] = "two"',
        '(Ages) *ages = count 2: "Ann": 41, "Cy": 50', '["Ann"] = 41', '["Cy"] = 50']),
    ("continue", ["// mark: end"]),
    ("frame variable points words none", [
        "(Points) points = count 1", "[0] = 0x",
        '(Words) words = count 1: "a"', "(Words) none = count 0"]),
    ("continue", ["exited with status = 0"]),
]
MESSAGE = "action: index 7 is out of range for 'list' (length 4) at failed.act:5:"


def marks(source):
    out = {}
    for n, line in enumerate(source.read_text().splitlines(), 1):
        m = re.search(r"// mark: (\w+)$", line)
        if m:
            out[m[1]] = n
    return out


def debug(llbuild, lldb, work, name, steps, args=()):
    """Runs NAME.act in LLDB with the commands of STEPS; gives the output of
    each command, and all of it."""
    source = HERE / f"{name}.act"
    lines = marks(source)
    commands = ["settings set interpreter.stop-command-source-on-error false"]
    for i, (command, _) in enumerate(steps):
        for mark, line in lines.items():
            command = command.replace("{" + mark + "}", str(line))
        commands += [f'script print("<<{i}>>", flush=True)', command]
    commands += ['script print("<<end>>", flush=True)', "quit"]
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "commands"
        script.write_text("\n".join(commands) + "\n")
        # llbuild runs $LLDB -o "command script import ..." -- program args.
        # This puts the commands after the import, and leaves ~/.lldbinit out
        runner = Path(tmp) / "lldb"
        runner.write_text(
            "#!/bin/sh\n"
            'o=$1; load=$2; shift 3\n'
            f'exec "{lldb}" --no-lldbinit --no-use-colors --batch "$o" "$load" --source "{script}" -- "$@"\n')
        runner.chmod(0o755)
        try:
            done = subprocess.run(
                [llbuild, str(source), "-o", str(work / name), "--debug", "--", *args],
                env={**os.environ, "LLDB": str(runner)}, stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=TIMEOUT)
        except subprocess.TimeoutExpired as e:
            return None, (e.stdout or b"").decode(errors="replace") + f"\n(no end after {TIMEOUT} s)"
    text = done.stdout.decode(errors="replace")
    parts = re.split(r"(?m)^<<(\w+)>>\n", text)
    return dict(zip(parts[1::2], parts[2::2])), text


def missing(text, wanted):
    """The first of WANTED that doesn't come in TEXT after the ones before."""
    at = 0
    for w in wanted:
        found = text.find(w, at)
        if found < 0:
            return w
        at = found + len(w)
    return None


def check(name, steps, outputs, text):
    if outputs is None or "end" not in outputs:
        print(text)
        print(f"[FAIL] {name}: LLDB did not get to the end")
        if sys.platform == "darwin":
            print("A window of macOS may have waited for your approval to debug: run the test again, and look for it")
        return False
    good = True
    for i, (command, wanted) in enumerate(steps):
        lost = missing(outputs.get(str(i), ""), wanted)
        if lost is not None:
            print(f"[FAIL] {name}: '{command}' does not show, in this order: {wanted}\n"
                  f"       first missing: {lost}\n       it shows:\n{outputs.get(str(i), '')}")
            good = False
    return good


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    llbuild = str(Path(sys.argv[1]).resolve())
    work = Path(sys.argv[2]).resolve()
    work.mkdir(parents=True, exist_ok=True)
    lldb = shutil.which(os.environ.get("LLDB") or "lldb")
    if lldb is None:
        print("[PASS] lldb tests skipped: there is no lldb here (set LLDB to one)")
        return 0
    version = subprocess.run([lldb, "--version"], capture_output=True, text=True).stdout.splitlines()
    print(f"{lldb}: {version[0] if version else '?'}")
    good = True
    outputs, text = debug(llbuild, lldb, work, "values", VALUES)
    good &= check("values", VALUES, outputs, text)
    if good:
        print(f"values.act: {len(VALUES)} commands show what they must")
    outputs, text = debug(llbuild, lldb, work, "failed", FAILED, ["one", "two words"])
    ok = check("failed", FAILED, outputs, text)
    if MESSAGE not in text:
        print(f"[FAIL] failed: the program's message is missing: {MESSAGE}")
        ok = False
    outputs, text = debug(llbuild, lldb, work, "collections", COLLECTIONS)
    if check("collections", COLLECTIONS, outputs, text):
        print("collections.act: a List, a Map and a Set show what is in them")
    else:
        good = False
    if ok:
        print("failed.act: it stops at the check that failed")
    if "launch failed" in text or "Not allowed" in text:
        print("LLDB may not run programs here. On a Mac: sudo DevToolsSecurity -enable")
    if not (good and ok):
        return 1
    print("[PASS] LLDB shows Action programs as it must")
    return 0


if __name__ == "__main__":
    sys.exit(main())
