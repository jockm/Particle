#!/usr/bin/env python3
"""Mini programs as tasks in core 0 (phase 7, step 2; PM-645, PM-646): make
test-particleman-tasks.

  tasks_test.py PSIM CLUSTER_JSON PARTICLE_OS MOD_TASK MOD_CHILD PROG_CHILD WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder, with PARTICLE_OS as PARTICLE.OS, the two
modules in prog/mod/ and prog_child in prog/, and psim boots the kernel with
run="prog/mod/mod_task.mod x". The kernel loads mod_task into core 0 and
runs it as a task: it uses the particleman package as a program does, runs
mod_child as a second task and prog_child on a worker, lists the
processes, stops a spinning task both ways, reads a line from the console,
has a task in the foreground stopped by Ctrl-C, and writes and reads a
file. Its lines must come in order.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import CTRL_C, ENDED, check, run_steps  # noqa: E402

STEPS = [("mod_task: type a line", "hello\n"), ("mod_child: reading", CTRL_C)]
WANT = [
    "task 16: started",
    "mod_task: args prog/mod/mod_task.mod x",
    "mod_task: ops 42, heap sum 19900",
    "task 17: started",
    "mod_task: mod_child is 17",
    "task 17: exit 0x00000007",
    "mod_task: prog_child ended, 0x00000003",
    "mod_task: mod_child ended, 0x00000007",
    "ps: 16 2 1 mod_task",
    "ps: 17 2 0 mod_child",
    "ps: 18 2 0 mod_child",
    "task 17: stopped, exit 0x0000FF03",
    "mod_task: stopped, 0x0000FF03",
    "task 18: ended (kill --force)",
    "mod_task: ended, 0x0000FF03",
    "mod_task: type a line",
    "mod_task: read hello",
    "task 17: started",
    "mod_child: reading",
    "^C",
    "task 17: stopped, exit 0x0000FF03",
    "mod_task: Ctrl-C, 0x0000FF03",
    "mod_task: file abcde",
    "run: prog/mod/no_such.mod: not found",
    "mod_task: no_such.mod, error 2",
    "task 16: exit 0x0000600D",
    ENDED,
]
# prog_child runs on worker 2 beside the tasks: its lines come in this order,
# but anywhere among mod_task's before "prog_child ended"
WORKER = [
    "worker 2: started",
    "prog_child: 3 arguments",
    "worker 2: exit 0x00000003",
    "mod_task: prog_child ended",
]


def main(argv):
    psim, cluster, os_image, mod_task, mod_child, prog_child, work = argv[:7]
    thinsrv = argv[7] if len(argv) > 7 else ""
    if not thinsrv:
        print("Skipped: mini programs as tasks (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "prog" / "mod").mkdir(parents=True, exist_ok=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "mod" / "mod_task.mod").write_bytes(Path(mod_task).read_bytes())
    (root / "prog" / "mod" / "mod_child.mod").write_bytes(Path(mod_child).read_bytes())
    (root / "prog" / "prog_child.prg").write_bytes(Path(prog_child).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "prog/mod/mod_task.mod x", STEPS)
        if not check("mod_task", text, WANT) or not check("prog_child", text, WORKER):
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
