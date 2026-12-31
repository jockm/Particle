#!/usr/bin/env python3
"""Compares pasm_lint in Action with the Dart one (Road to Action Tools, 7.1).

  port_test.py DART ACTION COMPILER WORK_DIR
  port_test.py --particleman DART PROGRAM.prg COMPILER WORK_DIR PSIM CLUSTER_JSON BOOT_TREE THINSRV

Both must say the same, byte for byte, with the same exit status, about every
.asm file here, what the compiler makes of apps/act, apps/bench and ParticleMan's
programs, and files that are made up (made_up.py). The first form runs both on
this computer (make test-port-pasm-lint). The second runs the Action one under
ParticleMan in psim, on fewer files, with its messages in files
(make test-port-pasm-lint-particleman).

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

RANDOM_FILES = 400
LARGEST = 400000                # Bytes of a file that ParticleMan is given


def made(folder, count):
    folder.mkdir(parents=True)
    names = made_up.instructions(Path("lib/tools/pasmlint/instructions.act"))
    files = [folder / "every.asm"]
    files[0].write_text(made_up.every_instruction(names), newline="")
    for n in range(count):
        files.append(folder / f"random{n}.asm")
        files[-1].write_text(made_up.random_file(n, names), newline="")
    return files


def run(tool, args):
    r = subprocess.run([tool, *args], capture_output=True, check=False)
    return r.returncode, r.stdout, r.stderr


def on_this_computer(dart, action, compiler, work):
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    files = assembly_files()
    ours = compiled(compiler, work / "compiled")
    if len(files) < 40 or len(ours) < 150:
        print(f"[FAIL] only {len(files)} files here, and {len(ours)} from the compiler")
        return 1
    folder = work / "made_up"
    others = made(folder, RANDOM_FILES)
    calls = [[str(f), "-I", "lib"] for f in files + ours + others]
    # Ways to call it
    one = str(files[0])
    calls += [[], ["-I"], ["-I", "lib"], ["nowhere.asm"], [one], ["--other", one], ["-Ilib", one],
              ["--include", "lib", one, "-I"], [str(others[1]), one]]

    def both(args):
        return args, run(dart, args), run(action, args)

    different = []
    lines = 0
    with ThreadPoolExecutor() as pool:
        for args, want, got in pool.map(both, calls):
            lines += want[2].count(b"\n")
            if want != got:
                status = "" if want[0] == got[0] else f"exit status {want[0]} and {got[0]}\n"
                different.append((" ".join(args), status + difference(want[2], got[2])))
    return report(f"{len(files)} files here, {len(ours)} from the compiler, {len(others)} made up", different, lines)


def under_particleman(dart, program, compiler, work, psim, cluster, tree, thinsrv):
    found = porting.find_thinsrv(thinsrv, "pasm_lint")
    if not isinstance(found, str):
        return found
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    # Every .asm file here, some of the compiler's (none of the largest, which
    # take minutes in psim), and some made up
    ours = sorted((p for p in compiled(compiler, work / "compiled") if p.stat().st_size < LARGEST),
                  key=lambda p: -p.stat().st_size)
    files = assembly_files() + ours[::20] + made(work / "made_up", 20)
    root = porting.particleman_folder(work, tree, files)
    shutil.copy(program, root / "prog" / "pasm_lint.prg")
    (root / "out").mkdir()
    commands = [f"pasm_lint {p} -I lib err> out/{n}.txt" for n, p in enumerate(files)]
    took = porting.run_under_particleman(work, root, commands, psim, cluster, found)
    if took is None:
        return 1
    different = []
    lines = 0
    for n, p in enumerate(files):
        want = run(dart, [str(p), "-I", "lib"])[2]
        out = root / "out" / f"{n}.txt"
        got = out.read_bytes() if out.is_file() else b"(no messages file)"
        lines += want.count(b"\n")
        if want != got:
            different.append((str(p), difference(want, got)))
    return report(f"{len(files)} files under ParticleMan, in {took:.0f} s", different, lines)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--particleman"]:
        sys.exit(under_particleman(*sys.argv[2:]))
    sys.exit(on_this_computer(*sys.argv[1:]))
