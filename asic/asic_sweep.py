#!/usr/bin/env python3
# ==============================================================================
# File: asic/asic_sweep.py
# Description: The summary of make asic-sweep: one design's ORFS runs on
#              several platforms, as a table and then each run's report and
#              worst register-to-register paths.
# ==============================================================================
#
#   python3 asic/asic_sweep.py <design> <orfs work dir> <variant> <platform>...
#
# For each platform, from <work>/logs/<platform>/<design>/<variant>: fmax
# (overall, and register to register once make asic-paths has run), the
# design's area and utilization, total power and the router's violations; a
# run that didn't finish says so. Then each run's full asic_report.py output
# and the head of its paths.log's register-to-register list.

import io
import os
import re
import sys
from contextlib import redirect_stdout

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asic_report  # noqa: E402


def facts(work, platform, design, variant):
    logs = os.path.join(work, "logs", platform, design, variant)
    rep = asic_report.read(os.path.join(logs, "6_report.log"))
    if rep is None:
        return None
    # fmax and power are in the finish report, in current ORFS
    rep += asic_report.read(os.path.join(work, "reports", platform, design, variant,
                                         "6_finish.rpt")) or ""
    out = {}
    m = re.search(r"fmax\s*=\s*([0-9.]+)", rep)
    out["fmax"] = f"{float(m.group(1)):.0f}" if m else "?"
    m = re.search(r"Design area\s+([0-9.]+)\s+um\^2\s+([0-9.]+)%", rep)
    out["area"] = f"{float(m.group(1)):,.0f} um^2 ({m.group(2)}%)" if m else "?"
    totals = re.findall(r"^\s*Total\s+[0-9.eE+-]+\s+[0-9.eE+-]+\s+[0-9.eE+-]+\s+([0-9.eE+-]+)\s+100",
                        rep, re.MULTILINE)
    out["power"] = f"{float(totals[-1]) * 1000:.1f} mW" if totals else "?"
    route = asic_report.read(os.path.join(logs, "5_2_route.log")) or ""
    viol = re.findall(r"Number of violations = (\d+)", route)
    out["drc"] = viol[-1] if viol else "?"
    paths = asic_report.read(os.path.join(logs, "paths.log"))
    r2r = asic_report.reg_to_reg(paths, platform) if paths else None
    out["r2r"] = f"{r2r[2]:.0f}" if r2r else "?"
    return out


def main():
    if len(sys.argv) < 5:
        print("usage: asic_sweep.py <design> <orfs work dir> <variant> <platform>...")
        return 2
    design, work, variant, platforms = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
    rows = [("Platform", "Fmax MHz", "Reg-to-reg MHz", "Area", "Power", "DRC")]
    for p in platforms:
        f = facts(work, p, design, variant)
        if f is None:
            rows.append((p, "did not finish", "", "", "", ""))
        else:
            rows.append((p, f["fmax"], f["r2r"], f["area"], f["power"], f["drc"]))
    widths = [max(len(r[i]) for r in rows) for i in range(len(rows[0]))]
    print(f"{design} ({variant})")
    for r in rows:
        print("  " + "  ".join(c.ljust(w) for c, w in zip(r, widths)).rstrip())
    for p in platforms:
        print()
        buf = io.StringIO()
        with redirect_stdout(buf):
            asic_report.main_for(p, design, work, variant)
        print(buf.getvalue().rstrip())
        paths = asic_report.read(os.path.join(work, "logs", p, design, variant, "paths.log"))
        if paths:
            i = paths.find("=== 2. The 30 worst register-to-register endpoints")
            if i >= 0:
                print("  " + "\n  ".join(paths[i:].splitlines()[:13]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
