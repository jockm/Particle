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

import difflib
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import made_up  # noqa: E402

FOLDERS = ["apps", "firmware", "hdl", "lib"]
RANDOM_FILES = 400
LARGEST = 400000                # Bytes of a file that ParticleMan is given
SHOWN = 5                       # Differences that are shown


def assembly_files():
    found = [p for f in FOLDERS for p in Path(f).rglob("*.asm")]
    return sorted(p for p in found if not p.name.startswith("._") and "build" not in p.parts
                  and "node_modules" not in p.parts)


def compiled(compiler, folder):
    """The compiler's assembly for its test programs, the benchmarks and
    ParticleMan's programs. Those that don't compile alone are left out."""
    jobs = [([str(p)], []) for f in ("apps/act", "apps/bench") for p in sorted(Path(f).glob("*.act"))
            if not p.name.startswith("._")]
    for d in sorted(Path("apps/particleman/prog").iterdir()):
        main = d / f"{d.name}.act"
        if main.is_file():
            rest = [str(p) for p in sorted(d.glob("*.act")) if p != main and not p.name.startswith("._")]
            jobs.append(([str(main)] + rest, ["--type", "program"]))
    folder.mkdir(parents=True)

    def one(job):
        sources, options = job
        out = folder / (Path(sources[0]).stem + ".asm")
        subprocess.run([compiler, *sources, *options, "-o", str(out)], capture_output=True, check=False)
        return out

    with ThreadPoolExecutor() as pool:
        return [p for p in pool.map(one, jobs) if p.is_file()]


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


def difference(want, got):
    a = want.decode("utf-8", "replace").split("\n")
    b = got.decode("utf-8", "replace").split("\n")
    return "\n".join(list(difflib.unified_diff(a, b, "Dart", "Action", lineterm="", n=0))[:12])


def report(what, different, lines):
    for name, text in different[:SHOWN]:
        print(f"{name}:\n{text}")
    print(f"{what}, {lines} lines of messages: "
          + (f"{len(different)} differ" if different else "all the same"))
    return 1 if different else 0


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
    sys.path.insert(0, "apps/particleman/shell/debugger")
    import debugger_test  # noqa: E402
    from debugger_test import Console, Failed, SHELL  # noqa: E402
    from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
    if not thinsrv:
        print("[SKIP] pasm_lint under ParticleMan: give THINSRV=<path to thinsrv> to run it")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    work = Path(work)
    shutil.rmtree(work, ignore_errors=True)
    # Every .asm file here, some of the compiler's (none of the largest, which
    # take minutes in psim), and some made up
    ours = sorted((p for p in compiled(compiler, work / "compiled") if p.stat().st_size < LARGEST),
                  key=lambda p: -p.stat().st_size)
    files = assembly_files() + ours[::20] + made(work / "made_up", 20)
    root = served_folder(work)
    shutil.rmtree(root, ignore_errors=True)
    shutil.copytree(tree, root, ignore=shutil.ignore_patterns("._*"))
    shutil.copy(program, root / "prog" / "pasm_lint.prg")
    # The files, with those that they include, under the paths they have here
    for p in files + sorted(Path("lib").glob("*.inc")) + sorted(Path("lib").glob("*.asm")):
        (root / p).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(p, root / p)
    for p in assembly_files():
        for q in p.parent.glob("*.inc"):
            if not q.name.startswith("._"):
                shutil.copy(q, root / q)
    (root / "out").mkdir()
    script = "".join(f"pasm_lint {p} -I lib err> out/{n}.txt\n" for n, p in enumerate(files))
    (root / "lint.do").write_text(script)
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work)
    con = None
    started = time.time()
    debugger_test.TIMEOUT = 300.0
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        con = Console(psim, cluster, port)
        con.wait("ParticleMan is up")
        con.wait(SHELL)
        con.type("./lint.do\n")
        for n in range(len(files)):
            con.wait(": exit ")
        con.wait(SHELL)
    except Failed as e:
        print(f"[FAIL] {e}")
        return 1
    finally:
        if con:
            con.close()
        server.terminate()
        server.wait()
    different = []
    lines = 0
    for n, p in enumerate(files):
        want = run(dart, [str(p), "-I", "lib"])[2]
        out = root / "out" / f"{n}.txt"
        got = out.read_bytes() if out.is_file() else b"(no messages file)"
        lines += want.count(b"\n")
        if want != got:
            different.append((str(p), difference(want, got)))
    return report(f"{len(files)} files under ParticleMan, in {time.time() - started:.0f} s", different, lines)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--particleman"]:
        sys.exit(under_particleman(*sys.argv[2:]))
    sys.exit(on_this_computer(*sys.argv[1:]))
