#!/usr/bin/env python3
"""The host side of the echo test (make test-particleman-psim): runs psim on
echo.json, sends a datagram to its UDP device, and checks that the same bytes
come back from it, through the I/O core and core 0.

  echo_test.py PSIM CLUSTER_JSON PORT_FILE

Standard library only. Exit status 0 when the echo is right and psim ends
with exit 0.
"""

import socket
import subprocess
import sys
import time
from pathlib import Path

PAYLOAD = b"ParticleMan echo: 0123456789ab"  # 30 bytes: the last word padded
TIMEOUT = 20.0


def main(argv):
    psim, cluster, port_file = argv
    port_path = Path(port_file)
    port_path.unlink(missing_ok=True)
    proc = subprocess.Popen([psim, "-C", cluster], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        deadline = time.time() + TIMEOUT
        while not port_path.exists() or not port_path.read_text().strip():
            if proc.poll() is not None or time.time() > deadline:
                print("[FAIL] psim did not open its UDP device")
                return 1
            time.sleep(0.05)
        port = int(port_path.read_text())
        ok = True
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.settimeout(TIMEOUT)
            s.bind(("127.0.0.1", 0))
            s.sendto(PAYLOAD, ("127.0.0.1", port))
            print(f"Sent {len(PAYLOAD)} bytes to 127.0.0.1:{port}")
            try:
                data, sender = s.recvfrom(4096)
            except socket.timeout:
                print("[FAIL] no echo within the timeout")
                return 1
            print(f"Received {len(data)} bytes from {sender[0]}:{sender[1]}")
            if data != PAYLOAD:
                print(f"[FAIL] the echo differs: {data!r}")
                ok = False
            if sender[1] != port:
                print(f"[FAIL] the echo came from port {sender[1]}, not the device's {port}")
                ok = False
        code = proc.wait(timeout=TIMEOUT)
        out = proc.stdout.read()
        print("\n".join(line for line in out.splitlines() if "[SIM]" in line or "completed" in line))
        if code != 0:
            print(f"[FAIL] psim ended with exit {code}")
            ok = False
        return 0 if ok else 1
    finally:
        if proc.poll() is None:
            proc.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
