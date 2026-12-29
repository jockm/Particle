#!/usr/bin/env python3
"""Loading programs from ThinServer, and the throughput test (make
test-particleman-load; kernel.md 6.6, the targets in contracts.md).

  load_test.py PSIM CLUSTER_JSON PARTICLE_OS BIG_PRG SMALL_PRG READ_PRG
               READ_SYMBOLS IO_SYMBOLS WORK_DIR [THINSRV]

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder: PARTICLE_OS as PARTICLE.OS, and BIG_PRG and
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

Then a third run, run=prog_read: READ_PRG reads big.bin (256 KiB, in the
root too) through the OS read call, 16 KiB a call, then reads it again and
hashes it (the hash must be right, and isn't 0). Its marks ReadStart and ReadEnd
(READ_SYMBOLS, from pbuild --symbols) are where --core-stats stops; between
them, each core may be busy at most half the cycles (contracts.md: the read
is limited by the host, not the cores). The I/O core's poll loop (_poll up
to _tickDue, from IO_SYMBOLS) is given to psim's --core-idle: polling is
waiting, not work.

Standard library only. Exit status 0 when every run passed and the targets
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
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from load_pad import pad_word  # noqa: E402

TIMEOUT = 120.0
FAILURES = ("HALT at PC", "Out-of-Bounds", "Deadlock", "Cycle limit", "\nload: ")
PAD_WORDS = 8192
STUB_MOST = 3
CORE0_MOST = 4
LOAD_MOST = 50000
READ_BYTES = 256 * 1024
READ_MOST = 0.5
STATS = re.compile(r"\[SIM\] stats at (\w+) 0x([0-9A-F]+): (.*)")
CORE = re.compile(r"(\w+) cycles=(\d+) busy=(\d+)")


def entry_of(image):
    """Where an image's entry is: its LoadAddress plus its Entry."""
    data = Path(image).read_bytes()
    base, entry = struct.unpack_from("<II", data, 32)
    return base + entry


def symbols(path):
    """A pasm --symbols file as {name: value}."""
    out = {}
    for line in Path(path).read_text().splitlines():
        value, name = line.split(None, 1)
        out[name.strip()] = int(value, 16)
    return out


def big_byte(i):
    return (i * 7 + (i >> 9)) & 0xFF


def big_file():
    return bytes(big_byte(i) for i in range(READ_BYTES))


def big_hash(data):
    """prog_read's: hash * 31 + each byte + its position."""
    h = 0
    for at, b in enumerate(data):
        h = (h * 31 + b + at) & 0xFFFFFFFF
    return h


def run_one(psim, cluster, port, name, args, stats, idle=()):
    commands = (f"set ip=127.0.0.1\nset port={port}\n"
                f"set run={name} {args}\nboot thinsrv\n")
    extra = []
    for core, addr in stats:
        extra += ["--core-stats", f"{core}:0x{addr:X}"]
    for core, start, end in idle:
        extra += ["--core-idle", f"{core}:0x{start:X}-0x{end:X}"]
    proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset",
                             "--max-cycles", "40000000000"] + extra,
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


def stats_at(text, where, nth=0):
    """Each core's (cycles, busy cycles) at the nth stats line for core
    `where`."""
    found = [m for m in STATS.finditer(text) if m.group(1) == where]
    if len(found) <= nth:
        return None
    return {c.group(1): (int(c.group(2)), int(c.group(3))) for c in CORE.finditer(found[nth].group(3))}


def busy_at(text, where):
    """Each core's busy cycles at the stats line for core `where`."""
    s = stats_at(text, where)
    return None if s is None else {k: v[1] for k, v in s.items()}


def check_run(text, name, args, size, words):
    total = sum(pad_word(i) for i in range(words)) & 0xFFFFFFFF
    return check_lines(text, name, [
        "ParticleMan Kernel", "thinsrv: session open",
        f"worker 2: started, {size} bytes",
        f"prog_load: args {name} {args}",
        f"prog_load: {words} words, sum 0x{total:08X}",
        "worker 2: exit 0x000010AD", "every program has ended"])


def check_lines(text, name, want):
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
    psim, cluster, os_image, big, small, read_prg, read_syms, io_syms, work = argv[:9]
    thinsrv = argv[9] if len(argv) > 9 else ""
    if not thinsrv:
        print("Skipped: loading from thinsrv (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    thinsrv = str(Path(found).resolve())
    work = Path(work)
    root = served_folder(work)
    (root / "prog").mkdir(parents=True, exist_ok=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "prog_big.prg").write_bytes(Path(big).read_bytes())
    (root / "prog" / "prog_small.prg").write_bytes(Path(small).read_bytes())
    (root / "prog" / "prog_read.prg").write_bytes(Path(read_prg).read_bytes())
    data = big_file()
    (root / "big.bin").write_bytes(data)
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
            text = run_one(psim, cluster, port, name, args,
                           [("core0", kernel_entry), ("worker2", entry_of(image))])
            if not check_run(text, name, args, Path(image).stat().st_size, words):
                return 1
            start = busy_at(text, "core0")
            end = busy_at(text, "worker2")
            if start is None or end is None:
                print(f"[FAIL] {name}: no stats from psim's --core-stats")
                print(text[-3000:])
                return 1
            results[name] = (end["core0"] - start["core0"], end["worker2"])

        # The 256 KiB read
        if big_hash(data) == 0 or big_hash(bytes(len(data))) == big_hash(data):
            print("[FAIL] big.bin's hash can't tell it from zeros: the test would prove nothing")
            return 1
        rs = symbols(read_syms)
        io = symbols(io_syms)
        if rs["_buf"] % 4 != 0:
            print("[FAIL] prog_read's buffer isn't word-aligned: the stub's fast path won't be measured")
            return 1
        read_text = run_one(psim, cluster, port, "prog_read", "x",
                            [("worker2", rs["_ReadStart"]), ("worker2", rs["_ReadEnd"])],
                            [("io", io["_poll"], io["_tickDue"])])
        if not check_lines(read_text, "prog_read", [
                "ParticleMan Kernel", "thinsrv: session open", "worker 2: started",
                f"prog_read: {READ_BYTES} bytes",
                f"prog_read: hash 0x{big_hash(data):08X}",
                "worker 2: exit 0x00002EAD", "every program has ended"]):
            return 1
        before = stats_at(read_text, "worker2", 0)
        after = stats_at(read_text, "worker2", 1)
        if before is None or after is None:
            print("[FAIL] prog_read: no stats from psim's --core-stats")
            print(read_text[-3000:])
            return 1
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

    elapsed = after["core0"][0] - before["core0"][0]
    print(f"Reading 256 KiB through the OS read call: {elapsed} cycles, "
          f"{READ_BYTES / 4 / elapsed:.3f} words a cycle; each core's busy cycles:")
    print(f"  {'':10} {'busy':>10} {'of all':>8} {'a word':>8} {'target':>8}")
    for name, label in (("core0", "core 0"), ("io", "I/O core"), ("worker2", "worker 2")):
        busy = after[name][1] - before[name][1]
        share = busy / elapsed
        print(f"  {label:10} {busy:10} {share:8.1%} {busy / (READ_BYTES / 4):8.2f} {READ_MOST:8.0%}")
        if share > READ_MOST:
            print(f"[FAIL] reading 256 KiB: {label} busy {share:.1%} of the time, "
                  f"the target is at most {READ_MOST:.0%}")
            ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
