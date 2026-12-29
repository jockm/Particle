#!/usr/bin/env python3
"""Libraries in core 0, shared (phase 12, step 9; PM-746, PM-747): make
test-particleman-shared.

  shared_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder. In
/boot/test, mod_tally (a mini program), prog_tally (a program) and drvTally
(a driver) import the library tally, which imports numbers (/boot/lib). The
library keeps a total in its variables, so the total shows who shares it and
when it was freed. Without THINSRV (empty) the test says it was skipped and
passes.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "firmware/particleman/image"))
import pm_image  # noqa: E402
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, run_steps  # noqa: E402

PROMPT = "> "
MOD = "test/mod_tally.mod"
PROG = "/boot/test/prog_tally.prg"

# Each command, and the lines it prints, in order
FIRST = [
    # Freed when the last module that uses it ends, so each starts from 0
    (f"/boot/{MOD} 5", ["tally: 5\n", "exit 0x00000005"]),
    (f"/boot/{MOD} 5", ["tally: 5\n", "exit 0x00000005"]),
    # Shared while one that uses it runs (in the background: what it prints isn't shown)
    (f"& /boot/{MOD} 20 hold", ["[17]\n"]),
    (f"/boot/{MOD} 3", ["tally: 23\n", "exit 0x00000017"]),
    (f"/boot/{MOD} 4", ["tally: 27\n", "exit 0x0000001B"]),
    # A program on a worker has its own
    (f"{PROG} 6", ["tally: 6\n", "exit 0x00000006"]),
    ("kill 17", ["task 17: stopped"]),
    (f"/boot/{MOD} 7", ["tally: 7\n", "exit 0x00000007"]),
    # A fault in a program's library, and in the program after it
    (f"{PROG} 1 fault", ["fault 14 (misaligned access) at 0x", " in TallyOddRead+0x4, ended, "]),
    # Another file since, a library that isn't there, one with a wrong
    # version, a damaged one, and one whose own library isn't there
    ("mv /boot/test/tally.mod /boot/test/good.mod", []),
    (f"/boot/{MOD} 1", ["library tally: not found (in the module's folder, or /boot/lib)"]),
    (f"{PROG} 1", ["library tally: not found (in the program's folder, or /boot/lib)"]),
    ("cp /boot/test/newer.mod /boot/test/tally.mod", []),
    (f"/boot/{MOD} 1", ["test/tally.mod: version 2.0, and the import wants 1.0 or newer within it"]),
    ("cp /boot/test/damaged.mod /boot/test/tally.mod", []),
    (f"/boot/{MOD} 1", ["test/tally.mod: it can't be read whole, or its checksum doesn't match"]),
    ("cp /boot/test/greet.mod /boot/test/tally.mod", []),
    (f"/boot/{MOD} 1", ["test/tally.mod: not a library"]),
    ("rm /boot/test/tally.mod", []),
    ("mv /boot/test/good.mod /boot/test/tally.mod", []),
    ("mv /boot/lib/numbers.mod /boot/lib/away.mod", []),
    (f"/boot/{MOD} 1", ["library numbers: not found (in the module's folder, or /boot/lib)"]),
    ("mv /boot/lib/away.mod /boot/lib/numbers.mod", []),
    (f"/boot/{MOD} 8", ["tally: 8\n", "exit 0x00000008"]),
]
# With the driver loaded, which holds the library and has added 100
SECOND = [
    (f"/boot/{MOD} 1", ["tally: 101\n", "exit 0x00000065"]),
    (f"/boot/{MOD} 1", ["tally: 102\n", "exit 0x00000066"]),
]


def boot(psim, cluster, port, commands, before):
    """Boots to the shell and types each command at the prompt; the lines
    expected, in order."""
    steps = [("ParticleMan is up", "")]
    want = list(before) + ["ParticleMan is up"]
    for command, lines in commands:
        steps.append((PROMPT, command + "\n"))
        want.append(command + "\n")         # A report can come after the prompt
        want += lines
    steps.append((PROMPT, "kill 16\n"))
    steps.append(("shell: starting it again", ""))
    steps.append((PROMPT, "kill 16\n"))
    steps.append(("shell: starting it again", ""))
    steps.append((PROMPT, "kill 16\n"))
    text = run_steps(psim, cluster, port, "", steps)
    at = 0
    for line in want:
        found = text.find(line, at)
        if found < 0:
            print(f"[FAIL] expected, in order: {line!r}, after:")
            print(text[max(0, at - 1500):at + 1500])
            return False
        at = found + len(line)
    print(text[text.find("ParticleMan is up"):at])
    return True


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: shared libraries (give THINSRV=<path to thinsrv> to run it)")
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
    test = root / "test"
    good = bytearray((test / "tally.mod").read_bytes())
    damaged = bytearray(good)
    damaged[pm_image.HEADER + 40] ^= 0x01
    (test / "damaged.mod").write_bytes(damaged)
    newer = bytearray(good)
    newer[pm_image.C["PmImageLibVersionMajorOffset"]] = 2
    (test / "newer.mod").write_bytes(newer)
    pm_image.seal(test / "newer.mod")
    shutil.copy(root / "prog" / "mod" / "greet.mod", test / "greet.mod")
    config = root / "os" / "boot.cfg"
    config.write_text('shell = "os/shell.mod"\nshell_restarts = 2\n')
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        if not boot(psim, cluster, port, FIRST, []):
            return 1
        config.write_text('shell = "os/shell.mod"\nshell_restarts = 2\ndrivers = [\n    "test/drvTally.mod",\n]\n')
        if not boot(psim, cluster, port, SECOND, ["driver tally: /device/tally, A driver that imports a library"]):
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
