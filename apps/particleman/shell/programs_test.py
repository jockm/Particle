#!/usr/bin/env python3
"""The standard programs at the shell (phase 11): make
test-particleman-prog-run.

  programs_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, with
text files for the programs in work/. psim boots the kernel to the shell,
and the test types each command at its prompt and checks what it prints,
in order. Without THINSRV (empty) the test says it was skipped and passes.

Standard library only. Exit status 0 when every line came.
"""

import os
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import FAILURES  # noqa: E402

TIMEOUT = 480.0
PROMPT = "> "
ESC = "\x1b"
CTRL_D = "\x04"

POEM = ("the quick brown fox\n"
        "jumps over the lazy dog\n"
        "The End\n"
        "fox and dog\n")
POEM2 = ("the quick brown fox\n"
         "jumps over the sleepy dog\n"
         "The End\n"
         "a postscript\n"
         "fox and dog\n")
LONG = "".join(f"line {i}\n" for i in range(1, 31))
FILES = {
    "work/poem.txt": POEM,
    "work/poem2.txt": POEM2,
    "work/long.txt": LONG,
    "work/sub/deep/x.txt": "x\n",
    "work/sub/y.dat": "y\n",
    "work/fmt.rof": (".ce\nTitle\n.sp\n"
                     "one two three four five six seven eight nine ten eleven\n"
                     ".in 4\nalpha beta\n.nf\n  keep   this\n.fi\n.sh NEXT\nend\n"),
}
FORMATTED = ("            Title\n\n"
             "one two three four five six\n"
             "seven eight nine ten eleven\n"
             "    alpha beta\n"
             "      keep   this\n\n"
             "NEXT\n"
             "    end\n")


# mandel's picture (apps/particleman/prog/mandel), 32 iterations: the same
# however many workers compute it
MANDEL = "".join(row + "\n" for row in [
    '                             ..............:-=-:.........               ',
    '                           ..............-=####+#:.........             ',
    '                         ...............::*######:..........            ',
    '                      ...........--%-::#-#=+###+==-=::..:+...           ',
    '                    .............:-##################-###%:...          ',
    '                ...............::-=#####################+:.....         ',
    '           ......::...........::=########################::....         ',
    '      ...........:+--::*-::::::############################-....        ',
    '   ...............:-#######*---###########################-.....        ',
    '  ............::::###########*+###########################:......       ',
    ' ............::@++@######################################-.......       ',
    '#######################################################-:........       ',
    ' ............::@++@######################################-.......       ',
    '  ............::::###########*+###########################:......       ',
    '   ...............:-#######*---###########################-.....        ',
    '      ...........:+--::*-::::::############################-....        ',
    '           ......::...........::=########################::....         ',
    '                ...............::-=#####################+:.....         ',
    '                    .............:-##################-###%:...          ',
    '                      ...........--%-::#-#=+###+==-=::..:+...           ',
    '                         ...............::*######:..........            ',
    '                           ..............-=####+#:.........             ',
])
# heat 300's last bar, the same however many parts it is cut into
HEAT_LAST = ("   300  @##%**++==--:::....                                       "
             "      0.67\n")


def counts(s):
    return (s.count("\n"), len(s.split()), len(s.encode()))


def wc_line(s, name):
    lines, words, size = counts(s)
    return f"{lines:8d}{words:8d}{size:8d} {name}"


def exit_line(status):
    return f"worker 2: exit 0x{status:08X}"


# Each step: what to wait for (after the last step's), then what to type
STEPS = [
    ("ParticleMan is up", ""),
    (PROMPT, "cd work\n"),
    # wc
    (PROMPT, "wc poem.txt\n"),
    (PROMPT, "wc -l poem.txt long.txt\n"),
    (PROMPT, "wc nosuch\n"),
    (PROMPT, "wc\n"),
    ("worker 2: started", "one two\nthree\n" + CTRL_D),
    # grep
    (PROMPT, "grep -n fox poem.txt\n"),
    (PROMPT, "grep -i -c THE poem.txt\n"),
    (PROMPT, "grep *dog poem.txt\n"),
    (PROMPT, "grep -v the poem.txt\n"),
    (PROMPT, "grep -l fox poem.txt long.txt\n"),
    (PROMPT, "grep zebra poem.txt\n"),
    # tail
    (PROMPT, "tail -n 3 long.txt\n"),
    (PROMPT, "tail -n 1 poem.txt poem2.txt\n"),
    # find
    (PROMPT, "find sub\n"),
    (PROMPT, "find . -name *.txt -type f\n"),
    (PROMPT, "find . -type d\n"),
    # diff
    (PROMPT, "diff poem.txt poem2.txt\n"),
    (PROMPT, "diff poem.txt poem.txt\n"),
    # more: a file that fits is printed; a longer one is paged
    (PROMPT, "more poem.txt\n"),
    # roff and man
    (PROMPT, "roff -n -w 30 fmt.rof\n"),
    (PROMPT, "man\n"),
    (PROMPT, "man wc\n"),
    (PROMPT, "man nosuch\n"),
    (PROMPT, "set LINES 6\n"),
    (PROMPT, "more long.txt\n"),
    (" long.txt 16% ", " "),
    (" long.txt 33% ", ESC + "[A"),
    (" long.txt 30% ", "G"),
    (" long.txt (END) ", "q"),
    (PROMPT, "man grep\n"),
    (" grep ", " "),
    (" grep ", "q"),
    # xi: a new file, then changes to poem.txt
    (PROMPT, "xi new.txt\n"),
    ("A new file", "ihello world" + ESC + ":wq\n"),
    (PROMPT, "cat new.txt\n"),
    (PROMPT, "xi poem.txt\n"),
    (" 1,1 ", "ddpGoadded line" + ESC + "ggx3GcwTHE" + ESC + "uu/lazy\nD:wq\n"),
    (PROMPT, "cat poem.txt\n"),
    (PROMPT, "xi long.txt\n"),
    (" 1,1 ", "5ddGyyPJ:wq\n"),
    (PROMPT, "wc -l long.txt\n"),
    (PROMPT, "tail -n 2 long.txt\n"),
    # The games, with seeds
    (PROMPT, "g2048 42\n"),
    ("seed 42", ESC + "[A" + "hjkl" + "q"),
    (PROMPT, "checkers 3\n"),
    ("Your move", "\n" + ESC + "[A" + ESC + "[C" + "\n"),
    ("Black: ", "q"),
    (PROMPT, "rogue 7\n"),
    ("seed 7", "lljj.hq"),
    # Several cores: alone, then with two more workers (PM-708)
    (PROMPT, "mandel -w 1\n"),
    (PROMPT, "mandel\n"),
    (PROMPT, "heat -w 1 300\n"),
    (PROMPT, "heat 300\n"),
    # reboot (PM-704): a program that can't be stopped makes it give up,
    # then -f resets it; StubOS boots the kernel again by itself (bootdev
    # is thinsrv since the test's boot), and a plain reboot with nothing
    # running goes ahead at once
    (PROMPT, "&/boot/test/prog_kill.prg deaf\n"),
    (PROMPT, "reboot -t 1\n"),
    ("nothing was restarted", ""),
    (PROMPT, "reboot -f -t 1\n"),
    ("ParticleMan is up", ""),
    (PROMPT, "reboot\n"),
    ("ParticleMan is up", ""),
    (PROMPT, "echo done\n"),
]

# What comes, in order: each command, then what it prints (after the
# kernel's "worker 2: started" line), then how it ended
WANT = [
    "ParticleMan is up",
    "> wc poem.txt\n", wc_line(POEM, "poem.txt"), exit_line(0),
    "> wc -l poem.txt long.txt\n",
    f"{4:8d} poem.txt\n{30:8d} long.txt\n{34:8d} total", exit_line(0),
    "> wc nosuch\n", "wc: nosuch: not found", exit_line(1),
    "> wc\n", f"{2:8d}{3:8d}{14:8d}\n", exit_line(0),
    "> grep -n fox poem.txt\n", "1:the quick brown fox\n4:fox and dog\n", exit_line(0),
    "> grep -i -c THE poem.txt\n", "\n3\n", exit_line(0),
    "> grep *dog poem.txt\n", "jumps over the lazy dog\nfox and dog\n", exit_line(0),
    "> grep -v the poem.txt\n", "The End\nfox and dog\n", exit_line(0),
    "> grep -l fox poem.txt long.txt\n", "\npoem.txt\n", exit_line(0),
    "> grep zebra poem.txt\n", exit_line(1),
    "> tail -n 3 long.txt\n", "line 28\nline 29\nline 30\n", exit_line(0),
    "> tail -n 1 poem.txt poem2.txt\n",
    "==> poem.txt <==\nfox and dog\n\n==> poem2.txt <==\nfox and dog\n", exit_line(0),
    "> find sub\n", "sub\nsub/deep\nsub/deep/x.txt\nsub/y.dat\n", exit_line(0),
    "> find . -name *.txt -type f\n", "./poem.txt\n", exit_line(0),
    "> find . -type d\n", "./sub\n./sub/deep\n", exit_line(0),
    "> diff poem.txt poem2.txt\n",
    "2c2\n< jumps over the lazy dog\n---\n> jumps over the sleepy dog\n3a4\n> a postscript\n",
    exit_line(1),
    "> diff poem.txt poem.txt\n", exit_line(0),
    "> more poem.txt\n", POEM, exit_line(0),
    "> roff -n -w 30 fmt.rof\n", FORMATTED, exit_line(0),
    "> man\n", "The manual's pages (man <page>):\n", "  diff", "  wc", exit_line(0),
    "> man wc\n", "WC - count lines, words and bytes", "USAGE", "wc [-l] [-w] [-c] [file ...]",
    "With none of them, all three.", exit_line(0),
    "> man nosuch\n", "man: no page for nosuch (man alone lists them)", exit_line(1),
    "> more long.txt\n",
    "line 1", "line 5", " long.txt 16% ",
    "line 10", " long.txt 33% ",
    " long.txt 30% ",
    "line 30", " long.txt (END) ", exit_line(0),
    "> man grep\n", "GREP - print the lines that match", " grep ", "% ", exit_line(0),
    "> xi new.txt\n", exit_line(0),
    "> cat new.txt\nhello world\n",
    "> xi poem.txt\n", exit_line(0),
    "> cat poem.txt\numps over the \nthe quick brown fox\nTHE End\nfox and dog\nadded line\n",
    "> xi long.txt\n", exit_line(0),
    "> wc -l long.txt\n", f"{25:8d} long.txt",
    "> tail -n 2 long.txt\n", "line 29\nline 30 line 30\n",
    "> g2048 42\n", "2048", "   score ", "seed 42", "g2048: score ",
    "> checkers 3\n", "Checkers", "Your move", "The computer is thinking...", "Your move",
    "Black: d6-c5", exit_line(0),
    "> rogue 7\n", "Welcome to the dungeon", "Depth 1", "seed 7",
    "You left on depth 1, with ", exit_line(0),
    "> mandel -w 1\n", "worker 2: started", MANDEL,
    "mandel: 32 iterations, 1 worker (rows: 22 here), ", exit_line(0),
    "> mandel\n", "worker 3: started", "worker 4: started", MANDEL,
    # In any order: mandel doesn't wait for its workers' ends before it says so
    ("worker 3: exit 0x00000000", "worker 4: exit 0x00000000", "mandel: 32 iterations, 3 workers (rows: "),
    exit_line(0),
    "> heat -w 1 300\n", "; 1 worker\n", HEAT_LAST, "heat: 300 steps, ", exit_line(0),
    "> heat 300\n", "worker 3: started", "worker 4: started", "; 3 workers\n",
    "  step  <-------------------|-------------------|-------------------  middle\n",
    HEAT_LAST, "heat: 300 steps, ", exit_line(0),
    "> &/boot/test/prog_kill.prg deaf\n",
    "> reboot -t 1\n", "reboot: asking every program to stop\n",
    "reboot: these programs were still running after 1 s, so nothing was restarted "
    "(reboot -f resets them):\n  worker 2  prog_kill\n", "worker 3: exit 0x00000001",
    "> reboot -f -t 1\n", "reboot: asking every program to stop\n",
    "worker 2: reset (kill --force)\n",
    "ParticleMan kernel: rebooting\nParticleMan kernel: back to StubOS\n",
    "StubOS for ParticleMan v0.1", "Booting PARTICLE.OS from thinsrv",
    "ParticleMan Kernel v0.1", "ParticleMan is up\n",
    # its own worker is stopped, not left in the call (PM-715)
    "> reboot\n", "reboot: asking every program to stop\n", "worker 2: stopped, exit ",
    "ParticleMan kernel: rebooting\nParticleMan kernel: back to StubOS\n",
    "StubOS for ParticleMan v0.1", "ParticleMan is up\n",
    "> echo done\ndone\n",
]


def run_steps(psim, cluster, port, steps, last):
    proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                             "--max-cycles", "400000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    chunks = []

    def read():
        while True:
            chunk = os.read(proc.stdout.fileno(), 4096)
            if not chunk:
                break
            chunks.append(chunk.decode("utf-8", "replace"))

    reader = threading.Thread(target=read, daemon=True)
    reader.start()

    def type_text(text):
        if text:
            proc.stdin.write(text.encode("utf-8"))
            proc.stdin.flush()

    type_text(f"set ip=127.0.0.1\nset port={port}\nset run=\nboot thinsrv\n")
    deadline = time.time() + TIMEOUT
    step = 0
    seen = 0
    while time.time() < deadline:
        text = "".join(chunks).replace("\r\n", "\n")
        if step < len(steps):
            at = text.find(steps[step][0], seen)
            if at >= 0:
                seen = at + len(steps[step][0])
                type_text(steps[step][1])
                step += 1
        elif text.find(last, seen - len(steps[-1][0])) >= 0:
            time.sleep(0.2)
            break
        if any(f in text for f in FAILURES) or proc.poll() is not None:
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    return "".join(chunks)


def check(text, want):
    # The CR LF the console may send, and the screen's sequences, aside
    plain = text.replace("\r\n", "\n")
    if "its parent ended" in plain:
        # A spawned process stopped by its parent's end: mandel and heat
        # wait for theirs to stop first
        print("[FAIL] the standard programs: a spawned process was stopped by its parent's end")
        print(plain[plain.find("its parent ended") - 3000:][:4000])
        return False
    pos = 0
    for w in want:
        end = pos
        for each in w if isinstance(w, tuple) else (w,):    # A tuple's come in any order
            at = plain.find(each, pos)
            if at < 0:
                print(f"[FAIL] the standard programs: expected, in order: {each!r}")
                print(plain[pos - 2000 if pos > 2000 else 0:][:6000])
                return False
            end = max(end, at + len(each))
        pos = end
    start = plain.find("ParticleMan is up")
    print(plain[start:pos].strip())
    return True


def main(argv):
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: the standard programs (give THINSRV=<path to thinsrv> to run them)")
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
    for name, body in FILES.items():
        f = root / name
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(body)
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, STEPS, WANT[-1])
        return 0 if check(text, WANT) else 1
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
