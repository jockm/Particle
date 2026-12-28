#!/usr/bin/env python3
"""StubOS boots PARTICLE.OS from a real thinsrv (make test-particleman-boot,
PM-625): the end of phase 5.

  boot_test.py PSIM CLUSTER_JSON PARTICLE_OS WORK_DIR [THINSRV] [--found ADDR]

Without THINSRV (empty or left out) the test says it was skipped and passes.
Otherwise it (PM-630):
  1. puts PARTICLE_OS in WORK_DIR/root, and writes WORK_DIR/thinsrv.toml:
     thinsrv on 127.0.0.1 at a free port, its one client 127.0.0.1, reading
     that folder only;
  2. starts thinsrv with it (its window minimized), and waits until it
     answers a SERVER_HELLO;
  3. runs StubOS and the I/O core (CLUSTER_JSON) twice:
     a. with ip set: set ip=127.0.0.1, set port=N, boot thinsrv;
     b. with ip not set, so StubOS finds thinsrv by a broadcast (PM-629):
        set port=N, boot thinsrv;
     each must print the test OS's line and end core 0 with R1=0x600D. The
     I/O core never stops, so psim is stopped then;
  4. stops thinsrv.

Standard library only. Exit status 0 when both boots pass.
"""

import shutil
import socket
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path

TIMEOUT = 60.0


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def write_config(work, port):
    root = work / "root"
    toml = work / "thinsrv.toml"
    toml.write_text(
        "# Written by apps/particleman/stubos/boot_test.py for one run (PM-630)\n"
        f'bind_addr = "127.0.0.1:{port}"\n'
        "enforce_allowlist = true\n"
        f'default_root_dir = "{root.resolve()}"\n'
        "default_read_only = true\n"
        'server_name = "ParticleMan boot test"\n'
        "start_minimized = true\n"
        "\n"
        "[[clients]]\n"
        'ip = "127.0.0.1"\n'
        f'root_dir = "{root.resolve()}"\n'
        "read_only = true\n")
    return toml


def wait_for_server(port, proc):
    """Sends SERVER_HELLO until thinsrv answers it."""
    hello = struct.pack("<BBHHHHH", 1, 0x01, 0, 0, 1, 0, 0)
    deadline = time.time() + TIMEOUT
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(0.5)
        while time.time() < deadline:
            if proc.poll() is not None:
                return False
            s.sendto(hello, ("127.0.0.1", port))
            try:
                data, _ = s.recvfrom(2048)
                if len(data) >= 12 and data[1] == 0x02:
                    return True
            except socket.timeout:
                pass
    return False


def boot(name, psim, cluster, commands, expect):
    print(f"Testing: StubOS boots from thinsrv, {name}")
    proc = subprocess.Popen([psim, "-C", str(cluster), "--max-cycles", "4000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    lines = []
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
    proc.stdin.write(commands)
    proc.stdin.close()
    deadline = time.time() + TIMEOUT
    ok = False
    while time.time() < deadline:
        text = "".join(lines)
        if "core0: Reset Trap 0" in text or "core0: Out-of-Bounds" in text or "boot: " in text:
            time.sleep(0.2)  # The rest of the line
            break
        if proc.poll() is not None:
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    text = "".join(lines)
    pos = 0
    ok = True
    for want in expect:
        at = text.find(want, pos)
        if at < 0:
            print(f"[FAIL] expected, in order: {want!r}")
            ok = False
            break
        pos = at + len(want)
    if ok:
        print("\n".join(l for l in text.splitlines()
                        if "found" in l or "Booting" in l or "test OS" in l or "Trap" in l))
    else:
        print(text)
    return ok


def main(argv):
    # --found ADDR: where StubOS finds thinsrv by the broadcast (127.0.0.1
    # through psim's udp_device; the frame device's host, 10.0.2.2, through
    # its frame_device)
    found_at = "127.0.0.1"
    if "--found" in argv:
        i = argv.index("--found")
        found_at = argv[i + 1]
        argv = argv[:i] + argv[i + 2:]
    psim, cluster, os_image, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: StubOS's boot from thinsrv (give THINSRV=<path to thinsrv> to run it)")
        return 0
    # thinsrv runs in WORK_DIR, so a path relative to here must be made whole
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    (work / "root").mkdir(parents=True, exist_ok=True)
    (work / "root" / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    port = free_port()
    toml = write_config(work, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port})")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        tail = ["Booting PARTICLE.OS from thinsrv",
                "ParticleMan test OS: loaded whole, booted",
                "core0: Reset Trap 0", "R1=0x0000600D"]
        ok = boot("ip set", psim, cluster,
                  f"set ip=127.0.0.1\nset port={port}\nboot thinsrv\n", tail)
        ok = boot("ip found by a broadcast", psim, cluster,
                  f"set port={port}\nboot thinsrv\n",
                  [f"found thinsrv at {found_at}:{port}"] + tail) and ok
        return 0 if ok else 1
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
