#!/usr/bin/env python3
"""The kernel with ThinServer (make test-particleman-files, and by hand with
make particleman-sim): StubOS boots the kernel from a real thinsrv, and the
kernel's programs use its files.

  files_test.py PSIM CLUSTER_JSON PARTICLE_OS WORK_DIR [THINSRV]
                [--present TEXT] LINE [LINE ...]
  files_test.py PSIM CLUSTER_JSON PARTICLE_OS WORK_DIR THINSRV --interactive

Without THINSRV (empty) the test says it was skipped and passes. Otherwise:
  1. the folder it serves gets PARTICLE_OS as PARTICLE.OS, and hello.txt (a line,
     then 5,000 bytes of 'a' to 'z' over and over); out.txt is removed.
     WORK_DIR/thinsrv.toml: thinsrv on 127.0.0.1 at a free port, its one
     client 127.0.0.1, that folder, writable;
  2. thinsrv starts (its window minimized; with --interactive, open), and must answer a SERVER_HELLO;
  3. psim runs CLUSTER_JSON (StubOS on core 0, the I/O core, the workers),
     typing set ip, set port and boot thinsrv at StubOS's prompt;
  4. the console must say each LINE, in order, and each --present TEXT
     before the last LINE. psim is stopped after the last LINE (the kernel
     returns to StubOS, which would wait at its prompt), or at a failure.

--interactive: steps 1 and 2, then psim with the terminal as its console:
StubOS's prompt is yours (the commands to type are printed first). psim runs
with --console-keys: Ctrl-C and Ctrl-\ go to the kernel (they stop the
foreground program, PM-640), and Ctrl-] stops psim, then thinsrv.

--file SRC=DEST (repeatable): also copies SRC into the served folder as DEST
(make particleman-sim: the kill test's programs, as prog/<name>.prg).

Standard library only. Exit status 0 when every line came.
"""

import hashlib
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

TIMEOUT = 120.0
FAILURES = ("HALT at PC", "Out-of-Bounds", "Deadlock", "Cycle limit")
PATTERN_BYTES = 5000


def free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def served_folder(work):
    """The folder thinsrv serves in the test that works in WORK. It is in the
    system's temporary folder, not in WORK (the build folder): on a drive
    that keeps no extended attributes, macOS may put a file ._name next to each
    file that is opened, and the tests would list them."""
    work.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha256(str(work.resolve()).encode()).hexdigest()[:12]
    return Path(tempfile.gettempdir()).resolve() / "particleman-tests" / f"{work.name}-{key}"


def make_root(work, os_image):
    root = served_folder(work)
    root.mkdir(parents=True, exist_ok=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    pattern = bytes(97 + i % 26 for i in range(PATTERN_BYTES))
    (root / "hello.txt").write_bytes(b"hello from thinsrv\n" + pattern)
    out = root / "out.txt"
    if out.exists():
        out.unlink()
    return root


def write_config(work, root, port, minimized=True):
    toml = work / "thinsrv.toml"
    toml.write_text(
        "# Written by apps/particleman/kernel/files_test.py for one run\n"
        f'bind_addr = "127.0.0.1:{port}"\n'
        "enforce_allowlist = true\n"
        f'default_root_dir = "{root.resolve()}"\n'
        "default_read_only = false\n"
        'server_name = "ParticleMan kernel test"\n'
        f"start_minimized = {str(minimized).lower()}\n"
        "\n"
        "[[clients]]\n"
        'ip = "127.0.0.1"\n'
        f'root_dir = "{root.resolve()}"\n'
        "read_only = false\n")
    return toml


def wait_for_server(port, proc):
    """Sends SERVER_HELLO until thinsrv answers it."""
    hello = struct.pack("<BBHHHHH", 1, 0x01, 0, 0, 1, 0, 0)
    deadline = time.time() + 60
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


def run(psim, cluster, commands, expect, present):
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
        if expect[-1] in text or any(f in text for f in FAILURES) or proc.poll() is not None:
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
    for p in present:
        if not 0 <= text.find(p) < pos:
            print(f"[FAIL] expected before the last line: {p!r}")
            ok = False
    if ok:
        start = text.find(expect[0])
        print(text[start:pos])
    else:
        print(text[-6000:])
    return ok


def main(argv):
    psim, cluster, os_image, work = argv[:4]
    rest = argv[4:]
    thinsrv = rest.pop(0) if rest and not rest[0].startswith("--") else ""
    interactive = "--interactive" in rest
    present = []
    expect = []
    files = []
    while rest:
        a = rest.pop(0)
        if a == "--interactive":
            continue
        if a == "--present":
            present.append(rest.pop(0))
        elif a == "--file":
            src, dest = rest.pop(0).split("=", 1)
            files.append((src, dest))
        else:
            expect.append(a)
    if not thinsrv:
        print("Skipped: the kernel with thinsrv (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = make_root(work, os_image)
    for src, dest in files:
        (root / dest).parent.mkdir(parents=True, exist_ok=True)
        (root / dest).write_bytes(Path(src).read_bytes())
    port = free_port()
    toml = write_config(work, root, port, minimized=not interactive)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        commands = f"set ip=127.0.0.1\nset port={port}\nboot thinsrv\n"
        if interactive:
            print("At StubOS's prompt (press Enter in its countdown), type:")
            print(commands, end="")
            print("(and set console=thinsrv first, for the console in thinsrv's window)")
            print("(and set run=<name> to load prog/<name>.prg instead: " +
                  ", ".join(sorted(p.stem for p in (root / "prog").glob("*.prg"))) + ")"
                  if (root / "prog").is_dir() else "")
            print("Ctrl-C and Ctrl-\\ stop the program; Ctrl-] stops psim, then thinsrv.")
            try:
                subprocess.run([psim, "-C", str(cluster), "--no-exit-on-reset", "--console-keys",
                                "--max-cycles", "1000000000000"])
            except KeyboardInterrupt:
                pass
            return 0
        return 0 if run(psim, cluster, commands, expect, present) else 1
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
