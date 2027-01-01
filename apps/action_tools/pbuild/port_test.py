#!/usr/bin/env python3
"""Compare Action pbuild against bash ./pbuild on .asm, .act, --format hex,
--debug, --symbols, --sim, error cases, and --help."""

import os
import subprocess
import sys


def run(cmd):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def read_file(path):
    with open(path, "rb") as f:
        return f.read()


def check_same(label, bash_cmd, act_cmd, bash_out, act_out, extra_pairs=None):
    b = run(bash_cmd)
    a = run(act_cmd)
    if b.returncode != a.returncode:
        print(f"FAIL [{label}]: exit code bash={b.returncode} action={a.returncode}")
        print(f"  bash stderr: {b.stderr.decode(errors='replace')}")
        print(f"  act  stderr: {a.stderr.decode(errors='replace')}")
        return False
    if b.returncode == 0:
        if read_file(bash_out) != read_file(act_out):
            print(f"FAIL [{label}]: output differs ({bash_out} vs {act_out})")
            return False
        for bp, ap in extra_pairs or []:
            if read_file(bp) != read_file(ap):
                print(f"FAIL [{label}]: extra output differs ({bp} vs {ap})")
                return False
    print(f"  ok  {label}")
    return True


def main():
    if len(sys.argv) != 4:
        print("usage: port_test.py <bash_pbuild> <action_pbuild> <work_dir>", file=sys.stderr)
        return 2
    bash_pbuild, act_pbuild, work = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(work, exist_ok=True)

    ok = True

    # 1. --help
    b = run([bash_pbuild, "--help"])
    a = run([act_pbuild, "--help"])
    if b.returncode != 0 or a.returncode != 0 or b"Usage: pbuild" not in a.stdout:
        print("FAIL [--help]")
        ok = False
    else:
        print("  ok  --help")

    # 2. Missing source file
    b = run([bash_pbuild, os.path.join(work, "nope.act")])
    a = run([act_pbuild, os.path.join(work, "nope.act")])
    if b.returncode == 0 or a.returncode == 0:
        print("FAIL [missing source]")
        ok = False
    else:
        print("  ok  missing source")

    # 3. No args
    b = run([bash_pbuild])
    a = run([act_pbuild])
    if b.returncode == 0 or a.returncode == 0:
        print("FAIL [no args]")
        ok = False
    else:
        print("  ok  no args")

    # 4. Bad option
    b = run([bash_pbuild, "--bogus"])
    a = run([act_pbuild, "--bogus"])
    if b.returncode == 0 or a.returncode == 0:
        print("FAIL [bad option]")
        ok = False
    else:
        print("  ok  bad option")

    # 5. Simple .act program
    act_src = "apps/act/hello.act"
    if not os.path.exists(act_src):
        # Fallback to a tiny generated program
        act_src = os.path.join(work, "tiny.act")
        with open(act_src, "w", encoding="ascii") as f:
            f.write("void main() { u32 x = 40 + 2; trap(0); }\n")
    ok &= check_same(
        "act bin",
        [bash_pbuild, act_src, "-o", os.path.join(work, "b_act.bin")],
        [act_pbuild, act_src, "-o", os.path.join(work, "a_act.bin")],
        os.path.join(work, "b_act.bin"),
        os.path.join(work, "a_act.bin"),
    )

    # 6. --format hex + --symbols
    b_sym = os.path.join(work, "b.sym")
    a_sym = os.path.join(work, "a.sym")
    ok &= check_same(
        "act hex + symbols",
        [bash_pbuild, act_src, "--format", "hex", "--symbols", b_sym, "-o", os.path.join(work, "b_act.hex")],
        [act_pbuild, act_src, "--format", "hex", "--symbols", a_sym, "-o", os.path.join(work, "a_act.hex")],
        os.path.join(work, "b_act.hex"),
        os.path.join(work, "a_act.hex"),
        extra_pairs=[(b_sym, a_sym)],
    )

    # 7. --debug (writes .dbg)
    b_dbg = os.path.join(work, "b_dbg.dbg")
    a_dbg = os.path.join(work, "a_dbg.dbg")
    ok &= check_same(
        "act --debug",
        [bash_pbuild, act_src, "--debug", "-o", os.path.join(work, "b_dbg.bin")],
        [act_pbuild, act_src, "--debug", "-o", os.path.join(work, "a_dbg.bin")],
        os.path.join(work, "b_dbg.bin"),
        os.path.join(work, "a_dbg.bin"),
        extra_pairs=[(b_dbg, a_dbg)],
    )

    # 8. Standalone .asm file
    asm_src = os.path.join(work, "tiny.asm")
    with open(asm_src, "w", encoding="ascii") as f:
        f.write(".org 0x0100\n  LDI R1, 7\n  TRAP 0\n")
    ok &= check_same(
        "asm bin",
        [bash_pbuild, asm_src, "-o", os.path.join(work, "b_asm.bin")],
        [act_pbuild, asm_src, "-o", os.path.join(work, "a_asm.bin")],
        os.path.join(work, "b_asm.bin"),
        os.path.join(work, "a_asm.bin"),
    )

    # 9. --sim on tiny.act
    b = run([bash_pbuild, act_src, "--sim", "-o", os.path.join(work, "b_sim.bin")])
    a = run([act_pbuild, act_src, "--sim", "-o", os.path.join(work, "a_sim.bin")])
    if b.returncode != a.returncode:
        print(f"FAIL [--sim]: exit code bash={b.returncode} action={a.returncode}")
        ok = False
    else:
        print("  ok  --sim")

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
