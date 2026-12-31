#!/usr/bin/env python3
"""Debugging a program on another worker (AT 6b.3): make
test-particleman-debug.

  debug_test.py PSIM CLUSTER_JSON PARTICLE_OS PROG_DEBUG PROG_DEBUGGED
                DEBUG_INFO WORK_DIR [THINSRV]
  debug_test.py --script DEBUG_INFO       the boot tree's test/debug.do, which
                                          runs prog_debug on a board

Without THINSRV (empty) the test says it was skipped and passes. Otherwise
thinsrv serves a temporary folder with the two programs in prog/ and test/, and psim boots
the kernel with run="prog_debug" and the addresses it needs: those of
prog_debugged's lines with `// mark: NAME`, and of its globals, from DEBUG_INFO
(pasm --debug-info). prog_debug stops, looks at, changes and steps through
prog_debugged; what it says must come in order.

Standard library only. Exit status 0 when every line came.
"""

import shutil
import struct
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parents[2] / "firmware/particleman/image"))
import pm_image  # noqa: E402
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402
from kill_test import ENDED, check, run_steps  # noqa: E402

C = pm_image.constants()
SOURCE = HERE / "prog_debugged.act"
MASK = 0xFFFFFFFF


def mix(a, b):
    r = (a * 31 + b) & MASK
    return r // 3 if r % 3 == 0 else r


def total(factors):
    return sum(mix(i, i * i) * f for i, f in enumerate(factors)) & MASK


def addresses(info):
    """(the address of each marked line, that of each global) in a debug file"""
    def u32(at):
        return struct.unpack_from("<I", info, at)[0]

    def table(name, entry):
        at, n = u32(C[f"PmDebug{name}AtOffset"]), u32(C[f"PmDebug{name}Offset"])
        return [at + i * C[f"PmDebug{entry}Bytes"] for i in range(n)]

    def text(at):
        return info[at:info.index(0, at)].decode()

    base = u32(C["PmDebugBaseOffset"])
    files = [text(u32(u32(C["PmDebugFilesAtOffset"]) + 4 * i)) for i in range(u32(C["PmDebugFilesOffset"]))]
    marks = {}
    for n, line in enumerate(SOURCE.read_text().split("\n"), 1):
        if "// mark: " in line:
            marks[n] = line.split("// mark: ")[1].strip()
    lines, names = {}, {}
    for e in table("Lines", "Line"):
        f, n = struct.unpack_from("<HH", info, e + C["PmDebugLineFileOffset"])
        if f < len(files) and files[f].endswith(SOURCE.name) and n in marks:
            lines.setdefault(marks[n], base + u32(e))
    for e in table("Variables", "Variable"):
        if u32(e + C["PmDebugVariableUntilOffset"]) == C["PmDebugEverywhere"]:
            names[text(u32(e + C["PmDebugVariableNameOffset"]))] = base + u32(e + C["PmDebugVariableAtOffset"])
    return lines, names


def needed(info):
    """prog_debug's arguments"""
    lines, names = addresses(info.read_bytes())
    return [lines["add"], lines["round"], lines["odd"], names["factor"], names["leave"], names["rounds"]]


def main(argv):
    if argv[0] == "--script":
        print("# Debugging a program on another worker (debug_test.py wrote this)")
        print("/boot/test/prog_debug.prg " + " ".join(f"{a:X}" for a in needed(Path(argv[1]))))
        return 0
    psim, cluster, os_image, prog, debugged, info, work = argv[:7]
    thinsrv = argv[7] if len(argv) > 7 else ""
    if not thinsrv:
        print("Skipped: debugging a program (give THINSRV=<path to thinsrv> to run it)")
        return 0
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"[FAIL] no thinsrv at {thinsrv}")
        return 1
    at = needed(Path(info))
    plain = f"0x{total([1] * 8):08X}"[2:]
    changed = f"0x{total([1] * 4 + [0] * 4):08X}"[2:]
    add, line = f"{at[0]:08X}", f"{at[1] + 2:08X}"
    want = [
        "prog_debug: at its start 0000",
        f"prog_debug: breakpoint at {add}",
        "prog_debug: factor 00000000",
        "prog_debug: times 00000008",
        f"prog_debug: ended {changed}",
        "prog_debug: many steps 00000001",
        f"prog_debug: ended {plain}",
        "prog_debug: fault at 0000",
        "prog_debug: ended 0000FF03",
        f"prog_debug: stopped past {line}",
        "prog_debug: it went round 00000001",
        f"prog_debug: ended {plain}",
        "worker 3: fault 14 (misaligned access) at 0x0000",
        "prog_debug: by itself 0000FF0E",
        "prog_debug: all is as it must be",
        ENDED,
    ]
    work = Path(work)
    root = served_folder(work)
    if root.exists():
        shutil.rmtree(root)
    (root / "prog").mkdir(parents=True)
    (root / "PARTICLE.OS").write_bytes(Path(os_image).read_bytes())
    (root / "prog" / "prog_debug.prg").write_bytes(Path(prog).read_bytes())
    (root / "test").mkdir()
    (root / "test" / "prog_debugged.prg").write_bytes(Path(debugged).read_bytes())
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work)
    try:
        if not wait_for_server(port, server):
            print("[FAIL] thinsrv did not answer a SERVER_HELLO")
            return 1
        text = run_steps(psim, cluster, port, " ".join(["prog_debug", *(f"{a:X}" for a in at)]), [])
        return 0 if check("prog_debug", text, want) else 1
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
