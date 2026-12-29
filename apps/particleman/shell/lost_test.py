#!/usr/bin/env python3
"""The console on ThinServer, moved from the shell, and a ThinServer that
goes away and comes back (phase 12, step 4; PM-732): make
test-particleman-lost.

  lost_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder. psim
boots the kernel to the shell; the test types commands on the serial port,
and stops and starts thinsrv between them. Without THINSRV (empty), or with a
thinsrv that has no terminal, the test says so.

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

TIMEOUT = 240.0
CTRL_C = "\x03"
STOP = object()
START = object()
SWAP = ("console thinsrv/console\necho IN THE WINDOW\nhello there\nls /boot | wc -l\n"
        "console serial\necho back again\n")
AWAY = "console thinsrv/console\necho IN THE WINDOW\nsleep 3000000\n"
NO_ANSWER = "thinsrv: no answer; the kernel looks for it every 5 seconds\n"
FOUND = "thinsrv: found again, the session is open (files open before are closed)\n"

# What to wait for (after the last step's), then what to type or do
STEPS = [
    ("ParticleMan is up", ""),
    # There and back
    ("> ", "swap\n"),
    ("console: moved to /device/thinsrv/console\n", ""),
    ("console: on the serial port\n", ""),
    # ThinServer goes away while the console is on the serial port
    ("back again\n> ", "echo before\n"),
    ("before\n> ", STOP),
    (NO_ANSWER, "\n"),
    ("> ", "ls /boot\n"),
    ("ls: /boot: the device didn't answer\n", "\n"),
    ("> ", "echo still here\n"),
    ("still here\n", START),
    (FOUND, "\n"),
    ("> ", "hello again\n"),
    ("exit 0x00000001", "\n"),
    ("> ", "cat /boot/os/boot.do | grep up\n"),
    ("echo ParticleMan is up", ""),
    # And while it is in ThinServer's window
    ("> ", "away\n"),
    ("console: moved to /device/thinsrv/console\n", ""),
    (3.0, STOP),
    ("back on the serial port\n", ""),
    (NO_ANSWER, CTRL_C),
    ("away.do: line 3: stopped\n", START),
    (FOUND, "\n"),
    ("> ", "swap\n"),
    ("back again\n> ", "kill 16\n"),
]
NOT_ON_SERIAL = ["IN THE WINDOW", "hello there"]


class Server:
    def __init__(self, thinsrv, toml, work, port):
        self.args = [thinsrv, "--config", str(toml.resolve())]
        self.work = work
        self.port = port
        self.proc = None

    def start(self):
        self.proc = subprocess.Popen(self.args, cwd=self.work)
        return wait_for_server(self.port, self.proc)

    def stop(self):
        self.proc.terminate()
        try:
            self.proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()


def run(psim, cluster, port, server):
    """The serial port's text, and the step it stopped at (all: None)."""
    proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                             "--max-cycles", "400000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    parts = []

    def read():
        while True:
            chunk = os.read(proc.stdout.fileno(), 4096)
            if not chunk:
                return
            parts.append(chunk.decode("utf-8", "replace"))

    threading.Thread(target=read, daemon=True).start()

    def do(what):
        if what is STOP:
            server.stop()
        elif what is START:
            server.start()
        else:
            proc.stdin.write(what.encode())
            proc.stdin.flush()

    do(f"set ip=127.0.0.1\nset port={port}\nset run=\nboot thinsrv\n")
    seen = 0
    left = None
    for number, (wait, what) in enumerate(STEPS):
        if isinstance(wait, float):
            time.sleep(wait)
            do(what)
            continue
        deadline = time.time() + TIMEOUT
        while True:
            text = "".join(parts).replace("\r", "")
            at = text.find(wait, seen)
            if at >= 0:
                seen = at + len(wait)
                do(what)
                break
            if time.time() > deadline or proc.poll() is not None or "HALT at" in text:
                left = number
                break
            time.sleep(0.05)
        if left is not None:
            break
    proc.kill()
    proc.wait()
    return "".join(parts).replace("\r", ""), left


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: a lost ThinServer (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    work = Path(work)
    root = served_folder(work)
    if root.exists():
        shutil.rmtree(root)
    shutil.copytree(tree, root, ignore=shutil.ignore_patterns("._*"))
    (root / "prog" / "swap.do").write_text(SWAP)
    (root / "prog" / "away.do").write_text(AWAY)
    port = free_port()
    toml = write_config(work, root, port)
    server = Server(str(Path(found).resolve()), toml, work, port)
    if not server.start():
        print("[FAIL] thinsrv did not answer a SERVER_HELLO")
        server.stop()
        return 1
    try:
        text, left = run(psim, cluster, port, server)
    finally:
        server.stop()
    start = text.find("ParticleMan Kernel")
    if left is not None:
        print(f"[FAIL] step {left + 1}: {STEPS[left][0]!r} did not come\n{text[start:]}")
        return 1
    for w in NOT_ON_SERIAL:
        if w in text:
            print(f"[FAIL] {w!r} came on the serial port, not in ThinServer's window")
            return 1
    print(text[start:].strip())
    log = (root / "os" / "kernel.log").read_text()
    for w in (NO_ANSWER, FOUND):
        if log.count(w) != 2:
            print(f"[FAIL] kernel.log: {w!r} is there {log.count(w)} times, not 2:\n{log}")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
