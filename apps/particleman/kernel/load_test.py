#!/usr/bin/env python3
"""Loading programs from ThinServer, and the throughput test (make
test-particleman-load; kernel.md 6.6, the targets in contracts.md).

  load_test.py PSIM CLUSTER_JSON PARTICLE_OS BIG_PRG SMALL_PRG WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves WORK_DIR/root: PARTICLE_OS as PARTICLE.OS, and BIG_PRG and
SMALL_PRG as prog/prog_big.prg and prog/prog_small.prg (prog_load with 32 KiB
of pad, and with one word). psim runs twice, StubOS booting the kernel with
run=prog_big big, then run=prog_small small. Each run must load the program,
which prints its arguments and its pad's sum (it must be right), and exit.

psim's --core-stats gives each core's busy cycles (cycles that ran an
instruction, not stalls) when core 0 reaches the kernel's entry and when
worker 2 reaches the program's entry. The difference between the two runs
is what loading the 32 KiB of pad cost, which must meet contracts.md:
  * the worker (the stub): at most 3 cycles a word;
  * core 0: at most 4 cycles a word;
  * both together: at most 50,000 cycles for 32 KiB.

Standard library only. Exit status 0 when both runs passed and the targets
were met.
"""

import re
import shutil
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from files_test import free_port, wait_for_server, write_config  # noqa: E402
from load_pad import pad_word  # noqa: E402

TIMEOUT = 120.0
FAILURES = ("HALT at PC", "Out-of-Bounds", "Deadlock", "Cycle limit", "\nload: ")
PAD_WORDS = 8192
STUB_MOST = 3
CORE0_MOST = 4
LOAD_MOST = 50000
STATS = re.compile(r"\[SIM\] stats at (\w+) 0x([0-9A-F]+): (.*)")
CORE = re.compile(r"(\w+) cycles=(\d+) busy=(\d+)")


def entry_of(image):
    """Where an image's entry is: its LoadAddress plus its Entry."""
    data = Path(image).read_bytes()
    base, entry = struct.unpack_from("<II", data, 32)
    return base + entry


def run_one(psim, cluster, port, name, args, kernel_entry, prog_entry):
    commands = (f"set ip=127.0.0.1\nset port={port}\n"
                f"set run={name} {args}\nboot thinsrv\n")
    proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                             "--max-cycles", "40000000000",
                             "--core-stats", f"core0:0x{kernel_entry:X}",
                             "--core-stats", f"worker2:0x{prog_entry:X}"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    lines = []
    reader = threading.Thread(target=lambda: lines.extend(proc.stdout), daemon=True)
    reader.start()
    proc.stdin.write(commands)
    proc.stdin.close()
    deadline = time.time() + TIMEOUT
    done = "every program has ended"
    while time.time() < deadline:
        text = "".join(lines)
        if done in text or any(f in text for f in FAILURES) or proc.poll() is not None:
            break
        time.sleep(0.05)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    reader.join(timeout=5)
    return "".join(lines)


def busy_at(text, where):
    """Each core's busy cycles at the stats line for core `where`."""
    for m in STATS.finditer(text):
        if m.group(1) == where:
            return {c.group(1): int(c.group(3)) for c in CORE.finditer(m.group(3))}
    return None


def check_run(text, name, args, size, words):
    total = sum(pad_word(i) for i in range(words)) & 0xFFFFFFFF
    want = ["ParticleMan kernel", "thinsrv: session open",
            f"worker 2: started, {size} bytes",
            f"prog_load: args {name} {args}",
            f"prog_load: {words} words, sum 0x{total:08X}",
            "worker 2: exit 0x000010AD", "every program has ended"]
    pos = 0
    for w in want:
        at = text.find(w, pos)
        if at < 0:
            print(f"[FAIL] {name}: expected, in order: {w!r}")
            print(text[-6000:])
            return False
        pos = at + len(w)
    start = text.find(want[0])
    print(text[start:pos])
    return True


def main(argv):
    psim, cluster, os_image, big, small, work = argv[:6]
    thinsrv = argv[6] if len(argv) > 6 else ""
    if not thinsrv:
        print("Skipped: loading from thinsrv (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = work / "root"
    (root / "prog").mkdir(parents=True, exist_ok=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "prog_big.prg").write_bytes(Path(big).read_bytes())
    (root / "prog" / "prog_small.prg").write_bytes(Path(small).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    print(f"thinsrv: {thinsrv} --config {toml} (127.0.0.1:{port}), files in {root}")
    server = subprocess.Popen([thinsrv, "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        kernel_entry = entry_of(os_image)
        results = {}
        for name, args, image, words in (("prog_big", "big", big, PAD_WORDS),
                                         ("prog_small", "small", small, 1)):
            text = run_one(psim, cluster, port, name, args, kernel_entry, entry_of(image))
            if not check_run(text, name, args, Path(image).stat().st_size, words):
                return 1
            start = busy_at(text, "core0")
            end = busy_at(text, "worker2")
            if start is None or end is None:
                print(f"[FAIL] {name}: no stats from psim's --core-stats")
                print(text[-3000:])
                return 1
            results[name] = (end["core0"] - start["core0"], end["worker2"])
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()

    (big0, bigw), (small0, smallw) = results["prog_big"], results["prog_small"]
    core0 = big0 - small0
    stub = bigw - smallw
    words = PAD_WORDS - 1
    print("Busy cycles, from the kernel's entry (core 0) or from the start (the")
    print("worker) to the program's entry:")
    print(f"  {'':10} {'prog_big':>10} {'prog_small':>10} {'the pad':>10} {'a word':>8} {'target':>8}")
    print(f"  {'core 0':10} {big0:10} {small0:10} {core0:10} {core0 / words:8.2f} {CORE0_MOST:8}")
    print(f"  {'worker 2':10} {bigw:10} {smallw:10} {stub:10} {stub / words:8.2f} {STUB_MOST:8}")
    print(f"  {'both':10} {'':10} {'':10} {core0 + stub:10} {'':8} {LOAD_MOST:8}")
    ok = True
    if stub > STUB_MOST * words:
        print(f"[FAIL] the stub: {stub / words:.2f} cycles a word, the target is at most {STUB_MOST}")
        ok = False
    if core0 > CORE0_MOST * words:
        print(f"[FAIL] core 0: {core0 / words:.2f} cycles a word, the target is at most {CORE0_MOST}")
        ok = False
    if core0 + stub > LOAD_MOST:
        print(f"[FAIL] loading 32 KiB: {core0 + stub} cycles, the target is at most {LOAD_MOST}")
        ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
