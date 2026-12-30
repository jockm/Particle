#!/usr/bin/env python3
"""Pipelines, and output to and input from files (phase 12, step 2): make
test-particleman-pipe.

  pipe_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, with
text files in work/. psim boots the kernel to the shell; the test types each
command at its prompt and checks what it prints, in order, then the files the
commands wrote. Without THINSRV (empty) the test says it was skipped and
passes.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, run_steps  # noqa: E402

PROMPT = "\n> "
CTRL_C = "\x03"
CTRL_D = "\x04"
BOOT_CFG = """# pipe_test.py's boot.cfg
shell = "os/shell.mod"
shell_restarts = 1
drivers = [
    "os/ram.mod",
]
"""
POEM = "the quick brown fox\njumps over the lazy dog\nThe End\nfox and dog\n"
LONG = "".join(f"line {i}\n" for i in range(1, 31))
# Far more than a pipe holds, with a byte 4 (Ctrl-D) in it
BIG = "".join(f"row {i} of the big file\n" for i in range(1, 2001)) + "\x04 end\n"


def wc(s):
    return f"{s.count(chr(10)):8d}{len(s.split()):8d}{len(s.encode()):8d}\n"


def lines(n):
    return f"{n:8d}\n"


# Each command, then what it prints, in order (None: the test types more)
COMMANDS = [
    ("cd work", []),
    ("cat poem.txt | wc", [wc(POEM)]),
    ("cat poem.txt|wc -l", [lines(4)]),
    ("ls | grep long", ["long.txt\n"]),
    ("grep fox poem.txt | wc -l", [lines(2)]),
    ("grep line long.txt | grep 1 | wc -l", [lines(12)]),
    ("cat long.txt | tail -n 2", ["line 29\nline 30\n"]),
    ("grep fox < poem.txt", ["the quick brown fox\nfox and dog\n"]),
    ("wc -l <poem.txt | cat", ["pipeline: the shell's own commands can only come first\n"]),
    # Much more than the pipe holds: the writer waits
    ("cat big.txt | wc", [wc(BIG)]),
    ("grep row big.txt | grep 99 | wc -l",
     [lines(sum("99" in s for s in BIG.splitlines()))]),
    ("wc < big.txt", [wc(BIG)]),
    # The reader ends first: the writer is stopped, and the shell's own
    # command just ends
    ("grep row big.txt | hello", ["hello from a worker", "stopped, exit 0x0000FF03"]),
    ("cat big.txt | hello", ["hello from a worker"]),
    # Files
    ("echo one two > a.txt", []),
    ("echo three>>a.txt", []),
    ("cat a.txt", ["one two\nthree\n"]),
    ("wc < a.txt > b.txt", []),
    ("cat b.txt", [wc("one two\nthree\n")]),
    ("grep row big.txt > rows.txt", []),
    ("wc -l rows.txt", [lines(2000).rstrip("\n") + " rows.txt\n"]),
    ("cat poem.txt > /device/ram/p.txt", []),
    ("grep dog < /device/ram/p.txt | wc -l >> /device/ram/p.txt", []),
    ("tail -n 1 /device/ram/p.txt", [lines(2)]),
    ("write html.txt <b> | </b>", []),
    ("cat html.txt", ["<b> | </b>\n"]),
    # Messages (AT-768): not in the output, unless all> says so (AT-771)
    ("grep fox nosuch.txt > c.txt", ["grep: nosuch.txt: not found\n"]),
    ("wc -c < c.txt", ["       0\n"]),
    ("grep fox poem.txt nosuch.txt err> e.txt", ["poem.txt:fox and dog\n"]),
    ("cat e.txt", ["grep: nosuch.txt: not found\n"]),
    ("grep fox nosuch.txt err>> e.txt | wc -l", [lines(0)]),
    ("wc -l < e.txt", [lines(2)]),
    ("grep fox poem.txt nosuch.txt all> e.txt", []),
    ("cat e.txt", ["poem.txt:the quick brown fox\npoem.txt:fox and dog\ngrep: nosuch.txt: not found\n"]),
    ("grep fox nosuch.txt all>>e.txt", []),
    ("wc -l < e.txt", [lines(4)]),
    ("grep fox nosuch.txt all| wc -l", [lines(1)]),
    ("grep fox nosuch.txt err> 1.txt | grep x nosuch2.txt err> 2.txt", []),
    ("cat 1.txt", ["grep: nosuch.txt: not found\n"]),
    ("cat 2.txt", ["grep: nosuch2.txt: not found\n"]),
    ("cat nosuch.txt err> e.txt", []),
    ("cat e.txt", ["cat: nosuch.txt: not found\n"]),
    ("cat nosuch.txt all| wc -l", [lines(1)]),
    ("cat nosuch.txt all> /device/ram/e.txt", []),
    ("cat /device/ram/e.txt", ["cat: nosuch.txt: not found\n"]),
    ("echo one err > c.txt", []),
    ("cat c.txt", ["one err\n"]),
    ("grep x poem.txt err> /boot/work", ["err>: /boot/work: a directory\n"]),
    ("grep x poem.txt all> c.txt err> e.txt", ["pipeline: a command has one err> or all>\n"]),
    ("grep x poem.txt err> c.txt all> e.txt", ["pipeline: a command has err> or all>, not both\n"]),
    # What a program runs prints where it does, while it runs (AT-772)
    ("/boot/test/prog_share.prg run /boot/prog/mod/greet.mod Ada > s.txt", ["share: a message\n"]),
    ("cat s.txt", ["before\ngreetings, Ada\nafter\n"]),
    ("/boot/test/prog_share.prg run wc nosuch.txt all> s.txt", []),
    ("cat s.txt", ["before\nshare: a message\nwc: nosuch.txt: not found\n", "after\n"]),
    # When a file was written, on ThinServer and on the RAM disk
    ("stat a.txt", ["a.txt: file, 14 bytes, read-write, written 20", " UTC\n"]),
    ("stat /device/ram/p.txt", [" bytes, read-write, written 20", " UTC\n"]),
    ("stat /device/ram", ["/device/ram: directory, read-write\n"]),
    # A mini program, several workers in one program, the manual, a clock
    ("/boot/prog/mod/greet.mod Ada | wc -l", [lines(1)]),
    ("mandel -w 2 | tail -n 1", ["mandel: "]),
    ("man wc | grep USAGE", ["\nUSAGE\n"]),
    ("wc -l < /device/thinsrv/clock", [lines(1)]),
    # What can't be run
    ("/boot/test/prog_kill.prg fault | wc -l",
     ["fault 14 (misaligned access) at 0x", " in OddRead+0x4, ended, "]),
    ("cat poem.txt |", ["pipeline: a command is missing\n"]),
    ("wc < nosuch.txt", ["<: nosuch.txt: not found\n"]),
    ("wc <", ["pipeline: a file's name is missing\n"]),
    ("ls > /boot/work", [">: /boot/work: a directory\n"]),
    ("ls nosuch | wc -l", ["ls: nosuch: not found\n", lines(0)]),
    ("wc > c.txt | wc", ["pipeline: only the last command can have a > file\n"]),
    ("wc | wc | wc | wc", ["pipeline: it needs 4 workers, and 3 are free\n"]),
    ("grep row big.txt | nosuch | wc", ["nosuch: not found\n", "stopped, exit 0x0000FF03"]),
]
# Pipes, handles and workers all come back: more of them than there are pipes
COMMANDS += [("cat poem.txt | wc -l", [lines(4)])] * 18


def steps_of(commands):
    steps = [("ParticleMan is up", "")]
    for command, _ in commands:
        steps.append(("> ", command + "\n"))
    return steps + [
        # A program that ends before one it runs: what comes later goes to the
        # console, which the shell then has again
        ("> ", "/boot/test/prog_share.prg leave /boot/test/prog_share.prg late > s.txt\n"),
        ("late message", ""),
        ("worker 3: exit 0x00000000", "\n"),
        ("> ", "cat s.txt\n"),
        # Typed input goes to the program that reads it, whichever it is
        ("> ", "grep -n o | tail -n 1\n"),
        ("worker 3: started", "one\ntwo\nsix\n" + CTRL_D),
        # Ctrl-C stops every program of it
        ("2:two", ""),
        ("> ", "grep x | wc\n"),
        ("worker 3: started", CTRL_C),
        ("> ", "ps\n"),
        # more: its text from the pipe, its keys from the keyboard
        ("> ", "set LINES 6\n"),
        ("> ", "cat long.txt | more\n"),
        (" input 16% ", "G"),
        (" input (END) ", "q"),
        # In the background: muted, but its file is written
        ("> ", "&grep the poem.txt | wc -l > bg.txt\n"),
        ("[2] [3]", "sleep 500\n"),
        ("> ", "cat bg.txt\n"),
        ("> ", "kill 16\n"),
    ]


WANT_AFTER = [
    "late > s.txt\n", "share: a message\n", "late output\n", "late message\n",
    "> cat s.txt\n", "before\nafter\n",
    "> grep -n o | tail -n 1\n", "2:two\n",
    "> grep x | wc\n", "^C\n", "worker 2: stopped, exit 0x0000FF03",
    "worker 3: stopped, exit 0x0000FF03",
    "> ps\n", "  16  running   shell [FG]\n> ",
    "line 1", " input (END) ", "worker 2: exit 0x00000000",
    "[2] [3]\n", "> cat bg.txt\n", lines(2),
    ENDED,
]


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: pipelines (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = served_folder(work)
    if root.exists():
        shutil.rmtree(root)
    shutil.copytree(tree, root, ignore=shutil.ignore_patterns("._*"))
    (root / "os" / "boot.cfg").write_text(BOOT_CFG)
    (root / "work").mkdir(exist_ok=True)
    for name, text in (("poem.txt", POEM), ("long.txt", LONG), ("big.txt", BIG)):
        (root / "work" / name).write_text(text)
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "", steps_of(COMMANDS)).replace("\r", "")
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    at = text.find("ParticleMan is up")
    for command, want in COMMANDS:
        typed = f"> {command}\n"
        start = text.find(typed, at)
        if start < 0:
            print(f"[FAIL] {command!r} was not reached\n{text[-3000:]}")
            return 1
        at = start + len(typed)
        end = text.find("\n> ", at - 1)
        answer = text[at:end + 1 if end >= 0 else len(text)]
        pos = 0
        for w in want:
            k = answer.find(w, pos)
            if k < 0:
                print(f"[FAIL] {command}: expected, in order: {w!r}, and it printed:\n{answer}")
                return 1
            pos = k + len(w)
        if ">" in command and not want and "error" in answer:
            print(f"[FAIL] {command}: it printed:\n{answer}")
            return 1
    for w in WANT_AFTER:
        k = text.find(w, at)
        if k < 0:
            print(f"[FAIL] expected, in order: {w!r}\n{text[at:][-4000:]}")
            return 1
        at = k + len(w)
    if (root / "work" / "rows.txt").read_text() != BIG[:BIG.index("\x04")]:
        print("[FAIL] rows.txt isn't what grep found")
        return 1
    print(f"{len(COMMANDS)} commands, then typed input, Ctrl-C, more and a background pipeline")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
