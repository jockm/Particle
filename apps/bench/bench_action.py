#!/usr/bin/env python3
# bench_action.py (Road to fast Action, step 0; OPT-1): the Action
# benchmarks' cycles and results, against the last ones recorded.
#
#   python3 apps/bench/bench_action.py PBUILD PASM PSIM [--update]
#
# Each apps/bench/*.act is built (the default, --type bare) and run in psim;
# its R1 at HALT is its result. The results must be the ones recorded in
# apps/bench/action_bench.json, and the cycles no more than recorded: a
# compiler change may make a benchmark faster, never wrong or slower.
# --update records the cycles of this run (the results must still match).
# The hand-written ceilings in apps/bench/hand/ run beside them: what the
# compiler could reach. Those in apps/bench/long/ (too long for bench-ghz,
# which runs each program in apps/bench itself on the cores in HDL
# simulation) are run too.
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, "action_bench.json")
OUT = "build/bench_action"
# psim's limit (its own is 10 million): more than the longest needs at -O0
MAX_CYCLES = 200000000


def run(psim, binary):
    p = subprocess.run([psim, binary, "--registers", "--max-cycles", str(MAX_CYCLES)],
                       capture_output=True, text=True, timeout=600)
    r1 = re.search(r"\[SIM\] R1 = (0x[0-9A-F]+)", p.stdout)
    cycles = re.search(r"Simulation completed in (\d+) cycles", p.stdout)
    if p.returncode != 0 or not r1 or not cycles:
        print(p.stdout[-2000:] + p.stderr[-2000:])
        return None
    return r1.group(1), int(cycles.group(1))


def main(argv):
    if len(argv) < 3:
        print("usage: bench_action.py PBUILD PASM PSIM [--update]")
        return 2
    pbuild, pasm, psim = argv[:3]
    update = "--update" in argv[3:]
    os.makedirs(OUT, exist_ok=True)
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    hand = {}
    hand_dir = os.path.join(HERE, "hand")
    for f in sorted(os.listdir(hand_dir)):
        if f.endswith(".asm") and not f.startswith("._"):
            name = f[:-4]
            binary = os.path.join(OUT, f"hand_{name}.bin")
            b = subprocess.run([pasm, os.path.join(hand_dir, f), "-o", binary], capture_output=True, text=True)
            if b.returncode != 0:
                print(b.stdout + b.stderr)
                print(f"[FAIL] bench-action: apps/bench/hand/{f} didn't assemble")
                return 1
            hand[name] = run(psim, binary)
    ok = True
    rows = []
    new = {}
    sources = [f for f in sorted(os.listdir(HERE))]
    sources += [os.path.join("long", f) for f in sorted(os.listdir(os.path.join(HERE, "long")))]
    for f in sources:
        base = os.path.basename(f)
        if not base.endswith(".act") or base.startswith("._"):
            continue
        name = base[:-4]
        binary = os.path.join(OUT, f"{name}.bin")
        b = subprocess.run([pbuild, os.path.join(HERE, f), "-o", binary], capture_output=True, text=True)
        if b.returncode != 0:
            print(b.stdout + b.stderr)
            print(f"[FAIL] bench-action: {f} didn't build")
            return 1
        got = run(psim, binary)
        if got is None:
            print(f"[FAIL] bench-action: {name} didn't run to HALT")
            return 1
        r1, cycles = got
        new[name] = {"r1": r1, "cycles": cycles}
        was = record.get(name)
        note = ""
        if was is None:
            note = "new"
        elif r1 != was["r1"]:
            note = f"WRONG: R1 {r1}, should be {was['r1']}"
            ok = False
        elif cycles > was["cycles"]:
            note = f"SLOWER than {was['cycles']}"
            ok = False
        elif cycles < was["cycles"]:
            note = f"{100.0 * (was['cycles'] - cycles) / was['cycles']:.1f}% fewer than {was['cycles']}"
        ceiling = ""
        if name in hand and hand[name] is not None:
            hr1, hc = hand[name]
            ceiling = f"  by hand {hc} ({cycles / hc:.2f}x)"
            if hr1 != r1:
                note += f"  (by hand R1 {hr1})"
                ok = False
        rows.append(f"  {name:12s} {cycles:9d} cycles  R1 {r1}{ceiling}  {note}")
    print("==> The Action benchmarks (apps/bench), in psim:")
    for r in rows:
        print(r)
    if update and ok:
        json.dump(new, open(RECORD, "w"), indent=2, sort_keys=True)
        open(RECORD, "a").write("\n")
        print("==> Recorded in apps/bench/action_bench.json")
    if not ok:
        print("[FAIL] bench-action: a result changed or a benchmark got slower")
        return 1
    print("[PASS] bench-action")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
