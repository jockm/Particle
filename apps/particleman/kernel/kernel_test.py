#!/usr/bin/env python3
"""The kernel's tests (make test-particleman-kernel): runs a cluster in psim and
checks that the console says the expected lines, in order.

  kernel_test.py PSIM CLUSTER_JSON [--input-after TEXT INPUT] [--absent TEXT]
                 [--present TEXT] LINE [LINE ...]

--input-after: once TEXT has come, INPUT is typed at the console (psim's
console input); a backslash and n in it is a newline. --absent: TEXT must not
come (a muted line, say). --present: TEXT must come before the last LINE, in
any order with the others (a line from a program running beside the one
being checked, whose timing changes with the images' sizes).

StubOS boots the kernel from mem; when the kernel ends it returns to StubOS
(TRAP 0, with --no-exit-on-reset), which would boot it again, and the workers
wait for core 0 for ever: so psim is stopped once the last line has come. A
HALT or a trap on any core before then is a failure (the kernel halts on a
trap it has no handler for).

Standard library only. Exit status 0 when every line came, in order.
"""

import subprocess
import sys
import threading
import time

TIMEOUT = 60.0
FAILURES = ("HALT at PC", "Out-of-Bounds", "Deadlock", "Cycle limit")


def main(argv):
    trigger = typed = None
    absent = []
    present = []
    while len(argv) > 2 and argv[2].startswith("--"):
        if argv[2] == "--input-after":
            trigger, typed = argv[3], argv[4].replace("\\n", "\n")
            argv = argv[:2] + argv[5:]
        elif argv[2] == "--absent":
            absent.append(argv[3])
            argv = argv[:2] + argv[4:]
        elif argv[2] == "--present":
            present.append(argv[3])
            argv = argv[:2] + argv[4:]
        else:
            print(f"kernel_test.py: unknown option {argv[2]}")
            return 1
    psim, cluster, *expect = argv
    proc = subprocess.Popen([psim, "-C", cluster, "--no-exit-on-reset", "--max-cycles", "4000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    if trigger is None:
        proc.stdin.close()
    lines = []
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
    deadline = time.time() + TIMEOUT
    ok = False
    while time.time() < deadline:
        text = "".join(lines)
        if trigger is not None and trigger in text:
            proc.stdin.write(typed)
            proc.stdin.close()
            trigger = None
        pos = 0
        for want in expect:
            at = text.find(want, pos)
            if at < 0:
                break
            pos = at + len(want)
        else:
            ok = all(0 <= text.find(p) < pos for p in present)
            break
        if any(f in text for f in FAILURES) or proc.poll() is not None:
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    text = "".join(lines)
    for gone in absent:
        if gone in text:
            print(f"[FAIL] not expected: {gone!r}")
            ok = False
    if ok:
        start = text.find(expect[0])
        print(text[start:text.find(expect[-1]) + len(expect[-1])])
        return 0
    print(text[:4000])
    pos = 0
    for want in expect:
        at = text.find(want, pos)
        if at < 0:
            print(f"[FAIL] expected, in order: {want!r}")
            break
        pos = at + len(want)
    for p in present:
        if not 0 <= text.find(p) < pos:
            print(f"[FAIL] expected before the last line: {p!r}")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
