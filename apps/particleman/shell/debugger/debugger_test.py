#!/usr/bin/env python3
"""ParticleMan's debugger, debug (AT 6b.4): make test-particleman-debugger.

  debugger_test.py PSIM CLUSTER_JSON BOOT_TREE PROGRAMS WORK_DIR THINSRV [--update]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a copy of BOOT_TREE with the .prg files of PROGRAMS in prog/ and
their source in source/, and psim boots to the shell, through window_test.py's
relay, which sees the windows. Three parts:

* Sessions. Each NAME.txt beside this script is one: lines that start with
  "(debug) " are what debug is given (debug NAME < file), and what follows each
  is what it must answer. --update writes the answers it gives now; read what
  changed. Addresses are shown as dots.
* The console shared with the program (debug --console): keys, Ctrl-C while it
  runs and while it reads, a check that fails.
* A window of the program's own: what it prints and reads is there, and debug
  stays on the console. Skipped when the server has no terminal
  (THINS_CAP_CONSOLE).

Run it in the project's folder. Standard library only. Exit status 0 when all
is right.
"""

import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE.parent.parent / "kernel"))
from files_test import FAILURES, free_port, served_folder, wait_for_server, write_config  # noqa: E402
from window_test import TS_CAP_CONSOLE, Relay, server_caps  # noqa: E402

TIMEOUT = 120.0                 # For each thing it waits for
DEBUG = "(debug) "
SHELL = "\n> "
CTRL_C = "\x03"
STOPS = "It stops at its next line. Ctrl-C again: end it.\n"


class Failed(Exception):
    pass


class Console:
    """psim's console: waits for what it shows, and types."""

    def __init__(self, psim, cluster, port):
        self.proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                                      "--max-cycles", "80000000000"],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT)
        self.chunks = []
        self.seen = 0
        threading.Thread(target=self._read, daemon=True).start()
        self.type(f"set ip=127.0.0.1\nset port={port}\nset run=\nboot thinsrv\n")

    def _read(self):
        while True:
            chunk = os.read(self.proc.stdout.fileno(), 4096)
            if not chunk:
                break
            self.chunks.append(chunk.decode("utf-8", "replace"))

    def text(self):
        return "".join(self.chunks).replace("\r", "")

    def type(self, keys):
        self.proc.stdin.write(keys.encode("utf-8"))
        self.proc.stdin.flush()

    def wait(self, shown):
        """What came before `shown`, once it is there"""
        deadline = time.time() + TIMEOUT
        while True:
            text = self.text()
            at = text.find(shown, self.seen)
            if at >= 0:
                before = text[self.seen:at]
                self.seen = at + len(shown)
                return before
            if (any(f in text for f in FAILURES) or self.proc.poll() is not None
                    or time.time() > deadline):
                raise Failed(f"the console should show {shown!r}, after\n{text[max(0, self.seen - 1500):]}")
            time.sleep(0.03)

    def ask(self, typed, want, prompt=DEBUG):
        """Types a line at debug's prompt, and checks what it says"""
        self.type(typed + "\n")
        got = self.wait("\n" + prompt)
        got = re.sub(r"0x[0-9A-F]{8}", "0x........", got).strip("\n")
        want = "\n".join([typed] + want)
        if got != want:
            raise Failed(f"debug should say\n{want}\n--- and it said\n{got}")

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait()


def sessions():
    return sorted(p for p in HERE.glob("*.txt") if not p.name.startswith("._"))


def commands(session):
    return [x[len(DEBUG):] for x in session.read_text().split("\n") if x.startswith(DEBUG)]


def run_session(con, session, update):
    typed = commands(session)
    con.type(f"debug {session.stem} < work/{session.stem}.session\n")
    con.wait(DEBUG)
    text = session.read_text().split("\n")[0] + "\n"
    for t in typed[:-1]:                                    # The last one is q
        said = con.wait("\n" + DEBUG)
        if not said.startswith(t):
            raise Failed(f"{session.name}: debug should read {t!r}, not {said!r}")
        text += DEBUG + said + "\n"
    con.wait(SHELL)
    text += DEBUG + typed[-1] + "\n"
    text = re.sub(r"0x[0-9A-F]{8}", "0x........", text)
    if update:
        session.write_text(text)
        print(f"wrote {session.name}")
        return
    want = session.read_text()
    if text != want:
        got, need = text.split("\n"), want.split("\n")
        at = next((i for i, (a, b) in enumerate(zip(got, need)) if a != b), min(len(got), len(need)))
        raise Failed(f"{session.name}, line {at + 1}: expected\n" + "\n".join(need[max(0, at - 3):at + 4])
                     + "\n--- and debug said\n" + "\n".join(got[max(0, at - 3):at + 4]))
    print(f"{session.stem}: {len(typed)} commands show what they must")


def line_of(source, text):
    lines = Path(source).read_text().split("\n")
    n = next(i for i, x in enumerate(lines) if text in x) + 1
    return n, f"{n:5d}  {lines[n - 1]}"


def shared_console(con):
    path = "apps/particleman/shell/debugger/ask.act"
    asks, _ = line_of(path, "(line);")
    fails, failing = line_of(path, "return list[i];")
    calls, _ = line_of(path, "at(got + 2)")
    # Ctrl-C while it reads: it stops once it has its line
    con.type('debug --console ask "a b" c\n')
    con.wait(DEBUG)
    con.ask(f"break {asks}", [f"Breakpoint 1 at {path}:{asks}"])
    con.type("prinx\x08t 1\x08\x08 words[1]\n")             # Backspaces
    con.wait("\n" + DEBUG)
    con.ask("c", ["a b|", "c|", "name? Breakpoint 1", f"main at {path}:{asks}", line_of(path, "(line);")[1]])
    con.ask("delete 1", [])
    # Ctrl-C at the prompt drops the line, and what Enter would do again
    con.type("list 1\n")
    con.wait("\n" + DEBUG)
    con.type("abc" + CTRL_C)
    con.wait("abc^C\n" + DEBUG)
    con.ask("", [])
    con.type("c\n")
    con.wait("c\n")
    time.sleep(0.5)
    con.type(CTRL_C)
    con.wait(STOPS)
    con.type("xyz\n")
    con.wait("particleman.read at ")
    con.wait("\n" + DEBUG)
    con.ask("out", [f"main at {path}:{asks}", line_of(path, "(line);")[1]])
    # A check that fails
    con.ask("c", ["A check has failed (trap 15)", f"at at {path}:{fails}", failing])
    con.ask("print i", ["u32 i = 6"])
    con.ask("calls", [f"  0  at at {path}:{fails}", f"  1  main at {path}:{calls}"])
    con.ask("step", ["The program can't go on after a fault. Look at it, then quit."])
    con.type("q\n")
    con.wait(SHELL)
    # Ctrl-C while it computes: it stops at its next line, and goes on; twice
    # ends a program that waits
    con.type("debug --console prog_debugged loop\n")
    con.wait(DEBUG)
    con.type("c\n")
    time.sleep(1)
    con.type(CTRL_C)
    con.wait(STOPS)
    con.wait("main at apps/particleman/kernel/prog_debugged.act:")
    con.wait("\n" + DEBUG)
    con.type("q\n")
    con.wait(SHELL)
    con.type("debug --console ask\n")
    con.wait(DEBUG)
    con.type("c\n")
    con.wait("name? ")
    con.type(CTRL_C)
    con.wait(STOPS)
    con.type(CTRL_C)
    con.wait("The program is stopped for good.\nThe program has ended, with 65283 (0x0000FF03).\n" + DEBUG)
    con.type("\x04")                                        # Ctrl-D: quit
    con.wait(SHELL)
    print("the shared console: keys, Ctrl-C and a failed check are right")


def own_window(con, relay):
    def shows(text):
        deadline = time.time() + 60
        while text.encode() not in relay.text.get(4, b""):
            if time.time() > deadline:
                raise Failed(f"worker 3's window should show {text!r}, and has {relay.text}")
            time.sleep(0.05)

    con.type("debug ask one\n")
    con.wait(DEBUG)
    con.type("c\n")
    shows("one|\r\nname? ")
    # Ctrl-C there goes to debug too
    relay.type(4, CTRL_C.encode())
    con.wait(STOPS)
    relay.type(4, b"hi\r")
    con.wait("particleman.read at ")
    con.wait("\n" + DEBUG)
    con.type("c\n")
    con.wait("The program has ended, with 8.\n" + DEBUG)
    con.type("q\n")
    con.wait(SHELL)
    if "one|" in con.text():
        raise Failed("the console should not show what the program printed in its window")
    print("a window of the program's own: right")


def main(argv):
    update = "--update" in argv
    argv = [a for a in argv if a != "--update"]
    psim, cluster, tree, programs, work = argv[:5]
    thinsrv = argv[5] if len(argv) > 5 else ""
    if not thinsrv:
        print("[SKIP] ParticleMan's debugger: give THINSRV=<path to thinsrv> to run it")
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
    for p in Path(programs).glob("*.prg"):
        if not p.name.startswith("._"):
            shutil.copy(p, root / "prog")
    shutil.copytree(Path(programs) / "source", root / "source", dirs_exist_ok=True,
                    ignore=shutil.ignore_patterns("._*"))
    (root / "work").mkdir(exist_ok=True)
    for s in sessions():
        (root / "work" / f"{s.stem}.session").write_text("\n".join(commands(s)) + "\n")
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work)
    relay = con = None
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        relay = Relay(port)
        con = Console(psim, cluster, relay.port)
        con.wait("ParticleMan is up")
        con.wait(SHELL)
        for s in sessions():
            run_session(con, s, update)
        if not update:
            if (server_caps(port) & TS_CAP_CONSOLE) != 0:
                own_window(con, relay)
            else:
                print("(this thinsrv has no terminal: no windows)")
            shared_console(con)
    except Failed as e:
        print(f"[FAIL] {e}")
        return 1
    finally:
        if con:
            con.close()
        if relay:
            relay.stop = True
        server.terminate()
        server.wait()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
