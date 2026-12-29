#!/usr/bin/env python3
"""kill, kill --force, the console keys and fault reports (phase 6, step 4;
PM-640 to PM-643): make test-particleman-kill.

  kill_test.py PSIM CLUSTER_JSON PARTICLE_OS PROG_KILL PROG_KILL_SYMBOLS WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder, with PARTICLE_OS as PARTICLE.OS and PROG_KILL
as prog/prog_kill.prg, and psim boots the kernel once for each case of
prog_kill (run="prog_kill <case>"). Each case waits for a line, then types
on the console (piped input passes Ctrl-C and Ctrl-\\ through as bytes),
and its lines must come in order. The fault case's PC must be OddRead's
(PROG_KILL_SYMBOLS, from pbuild --symbols), and the report names it, from the
program's names section (phase 12, step 8; PM-744). It names none for a file
without sections, one whose names or section table are damaged or cut short,
or one that has changed since the program was loaded (the `late` cases).

Standard library only. Exit status 0 when every case passed.
"""

import re
import os
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "firmware/particleman/image"))
import pm_image  # noqa: E402
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402

TIMEOUT = 120.0
FAILURES = ("HALT at PC", "Out-of-Bounds", "Deadlock", "Cycle limit", "\nload: ", "no such case")
CTRL_C = "\x03"
CTRL_BACKSLASH = "\x1c"
ENDED = "ParticleMan kernel: every program has ended"

# Each case: (the lines to wait for, each with what to type then), then the
# lines that must come, in order
CASES = {
    "spin": ([("prog_kill: spinning", CTRL_C)],
             ["^C", "worker 2: stopped, exit 0x0000FF03", ENDED]),
    "read": ([("prog_kill: reading", CTRL_C)],
             ["^C", "worker 2: stopped, exit 0x0000FF03", ENDED]),
    "careful": ([("prog_kill: careful, reading", CTRL_C)],
                ["^C", "prog_kill: read interrupted", "prog_kill: stop asked, carrying on",
                 "prog_kill: stop asked again, saving and ending",
                 "worker 2: exit 0x00005AFE", ENDED]),
    "deaf": ([("prog_kill: deaf", CTRL_C), ("worker 2: still stopping", CTRL_C)],
             ["^C", "worker 2: still stopping", "^C", "worker 2: reset (kill --force)", ENDED]),
    "fault": ([],
              ["prog_kill: faulting", "worker 2: fault 14 (misaligned access) at 0x",
               " in OddRead+0x", ", ended, exit 0x0000FF0E", ENDED]),
    "trap": ([],
             ["prog_kill: trapping", "worker 2: trap 9 (not handled) at 0x",
              " in LastTrap+0x2, ended, exit 0x0000FF09", ENDED]),
    "raw": ([("prog_kill: raw", CTRL_C), ("prog_kill: byte 3", CTRL_BACKSLASH)],
            ["prog_kill: byte 3", "^\\", "worker 2: stopped, exit 0x0000FF03", ENDED]),
    "calls": ([],
              ["prog_kill: kill 9: error 34", "prog_kill: kill 4: error 39",
               "prog_kill: kill --force 2", "worker 2: reset (kill --force)", ENDED]),
}

# The same fault in a changed copy of prog_kill.prg: its report names no function
NO_NAME = re.compile(r"worker 2: fault 14 \(misaligned access\) at 0x[0-9A-F]{8}, ended, exit 0x0000FF0E")


def changed_copies(data):
    """prog_kill.prg's bytes, changed: what was done to them, and the result."""
    C = pm_image.C
    size = pm_image.field(data, "Size")
    names = next(at for kind, at, _, _ in pm_image.sections_of(data) if kind == C["PmSectionKindNames"])

    def with_byte(at):
        out = bytearray(data)
        out[at] ^= 0x41
        return bytes(out)

    plain = bytearray(data[:size])
    plain[C["PmImageFlagsOffset"]] = 0
    head, whole = pm_image.checksums(plain)
    plain[C["PmImageHeaderChecksumOffset"]:C["PmImageHeaderChecksumOffset"] + 4] = head.to_bytes(4, "little")
    plain[C["PmImageFileChecksumOffset"]:C["PmImageFileChecksumOffset"] + 4] = whole.to_bytes(4, "little")
    return {"no sections": bytes(plain), "a damaged name": with_byte(len(data) - 8),
            "a damaged entry": with_byte(names + 4), "a damaged table": with_byte(size + 20),
            "a damaged count": with_byte(size + 3), "cut in the names": data[:names + 40],
            "cut after the image": data[:size]}


def run_case(psim, cluster, port, case):
    steps, want = CASES[case]
    return run_steps(psim, cluster, port, f"prog_kill {case}", steps), want


def check_no_name(what, text):
    m = NO_NAME.search(text)
    if not m or ENDED not in text:
        print(f"[FAIL] {what}: expected the fault's report with no function")
        print(text[-3000:])
        return False
    print(f"--- {what}: {m.group(0)}")
    return True


def run_steps(psim, cluster, port, command, steps, before_typing=None):
    """Boots the kernel with run=COMMAND; each step waits for its line, then
    types its text (after calling before_typing, if given). The console's text, once the kernel has ended (or at a
    failure, or the timeout)."""
    proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                             "--max-cycles", "40000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    lines = []

    def read():
        # As it comes, not a line at a time: a prompt has no newline yet
        while True:
            chunk = os.read(proc.stdout.fileno(), 4096)
            if not chunk:
                break
            lines.append(chunk.decode("utf-8", "replace"))

    reader = threading.Thread(target=read, daemon=True)
    reader.start()

    def type_text(text):
        proc.stdin.write(text.encode("utf-8"))
        proc.stdin.flush()

    type_text(f"set ip=127.0.0.1\nset port={port}\nset run={command}\nboot thinsrv\n")
    deadline = time.time() + TIMEOUT
    step = 0
    seen = 0
    while time.time() < deadline:
        text = "".join(lines)
        if step < len(steps):
            at = text.find(steps[step][0], seen)
            if at >= 0:
                seen = at + len(steps[step][0])
                if before_typing:
                    before_typing()
                type_text(steps[step][1])
                step += 1
        if ENDED in text or any(f in text for f in FAILURES) or proc.poll() is not None:
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    return "".join(lines)


def check(case, text, want):
    pos = 0
    for w in want:
        at = text.find(w, pos)
        if at < 0:
            print(f"[FAIL] {case}: expected, in order: {w!r}")
            print(text[-4000:])
            return False
        pos = at + len(w)
    start = text.find("ParticleMan Kernel")
    print(f"--- {case}")
    print(text[start:pos].strip())
    return True


def main(argv):
    psim, cluster, os_image, prog, syms, work = argv[:6]
    thinsrv = argv[6] if len(argv) > 6 else ""
    if not thinsrv:
        print("Skipped: kill and fault reports (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    odd = None
    for line in Path(syms).read_text().splitlines():
        value, name = line.split(None, 1)
        if name.strip() == "_OddRead":
            odd = int(value, 16)
    work = Path(work)
    root = served_folder(work)
    (root / "prog").mkdir(parents=True, exist_ok=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "prog_kill.prg").write_bytes(Path(prog).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    ok = True
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        for case in CASES:
            text, want = run_case(psim, cluster, port, case)
            if not check(case, text, want):
                ok = False
                continue
            if case == "fault":
                m = re.search(r"fault 14 \(misaligned access\) at 0x([0-9A-F]{8})", text)
                pc = int(m.group(1), 16)
                if odd is None or not odd <= pc < odd + 8:
                    print(f"[FAIL] fault: the PC 0x{pc:08X} isn't OddRead's (0x{odd or 0:08X})")
                    ok = False
                else:
                    print(f"(the PC is in OddRead, at 0x{odd:08X})")
        # A changed file: the report without a function
        served = root / "prog" / "prog_kill.prg"
        good = served.read_bytes()
        copies = changed_copies(good)
        for what, data in copies.items():
            served.write_bytes(data)
            text = run_steps(psim, cluster, port, "prog_kill fault", [])
            ok = check_no_name(what, text) and ok
        served.write_bytes(good)
        other = bytearray(good)
        other[pm_image.C["PmImageFileChecksumOffset"]] ^= 0xFF
        text = run_steps(psim, cluster, port, "prog_kill late", [("prog_kill: waiting", "x\n")])
        if " in OddRead+0x" not in text:
            print(f"[FAIL] late: expected the function's name\n{text[-3000:]}")
            ok = False
        text = run_steps(psim, cluster, port, "prog_kill late", [("prog_kill: waiting", "x\n")],
                         lambda: served.write_bytes(bytes(other)))
        ok = check_no_name("another file since it was loaded", text) and ok
        served.write_bytes(good)
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
