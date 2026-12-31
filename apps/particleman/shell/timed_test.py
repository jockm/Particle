#!/usr/bin/env python3
"""Reads with a time limit (phase 12, step 11; PM-753): make
test-particleman-timed.

  timed_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder.
/boot/test's prog_timed.prg, on a worker, and mod_timed.mod, a task in core
0, read keys, a pipe and a connection, each with a time limit. (The window's
keys are in window_test.py.) Without THINSRV (empty) the test says it was
skipped and passes.

Standard library only. Exit status 0 when every line came.
"""

import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, run_steps  # noqa: E402
from net_test import NET, tcp  # noqa: E402

PROG = "/boot/test/prog_timed.prg"
MOD = "/boot/test/mod_timed.mod"


def late(c):
    """Longer than 300 ms of psim's time, which goes slower than the host's"""
    time.sleep(8)
    c.sendall(b"late, but here\n")
    time.sleep(0.5)
    c.sendall(b"and the rest\n")


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: timed reads (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "os" / "boot.cfg").write_text('shell = "os/shell.mod"\nshell_restarts = 1\n')
    port = free_port()
    conn = f"{NET}/tcp/127.0.0.1/{tcp(late)}"
    toml = write_config(work, root, port)
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    steps = [("ParticleMan is up", "")]
    want = ["ParticleMan is up"]
    for who in (PROG, MOD):
        steps += [("> ", f"{who} keys\n"), ("timed: press a key\n", "ab"),
                  ("> ", f"sleep 1000 | {PROG} in\n"), ("> ", f"{who} {conn}\n"),
                  # A file never waits
                  ("> ", f"{who} /boot/os/boot.cfg\n"),
                  # Stopped while it waits
                  ("> ", f"{who} keys\n"), ("timed: press a key\n", "\x1c")]
        want += ["timed: no key now\n", "timed: no key in 500 ms: it took ", "timed: press a key\n",
                 "timed: key 97\n", "timed: and key 98\n", "exit 0x00000000",
                 "timed: nothing yet\n", "timed: the end\n",
                 "timed: nothing yet\n", "timed: got late, but here\n", "timed: got and the rest\n", "timed: the end\n",
                 "timed: got shell = ", "timed: the end\n",
                 "timed: press a key\n", "stopped"]
    steps += [("> ", "echo the end\n"), ("the end\n> ", "kill 16\n"),
              ("shell: starting it again", ""), ("> ", "kill 16\n")]
    want += ["echo the end\n", ENDED]
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "", steps).replace("\r", "")
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    at = begin = max(0, text.find("ParticleMan is up"))
    for w in want:
        i = text.find(w, at)
        if i < 0:
            print(f"[FAIL] expected, in order: {w!r}\n{text[begin:]}")
            return 1
        at = i + len(w)
    print(text[begin:at])
    for ms in re.findall(r"it took (\d+)", text):
        # On the host's clock: longer in a slow psim. The one in Action keeps to
        # the cores' 25 MHz, but a wait can end with a tick that has begun
        if int(ms) < 400:
            print(f"[FAIL] the wait of 500 ms took {ms}")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
