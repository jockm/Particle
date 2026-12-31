#!/usr/bin/env python3
"""Compares pasm in Action with the Dart one (Road to Action Tools, 7.2).

  port_test.py DART ACTION COMPILER WORK_DIR
  port_test.py --particleman DART PROGRAM.prg COMPILER WORK_DIR PSIM CLUSTER_JSON BOOT_TREE THINSRV

Both must make the same files, byte for byte (.bin or .hex, the listing, the
symbols and the debug information), and say the same with the same exit status,
for every .asm file here, what the compiler makes of apps/act, apps/bench and
ParticleMan's programs, and files that are made up (made_up.py), with and
without mistakes. The first form runs both on this computer
(make test-port-pasm). The second runs the Action one under ParticleMan in
psim, on fewer files (make test-port-pasm-particleman).

Run it in the project's folder. Standard library only. Exit status 0 when all
is the same.
"""

import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import made_up  # noqa: E402
import porting  # noqa: E402
from porting import assembly_files, compiled, difference, report  # noqa: E402

GOOD_FILES = 300
BAD_FILES = 200
LARGEST = 400000                # Bytes of a file that ParticleMan is given
LARGEST_PROGRAM = 200000         # And of the program that it makes
FOLDERS = ["-I", ".", "-I", "lib"]


def made(folder, good, bad, single):
    """Made-up files: those that assemble, those with mistakes, and those with
    one mistake each (every single-th)."""
    folder.mkdir(parents=True)
    table = made_up.forms(Path("lib/tools/pasmlint/instructions.act"))
    files = []

    def add(name, text):
        files.append(folder / name)
        files[-1].write_text(text, encoding="utf-8", newline="")

    for n in range(good):
        add(f"good{n}.asm", made_up.good_file(n, table))
    for n in range(bad):
        add(f"bad{n}.asm", made_up.bad_files(n, table))
    for n in range(0, 2 * len(made_up.MISTAKES), single):
        add(f"one{n}.asm", made_up.one_mistake(n, table))
    return files


def options(n):
    """The options for file number n: most often none."""
    return {3: ["--format", "hex"], 5: ["--no-long-branches"], 7: ["--no-fpu32"], 9: ["-DHAS1", "-D", "HAS2 = 0x5"]}.get(n % 11, [])


def run(tool, args, folder, name):
    """Runs tool: {what: bytes}, of all that it says and makes."""
    folder.mkdir(parents=True, exist_ok=True)
    out = folder / name
    r = subprocess.run([tool, *args, "-o", f"{out}.bin", "--symbols", f"{out}.sym", "--debug-info", f"{out}.dbg"],
                       capture_output=True, check=False)
    made_files = {"status": b"%d" % r.returncode, "says": r.stdout.replace(str(folder).encode(), b"OUT"), "errors": r.stderr.replace(str(folder).encode(), b"OUT")}
    for end in ("bin", "lst", "sym", "dbg"):
        p = Path(f"{out}.{end}")
        if p.is_file():
            made_files[end] = p.read_bytes()
            p.unlink()
    return made_files


def compare(want, got):
    """What differs, as text; empty when nothing does."""
    out = []
    for what in ("status", "errors", "says", "lst", "sym", "bin", "dbg"):
        a, b = want.get(what), got.get(what)
        if a == b:
            continue
        if a is None or b is None:
            out.append(f"{what}: only the {'Action' if a is None else 'Dart'} one made it")
        elif what in ("bin", "dbg"):
            at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            out.append(f"{what}: {len(a)} and {len(b)} bytes, different from byte {at} on")
        else:
            out.append(f"{what}:\n{difference(a, b)}")
    return "\n".join(out)


def on_this_computer(dart, action, compiler, work):
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    files = assembly_files()
    ours = compiled(compiler, work / "compiled", "--debug")
    if len(files) < 40 or len(ours) < 150:
        print(f"[FAIL] only {len(files)} files here, and {len(ours)} from the compiler")
        return 1
    others = made(work / "made_up", GOOD_FILES, BAD_FILES, 1)
    calls = [[str(f), *FOLDERS, *options(n)] for n, f in enumerate(files + ours + others)]
    # Ways to call it
    one, two = str(others[0]), str(ours[0])
    calls += [[], ["-h"], ["-I"], ["-o"], ["nowhere.asm"], [one, "nowhere.asm"], [one], [one, "-I."], ["--other", one, "-I", "."],
              [two, one, *FOLDERS], [one, one, *FOLDERS], [one, *FOLDERS, "-D"], [one, *FOLDERS, "--format", "other"],
              [one, *FOLDERS, "--symbols", str(work / "dart" / "none")]]

    def both(job):
        n, args = job
        return args, run(dart, args, work / "dart", str(n)), run(action, args, work / "action", str(n))

    different = []
    assembled = 0
    with ThreadPoolExecutor() as pool:
        for args, want, got in pool.map(both, enumerate(calls)):
            assembled += "bin" in want
            text = compare(want, got)
            if text:
                different.append((" ".join(args), text))
    status = report(f"{len(files)} files here, {len(ours)} from the compiler, {len(others)} made up", different, assembled,
                    "programs")
    # The usual way a program is called, without -o
    for tool, folder in ((dart, "dart"), (action, "action")):
        r = subprocess.run([str(Path(tool).resolve()), str(ours[0].resolve()), "-I", str(Path.cwd())], cwd=work / folder, capture_output=True, check=False)
        if r.returncode != 0 or not (work / folder / "a.out").is_file() or not (work / folder / "a.lst").is_file():
            print(f"[FAIL] {tool} without -o made no a.out and a.lst")
            status = 1
    return status


def under_particleman(dart, program, compiler, work, psim, cluster, tree, thinsrv):
    found = porting.find_thinsrv(thinsrv, "pasm")
    if not isinstance(found, str):
        return found
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    # The .asm files here that are programs, some of the compiler's (none of
    # the largest, which take minutes in psim), and some made up
    ours = sorted((p for p in compiled(compiler, work / "compiled", "--debug") if p.stat().st_size < LARGEST),
                  key=lambda p: -p.stat().st_size)
    files = assembly_files()[::2] + ours[::24] + made(work / "made_up", 10, 15, 24)
    # Not the programs of megabytes that some made-up files are: filling them takes too long there
    files = [p for p in files if len(run(dart, [str(p), *FOLDERS], work / "dart", "size").get("bin", b"")) < LARGEST_PROGRAM]
    root = porting.particleman_folder(work, tree, files)
    shutil.copy(program, root / "prog" / "pasm.prg")
    # A command has at most 128 bytes there, so the files get short names
    for folder in ("f", "o", "d"):
        (root / folder).mkdir()
    for n, p in enumerate(files):
        shutil.copy(p, root / "f" / f"{n}.asm")
        for q in p.parent.glob("*.inc"):
            if not q.name.startswith("._"):
                shutil.copy(q, root / "f" / q.name)
    numbers = [n for n in range(len(files)) if n % 11 != 9]
    calls = {n: [f"f/{n}.asm", *FOLDERS, *options(n), "-o", f"o/{n}.bin", "--symbols", f"o/{n}.sym", "--debug-info", f"o/{n}.dbg"]
             for n in numbers}
    took = porting.run_under_particleman(work, root, [" ".join(["pasm", *calls[n], ">", f"o/{n}.txt", "err>", f"o/{n}.err"])
                                                      for n in numbers], psim, cluster, found)
    if took is None:
        return 1
    different = []
    assembled = 0
    kinds = ("bin", "lst", "sym", "dbg")
    dart = str(Path(dart).resolve())
    for n in numbers:
        out = root / "o"
        got = {"says": (out / f"{n}.txt").read_bytes(), "errors": (out / f"{n}.err").read_bytes()}
        got |= {k: (out / f"{n}.{k}").read_bytes() for k in kinds if (out / f"{n}.{k}").is_file()}
        r = subprocess.run([dart, *(a.replace("o/", "d/") for a in calls[n])], cwd=root, capture_output=True, check=False)
        out = root / "d"
        want = {"says": r.stdout.replace(b"to: d/", b"to: o/"), "errors": r.stderr.replace(str(root.resolve()).encode(), b"/boot")}
        want |= {k: (out / f"{n}.{k}").read_bytes() for k in kinds if (out / f"{n}.{k}").is_file()}
        assembled += "bin" in want
        text = compare(want, got)
        if text:
            different.append((str(files[n]), text))
    return report(f"{len(numbers)} files under ParticleMan, in {took:.0f} s", different, assembled, "programs")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--particleman"]:
        sys.exit(under_particleman(*sys.argv[2:]))
    sys.exit(on_this_computer(*sys.argv[1:]))
