#!/usr/bin/env python3
"""The other programs go on while a call waits for ThinServer (phase 12, step
12; PM-752): make test-particleman-async.

  async_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, through
a relay. In each case one program works on files in the background, and
another in the foreground prints "beat N" ten times a second. The relay holds
each of ThinServer's answers until BEATS more beats have been printed: that is
how we know the foreground program ran while the other one's call waited. An
answer that waited HOLD_LIMIT seconds without them is let go, and the case
fails. Without THINSRV (empty) the test says it was skipped and passes.

Standard library only. Exit status 0 when every case is right.
"""

import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from net_test import tcp  # noqa: E402

TIMEOUT = 240.0
BEATS = 2               # Within 500 ms: the driver then asks again
HOLD_LIMIT = 8.0
LATE = 0.15             # Seconds; and one answer in LOST is lost
# Longer than a tick (50 ms of the cores' time), also in a psim at a quarter of
# their speed; and shorter than the 500 ms after which the driver asks again,
# also in one at full speed (psim in Action)
SLOW = 0.3
LATER = 0.4             # The read is then nearly always waiting for one
LATEST = 0.7            # More than the kernel's time limit, 0.5 s: it asks again
LOST = 9
HELD = 12               # Answers to hold in each case
PROG = "/boot/test/prog_async.prg"
MOD = "/boot/test/mod_async.mod"
LINES = 14              # Sent on a connection, one at a time
SAID = "a call for ThinServer inside another"


class Psim:
    """psim, and what it has printed so far"""

    def __init__(self, psim, cluster):
        self.proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                                      "--max-cycles", "40000000000"],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT)
        self.text = ""
        self.seen = 0
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        while True:
            chunk = os.read(self.proc.stdout.fileno(), 4096)
            if not chunk:
                break
            self.text += chunk.decode("utf-8", "replace").replace("\r", "")

    def type(self, text):
        self.proc.stdin.write(text.encode("utf-8"))
        self.proc.stdin.flush()

    def expect(self, want, limit=TIMEOUT):
        """Waits for `want` after the last thing waited for"""
        end = time.time() + limit
        while time.time() < end:
            at = self.text.find(want, self.seen)
            if at >= 0:
                self.seen = at + len(want)
                return
            if self.proc.poll() is not None:
                break
            time.sleep(0.02)
        raise AssertionError(f"expected {want!r}")

    def beats(self):
        return self.text.count("\nbeat ")


class Relay:
    """psim <-> this relay <-> thinsrv, holding answers back when asked"""

    def __init__(self, server_port):
        self.server = ("127.0.0.1", server_port)
        self.front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.front.bind(("127.0.0.1", 0))
        self.back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.back.bind(("127.0.0.1", 0))
        self.port = self.front.getsockname()[1]
        self.client = None
        self.sim = None
        self.mode = ""          # "", "beats", or "late" (and some answers lost), "slow", "later", "latest"
        self.count = 0
        self.held = 0           # Answers let go after their beats
        self.stuck = 0          # Answers let go without them
        self.queue = []
        self.stop = False
        threading.Thread(target=self._from_client, daemon=True).start()
        threading.Thread(target=self._from_server, daemon=True).start()

    def _from_client(self):
        self.front.settimeout(0.2)
        while not self.stop:
            try:
                d, self.client = self.front.recvfrom(4096)
            except socket.timeout:
                continue
            self.back.sendto(d, self.server)

    def _from_server(self):
        self.back.settimeout(0.01)
        while not self.stop:
            try:
                d, _ = self.back.recvfrom(4096)
                self.queue.append((d, time.time(), self.sim.beats() if self.sim else 0))
            except socket.timeout:
                pass
            keep = []
            for d, came, beats in self.queue:
                if self.mode == "beats":
                    if self.sim.beats() >= beats + BEATS:
                        self.held += 1
                    elif time.time() - came >= HOLD_LIMIT:
                        self.stuck += 1
                    else:
                        keep.append((d, came, beats))
                        continue
                elif self.mode in ("late", "slow", "later", "latest"):
                    if time.time() - came < {"late": LATE, "slow": SLOW, "later": LATER, "latest": LATEST}[self.mode]:
                        keep.append((d, came, beats))
                        continue
                    self.count += 1
                    if self.mode == "late" and self.count % LOST == 0:
                        continue
                if self.client:
                    self.front.sendto(d, self.client)
            self.queue = keep


def case(sim, relay, root, name, workers, beater, how="slow", held=HELD):
    """`workers` in the background on files; `beater` goes on meanwhile"""
    print(f"--- {name}")
    end = root / "test" / "end"
    if end.exists():
        end.unlink()
    for i, w in enumerate(workers):
        sim.type(f"& {w} {how} s{i}\n")
        sim.expect("> ")
    sim.type(f"{beater} beat\n")
    sim.expect("beat 3\n")
    relay.held = relay.stuck = 0
    relay.mode = "beats"
    limit = time.time() + TIMEOUT
    while relay.held < held and relay.stuck < 2 and time.time() < limit:
        time.sleep(0.05)
    print(f"answers held for {BEATS} beats: {relay.held}, without them: {relay.stuck}")
    if relay.stuck or relay.held < held:
        raise AssertionError("the foreground program stood still while a call waited for ThinServer")
    sim.type("x")
    sim.expect("beat: key 120\n")
    relay.mode = ""
    end.touch()
    sim.type("q")
    sim.expect("beat: the end\n")
    sim.expect("> ")
    for i in range(len(workers)):
        out = root / "test" / f"s{i}.txt"
        limit = time.time() + 60
        while time.time() < limit and not (out.exists() and out.read_text().endswith("\n")):
            time.sleep(0.1)
        said = out.read_text() if out.exists() else "nothing"
        print(f"s{i}: {said.strip()}")
        if said != "async: good\n":
            raise AssertionError(f"the files' program s{i} said {said!r}")
        out.unlink()
    end.unlink()


def stops(sim, relay, root):
    """Ctrl-C, kill and kill --force while answers are late, and some lost"""
    print("--- stops, with late and lost answers")
    sim.type(f"& {PROG} slow s0\n")
    sim.expect("> ")
    sim.type(f"& {MOD} slow s1\n")
    sim.expect("> ")
    relay.mode = "late"
    for _ in range(3):
        sim.type("sleep 3000000\n")
        sim.expect("started")
        sim.type("\x03")
        sim.expect("^C\n")
        sim.expect("> ")
    sim.type("ps\n")
    sim.expect("> ")
    sim.type("kill --force 2\n")
    sim.expect("reset (kill --force)")
    sim.expect("> ")
    sim.type("kill 17\n")
    sim.expect("task 17: stopped")
    relay.mode = ""
    sim.type("\necho still here\n")
    sim.expect("\nstill here\n")


def busy_task(sim, relay, root):
    """Programs end while a mini program asks ThinServer all the time, and each
    answer takes longer than a tick: the kernel once served only the ticks"""
    print("--- programs end while a mini program is busy with slow answers")
    end = root / "test" / "end"
    sim.type("echo a clean prompt\n")
    sim.expect("\na clean prompt\n> ")
    sim.type(f"& {MOD} slow s1\n")
    sim.expect("]\n> ")
    relay.mode = "slow"
    for _ in range(3):
        sim.type("sleep 3000000\n")
        sim.expect("started", 60)
        sim.type("\x03")
        sim.expect("^C\n", 60)
        sim.expect("> ", 60)
    relay.mode = ""
    end.touch()
    sim.expect("task 17: exit 0x00000000")
    end.unlink()
    sim.type("\n")
    sim.expect("> ")


def loads_late(sim, relay):
    """A program loads though every answer comes after the time limit: the
    late answer to an earlier try counts"""
    print("--- a program loads, with every answer after the time limit")
    relay.mode = "latest"
    sim.type("/boot/prog/hello.prg late\n")
    sim.expect("hello from a worker\nlate\n", 60)
    sim.expect("> ", 60)
    relay.mode = ""


def dribble(c):
    """LINES lines, with time between them for reads that end with nothing"""
    for i in range(LINES):
        time.sleep(1.4 + 0.11 * (i % 7))    # The 300 ms of a read, in psim, and more
        c.sendall(f"line {i} of the connection\n".encode())


def limits(sim, relay, who, conn):
    """Reads of a connection whose time limit ends while ThinServer is asked:
    every line still comes, once"""
    print(f"--- time limits on a connection, {who}")
    at = len(sim.text)
    relay.mode = "later"
    sim.type(f"{who} {conn}\n")
    sim.expect("timed: the end\n")
    relay.mode = ""
    sim.expect("> ")
    got = re.findall(r"line (\d+) of the connection", sim.text[at:].replace("timed: got ", ""))
    print(f"lines: {len(got)} of {LINES}")
    if got != [str(i) for i in range(LINES)]:
        raise AssertionError(f"lines were lost or came twice: {got}")


def net_stops(sim, relay, conn):
    """Ctrl-C at any moment of a connection's read is taken the first time"""
    print("--- Ctrl-C while a connection is read")
    relay.mode = "late"
    for i in range(6):
        sim.type(f"cat {conn}\n" if i % 2 else f"wc {conn}\n")
        sim.expect(f"cat {conn}\n" if i % 2 else "started")
        time.sleep(0.2 + 0.17 * i)
        sim.type("\x03")
        sim.expect("^C\n")
        sim.expect("> ", 30)
    relay.mode = ""


def run(psim, cluster, port, root):
    relay = Relay(port)
    sim = Psim(psim, cluster)
    relay.sim = sim
    try:
        sim.type(f"set ip=127.0.0.1\nset port={relay.port}\nset run=\nboot thinsrv\n")
        sim.expect("ParticleMan is up")
        sim.expect("> ")
        case(sim, relay, root, "a program waits, a program goes on", [PROG], PROG)
        case(sim, relay, root, "a program waits, a mini program goes on", [PROG], MOD)
        case(sim, relay, root, "a mini program waits, a program goes on", [MOD], PROG)
        case(sim, relay, root, "a mini program waits, a mini program goes on", [MOD], MOD)
        case(sim, relay, root, "three wait in turn, a program goes on", [PROG, MOD, PROG], PROG)
        # The words of the calls that wait fill the most memory they can
        case(sim, relay, root, "three write large blocks in turn, a program goes on",
             [PROG, MOD, PROG], PROG, "big", 30)
        stops(sim, relay, root)
        busy_task(sim, relay, root)
        loads_late(sim, relay)
        conn = f"/device/thinsrv/net/tcp/127.0.0.1/{tcp(dribble)}"
        for who in ("/boot/test/prog_timed.prg", "/boot/test/mod_timed.mod"):
            limits(sim, relay, who, conn)
        net_stops(sim, relay, f"/device/thinsrv/net/tcp/127.0.0.1/{tcp(lambda c: time.sleep(600))}")
        sim.type("echo and here\n")
        sim.expect("\nand here\n")
        bad = [w for w in ("beat: BAD", SAID, "overflowed", "fault ") if w in sim.text]
        if bad:
            raise AssertionError(f"the console says {bad}")
        return 0
    except AssertionError as e:
        print(f"[FAIL] {e}\n{sim.text[-2500:]}")
        return 1
    finally:
        relay.stop = True
        if sim.proc.poll() is None:
            sim.proc.kill()
        sim.proc.wait()


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: async (give THINSRV=<path to thinsrv> to run it)")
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
    toml = write_config(work, root, port)
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        return run(psim, cluster, port, root)
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
