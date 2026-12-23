#!/usr/bin/env python3
"""StubOS's address by DHCP, and its `list` (make test-particleman-dhcp;
PM-733 to PM-735, PM-718): StubOS and the I/O core's io_net.asm on psim's
frame device, whose network has a DHCP server (dhcp.json) or none
(dhcp_none.json). Two ThinServers are played here, on one socket.

1. No DHCP server: `list` says there is no address after about 10 seconds,
   and with myip set no DHCP is used.
2. A DHCP server that gives 10.0.2.15 for 8 seconds, renews it once, then
   refuses it and gives 10.0.2.16: the I/O core asks for each by itself while
   StubOS waits at its prompt, and StubOS shows the one in use. The first
   DISCOVER and the first REQUEST get lost, and are sent again.
3. `list` shows a server once, though two answers come from its address (the
   hardware's test has two addresses). `boot thinsrv` takes the first, though the
   second answers the same broadcast later, and though the first sends a
   message of its own with the sequence number of StubOS's next request.

  dhcp_test.py PSIM DHCP_JSON DHCP_NONE_JSON

Standard library only. Exit status 0 when all pass.
"""

import socket
import struct
import subprocess
import sys
import threading
import time

TIMEOUT = 60.0
IS_REPLY = 2


def message(kind, flags, session, seq, payload=b"", status=0):
    return struct.pack("<BBHHHHH", 1, kind, flags, session, seq, len(payload), status) + payload


def hello(name):
    return struct.pack("<HHHH", 1, 0, 9000, len(name)) + name + b"\0" * (len(name) % 2)


class Servers(threading.Thread):
    """Two ThinServers without a PARTICLE.OS."""

    def __init__(self):
        super().__init__(daemon=True)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]

    def run(self):
        while True:
            data, to = self.sock.recvfrom(2048)
            _, kind, _, session, seq, _, _ = struct.unpack("<BBHHHHH", data[:12])

            def send(*args, **kw):
                self.sock.sendto(message(*args, **kw), to)
            if kind == 0x01:                    # SERVER_HELLO: both answer
                send(0x02, IS_REPLY, 0, seq, hello(b"First server"))
                send(0x02, IS_REPLY, 0, seq, hello(b"Second"))
            elif kind == 0x10:                  # SESSION_OPEN, after a
                send(0x24, 1, session, seq, b"\0" * 8)   # message of its own
                send(0x11, IS_REPLY, session, seq, b"\0" * 12)
            elif kind == 0x40:                  # FILE_OPEN: no such file
                send(0x16, IS_REPLY, session, seq, status=11)
            elif kind == 0x12:
                send(0x15, IS_REPLY, session, seq)


def run(name, psim, cluster, steps):
    """`steps`: in order, a text to wait for (after the last one) or, as
    ("type", TEXT), keys to type."""
    print(f"Testing: StubOS, {name}")
    proc = subprocess.Popen([psim, "-C", cluster, "--max-cycles", "4000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    out = bytearray()

    def read():
        while True:
            b = proc.stdout.read1(4096)
            if not b:
                return
            out.extend(b)

    threading.Thread(target=read, daemon=True).start()
    deadline = time.time() + TIMEOUT
    at, ok = 0, True
    for step in steps:
        if isinstance(step, tuple):
            proc.stdin.write(step[1].encode())
            proc.stdin.flush()
            continue
        while True:
            found = out.find(step.encode(), at)
            if found >= 0:
                at = found + len(step)
                break
            if time.time() > deadline or proc.poll() is not None:
                print(f"[FAIL] expected, in order: {step!r}")
                ok = False
                break
            time.sleep(0.02)
        if not ok:
            break
    proc.kill()
    proc.wait()
    text = out.decode(errors="replace")
    keep = ("DHCP", "server", "thinsrv", "address")
    print(text if not ok else "\n".join(l for l in text.splitlines() if any(k in l for k in keep)))
    return ok


def main(argv):
    psim, with_dhcp, without = argv
    servers = Servers()
    servers.start()
    port = ("type", f"set port={servers.port}\n")
    both = ["10.0.2.2  First server\nstubos> "]
    ok = run("no DHCP server", psim, without, [
        port, ("type", "list\n"),
        "no address: no DHCP server answered", "stubos> ",
        ("type", "set myip=10.0.2.9\n"), "stubos> ", ("type", "list\n"),
        "thinsrv  ThinServer at ip"] + both)
    ok = run("an address by DHCP, renewed, then another; two thinsrvs", psim, with_dhcp, [
        port, ("type", "list\n"),
        "DHCP: message 1 lost",
        "DHCP: DISCOVER, 10.0.2.15 offered",
        "DHCP: message 3 lost",
        "DHCP: REQUEST, 10.0.2.15 given for 8 s",
        "the board's address (DHCP): 10.0.2.15"] + both + [
        "DHCP: REQUEST, 10.0.2.15 renewed for 8 s",
        "DHCP: REQUEST for 10.0.2.15 refused",
        "DHCP: DISCOVER, 10.0.2.16 offered",
        "DHCP: REQUEST, 10.0.2.16 given for 8 s",
        "DHCP: REQUEST, 10.0.2.16 renewed for 8 s",
        ("type", "boot\n"),
        "the board's address (DHCP): 10.0.2.16",
        "found thinsrv at 10.0.2.2",
        "boot: thinsrv has no PARTICLE.OS", "stubos> "]) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
