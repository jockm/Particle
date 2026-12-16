#!/usr/bin/env python3
"""StubOS's factory MAC address (make test-particleman-factory-mac; PM-697,
PM-698): runs factory_mac.json, StubOS on core 0 with an SPI flash on its
channel 3, and the I/O core with psim's frame device, and checks that

1. StubOS finds the factory data block at the board's second place
   (0x6c0000: the first, 0x6b0000, is erased) and sets mac from it;
2. the I/O core takes it from StubOS's Config: the frame device sees it on
   the gratuitous ARP that follows (boot thinsrv, to port 9 on the frame
   device's host, where no thinsrv answers);
3. set mac=... overrides it, and the I/O core takes that instead.

  factory_mac_test.py PSIM CLUSTER BLOCK_OUT

BLOCK_OUT: where to write the factory data block the cluster file names.
Standard library only. Exit status 0 when it passes.
"""

import struct
import subprocess
import sys
import threading
import time

TIMEOUT = 120

# A factory data block as boards.md 3.4 has it: 8-byte records, big-endian
# (type, register, value), up to type 0xffff; the board ID first. The MAC
# address 00:1c:02:70:43:66 (pano_ldr's example)
RECORDS = [
    (0x1000, 0x00, 0x00000020),  # The board ID
    (0x1000, 0x01, 0x12345678),  # Something else
    (0x1000, 0x11, 0x02704366),  # The MAC's last four bytes
    (0x2000, 0x10, 0xDEADBEEF),  # Another type with register 0x10: not the MAC
    (0x1000, 0x10, 0x0000001C),  # The MAC's first two
    (0xFFFF, 0xFFFF, 0xFFFFFFFF),
]

COMMANDS = (
    "env mac\n"
    "set myip=10.0.2.15\n"
    "set ip=10.0.2.2\n"
    "set port=9\n"
    "boot thinsrv\n"
    "set mac=02:11:22:aa:BB:cc\n"
    "boot thinsrv\n"
)

EXPECT = [
    "StubOS for ParticleMan",
    "mac=00:1c:02:70:43:66, the factory address (flash 0x6c0000)",
    "stubos> env mac",
    "mac=00:1c:02:70:43:66",
    "io: the board's MAC address is 00:1c:02:70:43:66",
    "boot: no answer from thinsrv",
    "io: the board's MAC address is 02:11:22:aa:bb:cc",
    "boot: no answer from thinsrv",
]


def main(argv):
    psim, cluster, block_out = argv
    with open(block_out, "wb") as f:
        for t, r, v in RECORDS:
            f.write(struct.pack(">HHI", t, r, v))
    print("Testing: StubOS reads the factory MAC address from the SPI flash")
    proc = subprocess.Popen([psim, "-C", cluster, "--max-cycles", "4000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    lines = []
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
    proc.stdin.write(COMMANDS)
    proc.stdin.close()
    deadline = time.time() + TIMEOUT
    while time.time() < deadline:
        if "".join(lines).count("boot: ") >= 2 or proc.poll() is not None:
            time.sleep(0.2)
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    text = "".join(lines)
    pos = 0
    for want in EXPECT:
        at = text.find(want, pos)
        if at < 0:
            print(f"[FAIL] expected, in order: {want!r}")
            print(text)
            return 1
        pos = at + len(want)
    print("\n".join(l for l in text.splitlines() if "mac" in l.lower()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
