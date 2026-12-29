#!/usr/bin/env python3
"""The kernel's console on ThinServer (make test-particleman-console, PM-635):
StubOS boots the kernel from a real thinsrv with console=thinsrv, so the
console moves to thinsrv's console window.

  console_test.py PSIM CLUSTER_JSON PARTICLE_OS WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise,
as files_test.py: the folder it serves gets PARTICLE_OS, thinsrv starts with that
root. Then psim talks to thinsrv through a small UDP relay in this script,
which:
  * keeps the text of every CONSOLE_TX (what the kernel shows in thinsrv's
    console window), and
  * when that text has said "type a line", sends the kernel a CONSOLE_RX of
    "typed by hand" as thinsrv does for keys typed in the window: with
    ACK_REQ, and sent again (the kernel must take it once, and acknowledge
    it).
The serial console must say the console moved to thinsrv and came back,
and must not show the program's lines; the console window's text must have
the program's lines in order, its line typed in included.

Standard library only. Exit status 0 when it all came.
"""

import socket
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import files_test  # noqa: E402

TIMEOUT = 120.0
SERIAL = ["Booting PARTICLE.OS from thinsrv", "ParticleMan Kernel", "thinsrv: session open",
          "console: on thinsrv", "console: the kernel has ended, back on the serial port"]
NOT_ON_SERIAL = ["hello from worker 2", "type a line"]
WINDOW = ["worker 2: started", "hello from worker 2", "args: prog_hello one two",
          "type a line", "read: typed by hand", "worker 2: exit 0x0000002A",
          "every program has ended"]
TYPED = b"typed by hand\r"           # Enter in thinsrv's window is CR
RX_SEQ = 0x7000


class Relay:
    """psim <-> this relay <-> thinsrv, watching the console."""

    def __init__(self, server_port):
        self.server = ("127.0.0.1", server_port)
        self.front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.front.bind(("127.0.0.1", 0))
        self.back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.back.bind(("127.0.0.1", 0))
        self.port = self.front.getsockname()[1]
        self.client = None
        self.window = b""
        self.typed = False
        self.acked = False
        self.stop = False
        threading.Thread(target=self._from_client, daemon=True).start()
        threading.Thread(target=self._from_server, daemon=True).start()

    def _from_client(self):
        self.front.settimeout(0.2)
        while not self.stop:
            try:
                d, a = self.front.recvfrom(4096)
            except socket.timeout:
                self._type_if_asked()
                continue
            self.client = a
            if len(d) >= 12:
                _, typ, _, sess, seq, plen, _ = struct.unpack_from("<BBHHHHH", d)
                if typ == 0x15 and seq == RX_SEQ:      # The ACK of our CONSOLE_RX
                    self.acked = True
                    continue
                if typ == 0x82 and len(d) >= 16:       # CONSOLE_TX: len, reserved, data
                    n = struct.unpack_from("<H", d, 12)[0]
                    self.window += d[16:16 + n]
            self.back.sendto(d, self.server)
            self._type_if_asked()

    def _from_server(self):
        self.back.settimeout(0.2)
        while not self.stop:
            try:
                d, _ = self.back.recvfrom(4096)
            except socket.timeout:
                continue
            if self.client:
                self.front.sendto(d, self.client)

    def _type_if_asked(self):
        if self.typed or self.client is None or b"type a line" not in self.window:
            return
        self.typed = True
        payload = struct.pack("<HH", len(TYPED), 0) + TYPED + (b"\0" if len(TYPED) % 2 else b"")
        rx = struct.pack("<BBHHHHH", 1, 0x83, 1, 1, RX_SEQ, len(payload), 0) + payload
        # Sent twice, as thinsrv does until it is acknowledged
        self.front.sendto(rx, self.client)
        time.sleep(0.05)
        self.front.sendto(rx, self.client)


def main(argv):
    psim, cluster, os_image, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: the kernel's console on thinsrv (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = Path(thinsrv)
    if not found.is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    work = Path(work)
    root = files_test.make_root(work, os_image)
    port = files_test.free_port()
    toml = files_test.write_config(work, root, port)
    server = subprocess.Popen([str(found.resolve()), "--config", str(toml.resolve())], cwd=work)
    relay = None
    try:
        if not files_test.wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        relay = Relay(port)
        print(f"thinsrv on 127.0.0.1:{port}, through a relay on 127.0.0.1:{relay.port}")
        commands = (f"set ip=127.0.0.1\nset port={relay.port}\nset console=thinsrv\n"
                    "boot thinsrv\n")
        proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                                 "--max-cycles", "40000000000"],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        lines = []
        reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
        reader.start()
        proc.stdin.write(commands)
        proc.stdin.close()
        deadline = time.time() + TIMEOUT
        while time.time() < deadline:
            text = "".join(lines)
            if SERIAL[-1] in text or any(f in text for f in files_test.FAILURES) or proc.poll() is not None:
                break
            time.sleep(0.05)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        reader.join(timeout=5)
        serial = "".join(lines)
        window = relay.window.decode("latin-1")
        ok = True
        for name, text, want in (("serial console", serial, SERIAL), ("thinsrv's console", window, WINDOW)):
            pos = 0
            for w in want:
                at = text.find(w, pos)
                if at < 0:
                    print(f"[FAIL] the {name} should say, in order: {w!r}")
                    ok = False
                    break
                pos = at + len(w)
        for w in NOT_ON_SERIAL:
            if w in serial:
                print(f"[FAIL] the serial console should not say {w!r}")
                ok = False
        if window.count("read: typed by hand") != 1:
            print("[FAIL] the line typed in should be read once")
            ok = False
        if not relay.acked:
            print("[FAIL] the kernel did not acknowledge the CONSOLE_RX")
            ok = False
        print("Serial console:")
        print("\n".join(l for l in serial.splitlines() if "console" in l or "thinsrv" in l or "kernel" in l))
        print("thinsrv's console window:")
        print(window if ok else window[-3000:])
        if not ok:
            print(serial[-4000:])
        return 0 if ok else 1
    finally:
        if relay:
            relay.stop = True
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
