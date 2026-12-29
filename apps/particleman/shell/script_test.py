#!/usr/bin/env python3
"""Shell scripts, variables and quotes (phase 12, step 3): make
test-particleman-script.

  script_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, with
the scripts below in prog/ and work/. psim boots the kernel to the shell; the
test types each command at its prompt and checks what it prints, in order.
Without THINSRV (empty) the test says it was skipped and passes.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, run_steps  # noqa: E402

CTRL_C = "\x03"
BOOT_CFG = """# script_test.py's boot.cfg
shell = "os/shell.mod"
shell_restarts = 1
drivers = [
    "os/ram.mod",
]
"""
POEM = "the quick brown fox\njumps over the lazy dog\nThe End\nfox and dog\n"

SCRIPTS = {
    "prog/args.do": 'echo [$1] [$2] [$3]\nhello $1 "$2" $4 "$4"\n',
    # Lines that end in CR LF, tabs, comments
    "prog/count.do": "# counts\r\n\r\nset n = 0\r\nwhile $n < $1\r\n\techo n is $n\r\n"
                     "\tset n = $n + 1\r\nloop\r\necho done $n\r\n",
    "prog/choose.do": """if $1 == a
    echo it is a
else
    if $1 == b
        echo it is b
    else
        echo it is neither
        if exists nosuch
            echo SKIPPED 1
        else
            echo no such file
        endif
    endif
endif
if $1 == never
    while 1 == 1
        echo SKIPPED 2
        nosuch
    loop
    if 1 == 1
        echo SKIPPED 3
    else
        echo SKIPPED 4
    endif
endif
echo chosen
""",
    "prog/tests.do": """if grep -c fox poem.txt
    echo yes 1
endif
if not grep -c zebra poem.txt
    echo yes 2
endif
if cat poem.txt | grep -c zebra
    echo SKIPPED 5
else
    echo yes 3
endif
if exists poem.txt
    echo yes 4
endif
if not exists nosuch.txt
    echo yes 5
endif
if "" == $nosuch
    echo yes 6
endif
if "a b" != 'a  b'
    echo yes 7
endif
if -2 < 1
    echo yes 8
endif
if 10 >= 9
    echo yes 9
endif
if 3 <= 2
    echo SKIPPED 6
endif
if not not 5 > 4
    echo yes 10
endif
if ends 0
    echo yes 11
endif
if not ends 3
    echo yes 12
endif
if ends 4
    echo SKIPPED 7
endif
if x < 3
    echo SKIPPED 8
endif
if $1 < 3
    echo SKIPPED 9
endif
echo tests over
""",
    "prog/ends.do": "echo ending $1\nexit $1\necho SKIPPED 10\n",
    "prog/both.do": "ends 0\necho first $status\nends 5\necho second $status\ncd ..\n",
    "prog/goes.do": "cat nosuch\necho status $status\nnosuch\ngrep zebra poem.txt\necho status $status\n"
                    "echo went on\n",
    "prog/fill.do": "set n = 0\necho -n > /device/ram/x\nrm /device/ram/x\n"
                    "while $n < 3\n  echo line $n >> $1\n  set n = $n + 1\nloop\ncat $1 | wc -l\n",
    "prog/self.do": "self\n",
    "prog/open.do": "echo start\nif 1 == 1\n  echo in it\n",
    "prog/loose.do": "echo start\nloop\necho SKIPPED 11\n",
    "prog/elses.do": "if 1 == 2\nelse\n  echo right\nelse\n  echo SKIPPED 12\nendif\n",
    "prog/nothing.do": "if\nendif\necho SKIPPED 13\n",
    "prog/outer.do": "loose\necho SKIPPED 14\n",
    # A program goes before a script of the same name
    "prog/hello.do": "echo SKIPPED 15\n",
    "prog/forever.do": "set n = 0\nwhile 1 == 1\n  set n = $n + 1\n  if $n == 20\n    echo spinning\n  endif\nloop\n",
    "prog/waits.do": "while 1 == 1\n  echo waiting\n  sleep 600000\nloop\n",
    "work/here.do": "echo here $1 of ${1}th\n",
}

# Each command, then what it prints, in order
COMMANDS = [
    ("cd work", []),
    # Quotes and variables at the prompt
    ("set who Ada Lovelace", []),
    ("echo $who, '$who', \"$who\", ${who}s, $nosuch.", ["\nAda Lovelace, $who, Ada Lovelace, Ada Lovelaces, .\n"]),
    ("echo a   b \"c   d\" $ 5$", ["\na   b c   d $ 5$\n"]),
    ("hello \"one two\" three '' \"$who\" $nosuch", ["one two\n", "three\n", "Ada Lovelace\n"]),
    ("grep \"lazy dog\" poem.txt", ["jumps over the lazy dog\n"]),
    ("echo \"a | b > c\" | wc -w", ["       5\n"]),
    ("echo don't", ["a quote isn't closed\n"]),
    ("echo kept > \"two words.txt\"", []),
    ("cat 'two words.txt'", ["\nkept\n"]),
    ("write q.txt <a href=\"$who\">it's</a>", []),
    ("cat q.txt", ["\n<a href=\"$who\">it's</a>\n"]),
    ("grep zebra poem.txt", []),
    ("echo $status", ["\n1\n"]),
    ("echo $status", ["\n0\n"]),
    ("set n = 2 + 3 * 4", []),
    ("set m = $n - 20", []),
    ("set k = $m / 4", []),
    ("set r = $m % 4", []),
    ("echo $n $m $k $r", ["\n14 -6 -1 -2\n"]),
    ("set n = 1 / 0", ["set: divided by 0\n"]),
    ("set n = 1 + x", ["set: x: not a number"]),
    ("set n = 1 +", ["set: a number is missing\n"]),
    ("set n = plain text", []),
    ("echo $n", ["\nplain text\n"]),
    ("set n =", []),
    ("env n", ["env: n: not set\n"]),
    # Scripts
    ("args one \"two words\"", ["\n[one] [two words] []\n", "one\n", "two words\n"]),
    ("count 3", ["n is 0\nn is 1\nn is 2\ndone 3\n"]),
    ("count 0", ["\ndone 0\n"]),
    ("choose a", ["\nit is a\nchosen\n"]),
    ("choose b", ["\nit is b\nchosen\n"]),
    ("choose c", ["\nit is neither\nno such file\nchosen\n"]),
    ("tests", [f"yes {i}\n" for i in range(1, 13)] +
     ["tests over\n"]),
    ("both", ["ending 0\nfirst 0\nending 5\nsecond 5\n"]),
    ("pwd", ["\n/boot\n"]),
    ("cd work", []),
    ("ends 7", ["ending 7\n"]),
    ("echo $status", ["\n7\n"]),
    ("goes", ["goes.do: line 1: cat: nosuch: not found\nstatus 1\n", "goes.do: line 3: nosuch: not found\n",
              "status 1\nwent on\n"]),
    ("fill out.txt", ["       3\n"]),
    ("./here.do 4", ["\nhere 4 of 4th\n"]),
    ("/boot/prog/ends.do 1", ["ending 1\n"]),
    ("hello", ["hello from a worker"]),
    # What can't be run
    ("here.do", ["here.do: not found\n"]),
    ("count 3 | wc", ["count: a script, which can't be in a pipeline"]),
    ("&count 3", ["count: a script, which can't be in a pipeline or in the background"]),
    ("if 1 == 1", ["if: only in a script\n"]),
    ("exit", ["exit: only in a script\n"]),
    ("self", ["self.do: line 1: more than 8 scripts, one in another\n"]),
    ("open", ["start\nin it\nopen.do: line 2: an if without its endif\n"]),
    ("loose", ["start\nloose.do: line 2: a loop without its while\n"]),
    ("elses", ["right\nelses.do: line 4: an else without its if\n"]),
    ("nothing", ["nothing.do: line 1: there is nothing to test\n"]),
    ("outer", ["start\nloose.do: line 2: a loop without its while\n"]),
]
NOT_WANTED = ["SKIPPED"]


def steps_of(commands):
    steps = [("ParticleMan is up", "")]
    for command, _ in commands:
        steps.append(("> ", command + "\n"))
    return steps + [
        # Ctrl-C between a script's lines, then at the program it runs
        ("> ", "forever\n"),
        ("\nspinning", CTRL_C),
        ("forever.do: line", "waits\n"),
        ("worker 2: started", CTRL_C),
        ("waits.do: line 3: stopped", "echo $status\n"),
        ("> ", "ps\n"),
        ("> ", "kill 16\n"),
    ]


WANT_AFTER = [
    "> forever\n", "spinning\n", "^C\n", ": stopped\n",
    "> waits\n", "waiting\n", "^C\n", "worker 2: stopped, exit 0x0000FF03",
    "waits.do: line 3: stopped\n", "> echo $status\n65283\n",
    "> ps\n", "  16  running   shell [FG]\n",
    ENDED,
]


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: scripts (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "work" / "poem.txt").write_text(POEM)
    for name, text in SCRIPTS.items():
        (root / name).write_bytes(text.encode())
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
        answer = "\n" + text[at:end + 1 if end >= 0 else len(text)]
        pos = 0
        for w in want:
            k = answer.find(w, pos)
            if k < 0:
                print(f"[FAIL] {command}: expected, in order: {w!r}, and it printed:\n{answer}")
                return 1
            pos = k + len(w)
        for w in NOT_WANTED:
            if w in answer:
                print(f"[FAIL] {command}: {w!r} should not come:\n{answer}")
                return 1
    for w in WANT_AFTER:
        k = text.find(w, at)
        if k < 0:
            print(f"[FAIL] expected, in order: {w!r}\n{text[at:][-4000:]}")
            return 1
        at = k + len(w)
    if (root / "work" / "out.txt").read_text() != "line 0\nline 1\nline 2\n":
        print("[FAIL] out.txt isn't what fill.do writes")
        return 1
    print(f"{len(COMMANDS)} commands, then Ctrl-C in two scripts")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
