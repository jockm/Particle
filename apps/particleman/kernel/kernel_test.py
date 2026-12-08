#!/usr/bin/env python3
"""The kernel's tests (make test-particleman-kernel): runs a cluster in psim and
checks that the console says the expected lines, in order.

  kernel_test.py PSIM CLUSTER_JSON LINE [LINE ...]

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
    psim, cluster, *expect = argv
    proc = subprocess.Popen([psim, "-C", cluster, "--no-exit-on-reset", "--max-cycles", "4000000000"],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    lines = []
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
    deadline = time.time() + TIMEOUT
    ok = False
    while time.time() < deadline:
        text = "".join(lines)
        pos = 0
        for want in expect:
            at = text.find(want, pos)
            if at < 0:
                break
            pos = at + len(want)
        else:
            ok = True
            break
        if any(f in text for f in FAILURES) or proc.poll() is not None:
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    text = "".join(lines)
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
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
