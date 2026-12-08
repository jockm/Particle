#!/usr/bin/env python3
"""The host side of the echo tests (make test-particleman-psim): runs psim on a
cluster file, sends a datagram to its UDP device, and checks that the same
bytes come back from it, through the I/O core and core 0.

  echo_test.py PSIM CLUSTER_JSON PORT_FILE [--until CORE]

Without --until, psim must end by itself with exit 0 (echo.json, where every
core stops). With --until CORE, the I/O core runs for ever (io_service.json):
the datagram is sent again every RESEND seconds until the echo comes, as the
I/O core drops datagrams until core 0 has configured it; then CORE must end
with TRAP 0, and psim is stopped.

Standard library only. Exit status 0 when the echo is right.
"""

import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

PAYLOAD = b"ParticleMan echo: 0123456789ab"  # 30 bytes: the last word padded
TIMEOUT = 20.0
RESEND = 0.25


def main(argv):
    until = None
    if "--until" in argv:
        i = argv.index("--until")
        until = argv[i + 1]
        argv = argv[:i] + argv[i + 2:]
    psim, cluster, port_file = argv
    port_path = Path(port_file)
    port_path.unlink(missing_ok=True)
    proc = subprocess.Popen([psim, "-C", cluster], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    lines = []
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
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
            s.settimeout(RESEND if until else TIMEOUT)
            s.bind(("127.0.0.1", 0))
            data = None
            while data is None:
                s.sendto(PAYLOAD, ("127.0.0.1", port))
                try:
                    data, sender = s.recvfrom(4096)
                except socket.timeout:
                    if not until or time.time() > deadline:
                        print("[FAIL] no echo within the timeout")
                        return 1
            print(f"Sent {len(PAYLOAD)} bytes to 127.0.0.1:{port}")
            print(f"Received {len(data)} bytes from {sender[0]}:{sender[1]}")
            if data != PAYLOAD:
                print(f"[FAIL] the echo differs: {data!r}")
                ok = False
            if sender[1] != port:
                print(f"[FAIL] the echo came from port {sender[1]}, not the device's {port}")
                ok = False
        if until:
            ended = f"[SIM] {until}: Reset Trap 0"
            while not any(ended in line for line in lines):
                if proc.poll() is not None or time.time() > deadline:
                    print(f"[FAIL] {until} did not end with TRAP 0")
                    ok = False
                    break
                time.sleep(0.05)
            proc.kill()
            proc.wait()
            reader.join(timeout=TIMEOUT)
            print("".join(line for line in lines if "[SIM]" in line).rstrip())
        else:
            code = proc.wait(timeout=TIMEOUT)
            reader.join(timeout=TIMEOUT)
            print("".join(line for line in lines if "[SIM]" in line or "completed" in line).rstrip())
            if code != 0:
                print(f"[FAIL] psim ended with exit {code}")
                ok = False
        return 0 if ok else 1
    finally:
        if proc.poll() is None:
            proc.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
