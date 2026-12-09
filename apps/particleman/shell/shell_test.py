#!/usr/bin/env python3
"""The shell (phase 7, step 3): make test-particleman-shell.

  shell_test.py PSIM CLUSTER_JSON PARTICLE_OS SHELL_MOD BOOT_CFG PROG_CHILD MOD_CHILD WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves WORK_DIR/root: PARTICLE.OS (a kernel without compiled-in
programs), os/boot.cfg and os/shell.mod, prog/prog_child.prg and
prog/mod/mod_child.mod. psim boots the kernel with run empty, so it reads
boot.cfg and starts the shell; the test types commands at its prompt: the
built-ins, the line editing, programs in the foreground and the background,
fg, and kill. Then the shell is stopped twice in a row, which boot.cfg's
shell_restarts = 2 makes the kernel's limit: it starts the shell again once,
then gives up.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, wait_for_server, write_config  # noqa: E402
from kill_test import CTRL_C, ENDED, check, run_steps  # noqa: E402

PROMPT = "> "
# The first prompt is the shell's, after its banner (StubOS's prompts end in
# "> " too)
STEPS = [
    ("commands\n" + PROMPT, "echo hi there\n"),
    (PROMPT, "ecxx\x7f\x7fho edited\n"),
    (PROMPT, "abc" + CTRL_C),
    (PROMPT, "env greeting\n"),
    (PROMPT, "set color blue\n"),
    (PROMPT, "env color\n"),
    (PROMPT, "set color\n"),
    (PROMPT, "env color\n"),
    (PROMPT, "prog_child one two\n"),
    (PROMPT, "nosuch\n"),
    (PROMPT, "&prog/mod/mod_child.mod spin\n"),
    (PROMPT, "fg --fgoutput 17\n"),
    (PROMPT, "ps\n"),
    (PROMPT, "bg 17\n"),
    (PROMPT, "ps\n"),
    (PROMPT, "fg 99\n"),
    (PROMPT, "fg 17\n"),
    ("fg 17\n", CTRL_C),
    (PROMPT, "&prog/mod/mod_child.mod spin\n"),
    (PROMPT, "kill 17\n"),
    (PROMPT, "kill\n"),
    (PROMPT, "help\n"),
    (PROMPT, "kill 16\n"),
    ("shell: starting it again", ""),
    (PROMPT, "kill 16\n"),
]
WANT = [
    "boot.cfg: drivers: os/other.mod: drivers from files come later, skipped",
    "boot.cfg: line 8: bogus: not a key the kernel knows, ignored",
    "task 16: started",
    "ParticleMan shell: type help for the commands",
    "> echo hi there\nhi there\n",
    "ho edited\nedited\n",
    "> abc^C\n",
    "greeting=hello from boot.cfg\n",
    "> env color\ncolor=blue\n",
    "> env color\nenv: color: not set\n",
    "worker 2: started",
    "prog_child: 3 arguments",
    "worker 2: exit 0x00000003",
    "run: prog/nosuch.prg: not found",
    "nosuch: not found",
    "task 17: started",
    "[17]",
    "  16  running   shell [FG]",
    "  17  running   mod_child [OUT]",
    "> ps\n",
    "  17  running   mod_child\n",
    "fg: 99: not a process",
    "> fg 17\n",
    "^C",
    "task 17: stopped, exit 0x0000FF03",
    "[17]",
    "task 17: stopped, exit 0x0000FF03",
    "usage: kill [--force] <pid>",
    "Built-in commands:",
    "task 16: stopped, exit 0x0000FF03",
    "shell: starting it again",
    "task 16: started",
    "ParticleMan shell: type help for the commands",
    "task 16: stopped, exit 0x0000FF03",
    "shell: it has ended 2 times in a row, back to StubOS",
    ENDED,
]


def main(argv):
    psim, cluster, os_image, shell_mod, boot_cfg, prog_child, mod_child, work = argv[:8]
    thinsrv = argv[8] if len(argv) > 8 else ""
    if not thinsrv:
        print("Skipped: the shell (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = work / "root"
    if root.exists():
        shutil.rmtree(root)
    (root / "os").mkdir(parents=True)
    (root / "prog" / "mod").mkdir(parents=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "os" / "shell.mod").write_bytes(Path(shell_mod).read_bytes())
    (root / "os" / "boot.cfg").write_bytes(Path(boot_cfg).read_bytes())
    (root / "prog" / "prog_child.prg").write_bytes(Path(prog_child).read_bytes())
    (root / "prog" / "mod" / "mod_child.mod").write_bytes(Path(mod_child).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "", STEPS)
        if not check("shell", text, WANT):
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
