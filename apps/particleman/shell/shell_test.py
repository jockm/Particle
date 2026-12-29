#!/usr/bin/env python3
"""The shell (phase 7, step 3): make test-particleman-shell.

  shell_test.py PSIM CLUSTER_JSON PARTICLE_OS SHELL_MOD BOOT_CFG BOOT_DO PROG_CHILD MOD_CHILD WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder: PARTICLE.OS (a kernel without compiled-in
programs), os/boot.cfg and os/shell.mod, prog/prog_child.prg and
prog/mod/mod_child.mod, and os/boot.do. psim boots the kernel with run
empty, so it reads boot.cfg and starts the shell, which runs boot.do (a line
of it fails, and the next ones run); the test types commands at its prompt:
the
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
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import CTRL_C, ENDED, check, run_steps  # noqa: E402

PROMPT = "> "
# The first prompt is the shell's, after boot.do's last line (StubOS's
# prompts end in "> " too)
STEPS = [
    ("exit 0x00000004\n" + PROMPT, "echo hi there\n"),
    (PROMPT, "ecxx\x7f\x7fho edited\n"),
    (PROMPT, "abc" + CTRL_C),
    (PROMPT, "env greeting\n"),
    (PROMPT, "env fromdo\n"),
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
    # The file commands (phase 8, step 2)
    (PROMPT, "pwd\n"),
    (PROMPT, "ls\n"),
    (PROMPT, "cd ..\n"),
    (PROMPT, "ls\n"),
    (PROMPT, "cd boot\n"),
    (PROMPT, "stat /boot\n"),
    (PROMPT, "mkdir work\n"),
    (PROMPT, "cd work\n"),
    (PROMPT, "pwd\n"),
    (PROMPT, "write a.txt hello there\n"),
    (PROMPT, "append a.txt more\n"),
    (PROMPT, "cat a.txt\n"),
    (PROMPT, "cp a.txt b.txt\n"),
    (PROMPT, "mv b.txt c.txt\n"),
    (PROMPT, "ls\n"),
    (PROMPT, "stat c.txt\n"),
    (PROMPT, "mkdir sub\n"),
    (PROMPT, "cp a.txt sub\n"),
    (PROMPT, "ls sub\n"),
    (PROMPT, "rm sub\n"),
    (PROMPT, "rmdir sub\n"),
    (PROMPT, "rm sub/a.txt\n"),
    (PROMPT, "rmdir sub\n"),
    (PROMPT, "rm nosuch\n"),
    (PROMPT, "prog_child from work\n"),
    (PROMPT, "cd ..\n"),
    (PROMPT, "rmdir work\n"),
    (PROMPT, "cat work/../work/c.txt\n"),
    (PROMPT, "rm work/a.txt\n"),
    (PROMPT, "rm work/c.txt\n"),
    (PROMPT, "rmdir work\n"),
    (PROMPT, "ls /device\n"),
    (PROMPT, "cat /device/thinsrv/clock\n"),
    (PROMPT, "cd prog/prog_child.prg\n"),
    (PROMPT, "cd /device/thinsrv\n"),
    (PROMPT, "pwd\n"),
    (PROMPT, "cd\n"),
    (PROMPT, "pwd\n"),
    (PROMPT, "console\n"),
    (PROMPT, "console serial\n"),
    (PROMPT, "console nosuch\n"),
    # The RAM disk, a driver loaded from boot.cfg (phase 8, step 3)
    (PROMPT, "cd /device/ram\n"),
    (PROMPT, "pwd\n"),
    (PROMPT, "ls\n"),
    (PROMPT, "write a.txt hello ram\n"),
    (PROMPT, "append a.txt again\n"),
    (PROMPT, "cat a.txt\n"),
    (PROMPT, "stat a.txt\n"),
    (PROMPT, "mkdir d\n"),
    (PROMPT, "mkdir d\n"),
    (PROMPT, "cp a.txt d\n"),
    (PROMPT, "prog_cat a.txt b.txt\n"),
    (PROMPT, "cat b.txt\n"),
    (PROMPT, "mv b.txt d/c.txt\n"),
    (PROMPT, "ls\n"),
    (PROMPT, "ls d\n"),
    (PROMPT, "rmdir d\n"),
    (PROMPT, "mv a.txt /boot/x.txt\n"),
    (PROMPT, "cat /boot/x.txt\n"),
    (PROMPT, "cp /boot/x.txt back.txt\n"),
    (PROMPT, "rm /boot/x.txt\n"),
    (PROMPT, "cat back.txt\n"),
    (PROMPT, "rm d/a.txt\n"),
    (PROMPT, "rm d/c.txt\n"),
    (PROMPT, "rm back.txt\n"),
    (PROMPT, "cd /boot\n"),
    (PROMPT, "rmdir /device/ram/d\n"),
    (PROMPT, "ls /device/ram\n"),
    # The standard programs (programs.md)
    (PROMPT, "hello one two\n"),
    (PROMPT, "prog/mod/greet.mod Ada\n"),
    # Libraries in a worker (phase 9, step 1): from /boot/lib, from the
    # program's own folder first, and not found
    (PROMPT, "sum 1 2 3 40\n"),
    (PROMPT, "mv /boot/lib/numbers.mod /boot/lib/away.mod\n"),
    (PROMPT, "sum 5\n"),
    (PROMPT, "cp /boot/lib/away.mod /boot/prog/numbers.mod\n"),
    (PROMPT, "sum 7 8\n"),
    (PROMPT, "rm /boot/prog/numbers.mod\n"),
    (PROMPT, "mv /boot/lib/away.mod /boot/lib/numbers.mod\n"),
    # spawn (phase 9, step 5): farm starts its squarer on a worker of its own
    (PROMPT, "farm\n"),
    (PROMPT, "prog/prog_spawn.prg\n"),
    (PROMPT, "kill 16\n"),
    ("shell: starting it again", ""),
    (PROMPT, "kill 16\n"),
]
WANT = [
    "boot.cfg: line 11: bogus: not a key the kernel knows, ignored",
    "boot.cfg: drivers: os/other.mod: not found, skipped",
    "driver ram: /device/ram, A RAM disk in core 0, 256 KiB, empty at boot",
    "boot.cfg: drivers: os/shell.mod: not a driver, skipped",
    "boot.cfg: drivers: os/ram.mod: /device/ram is taken, skipped",
    "task 16: started",
    "ParticleMan shell: type help for the commands",
    "boot.do ran",
    "run: prog/nosuch_in_do.prg: not found",
    "boot.do: line 4: nosuch_in_do: not found",
    "prog_child: 4 arguments",
    "worker 2: exit 0x00000004",
    "> echo hi there\nhi there\n",
    "ho edited\nedited\n",
    "> abc^C\n",
    "greeting=hello from boot.cfg\n",
    "fromdo=yes\n",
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
    "> pwd\n/boot\n",
    "  PARTICLE.OS\n    <dir>  lib/\n    <dir>  os/\n",
    "> ls\n    <dir>  boot/\n    <dir>  device/\n",
    "/boot: directory",
    "> pwd\n/boot/work\n",
    "> cat a.txt\nhello there\nmore\n",
    "> ls\n       17  a.txt\n       17  c.txt\n",
    "c.txt: file, 17 bytes, read-write",
    "> ls sub\n       17  a.txt\n",
    "rm: sub: a directory (rmdir removes one)",
    "rmdir: sub: not empty",
    "rm: nosuch: not found",
    "prog_child: 3 arguments",
    "rmdir: work: not empty",
    "> cat work/../work/c.txt\nhello there\nmore\n",
    "    <dev>  serial\n    <dir>  thinsrv/\n    <dir>  ram/\n",
    "cd: prog/prog_child.prg: not a directory",
    "> pwd\n/device/thinsrv\n",
    "> pwd\n/boot\n",
    "> console\nconsole: /device/serial\n",
    "> console serial\nconsole: /device/serial\n",
    "console: /device/nosuch: not found",
    "> pwd\n/device/ram\n> ls\n> write",
    "> cat a.txt\nhello ram\nagain\n",
    "a.txt: file, 16 bytes, read-write",
    "mkdir: d: already there",
    "worker 2: exit 0x00000010",
    "> cat b.txt\nhello ram\nagain\n",
    "> ls\n       16  a.txt\n    <dir>  d/\n> ls d\n       16  a.txt\n       16  c.txt\n",
    "rmdir: d: not empty",
    "> cat /boot/x.txt\nhello ram\nagain\n",
    "> cat back.txt\nhello ram\nagain\n",
    "> ls /device/ram\n> hello",
    "hello from a worker\none\ntwo\nworker 2: exit 0x00000002",
    "greetings, Ada\ntask 17: exit 0x00000000",
    "sum: 46 (6 calls to numbers)\nworker 2: exit 0x0000002E",
    "run: library numbers: not found (in the program's folder, or /boot/lib)\nsum: ",
    "sum: 15 (4 calls to numbers)\nworker 2: exit 0x0000000F",
    "> farm\nworker 2: started",
    "worker 3: started",
    "  1\n  4\n  9\n  16\n  25\n  36\n  49\n  64\n  81\n  100\n",
    "worker 3: exit 0x00000000",
    "farm: 385\nworker 2: exit 0x00000000",
    "> prog/prog_spawn.prg\nworker 2: started",
    "worker 3: started",
    "a talker: here\nworker 4: started",
    "a talker: here\nprog_spawn: no worker free after 2 talkers\n",
    "worker 3: its parent ended\nworker 3: reset (kill --force)\n"
    "worker 4: its parent ended\nworker 4: reset (kill --force)\nworker 2: exit 0x00000002",
    "task 16: stopped, exit 0x0000FF03",
    "shell: starting it again",
    "task 16: started",
    "ParticleMan shell: type help for the commands",
    "task 16: stopped, exit 0x0000FF03",
    "shell: it has ended 2 times in a row, back to StubOS",
    ENDED,
]
# boot.do runs once a boot, not when the shell is started again (PM-653)
ONCE = "boot.do ran"


def main(argv):
    psim, cluster, os_image, shell_mod, boot_cfg, boot_do, prog_child, mod_child, work = argv[:9]
    thinsrv = argv[9] if len(argv) > 9 else ""
    ram_mod, prog_cat, hello, greet, sum_prg, numbers, farm, farm_squarer, spawn, talker = argv[10:20]
    if not thinsrv:
        print("Skipped: the shell (give THINSRV=<path to thinsrv> to run it)")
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
    (root / "os").mkdir(parents=True)
    (root / "prog" / "mod").mkdir(parents=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "os" / "shell.mod").write_bytes(Path(shell_mod).read_bytes())
    (root / "os" / "boot.cfg").write_bytes(Path(boot_cfg).read_bytes())
    (root / "os" / "boot.do").write_bytes(Path(boot_do).read_bytes())
    (root / "prog" / "prog_child.prg").write_bytes(Path(prog_child).read_bytes())
    (root / "prog" / "mod" / "mod_child.mod").write_bytes(Path(mod_child).read_bytes())
    (root / "os" / "ram.mod").write_bytes(Path(ram_mod).read_bytes())
    (root / "prog" / "prog_cat.prg").write_bytes(Path(prog_cat).read_bytes())
    (root / "prog" / "hello.prg").write_bytes(Path(hello).read_bytes())
    (root / "prog" / "mod" / "greet.mod").write_bytes(Path(greet).read_bytes())
    (root / "prog" / "sum.prg").write_bytes(Path(sum_prg).read_bytes())
    (root / "prog" / "farm.prg").write_bytes(Path(farm).read_bytes())
    (root / "prog" / "farm.squarer.prg").write_bytes(Path(farm_squarer).read_bytes())
    (root / "prog" / "prog_spawn.prg").write_bytes(Path(spawn).read_bytes())
    (root / "prog" / "prog_spawn.talker.prg").write_bytes(Path(talker).read_bytes())
    (root / "lib").mkdir()
    (root / "lib" / "numbers.mod").write_bytes(Path(numbers).read_bytes())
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
        if text.count(ONCE) != 1:
            print(f"[FAIL] shell: {ONCE!r} came {text.count(ONCE)} times, not once")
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
