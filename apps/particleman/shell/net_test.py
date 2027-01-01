#!/usr/bin/env python3
"""Connections to other machines, and fetch (phase 12, step 6; PM-736 to
PM-738): make test-particleman-net.

  net_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, and
makes the connections, to the servers this test plays on 127.0.0.1: a small
web server, a TCP server that waits before it speaks, one that takes what it
is sent slowly, and a UDP one that answers. psim boots the kernel to the
shell; the test types each command and checks what it prints, in order, then
the files, and what the servers got. Without THINSRV (empty) the test says it
was skipped and passes.

Standard library only. Exit status 0 when every line came.
"""

import http.server
import shutil
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, run_steps  # noqa: E402

CTRL_C = "\x03"
BOOT_CFG = """# net_test.py's boot.cfg
shell = "os/shell.mod"
shell_restarts = 1
"""
PAGE = "Hello from a web server\nIts second line\n"
BIG = "".join(f"row {i} of the web server's file\n" for i in range(1, 1001))
LONG = "".join(f"line {i} of a long file to send\n" for i in range(1, 12001))
NET = "/device/thinsrv/net"


class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        host = self.headers.get("Host", "")
        if self.path == "/page" and host.startswith("127.0.0.1:"):
            self.give(200, PAGE)
        elif self.path == "/big":
            self.give(200, BIG)
        elif self.path == "/moved":
            self.give(302, "", Location="/page")
        elif self.path == "/away":
            self.give(301, "", Location="https://example.com/")
        elif self.path == "/round":
            self.give(302, "", Location="/round")
        elif self.path == "/short":
            self.give(200, PAGE, size=100)
        else:
            self.give(404, "not here\n")

    def give(self, status, text, size=None, **headers):
        self.send_response(status)
        self.send_header("Content-Length", str(size or len(text)))
        for name, value in headers.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(text.encode())

    def log_message(self, *args):
        pass


def tcp(serve, little=False):
    """A TCP server whose connections `serve` has, one at a time: its port.
    With `little`, a connection holds only a little that nobody has read."""
    s = socket.socket()
    if little:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
        try:
            s.setsockopt(socket.IPPROTO_TCP, socket.TCP_MAXSEG, 536)
        except OSError:
            pass                        # Not on every system
    s.bind(("127.0.0.1", 0))
    s.listen()

    def run():
        while True:
            # The other side may end a connection at any moment, and macOS then
            # says "reset": that ends the connection, not the server
            try:
                c, _ = s.accept()
                with c:
                    serve(c)
            except ConnectionError:
                pass

    threading.Thread(target=run, daemon=True).start()
    return s.getsockname()[1]


got = {"slow": b"", "said": b""}
SAID = b"said to a server\nthe second\n"


def wait_for_servers():
    """A command ends when thinsrv has all that it sent; thinsrv may still be
    passing it on. So this waits, before thinsrv is stopped."""
    until = time.time() + 30
    while time.time() < until and (len(got["slow"]) < len(LONG) or len(got["said"]) < len(SAID) or "udp" not in got):
        time.sleep(0.1)


def late(c):
    time.sleep(1.5)
    c.sendall(b"late, but here\n")
    time.sleep(0.5)
    c.sendall(b"and the rest\n")


def silent(c):
    c.sendall(b"nothing after this\n")
    c.recv(1)


def says(c):
    while True:
        b = c.recv(4096)
        if not b:
            return
        got["said"] += b


def slow(c):
    time.sleep(10)
    while True:
        b = c.recv(65536)
        if not b:
            return
        got["slow"] += b


def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))

    def run():
        while True:
            b, to = s.recvfrom(2048)
            got["udp"] = b

    threading.Thread(target=run, daemon=True).start()
    return s.getsockname()[1]


def commands(p):
    web = f"127.0.0.1:{p['web']}"
    there = f"{NET}/tcp/127.0.0.1"
    return [
        ("cd work", []),
        ("ls /device/thinsrv", ["net"]),
        (f"ls {NET}", ["tcp", "udp"]),
        # fetch
        (f"fetch http://{web}/page", [PAGE, "exit 0x00000000"]),
        (f"fetch {web}/big big.txt", [f"big.txt: {len(BIG)} bytes\n"]),
        (f"fetch {web}/big | wc -c", [f"{len(BIG):8d}\n"]),
        (f"fetch {web}/page big2.txt", [f"big2.txt: {len(PAGE)} bytes\n"]),
        (f"fetch {web}/big big2.txt", [f"big2.txt: {len(BIG)} bytes\n"]),
        (f"fetch {web}/moved", [PAGE]),
        (f"fetch {web}/away", ["fetch: https://example.com/: https can't be used"]),
        (f"fetch {web}/round", ["too many redirects\n"]),
        (f"fetch {web}/nosuch", ["/nosuch: 404 Not Found\n", "exit 0x00000001"]),
        (f"fetch {web}/short", [PAGE, f"ended early: {len(PAGE)} of 100 bytes\n"]),
        (f"fetch 127.0.0.1:{p['none']}/", ["/: no connection\n"]),
        ("fetch", ["usage: fetch URL [FILE]\n"]),
        # A connection as a file: a read waits for what comes, then its end
        (f"cat {there}/{p['late']}", ["late, but here\nand the rest\n"]),
        (f"cat {there}/{p['late']} | wc -l", [f"{2:8d}\n"]),
        (f"wc -l < {there}/{p['late']}", [f"{2:8d}\n"]),
        (f"cp {there}/{p['late']} late.txt", []),
        ("cat late.txt", ["late, but here\nand the rest\n"]),
        (f"cat {there}/{p['none']}", ["no connection\n"]),
        (f"cat {there}/70000", ["not found\n"]),
        (f"cat {there}", ["not found\n"]),
        # Written to
        (f"echo said to a server > {there}/{p['says']}", []),
        (f"grep second < poem.txt > {there}/{p['says']}", ["exit 0x00000000"]),
        (f"echo by UDP > {NET}/udp/127.0.0.1/{p['udp']}", []),
        # More than the connection takes at once: the writer waits
        (f"grep line long.txt > {there}/{p['slow']}", ["exit 0x00000000"]),
    ]


def steps_of(cmds, p):
    there = f"{NET}/tcp/127.0.0.1"
    steps = [("ParticleMan is up", "")]
    for command, _ in cmds:
        steps.append(("> ", command + "\n"))
    return steps + [
        # Ctrl-C ends a read that waits, a program's and the shell's own;
        # another program runs meanwhile
        ("> ", f"&wc {there}/{p['silent']}\n"),
        ("> ", "hello meanwhile\n"),
        ("exit 0x00000001", "kill 2\n"),
        ("stopped, exit 0x0000FF03", f"wc {there}/{p['silent']}\n"),
        ("worker 2: started", CTRL_C),
        ("stopped, exit 0x0000FF03", f"cat {there}/{p['silent']}\n"),
        ("nothing after this\n", CTRL_C),
        ("stopped\n> ", "waits\n"),
        ("nothing after this\n", CTRL_C),
        ("waits.do: line 1: stopped\n", ""),
        ("> ", "echo the end\n"),
        ("the end\n> ", "kill 16\n"),
    ]


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: connections (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "work").mkdir(exist_ok=True)
    (root / "os" / "boot.cfg").write_text(BOOT_CFG)
    (root / "work" / "long.txt").write_text(LONG)
    (root / "work" / "poem.txt").write_text("the first\nthe second\n")
    web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
    threading.Thread(target=web.serve_forever, daemon=True).start()
    ports = {"web": web.server_address[1], "late": tcp(late), "silent": tcp(silent),
             "says": tcp(says), "slow": tcp(slow, little=True), "udp": udp()}
    port = free_port()
    ports["none"] = free_port()
    (root / "prog" / "waits.do").write_text(f"cat {NET}/tcp/127.0.0.1/{ports['silent']}\necho NOT THIS\n")
    toml = write_config(work, root, port)
    cmds = commands(ports)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "", steps_of(cmds, ports))
        wait_for_servers()
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    text = text.replace("\r", "")
    want = []
    for command, prints in cmds:
        want += [f"> {command}\n"] + prints
    want += ["hello meanwhile\n", "hello from a worker", "worker 2: stopped",
             "^C\n", "worker 2: stopped", "^C\n", ": stopped\n",
             "> waits\n", "^C\n", "waits.do: line 1: stopped\n", "> echo the end\n", "the end\n", ENDED]
    at = text.find("ParticleMan Kernel")
    begin = at
    for w in want:
        i = text.find(w, at)
        if i < 0:
            print(f"[FAIL] expected, in order: {w!r}\n{text[begin:]}")
            return 1
        at = i + len(w)
    if "\nNOT THIS" in text:
        print("[FAIL] the script went on after Ctrl-C")
        return 1
    print(text[begin:at])
    checks = [
        ("work/big.txt", (root / "work" / "big.txt").read_text() == BIG),
        ("work/big2.txt", (root / "work" / "big2.txt").read_text() == BIG),
        ("what > sent", got["said"] == SAID),
        (f"what the slow server got ({len(got['slow'])} of {len(LONG)} bytes)", got["slow"].decode() == LONG),
        ("the UDP datagram", got.get("udp") == b"by UDP\n"),
    ]
    for name, right in checks:
        if not right:
            print(f"[FAIL] {name} isn't right")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
