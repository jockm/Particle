#!/usr/bin/env python3
"""Monitors, the log and sleep (phase 12, step 1): make
test-particleman-monitor.

  monitor_test.py PSIM CLUSTER_JSON TREE_DIR MON_ENDS_MOD WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, with a
boot.cfg that lists the log monitor, one that isn't there, one that ends at
once (MON_ENDS_MOD) and one too many. psim boots the kernel to the shell; the
test types each command at its prompt and checks what it prints, in order,
then reads what the log monitor wrote to os/kernel.log. Without THINSRV
(empty) the test says it was skipped and passes.

Standard library only. Exit status 0 when every line came.
"""

import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, run_steps  # noqa: E402

PROMPT = "> "
CTRL_C = "\x03"
BOOT_CFG = """# monitor_test.py's boot.cfg
shell = "os/shell.mod"
shell_restarts = 2
monitors = [
    "os/log.mod",
    "os/shell.mod",
    "os/mon_ends.mod",
    "os/fourth.mod",
]
"""

# Each step: what to wait for (after the last step's), then what to type
STEPS = [
    ("ParticleMan is up", ""),
    ("monitor os/shell.mod: it has ended 3 times in a row, left ended", ""),
    ("monitor os/mon_ends.mod: it has ended 3 times in a row, left ended", "\n"),
    (PROMPT, "ps\n"),
    (PROMPT, "sleep 700\n"),
    (PROMPT, "sleep\n"),
    # An argument longer than its string is cut short (text.args)
    (PROMPT, "sleep " + 80 * "0" + "\n"),
    (PROMPT, "sleep 600000\n"),
    ("worker 2: started", CTRL_C),
    (PROMPT, "sleep 1500\n"),
    # A forced end is a kill too: the monitor stays ended
    (PROMPT, "kill 19\n"),
    ("task 19: stopped", "\n"),
    (PROMPT, "sleep 1500\n"),
    (PROMPT, "ps\n"),
    (PROMPT, "kill 16\n"),
    ("shell: starting it again", ""),
    (PROMPT, "kill 16\n"),
]
WANT = [
    "boot.cfg: monitors: os/fourth.mod: at most 3 monitors are started, skipped",
    "task 19: started",
    "not a monitor",
    "monitor os/shell.mod: it didn't start",
    "monitor os/shell.mod: starting it again",
    "monitor os/mon_ends.mod: it has ended 3 times in a row, left ended",
    "> ps\n",
    "  19  waiting   log",
    "> sleep 700\n",
    "worker 2: exit 0x00000000",
    "usage: sleep milliseconds",
    "worker 2: exit 0x00000001",
    "usage: sleep milliseconds",
    "worker 2: exit 0x00000001",
    "^C\n",
    "worker 2: stopped, exit 0x0000FF03",
    "> kill 19\n",
    "task 19: stopped, exit 0x0000FF03",
    "> ps\n",
    "shell: starting it again",
    ENDED,
]
STAMP = r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d "
LOG = [
    "ParticleMan Kernel v0.1",
    "task 19: started",
    "monitor os/shell.mod: it didn't start",
    "monitor os/mon_ends.mod: it has ended 3 times in a row, left ended",
    "worker 2: started",
    "worker 2: exit 0x00000000",
    "worker 2: exit 0x00000001",
    "worker 2: stopped, exit 0x0000FF03",
]


def in_order(what, text, want):
    at = 0
    for line in want:
        found = text.find(line, at)
        if found < 0:
            print(f"--- {what}, all of it:\n{text}")
            print(f"[FAIL] {what}: {line!r} did not come (in this order)")
            return False
        at = found + len(line)
    return True


def main(argv):
    if len(argv) < 5:
        print(__doc__)
        return 2
    psim, cluster, tree, mon_ends, work = argv[:5]
    thinsrv = argv[5] if len(argv) > 5 else ""
    if not thinsrv:
        print("Skipped: monitors (give THINSRV=<path to thinsrv> to run it)")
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
    shutil.copytree(tree, root, ignore=shutil.ignore_patterns("._*"))
    (root / "os" / "boot.cfg").write_text(BOOT_CFG)
    (root / "os" / "mon_ends.mod").write_bytes(Path(mon_ends).read_bytes())
    # A long log of the boots before: set aside, a new one started
    log = root / "os" / "kernel.log"
    old = "an old line\n" * 6000
    log.write_text(old)
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, "", STEPS)
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    # ps can look while the log writes the last message: then it runs
    text = text.replace("  19  running   log", "  19  waiting   log")
    if not in_order("monitors", text, WANT):
        return 1
    after = text[text.rfind("> ps\n"):]
    if "  log" in after or text.count("task 19: started") != 1:
        print("[FAIL] monitors: the killed monitor was started again")
        return 1
    written = log.read_text() if log.exists() else ""
    print("--- os/kernel.log")
    print(written)
    if (root / "os" / "kernel.old.log").read_text() != old:
        print("[FAIL] the log: the long one wasn't set aside as os/kernel.old.log")
        return 1
    if not in_order("the log", written, LOG):
        return 1
    for line in written.splitlines():
        if line and not re.match(STAMP, line):
            print(f"[FAIL] the log: no date and time: {line!r}")
            return 1
    if "usage: sleep" in written:
        print("[FAIL] the log: a program's own output is in it")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
