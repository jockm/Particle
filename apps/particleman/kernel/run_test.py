#!/usr/bin/env python3
"""The particleman package and the process calls (phase 7, step 1; PM-644 to
PM-647): make test-particleman-run.

  run_test.py PSIM CLUSTER_JSON PARTICLE_OS PROG_RUN PROG_CHILD WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder, with PARTICLE_OS as PARTICLE.OS and the two
programs in prog/, and psim boots the kernel with run="prog_run x". prog_run
uses only the particleman package (osCall, no assembly): it runs prog_child
on the other workers in the foreground and waits, in the background (ps,
kill, and one too many), gives one the console (a line is typed for it),
and writes and reads a file. Its lines must come in order.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, check, run_steps  # noqa: E402

# Typed once prog_run is about to give the console away: the kernel keeps
# input until the console's owner reads it, so the child gets it
STEPS = [("prog_run: giving the console to 3", "hello\n")]
WANT = [
    "prog_run: args prog_run x",
    "prog_run: bootdev=thinsrv",
    "worker 3: started",
    "prog_child: 3 arguments",
    "worker 3: exit 0x00000003",
    "prog_run: child ended, 0x00000003",
    "prog_run: a third, error 35",
    "ps: 2 2 1 prog_run",
    "ps: 3 2 0 prog_child",
    "ps: 4 2 0 prog_child",
    "worker 4: reset (kill --force)",
    "worker 3: stopped, exit 0x0000FF03",
    "prog_run: killed, 0x0000FF03",
    "prog_run: reset, 0x0000FF03",
    "prog_run: no_such_program, error 2",
    "prog_run: giving the console to 3",
    "prog_child: read hello",
    "worker 3: exit 0x00000005",
    "prog_run: the reader ended, 0x00000005, the console is back from 2",
    "prog_run: file 10 written, from 3: 3456789",
    "worker 2: exit 0x0000600D",
    ENDED,
]


def main(argv):
    psim, cluster, os_image, prog_run, prog_child, work = argv[:6]
    thinsrv = argv[6] if len(argv) > 6 else ""
    if not thinsrv:
        print("Skipped: the particleman package and processes (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = served_folder(work)
    (root / "prog").mkdir(parents=True, exist_ok=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "prog_run.prg").write_bytes(Path(prog_run).read_bytes())
    (root / "prog" / "prog_child.prg").write_bytes(Path(prog_child).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "prog_run x", STEPS)
        if not check("prog_run", text, WANT):
            return 1
        if "prog_run: muted, not shown" in text:
            print("[FAIL] prog_run printed while another program had the console")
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
