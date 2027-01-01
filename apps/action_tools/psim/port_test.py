#!/usr/bin/env python3
"""Compares psim in Action with the Dart one (Road to Action Tools, 7.3).

  port_test.py DART ACTION COMPILER PASM WORK_DIR
  port_test.py --particleman DART RUNS_IT PROGRAM.prg COMPILER PASM WORK_DIR CLUSTER_JSON BOOT_TREE THINSRV

Both must say the same, with the same exit status, the same count of cycles
and the same profile (the cycles spent at each instruction), for the compiler's
test programs, the benchmarks, the core's ISA tests, the cluster files here, and
made-up programs and clusters (made_up.py), which write all that a core holds. The first form runs both on
this computer (make test-port-psim). The second runs the Action one under
ParticleMan, itself in the psim RUNS_IT, on fewer programs
(make test-port-psim-particleman).

Three things are different: a byte from 128 on that a program writes to the
console, which the Dart one writes as UTF-8, in two bytes; the reason why a file
isn't JSON; and a ring that lost a credit, where the Dart one ends with an
exception, and the Action one with a message and status 16.

Run it in the project's folder. Standard library only. Exit status 0 when all
is the same.
"""

import fcntl
import json
import os
import pty
import re
import select
import shutil
import struct
import subprocess
import sys
import termios
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import made_up  # noqa: E402
import porting  # noqa: E402
import sessions  # noqa: E402
from porting import compiled, difference, report, right_bytes  # noqa: E402

PROGRAMS = 1500                 # Made up, of all instructions
ARITHMETIC = 150                # And of the FPU's: 300 in each
CLUSTERS = 500
SESSIONS = 2000                 # Of the debugger
CRASHED = b"255"                # The Dart one's status after an exception
CYCLES = "3000000"              # A program that needs more is stopped there, by both
WORKER_CYCLES = 60000           # Under ParticleMan, which is a psim in a psim
ISA_TESTS = Path("hdl/particle/test/isa")
FPU_TEST = Path("apps/asm/fpu/fpu32_hw_test.asm")


def assembled(pasm, sources, folder):
    """Assembles the files: the programs, without those that aren't right."""
    folder.mkdir(parents=True)

    def one(source):
        out = folder / (source.stem + ".bin")
        r = subprocess.run([pasm, str(source), "-I", str(source.parent), "-I", ".", "-I", "lib", "-o", str(out)],
                           capture_output=True, check=False)
        return out if r.returncode == 0 else None

    with ThreadPoolExecutor() as pool:
        return [p for p in pool.map(one, sources) if p]


def options_of(source):
    """What an ISA test's core has, from its line `; config: no-divider`."""
    found = re.search(r"^; config: (.*)", source.read_text(encoding="utf-8"), re.M)
    known = [o[2:] for o in made_up.ALL_OPTIONS]
    return ["--" + w for w in found[1].split() if w in known] if found else []


def isa_calls(pasm, folder):
    sources = sorted(p for p in ISA_TESTS.glob("*.asm") if not p.name.startswith("._"))
    options = {p.stem: options_of(p) for p in sources}
    calls = [[str(p), *options[p.stem]] for p in assembled(pasm, sources, folder)]
    if len(calls) < 15:
        print(f"[FAIL] only {len(calls)} of the ISA tests could be assembled")
        return None
    return calls


def made(folder, programs, arithmetic):
    folder.mkdir(parents=True)
    calls = []
    for kind, numbers in ((made_up.instructions, programs), (made_up.arithmetic, arithmetic)):
        for n in numbers:
            data, options = kind(n)
            file = folder / f"{kind.__name__}{n}.bin"
            file.write_bytes(data)
            calls.append([str(file), *options, "--registers", "--max-cycles", "20000"])
    return calls


def cluster_calls(pasm, compiler, work):
    """The cluster files here, with programs from work, and those made up."""
    programs = work / "cluster_programs"
    sources = sorted(p for p in Path("apps/asm/cluster").glob("*.asm") if not p.name.startswith("._"))
    acts = work / "csp"
    acts.mkdir(parents=True)
    for p in sorted(Path("apps/act/csp").glob("[!.]*.act")):
        subprocess.run([compiler, str(p), "-o", str(acts / f"{p.stem}.asm")], capture_output=True, check=False)
        sources.append(acts / f"{p.stem}.asm")
    assembled(pasm, sources, programs)
    calls = []
    for p in sorted([*Path("apps/asm/cluster").glob("[!.]*.json"), *Path("apps/act/csp").glob("[!.]*.json")]):
        file = json.loads(p.read_text())
        for core in file["cores"]:
            core["binary"] = Path(core["binary"]).name
        (programs / p.name).write_text(json.dumps(file))
        calls.append(["-C", str(programs / p.name), "--max-cycles", "1000000"])
    if len(calls) < 16:
        print(f"[FAIL] only {len(calls)} cluster files")
        return None
    return calls


def made_clusters(folder, numbers):
    """Made-up clusters, each with a core whose cycles are counted, and files
    with mistakes."""
    folder.mkdir(parents=True)
    calls = [[*options, "--profile", core] for _, options, core in (made_up.cluster(n, folder) for n in numbers)]
    good = {"cores": [{"id": 0, "binary": "c1_0.bin"}, {"id": 1, "binary": "c1_0.bin"}]}
    for n, text in enumerate(made_up.wrong_clusters(good)):
        (folder / f"w{n}.json").write_text(text)
        calls.append(["-C", str(folder / f"w{n}.json"), "--max-cycles", "1000"])
    return calls


def at_a_terminal(tool, args, keys):
    """Runs tool with a terminal as its input, and types the keys, one after the
    other as the program answers. What it says, its status, and whether the
    terminal is as it was before."""
    master, slave = pty.openpty()
    before = termios.tcgetattr(slave)
    p = subprocess.Popen([tool, *args], stdin=slave, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True,
                         preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))       # Its own /dev/tty
    out = b""
    until = time.time() + 20
    left = list(keys)
    raw = False
    while time.time() < until:
        if select.select([p.stdout], [], [], 0.1)[0]:
            some = os.read(p.stdout.fileno(), 4096)
            if not some:
                break
            out += some
        # The keys wait until it has taken the terminal, which the Dart one
        # does in two steps
        if not raw and not termios.tcgetattr(slave)[3] & termios.ICANON:
            raw = True
            time.sleep(0.5)
        if raw and left:
            os.write(master, left.pop(0))
    p.kill()
    p.stdout.close()
    status = p.wait()
    after = termios.tcgetattr(slave)
    os.close(master)
    os.close(slave)
    shown = re.sub(rb"(Cycles=|completed in )\d+", rb"\1N", out)
    return {"status": b"%d" % status, "says": shown, "errors": b"" if before == after else b"the terminal isn't as it was"}


def typed_at_a_terminal(tool, args, keys):
    """Runs tool with a terminal as its input and output, and types the keys
    when it asks for a command. What the terminal gets, and the status."""
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 200, 0, 0))    # Without a size it is no terminal to Dart
    before = termios.tcgetattr(slave)
    p = subprocess.Popen([tool, *args], stdin=slave, stdout=slave, stderr=slave, start_new_session=True,
                         preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))
    out = b""
    left = list(keys)
    until = time.time() + 20
    while time.time() < until:
        if select.select([master], [], [], 0.15)[0]:
            out += os.read(master, 4096)
        elif p.poll() is not None:
            break
        elif left and not termios.tcgetattr(slave)[3] & termios.ICANON:
            os.write(master, left.pop(0))
    p.kill()
    status = p.wait()
    after = termios.tcgetattr(slave)
    os.close(master)
    os.close(slave)
    return {"status": b"%d" % status, "says": out, "errors": b"" if before == after else b"the terminal isn't as it was"}


def keys_test(dart, action, pasm, work):
    """The console's keys, in both: how many differ."""
    echo = assembled(pasm, [Path("apps/particleman/psim/console_echo.asm")], work / "keys")
    one = ["--console-input", str(echo[0])]
    different = []
    tries = [([*one], [b"h", b"i!", b"\r"]), ([*one], [b"h", b"\x03"]), ([*one, "--console-keys"], [b"\x03", b"a", b"\x1c\x1d"]),
             ([*one, "--console-keys"], [b"\x03\x1a\x1c", b"\r"])]
    for args, keys in tries:
        text = compare(at_a_terminal(dart, args, keys), at_a_terminal(action, args, keys))
        if text:
            different.append((" ".join(args) + f" {keys}", text))
    # The debugger's line: letters, the four arrows, Backspace, Enter, Ctrl-D
    up, down, right, left = b"\x1b[A", b"\x1b[B", b"\x1b[C", b"\x1b[D"
    lines = [[b"s\r", b"r\r", up, up, b" 2\r", up, down, down, b"q\r"],
             [b"cres", left, left, b"o", left, left, right, right, right, right, right, b"\r", b"\r", b"\x04"],
             [b"sx", b"\x7f", b" 3", b"\x08\x08\x08\x08", b"fifo", left + left + b"\x7f", b"i\r", b"half", up, up, down, down, down, b"\x7f\r", b"  quit \r"],
             [down, up, left, right, b"\x1bx", b"\x09", b"help s\n", up + b"\r", up + up + b"\r", b"\x04"]]
    for keys in lines:
        text = compare(*(typed_at_a_terminal(tool, ["-d", str(echo[0])], keys) for tool in (dart, action)))
        if text:
            different.append((f"-d {echo[0]} {keys}", text))
    tries += lines
    return report(f"{len(tries)} times keys at a terminal", different, len(tries), "runs")


def run(tool, args, profile, dart):
    profile.parent.mkdir(parents=True, exist_ok=True)
    if "--profile" in args[-2:]:
        args = [*args[:-1], f"{args[-1]}:{profile}"]
    else:
        args = [*args, "--profile", str(profile)]
    r = subprocess.run([tool, *args], capture_output=True, check=False, stdin=subprocess.DEVNULL)
    got = {"status": b"%d" % r.returncode, "says": right_bytes(r.stdout) if dart else r.stdout, "errors": r.stderr}
    if profile.is_file():
        got["profile"] = profile.read_bytes()
        profile.unlink()
    return got


def compare(want, got):
    """What differs, as text; empty when nothing does."""
    if want.get("status") == CRASHED and b"ring: core" in got["errors"] and b"ring: core" in want["errors"]:
        return ""
    for one in (want, got):
        one["errors"] = re.sub(rb"(is not valid JSON).*", rb"\1", one["errors"], flags=re.S).rstrip()
    return "\n".join(f"{what}:\n{difference(want.get(what, b''), got.get(what, b''))}"
                     for what in ("status", "errors", "says", "profile") if want.get(what) != got.get(what))


def ways(one, two, cluster):
    """Ways to call it, right and wrong."""
    c = ["-C", cluster]
    return [["-C"], [one, "--cluster"], ["-C", "nowhere.json"], [*c, one], [*c, "--load", one + "@0x1000"], [*c, "--no-divider"],
            [*c, "--mem-size", "0x1000"], [*c, "--core-id", "3"], [*c, "--fpu32"], [*c, "--registers", "-b", "0x200"],
            [*c, "--core-stats", "nobody:0x100"], [*c, "--core-idle", "nobody:0x100-0x200"], [*c, "--no-exit-on-reset", "--max-cycles", "500"],
            ["nowhere.bin"], ["apps"], ["--other", one], ["-x"], [one, two], [two, one], ["-b", "0x200", one], [one, "-b"],
            [one, "--base", "x"], [one, "-b", "0b1000"], [one, "--max-cycles"], [one, "--max-cycles", "0"],
            [one, "--max-cycles", "-5"], [one, "--max-cycles", "1"], [one, "--max-cycles", " 0x100 "], [one, "--mem-size", "5000"],
            [one, "--mem-size", "0"], [one, "--mem-size", "0x400"], [one, "--mem-size", "-1"], [one, "--clock-khz", "many"],
            [one, "--core-id", "0x"], [one, "--core-id", "3"], [one, "--load"], [one, "--load", two], [one, "--load", two + "@here"],
            [one, "--load", two + "@0x1000"], [one, "--load", "nowhere.bin@0x1000"], [one, "--load", two + "@4096", "--load", one + "@0x2000"],
            [one, "--core-stats", "io"], [one, "--core-stats", "io:0x100"], [one, "--core-idle", "io:0x100"],
            [one, "--core-idle", "io:0x100-0x200"], [one, "--registers"], [one, "--console-keys"], [one, "--no-exit-on-reset"],
            [one, "--no-pointer_modes"], [one, "--no-"], [one, "--no-dividers"], [""]]


def on_this_computer(dart, action, compiler, pasm, work):
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    ours = assembled(pasm, compiled(compiler, work / "compiled") + sorted(Path("apps/bench").glob("[!.]*.asm")), work / "programs")
    isa = isa_calls(pasm, work / "isa")
    fpu = assembled(pasm, [FPU_TEST], work / "fpu")
    if isa is None or len(ours) < 150 or not fpu:
        print(f"[FAIL] only {len(ours)} programs from the compiler, or an ISA or FPU test is missing")
        return 1
    calls = [[str(p), "--registers", "--max-cycles", CYCLES] for p in ours]
    calls += isa + [[str(fpu[0]), "--fpu32"], [str(fpu[0]), "--fpu32-fma"], [str(fpu[0])]]
    others = made(work / "made_up", range(PROGRAMS), range(ARITHMETIC))
    here = cluster_calls(pasm, compiler, work)
    if here is None:
        return 1
    clusters = made_clusters(work / "made_up_clusters", range(CLUSTERS))
    calls += others + here + clusters + ways(str(ours[0]), str(ours[1]), here[0][1])
    took = [0.0, 0.0]

    def both(job):
        n, args = job
        t = time.time()
        want = run(dart, args, work / "dart" / str(n), True)
        middle = time.time()
        got = run(action, args, work / "action" / str(n), False)
        took[0] += middle - t
        took[1] += time.time() - middle
        return args, want, got

    different = []
    cycles = 0
    with ThreadPoolExecutor() as pool:
        for args, want, got in pool.map(both, enumerate(calls)):
            found = re.search(rb"completed in (\d+) cycles", want["says"])
            cycles += int(found[1]) if found else 0
            text = compare(want, got)
            if text:
                different.append((" ".join(args), text))
    status = report(f"{len(ours)} programs from the compiler and the benchmarks, {len(isa)} ISA tests, {len(here)} clusters, "
                    f"{len(others)} programs and {len(clusters)} clusters made up",
                    different, cycles, "cycles")
    status |= keys_test(dart, action, pasm, work)
    status |= sessions.both_say(dart, action, compiler, work / "sessions", range(SESSIONS))
    print(f"The Dart one took {took[0]:.0f} s, the Action one {took[1]:.0f} s")
    return status


def under_particleman(dart, runs_it, program, compiler, pasm, work, cluster, tree, thinsrv):
    found = porting.find_thinsrv(thinsrv, "psim")
    if not isinstance(found, str):
        return found
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    programs = assembled(pasm, compiled(compiler, work / "compiled"), work / "programs")
    isa = isa_calls(pasm, work / "isa")
    if isa is None:
        return 1
    # The ISA tests don't end: they stay in a loop
    calls = [[*c, "--max-cycles", "20000"] for c in isa[::4]] + made(work / "made_up", range(0, 40, 4), range(1))
    # The compiler's tests that end soon enough
    for p in programs[::8]:
        r = subprocess.run([dart, str(p), "--max-cycles", str(WORKER_CYCLES)], capture_output=True, check=False)
        if r.returncode in (0, 15) and b"[SIM]" in r.stdout:
            calls.append([str(p), "--registers"])
    folder = work / "clusters"
    clusters = [c[:-2] for c in made_clusters(folder, range(8)) if "--core-stats" not in c][:8]
    root = porting.particleman_folder(work, tree, [])
    shutil.copy(program, root / "prog" / "psim.prg")
    # A command has at most 128 bytes there, so the files get short names
    (root / "o").mkdir()
    for n, args in enumerate(calls):
        shutil.copy(args[0], root / "o" / f"{n}.bin")
        args[0] = f"o/{n}.bin"
    for f in folder.iterdir():
        shutil.copy(f, root / "o" / f.name)
    calls += [["-C", f"o/{Path(c[1]).name}", "--max-cycles", "3000"] for c in clusters]
    # Sessions of the debugger: what is typed comes from a file
    for n, (args, typed) in enumerate(sessions.sessions(compiler, work / "sessions", range(3, 23)), len(calls)):
        file = Path(args[1] if args[0] == "-C" else args[0])
        if not file.is_file():
            continue
        for f in file.parent.glob(f"{file.stem}.*" if args[0] != "-C" else "*"):
            shutil.copy(f, root / "o" / f.name)
        args[args.index(str(file))] = f"o/{file.name}"
        (root / "o" / f"{n}.typed").write_text(typed)
        calls.append([*args, "<", f"o/{n}.typed"])
    commands = [" ".join(["psim", *args, "--profile", f"o/{n}.pro", ">", f"o/{n}.txt", "err>", f"o/{n}.err"])
                for n, args in enumerate(calls)]
    numbered = [(n, args) for n, (args, c) in enumerate(zip(calls, commands)) if len(c) < 128]
    commands = [c for c in commands if len(c) < 128]
    took = porting.run_under_particleman(work, root, commands, runs_it, cluster, found)
    if took is None:
        return 1
    different = []
    cycles = 0
    tool = str(Path(dart).resolve())
    for n, args in numbered:
        out = root / "o" / f"{n}.bin"
        got = {"says": out.with_suffix(".txt").read_bytes(), "errors": out.with_suffix(".err").read_bytes()}
        typed = None
        if "<" in args:
            typed = (root / args[-1]).read_bytes()
            args = args[:-2]
            # There it can't tell a file from the console, and shows the line that it reads
            got["says"] = re.sub(rb"(\(p4db\) )(?:\r\x1b\[K\(p4db\) [^\r\n]*)*\n", rb"\1", got["says"])
        r = subprocess.run([tool, *args, "--profile", "o/d.pro"], cwd=root, capture_output=True, check=False, input=typed)
        want = {"says": right_bytes(r.stdout), "errors": r.stderr}
        want["status"] = got["status"] = b"%d" % r.returncode       # ParticleMan's shell doesn't tell it here
        # A wrong call makes no profile
        for made_one, file in ((want, root / "o" / "d.pro"), (got, out.with_suffix(".pro"))):
            if file.is_file():
                made_one["profile"] = file.read_bytes()
                file.unlink()
        found = re.search(rb"completed in (\d+) cycles", want["says"])
        cycles += int(found[1]) if found else 0
        text = compare(want, got)
        if text:
            different.append((" ".join(args), text))
    return report(f"{len(numbered)} programs and clusters under ParticleMan, in {took:.0f} s", different, cycles, "cycles")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--particleman"]:
        sys.exit(under_particleman(*sys.argv[2:]))
    sys.exit(on_this_computer(*sys.argv[1:]))
