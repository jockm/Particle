"""What the tests of the ported tools share (Road to Action Tools, phase 7):
the assembly files they are tried on, how differences are shown, and running a
script of commands under ParticleMan in psim. Standard library only; the
project's folder is the current one."""

import difflib
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

FOLDERS = ["apps", "firmware", "hdl", "lib"]
SHOWN = 5                       # Differences that are shown


def assembly_files():
    found = [p for f in FOLDERS for p in Path(f).rglob("*.asm")]
    return sorted(p for p in found if not p.name.startswith("._") and "build" not in p.parts
                  and "node_modules" not in p.parts)


def compiled(compiler, folder, *more):
    """The compiler's assembly for its test programs, the benchmarks and
    ParticleMan's programs. Those that don't compile alone are left out."""
    jobs = [([str(p)], []) for f in ("apps/act", "apps/act/test", "apps/bench") for p in sorted(Path(f).glob("*.act"))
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
        subprocess.run([compiler, *sources, *options, *more, "-o", str(out)], capture_output=True, check=False)
        return out

    with ThreadPoolExecutor() as pool:
        return [p for p in pool.map(one, jobs) if p.is_file()]


def difference(want, got):
    """The first lines that differ, of two outputs (bytes)."""
    a = want.decode("utf-8", "replace").split("\n")
    b = got.decode("utf-8", "replace").split("\n")
    return "\n".join(list(difflib.unified_diff(a, b, "Dart", "Action", lineterm="", n=0))[:12])


def report(what, different, lines, of="lines of messages"):
    for name, text in different[:SHOWN]:
        print(f"{name}:\n{text}")
    print(f"{what}, {lines} {of}: "
          + (f"{len(different)} differ" if different else "all the same"))
    return 1 if different else 0


def particleman_folder(work, tree, files):
    """A copy of the boot tree in work, with files and all that lib has for
    including, under the paths they have here."""
    sys.path.insert(0, "apps/particleman/shell/debugger")
    import debugger_test  # noqa: F401  (it finds files_test)
    from files_test import served_folder  # noqa: E402
    root = served_folder(work)
    shutil.rmtree(root, ignore_errors=True)
    shutil.copytree(tree, root, ignore=shutil.ignore_patterns("._*"))
    for p in list(files) + \
            [q for q in sorted(Path("lib").rglob("*.*")) if q.suffix in (".inc", ".asm") and not q.name.startswith("._")]:
        (root / p).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(p, root / p)
    for p in files:
        for q in p.parent.glob("*.inc"):
            if not q.name.startswith("._"):
                shutil.copy(q, root / q)
    return root


def run_under_particleman(work, root, commands, psim, cluster, thinsrv):
    """Runs the commands as a script at ParticleMan's shell, in psim, from the
    folder root. How long it took in seconds, or None when it went wrong."""
    import debugger_test  # noqa: E402
    from debugger_test import Console, Failed, SHELL  # noqa: E402
    from files_test import free_port, wait_for_server, write_config  # noqa: E402
    (root / "port.do").write_text("".join(c + "\n" for c in commands))
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(thinsrv).resolve()), "--config", str(toml.resolve())], cwd=work)
    con = None
    started = time.time()
    debugger_test.TIMEOUT = 300.0
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return None
        con = Console(psim, cluster, port)
        con.wait("ParticleMan is up")
        con.wait(SHELL)
        con.type("./port.do\n")
        for _ in commands:
            con.wait(": exit ")
        con.wait(SHELL)
        return time.time() - started
    except Failed as e:
        print(f"[FAIL] {e}")
        return None
    finally:
        if con:
            con.close()
        server.terminate()
        server.wait()


def find_thinsrv(thinsrv, tool):
    """The path of thinsrv, or the test's exit status: 0 when none was given."""
    if not thinsrv:
        print(f"[SKIP] {tool} under ParticleMan: give THINSRV=<path to thinsrv> to run it")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    return found


def right_bytes(out):
    """The output of a psim in Dart, with the console's bytes as they were."""
    try:
        return out.decode("utf-8").encode("latin-1")
    except (UnicodeDecodeError, UnicodeEncodeError):
        return out
