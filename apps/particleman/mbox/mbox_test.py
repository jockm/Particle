#!/usr/bin/env python3
"""MBOX and trap handlers in programs on workers (phase 12, step 13; PM-758):
make test-particleman-mbox-program.

  mbox_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder; psim
boots the shell and runs /boot/test/prog_mbox.prg twice. Without THINSRV
(empty) the test says it was skipped and passes.

Standard library only. Exit status 0 when the program found all right.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "shell"))
from async_test import Psim  # noqa: E402
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: mbox programs (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "os" / "boot.cfg").write_text('shell = "os/shell.mod"\nshell_restarts = 1\n')
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work)
    sim = None
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        sim = Psim(psim, cluster)
        sim.type(f"set ip=127.0.0.1\nset port={port}\nset run=\nboot thinsrv\n")
        sim.expect("ParticleMan is up")
        sim.expect("> ")
        for _ in range(2):
            sim.type("/boot/test/prog_mbox.prg\n")
            sim.expect("mbox: all right\n")
            sim.expect("exit 0x00000000")
            sim.expect("> ")
        sim.type("echo still here\n")
        sim.expect("\nstill here\n")
        if "BAD" in sim.text:
            raise AssertionError("the program found something wrong")
        return 0
    except AssertionError as e:
        print(f"[FAIL] {e}\n{sim.text[-2500:]}")
        return 1
    finally:
        if sim and sim.proc.poll() is None:
            sim.proc.kill()
            sim.proc.wait()
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
