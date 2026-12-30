#!/usr/bin/env python3
"""Each process's window (phase 8, step 4; PM-663 to 666):
make test-particleman-window.

  window_test.py PSIM CLUSTER_JSON BOOT_TREE WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes; so it does
when the server has no terminal (THINS_CAP_CONSOLE). Otherwise thinsrv
serves a copy of BOOT_TREE (make particleman-boot-tree), and psim boots to
the shell through a relay, as console_test.py does, which keeps the text
each session's window is sent (CONSOLE_TX), and plays the person at the
windows: it types into one (CONSOLE_RX) and closes one (UI_EVT
WINDOW_CLOSE), as thinsrv does, with ACK_REQ, sent twice. The test types
at the shell:

  run --window hello one two            its lines only in its window
  hello --window x                      a program that asks for its own
  run --window .../prog_child.prg read  a line typed in its window
  run --window .../prog_child.prg spin  ps shows [WIN]; Ctrl-C in its window
  run --window .../prog_child.prg spin  its window closed: it is stopped
  run --window prog/mod/greet.mod Ada   a task's window, session 18
  run --window .../prog_share.prg ...   what it runs prints in its window
  counter                               widgets (phase 8, step 5): its display
                                        list, then clicks, a toggle, a slider
                                        and a name typed in, each answered
  ps; ls /boot/prog                     the cores in ps's header; the server
                                        forgets the kernel's session (as when
                                        its lease runs out), and the kernel
                                        opens it again

Standard library only. Exit status 0 when every line came.
"""

import os
import shutil
import socket
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import FAILURES, free_port, served_folder, wait_for_server, write_config  # noqa: E402

TIMEOUT = 300.0
PROMPT = "> "
TS_CAP_CONSOLE = 0x40


class Relay:
    """psim <-> this relay <-> thinsrv, watching every window."""

    def __init__(self, server_port):
        self.server = ("127.0.0.1", server_port)
        self.front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.front.bind(("127.0.0.1", 0))
        self.back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.back.bind(("127.0.0.1", 0))
        self.port = self.front.getsockname()[1]
        self.client = None
        self.text = {}          # session: bytes its window was sent
        self.titles = {}        # session: titles of its SESSION_OPENs
        self.closed = {}        # session: SESSION_CLOSEs
        self.ui = []            # (session, message type, payload) of each widget message
        self.acks = set()       # (session, seq) of the ACKs of what we sent
        self.seq = 0x7000
        self.stop = False
        threading.Thread(target=self._from_client, daemon=True).start()
        threading.Thread(target=self._from_server, daemon=True).start()

    def _from_client(self):
        self.front.settimeout(0.2)
        while not self.stop:
            try:
                d, a = self.front.recvfrom(4096)
            except socket.timeout:
                continue
            self.client = a
            if len(d) >= 12:
                _, typ, _, sess, seq, plen, _ = struct.unpack_from("<BBHHHHH", d)
                if typ == 0x15 and seq >= 0x7000:          # The ACK of ours
                    self.acks.add((sess, seq))
                    continue
                if typ == 0x82 and len(d) >= 16:           # CONSOLE_TX
                    n = struct.unpack_from("<H", d, 12)[0]
                    self.text[sess] = self.text.get(sess, b"") + d[16:16 + n]
                elif typ == 0x10 and len(d) >= 20:         # SESSION_OPEN
                    n = struct.unpack_from("<H", d, 18)[0]
                    self.titles.setdefault(sess, []).append(d[20:20 + n].decode("latin-1"))
                elif typ == 0x12:                          # SESSION_CLOSE
                    self.closed[sess] = self.closed.get(sess, 0) + 1
                elif 0x18 <= typ <= 0x24:                  # A widget message
                    self.ui.append((sess, typ, d[12:12 + plen]))
            self.back.sendto(d, self.server)

    def _from_server(self):
        self.back.settimeout(0.2)
        while not self.stop:
            try:
                d, _ = self.back.recvfrom(4096)
            except socket.timeout:
                continue
            if self.client:
                self.front.sendto(d, self.client)

    def _send_twice(self, msg_type, session, payload):
        self.seq += 1
        pkt = struct.pack("<BBHHHHH", 1, msg_type, 1, session, self.seq, len(payload), 0) + payload
        self.front.sendto(pkt, self.client)
        time.sleep(0.05)
        self.front.sendto(pkt, self.client)
        return (session, self.seq)

    def type(self, session, data):
        """Keys typed in a window (CONSOLE_RX)"""
        payload = struct.pack("<HH", len(data), 0) + data + (b"\0" if len(data) % 2 else b"")
        return self._send_twice(0x83, session, payload)

    def event(self, session, tab, elem, kind, value=0, text=b""):
        """The person uses a widget (UI_EVT)"""
        payload = (struct.pack("<HHHHHH", tab, elem, kind, value & 0xFFFF, value >> 16, len(text))
                   + text + (b"\0" if len(text) % 2 else b""))
        return self._send_twice(0x30, session, payload)

    def updates(self, session):
        """The texts of the ELEM_UPDATEs sent to a window, in order"""
        out = []
        for sess, typ, p in self.ui:
            if sess == session and typ == 0x21 and len(p) >= 18:
                n = struct.unpack_from("<H", p, 16)[0]
                out.append(p[18:18 + n].decode("latin-1"))
        return out

    def forget(self, session):
        """The server forgets a session, as when its lease runs out: the relay
        closes it there itself (it is the address the server knows)"""
        pkt = struct.pack("<BBHHHHH", 1, 0x12, 0, session, 0x7F00, 0, 0)
        self.back.sendto(pkt, self.server)

    def close_window(self, session):
        """The person closes a window (UI_EVT WINDOW_CLOSE)"""
        payload = struct.pack("<HHHHHH", 0, 0, 5, 0, 0, 0)
        return self._send_twice(0x30, session, payload)


def server_caps(port):
    hello = struct.pack("<BBHHHHH", 1, 0x01, 0, 0, 1, 0, 0)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(1)
        s.sendto(hello, ("127.0.0.1", port))
        d = s.recv(2048)
        return struct.unpack_from("<H", d, 14)[0]


def main(argv):
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("[SKIP] ParticleMan windows: give THINSRV=<path to thinsrv> to run it")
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
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work)
    relay = None
    proc = None
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        if (server_caps(port) & TS_CAP_CONSOLE) == 0:
            print("[SKIP] ParticleMan windows: this thinsrv has no terminal (THINS_CAP_CONSOLE)")
            return 0
        relay = Relay(port)
        print(f"thinsrv on 127.0.0.1:{port}, through a relay on 127.0.0.1:{relay.port}")
        child = "/boot/test/prog_child.prg"
        typed = []
        # (what to wait for on the console, what to type there, what the
        # person does at a window then)
        steps = [
            # A program with a window runs beside the shell (as & does), so
            # the prompt comes before its end
            ("ParticleMan is up\n" + PROMPT, "run --window hello one two\n", None),
            ("worker 2: exit 0x00000002", "hello --window x\n", None),
            ("worker 2: exit 0x00000001\n" + PROMPT, f"run --window {child} read\n", None),
            ("[2]", "", lambda: typed.append(relay.type(3, b"typed\r"))),
            # Keys with a time limit, in a window (phase 12, step 11)
            ("worker 2: exit 0x00000005", "run --window /boot/test/prog_timed.prg keys\n", None),
            ("[2]", "", lambda: (wait_text(3, "press a key", 60), typed.append(relay.type(3, b"ab")))),
            ("worker 2: exit 0x00000000", f"run --window {child} spin\n", None),
            ("[2]\n" + PROMPT, "ps\n", None),
            ("[WIN]", "", lambda: typed.append(relay.type(3, b"\x03"))),
            ("worker 2: stopped", f"run --window {child} spin\n", None),
            ("[2]", "", lambda: typed.append(relay.close_window(3))),
            ("worker 2: stopped", "run --window prog/mod/greet.mod Ada\n", None),
            # What a program with a window runs prints there too (AT-772)
            ("task 17: exit 0x00000000",
             "run --window /boot/test/prog_share.prg run /boot/prog/mod/greet.mod Bea\n", None),
            ("worker 2: exit 0x00000000", "counter\n", None),
            ("worker 2: started", "", lambda: use_counter()),
            ("worker 2: exit 0x00000003", "uimand\n", None),
            ("worker 2: started", "", lambda: use_uimand()),
            ("worker 2: exit 0x00000000", "uimon\n", None),
            ("worker 2: started", "", lambda: use_uimon()),
            # Ctrl-C at the console stops a program with a window while the
            # shell waits for it, but not one beside the shell (PM-763)
            ("worker 2: exit 0x00000000", "uimon\n", None),
            ("worker 2: started", "\x03", lambda: wait_update(3, "workers in use", 60)),
            ("worker 2: stopped", "& uimon\n", lambda: closes("Ctrl-C at the console", 1)),
            ("[2]", "\x03", lambda: wait_update(3, "workers in use", 60)),
            ("", "ps\n", lambda: time.sleep(1)),
            ("uimon [WIN]", "kill 2\n", None),
            ("worker 2: stopped", "ps\n", lambda: closes("kill", 2)),
            ("task slots in core 0\n", "ls /boot/prog\n", lambda: relay.forget(1)),
            # The listing and the message come in either order: the message
            # comes when the request that finds the session gone is answered
            ("the server had forgotten the kernel's session", "", None),
        ]
        def use_counter():
            # Plays the person at counter's window (apps/particleman/prog/counter)
            time.sleep(1.5)
            for args in ((13, 1), (13, 1), (17, 2, 1), (13, 1), (12, 2, 3)):
                typed.append(relay.event(3, 1, *args))
                time.sleep(0.6)
            typed.append(relay.event(3, 1, 18, 3, 0, b"Ada"))
            time.sleep(0.6)
            quit_closes("counter", lambda: relay.event(3, 1, 16, 1))

        def use_uimand():
            # apps/particleman/prog/uimand: its first picture, then Zoom in,
            # 64 iterations on the slider, and Quit; each waits for the
            # picture before it
            wait_update(3, "1x", 60)
            typed.append(relay.event(3, 1, 4, 1))
            wait_update(3, "2x", 60)
            typed.append(relay.event(3, 1, 12, 2, 64))
            wait_update(3, "64 iterations", 60)
            quit_closes("uimand", lambda: relay.event(3, 1, 11, 1))

        def use_uimon():
            # apps/particleman/prog/uimon: Refresh, Auto on and off, Quit
            wait_update(3, "workers in use", 60)
            typed.append(relay.event(3, 1, 5, 1))
            time.sleep(1.0)
            typed.append(relay.event(3, 1, 6, 2, 1))
            time.sleep(3.0)
            typed.append(relay.event(3, 1, 6, 2, 0))
            time.sleep(1.0)
            quit_closes("uimon", lambda: relay.event(3, 1, 7, 1))

        def closes(what, count):
            # A window with widgets closes when its program is stopped
            # (PM-765): `count` of them, since uimon's Quit
            deadline = time.time() + 30
            while relay.closed.get(3, 0) < after_quits[0] + count:
                if time.time() > deadline:
                    not_closed.append(what)
                    return
                time.sleep(0.1)
        after_quits = [0]

        def quit_closes(name, send_quit):
            # Clicks the program's Quit: its window should close (ui.close,
            # PM-707), not stay as PM-665 keeps others
            before = relay.closed.get(3, 0)
            typed.append(send_quit())
            deadline = time.time() + 30
            while relay.closed.get(3, 0) == before:
                if time.time() > deadline:
                    not_closed.append(name)
                    return
                time.sleep(0.1)
            after_quits[0] = relay.closed.get(3, 0)
        not_closed = []

        def wait_update(session, text, seconds):
            # Until a window update holds `text` (one the test hasn't seen)
            deadline = time.time() + seconds
            while time.time() < deadline:
                ups = relay.updates(session)
                if any(text in u for u in ups[seen_updates[0]:]):
                    seen_updates[0] = len(ups)
                    return
                time.sleep(0.1)
        seen_updates = [0]

        def wait_text(session, text, seconds):
            # Until the window's terminal shows `text`
            deadline = time.time() + seconds
            while time.time() < deadline and text.encode() not in relay.text.get(session, b""):
                time.sleep(0.1)

        proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                                 "--max-cycles", "80000000000"],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)
        chunks = []

        def read():
            while True:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    break
                chunks.append(chunk.decode("utf-8", "replace"))

        threading.Thread(target=read, daemon=True).start()

        def type_text(text):
            proc.stdin.write(text.encode("utf-8"))
            proc.stdin.flush()

        type_text(f"set ip=127.0.0.1\nset port={relay.port}\nset run=\nboot thinsrv\n")
        deadline = time.time() + TIMEOUT
        step = 0
        seen = 0
        while time.time() < deadline and step < len(steps):
            text = "".join(chunks)
            if any(f in text for f in FAILURES) or proc.poll() is not None:
                break
            at = text.find(steps[step][0], seen)
            if at >= 0:
                seen = at + len(steps[step][0])
                if steps[step][2]:
                    time.sleep(0.3)
                    steps[step][2]()
                if steps[step][1]:
                    type_text(steps[step][1])
                step += 1
            time.sleep(0.05)
        time.sleep(1)
        serial = "".join(chunks)
        win3 = relay.text.get(3, b"").decode("latin-1")
        win18 = relay.text.get(18, b"").decode("latin-1")
        ok = step == len(steps)
        if not ok:
            print(f"[FAIL] the console stopped at step {step + 1}: waiting for {steps[step][0]!r}")
        want = [
            ("worker 2's window", win3, [
                "hello from a worker\r\none\r\ntwo\r\n", "[ended: exit 0x00000002]",
                "hello from a worker\r\nx\r\n", "[ended: exit 0x00000001]",
                "typed\r\n", "prog_child: read typed", "[ended: exit 0x00000005]",
                "timed: no key now\r\n", "timed: press a key\r\n", "timed: key 97\r\n",
                "timed: and key 98\r\n", "[ended: exit 0x00000000]",
                "^C\r\n", "[ended: exit 0x0000FF03]"]),
            ("task 17's window", win18, ["greetings, Ada\r\n", "[ended: exit 0x00000000]"]),
            ("the window of a program that runs another", win3, [
                "before\r\n", "share: a message\r\n", "greetings, Bea\r\n", "after\r\n"]),
            ("counter's terminal", win3, ["counter: in its window", "counter: quit"]),
            ("counter's widgets", "\n".join(relay.updates(3)), [
                "count: 1", "count: 2", "steps of 5", "count: 7", "count: 3", "hello, Ada"]),
            ("uimand's picture", "\n".join(relay.updates(3)), [
                "@", "centre -0.500000, 0.000000   zoom 1x   32 iterations",
                "zoom 2x", "zoom 2x   64 iterations"]),
            ("uimon's rows", "\n".join(relay.updates(3)), [
                "core 02   running    uimon", "task 16", "shell",
                "1 of 3 workers in use, 5 cores"]),
            ("the console", serial, [
                "run --window hello one two", "[2]", "worker 2: exit 0x00000002",
                "worker 2: exit 0x00000001", "worker 2: exit 0x00000005",
                "prog_child [WIN]",
                "worker 2: its window was closed, so it is asked to stop", "worker 2: stopped",
                "task 17: started",
                "> uimon", "> uimon", "^C", "worker 2: stopped", "uimon [WIN]", "worker 2: stopped",
                "5 cores: 0 the kernel, 1 the I/O core, workers 2-4; 4 task slots in core 0",
                "hello.prg"]),
        ]
        for name, text, lines in want:
            pos = 0
            for w in lines:
                at = text.find(w, pos)
                if at < 0:
                    print(f"[FAIL] {name} should say, in order: {w!r}")
                    ok = False
                    break
                pos = at + len(w)
        for w in ("hello from a worker", "greetings, Ada", "greetings, Bea", "prog_child: read"):
            if w in serial:
                print(f"[FAIL] the console should not say {w!r}: it went to a window")
                ok = False
        if relay.titles.get(3, [])[:3] != ["hello", "hello", "prog_child.prg"] or relay.titles.get(18) != ["greet.mod"]:
            print(f"[FAIL] the windows' titles: {relay.titles}")
            ok = False
        sets = [p for sess, typ, p in relay.ui if sess == 3 and typ == 0x20]
        if not any(struct.unpack_from("<H", x, 6)[0] == 11 for x in sets):
            print(f"[FAIL] counter should show one list of 11 elements: {[len(x) for x in sets]}")
            ok = False
        if relay.closed.get(3, 0) < 1:
            print("[FAIL] the window the person closed should be closed (SESSION_CLOSE)")
            ok = False
        if not_closed:
            print(f"[FAIL] Quit, Ctrl-C and kill should close a window with widgets (PM-707, PM-765): {not_closed}")
            ok = False
        if "[ended: exit 0x00000003]" in win3:
            print("[FAIL] counter's window should close at its Quit, not say it ended")
            ok = False
        missing = [t for t in typed if t not in relay.acks]
        if missing:
            print(f"[FAIL] the kernel did not acknowledge what the windows sent: {missing}")
            ok = False
        if win3.count("prog_child: read typed") != 1:
            print("[FAIL] the line typed in the window should be read once")
            ok = False
        start = serial.find("ParticleMan Kernel")
        print("--- the console")
        print(serial[start:].strip() if ok else serial[-4000:])
        print("--- worker 2's window (session 3)")
        print(win3.replace("\r", ""))
        print("--- counter's widget updates (session 3)")
        print("\n".join(t for t in relay.updates(3) if t and not t.startswith(("  ", " .", "..", "::"))))
        print("--- task 17's window (session 18)")
        print(win18.replace("\r", ""))
        if ok:
            print("[PASS] ParticleMan windows")
        return 0 if ok else 1
    finally:
        if proc and proc.poll() is None:
            proc.kill()
        if relay:
            relay.stop = True
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
