#!/usr/bin/env python3
"""ParticleMan in psim, booting to the shell (make particleman-sim; phase 7,
step 4).

  sim.py PSIM CLUSTER_JSON TREE_DIR WORK_DIR THINSRV [STUBOS_COMMAND ...]

thinsrv serves a copy of TREE_DIR (the boot tree: PARTICLE.OS, os/boot.cfg,
os/boot.do, os/shell.mod, and programs in prog/) from WORK_DIR/root. psim
runs CLUSTER_JSON; this script types set ip, set port, set run= (empty: no
program, the shell), any STUBOS_COMMANDs (set console=thinsrv, say) and
boot thinsrv at StubOS's prompt, then passes your keys to the console: the
kernel boots, the shell runs boot.do, and its prompt is yours. Keys go as
they are pressed, Ctrl-C and Ctrl-\\ included (they stop the foreground
program, PM-640). Ctrl-] stops psim, then thinsrv.

Standard library only (termios, so a Unix terminal).
"""

import os
import select
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "kernel"))
from files_test import free_port, wait_for_server, write_config  # noqa: E402

CTRL_RIGHT_BRACKET = 0x1D


def pass_keys(psim):
    """The terminal's keys to psim, as they are pressed, until Ctrl-] or psim
    ends. Without a terminal, standard input as it comes."""
    fd = sys.stdin.fileno()
    saved = None
    if os.isatty(fd):
        import termios
        saved = termios.tcgetattr(fd)
        keys = termios.tcgetattr(fd)
        # No line editing, no echo, no signals: the kernel and the shell do
        # those. Output keeps its newline handling.
        keys[3] &= ~(termios.ICANON | termios.ECHO | termios.ISIG | termios.IEXTEN)
        keys[6][termios.VMIN] = 1
        keys[6][termios.VTIME] = 0
        termios.tcsetattr(fd, termios.TCSANOW, keys)
    try:
        while psim.poll() is None:
            ready, _, _ = select.select([fd], [], [], 0.2)
            if not ready:
                continue
            data = os.read(fd, 64)
            if not data:
                break
            if saved is not None and CTRL_RIGHT_BRACKET in data:
                data = data[:data.index(CTRL_RIGHT_BRACKET)]
                if data:
                    psim.stdin.write(data)
                    psim.stdin.flush()
                break
            psim.stdin.write(data)
            psim.stdin.flush()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
    finally:
        if saved is not None:
            import termios
            termios.tcsetattr(fd, termios.TCSANOW, saved)


def main(argv):
    if len(argv) < 5:
        print(__doc__)
        return 2
    psim, cluster, tree, work, thinsrv = argv[:5]
    stubos = argv[5:]
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"No thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = work / "root"
    if root.exists():
        shutil.rmtree(root)
    shutil.copytree(tree, root)
    port = free_port()
    toml = write_config(work, root, port, minimized=False)     # Its windows are yours
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("thinsrv did not answer a SERVER_HELLO")
            return 1
        print("psim boots to the shell. Ctrl-C and Ctrl-\\ stop the foreground program;")
        print("Ctrl-] stops psim, then thinsrv.")
        # PM_PSIM_ARGS: more of psim's options (--profile worker2:FILE, say)
        psim_proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                                      "--max-cycles", "1000000000000"]
                                     + os.environ.get("PM_PSIM_ARGS", "").split(),
                                     stdin=subprocess.PIPE)
        commands = [f"set ip=127.0.0.1", f"set port={port}", "set run="] + stubos + ["boot thinsrv"]
        psim_proc.stdin.write(("\n".join(commands) + "\n").encode())
        psim_proc.stdin.flush()
        pass_keys(psim_proc)
        if psim_proc.poll() is None:
            psim_proc.terminate()
            try:
                psim_proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                psim_proc.kill()
        print()
        return 0
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
