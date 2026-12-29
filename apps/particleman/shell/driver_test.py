#!/usr/bin/env python3
"""driver load and driver unload in the shell (phase 12, step 10; PM-660,
PM-750, PM-751): make test-particleman-driver-load.

  driver_test.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR [THINSRV]

thinsrv serves a copy of TREE_DIR (the boot tree) from a temporary folder, whose
boot.cfg loads the RAM disk. Without THINSRV (empty) the test says it was
skipped and passes.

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
from shared_test import boot  # noqa: E402

RAM = "driver ram: /device/ram, A RAM disk in core 0, 256 KiB, empty at boot"
TALLY = "driver tally: /device/tally, A driver that imports a library"
MOD = "/boot/test/mod_tally.mod"

# Each command, and the lines it prints, in order
COMMANDS = [
    ("write /device/ram/a one", []),
    ("cat /device/ram/a", ["one\n"]),
    # In use: a current directory, and an open file (the shell's own, as the
    # program it is the output of runs)
    ("cd /device/ram", []),
    ("driver unload ram", ["driver unload: ram: in use: the current directory of 1 program\n"]),
    ("cd", []),
    ("& /boot/test/mod_tally.mod 20 hold > /device/ram/b", ["[17]\n"]),
    ("driver unload ram", ["driver unload: ram: in use: 1 open file\n"]),
    ("kill 17", ["task 17: stopped"]),
    # Unloaded: its files are gone, and its name can be taken again
    ("driver unload ram", ["driver ram: unloaded\n"]),
    ("cat /device/ram/a", ["cat: /device/ram/a: not found\n"]),
    ("driver unload ram", ["driver unload: ram: no such driver is loaded\n"]),
    ("driver load os/ram.mod", [RAM + "\n"]),
    ("cat /device/ram/a", ["cat: /device/ram/a: not found\n"]),
    ("write /device/ram/a two", []),
    ("cat /device/ram/a", ["two\n"]),
    # What can't be loaded or unloaded
    ("driver load os/ram.mod", ["driver load: os/ram.mod: /device/ram is taken\n"]),
    ("driver load os/none.mod", ["driver load: os/none.mod: not found\n"]),
    ("driver load os/shell.mod", ["driver load: os/shell.mod: not a driver\n"]),
    ("driver load /device/ram/a", ["driver load: /device/ram/a: not a file on ThinServer\n"]),
    ("driver unload thinsrv", ["driver unload: thinsrv: built into the kernel\n"]),
    ("driver unload serial", ["driver unload: serial: built into the kernel\n"]),
    ("driver", ["usage: driver load <file>, or driver unload <name>\n"]),
    ("cat /device/ram/a", ["two\n"]),
    # Its library goes with it (the total starts again), and a driver built
    # before unload was added to the table can be unloaded
    ("driver load test/drvTally.mod", [TALLY + "\n"]),
    (f"{MOD} 1", ["tally: 101\n"]),
    ("driver unload tally", ["driver tally: unloaded\n"]),
    (f"{MOD} 1", ["tally: 1\n"]),
    ("driver load test/older.mod", [TALLY + "\n"]),
    ("driver unload tally", ["driver tally: unloaded\n"]),
    ("cat /device/ram/a", ["two\n"]),
    # The first driver goes while the second stays
    ("driver load test/drvTally.mod", [TALLY + "\n"]),
    ("driver unload ram", ["driver ram: unloaded\n"]),
    ("ls /device", ["serial", "thinsrv", "tally"]),
    # Each load takes 256 KiB, and each unload gives it back: more in all
    # than core 0 has (a script, so that it doesn't take a line each)
    ("test/again.do", ["again: 40 times\n"]),
    ("driver load os/ram.mod", [RAM + "\n"]),
    ("write /device/ram/a three", []),
    ("cat /device/ram/a", ["three\n"]),
]
AGAIN = """set n = 0
while $n < 40
driver load os/ram.mod
write /device/ram/full full
driver load os/ram.mod
driver unload ram
set n = $n + 1
loop
echo again: $n times
"""


def main(argv):
    if len(argv) < 4:
        print(__doc__)
        return 2
    psim, cluster, tree, work = argv[:4]
    thinsrv = argv[4] if len(argv) > 4 else ""
    if not thinsrv:
        print("Skipped: driver load and driver unload (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "test" / "again.do").write_text(AGAIN)
    older = bytearray((root / "test" / "drvTally.mod").read_bytes())
    count = pm_image.field(older, "Exports") + pm_image.C["PmExportsCountOffset"]
    older[count] = pm_image.C["PmDrvUnload"]
    head, whole = pm_image.checksums(older)
    for name, value in (("PmImageHeaderChecksumOffset", head), ("PmImageFileChecksumOffset", whole)):
        older[pm_image.C[name]:pm_image.C[name] + 4] = value.to_bytes(4, "little")
    (root / "test" / "older.mod").write_bytes(older)
    (root / "os" / "boot.cfg").write_text(
        'shell = "os/shell.mod"\nshell_restarts = 2\ndrivers = [\n    "os/ram.mod",\n]\n')
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        return 0 if boot(psim, cluster, port, COMMANDS, [RAM]) else 1
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
