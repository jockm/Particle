#!/usr/bin/env python3
"""The device tree and the file calls of phase 8, step 1: make
test-particleman-tree.

  tree_test.py PSIM CLUSTER_JSON PARTICLE_OS PROG_TREE WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder, with PARTICLE_OS as PARTICLE.OS and prog_tree
in prog/, and psim boots the kernel with run="prog_tree". prog_tree lists
/, /device and /device/thinsrv, reads the clock, and makes, changes into,
renames, protects and deletes a directory and a file on ThinServer. Its
lines must come in order.

Standard library only. Exit status 0 when every line came.
"""

import os
import shutil
import stat
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, check, run_steps  # noqa: E402

# DeviceErr: 0 none, 1 exists, 2 not found, 3 a container, 5 forbidden,
# 6 unsupported, 11 in use. DeviceEntryType: 0 regular, 1 container.
WANT = [
    "pwd: /boot",
    "ls /: boot/ device/",
    "ls /device: serial* thinsrv/",
    "ls /device/thinsrv: files/ clock",
    "clock: text and time agree to within a day: yes",
    "mkdir tree: 0",
    "mkdir tree again: 1",
    "cd tree: 0",
    "pwd: /boot/tree",
    "rename one.txt two.txt: 0",
    "rename to /device: 6",
    "rename three.txt two.txt: 1",
    "replace two.txt with itself: 0",
    "replace none.txt with itself: 2",
    "replace TWO.txt with none: 2",
    "replace three.txt with two.txt: 0",
    "replace two.txt with three.txt: 0",
    "meta two.txt: size 5, type 0",
    "ls .: two.txt",
    "read-only: 0",
    "flags two.txt: READ_ONLY_FLAGS",
    "writable: 0",
    "flags two.txt: 3",
    "rmdir . (it is in use): 11",
    "rm two.txt: 0",
    "rm two.txt again: 2",
    "cd ..: 0",
    "pwd: /boot",
    "rmdir tree: 0",
    "cd nosuch: 2",
    "cd /device/thinsrv/files/prog: 0",
    "pwd: /device/thinsrv/files/prog",
    "cd /device: 0",
    "pwd: /device",
    "rm /device/serial: 5",
    "open thinsrv: 3",
    "worker 2: exit 0x0000600D",
    ENDED,
]


def keeps_read_only(folder):
    """Whether the filesystem of `folder` keeps a file's read-only mode: some
    don't (exFAT, say, as on an external drive), and then ThinServer's
    FILE_SETMETA changes nothing that FILE_STAT can see."""
    probe = folder / ".read_only_probe"
    probe.write_bytes(b"x")
    try:
        os.chmod(probe, stat.S_IRUSR | stat.S_IRGRP | stat.S_IROTH)
        return (os.stat(probe).st_mode & 0o222) == 0
    finally:
        os.chmod(probe, stat.S_IRUSR | stat.S_IWUSR)
        probe.unlink()


def main(argv):
    psim, cluster, os_image, prog, work = argv[:5]
    thinsrv = argv[5] if len(argv) > 5 else ""
    if not thinsrv:
        print("Skipped: the device tree (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "prog").mkdir(parents=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "prog_tree.prg").write_bytes(Path(prog).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "prog_tree", [])
        # Read-only shows as flags 1 (can read), unless the folder's
        # filesystem can't keep it: then 3, as before
        flags = "1" if keeps_read_only(root) else "3"
        if flags == "3":
            print(f"(the filesystem of {root} doesn't keep a file's read-only mode: "
                  "the read-only flag isn't checked)")
        want = [w.replace("READ_ONLY_FLAGS", flags) for w in WANT]
        if not check("prog_tree", text, want):
            return 1
        if (root / "tree").exists():
            print("[FAIL] prog_tree: tree is still on the server")
            return 1
        return 0
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
