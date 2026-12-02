#!/usr/bin/env python3
# ==============================================================================
# File: asic/asic_report.py
# Description: Summarises a finished ORFS run (make asic-report). Adapted from
#              MicroRISC4's tools/check_orfs_config.py --report.
# ==============================================================================
#
#   python3 asic/asic_report.py <platform> <design> [<orfs work dir> [<variant>]]
#
# Prints, from <work>/{logs,reports}/<platform>/<design>/<variant> (variant
# default base, ORFS's FLOW_VARIANT): the design's
# area and power, the clock's minimum period and fmax, the worst slack and
# total negative slack, the router's violations, and the worst setup path:
# where it starts and ends, its arrival time, and its slowest steps.

import os
import re
import sys


def read(path):
    try:
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            return f.read()
    except OSError:
        return None


def summary_lines(text):
    pat = re.compile(
        r"Design area|^\s*Total\s+[0-9.eE+-]+\s+[0-9.eE+-]+|period_min|fmax|worst slack|^tns|^wns|"
        r"\btns\b|\bwns\b",
        re.IGNORECASE,
    )
    seen = set()
    for line in text.splitlines():
        if pat.search(line):
            s = line.strip()
            if s and s not in seen:
                seen.add(s)
                yield s


def worst_setup_path(text):
    """The first 'Path Type: max' report: start, end, arrival, slack, and the
    steps with the largest delays."""
    i = text.find("Path Type: max")
    if i < 0:
        return None
    start = text.rfind("Startpoint:", 0, i)
    block = text[start if start >= 0 else i:]
    end = block.find("slack")
    end = block.find("\n", end) if end >= 0 else len(block)
    block = block[:end]
    out = []
    for key in ("Startpoint:", "Endpoint:"):
        m = re.search(re.escape(key) + r".*", block)
        if m:
            out.append(m.group(0).strip())
    m = re.search(r"^\s*([0-9.]+)\s+data arrival time", block, re.MULTILINE)
    if m:
        out.append("data arrival time " + m.group(1))
    m = re.search(r"^\s*(-?[0-9.]+)\s+slack.*", block, re.MULTILINE)
    if m:
        out.append(m.group(0).strip())
    # Steps: lines of a report_checks path with a delay and a time column
    steps = []
    step = re.compile(r"^\s*(?:[0-9.]+\s+){0,3}([0-9.]+)\s+([0-9.]+)\s+[\^v]\s+(\S+)\s*(\(.*\))?")
    for line in block.splitlines():
        m = step.match(line)
        if m:
            steps.append((float(m.group(1)), m.group(3) + (" " + m.group(4) if m.group(4) else "")))
    if steps:
        out.append("slowest steps (delay ns, pin):")
        for d, pin in sorted(steps, reverse=True)[:8]:
            out.append(f"  {d:6.3f}  {pin}")
    return out


def main():
    if len(sys.argv) < 3:
        print("usage: asic_report.py <platform> <design> [<orfs work dir> [<variant>]]")
        return 2
    platform, design = sys.argv[1], sys.argv[2]
    work = sys.argv[3] if len(sys.argv) > 3 else os.path.join("build", "asic", "orfs")
    variant = sys.argv[4] if len(sys.argv) > 4 else "base"
    logs = os.path.join(work, "logs", platform, design, variant)
    reps = os.path.join(work, "reports", platform, design, variant)
    print(f"=== ASIC report: {platform}/{design} ({variant}) ===")
    found = False
    for path in (os.path.join(logs, "6_report.log"), os.path.join(reps, "6_finish.rpt")):
        text = read(path)
        if text is None:
            continue
        found = True
        for line in summary_lines(text):
            print("  " + line)
    route = read(os.path.join(logs, "5_2_route.log"))
    if route:
        found = True
        last = [l.strip() for l in route.splitlines() if "Number of violations" in l]
        if last:
            print("  " + last[-1])
    finish = read(os.path.join(reps, "6_finish.rpt"))
    if finish:
        path = worst_setup_path(finish)
        if path:
            print("  Worst setup path:")
            for line in path:
                print("    " + line)
    if not found:
        print(f"  No logs or reports under {logs}: has the run finished?")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
