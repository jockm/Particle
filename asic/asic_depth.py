#!/usr/bin/env python3
# ==============================================================================
# File: asic/asic_depth.py
# Description: A quick timing check of a core without place and route (make
#              asic-depth, step D, 588): the logic delay of its worst
#              register-to-register paths, on a platform's standard cells.
# ==============================================================================
#
#   python3 asic/asic_depth.py <netlist.json> <cells.lib> [--top N] [--paths N]
#       [--wire-ff F] [--scale K] [--overhead NS]
#
# <netlist.json> is Yosys's write_json of the core synthesized and mapped onto
# the platform's cells by ABC (asic/asic_depth.ys, which the Makefile runs).
# Flip-flops are Yosys's own $_*DFF*_ cells; macros are black boxes. Every
# flip-flop output and macro output starts a path, every flip-flop input and
# macro input ends one.
#
# The delays come from the liberty file's tables (NLDM): each arc's delay
# and output transition, looked up by its input transition and its load (the
# fanout's input pins, plus --wire-ff per fanout for the wires). The worst of
# rise and fall is kept for every net, so it is pessimistic about unateness
# and ignores placement: a measure of logic depth, not a signoff.
#
# Prints the --top worst endpoints (their arrival, in ns, and where the path
# starts), and the --paths worst paths step by step. Then an estimate of the
# clock: period = --scale x logic + --overhead (flip-flop clock to output and
# setup, clock skew and uncertainty, and the wires the placement adds). The
# defaults are fitted to one IHP SG13G2 run (585: 3.13 ns of logic here,
# 3.95 ns after ORFS); they are rough, and refitted as runs come in.

import argparse
import json
import math
import re
import sys
from collections import defaultdict


# ------------------------------------------------------------------------------
# Liberty: just enough of it
# ------------------------------------------------------------------------------

_TOKEN = re.compile(r'"(?:[^"\\]|\\.)*"|[A-Za-z0-9_.+\-!\[\]:*&|^\'/]+|[(){};,]')


def _tokens(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = text.replace("\\\n", " ")
    for m in _TOKEN.finditer(text):
        yield m.group(0)


class Group:
    __slots__ = ("kind", "args", "attrs", "groups")

    def __init__(self, kind, args):
        self.kind, self.args, self.attrs, self.groups = kind, args, {}, []


def parse_liberty(text):
    toks = list(_tokens(text))
    i = 0
    root = Group("root", [])
    stack = [root]
    while i < len(toks):
        t = toks[i]
        if t == "}":
            stack.pop()
            i += 1
            continue
        name = t
        nxt = toks[i + 1] if i + 1 < len(toks) else ""
        if nxt == ":":
            # simple attribute: name : value ;
            j = i + 2
            val = []
            while j < len(toks) and toks[j] != ";" and toks[j] != "}":
                val.append(toks[j])
                j += 1
            stack[-1].attrs[name] = " ".join(val).strip('"')
            i = j + 1 if j < len(toks) and toks[j] == ";" else j
            continue
        if nxt == "(":
            j = i + 2
            args = []
            while toks[j] != ")":
                if toks[j] != ",":
                    args.append(toks[j].strip('"'))
                j += 1
            j += 1
            if j < len(toks) and toks[j] == "{":
                g = Group(name, args)
                stack[-1].groups.append(g)
                stack.append(g)
                i = j + 1
            else:
                # complex attribute: name (args) ;
                stack[-1].attrs.setdefault(name, args)
                i = j + 1 if j < len(toks) and toks[j] == ";" else j
            continue
        i += 1
    return root


def _floats(s):
    if isinstance(s, list):
        s = ",".join(s)
    return [float(x) for x in re.findall(r"-?[0-9.]+(?:[eE][-+]?[0-9]+)?", s)]


class Table:
    def __init__(self, g, templates):
        tmpl = templates.get(g.args[0] if g.args else "", {})
        self.i1 = _floats(g.attrs["index_1"]) if "index_1" in g.attrs else tmpl.get("index_1", [])
        self.i2 = _floats(g.attrs["index_2"]) if "index_2" in g.attrs else tmpl.get("index_2", [])
        vals = _floats(g.attrs.get("values", []))
        self.var1 = tmpl.get("variable_1", "input_net_transition")
        if self.i2:
            n2 = len(self.i2)
            self.v = [vals[k * n2:(k + 1) * n2] for k in range(len(self.i1))]
        else:
            self.v = [[x] for x in vals]
            self.i2 = [0.0]
        if not self.i1:
            self.i1 = [0.0]
            self.v = [self.v[0] if self.v else [0.0]]

    @staticmethod
    def _seg(axis, x):
        if len(axis) == 1:
            return 0, 0, 0.0
        k = 0
        while k < len(axis) - 2 and x > axis[k + 1]:
            k += 1
        a, b = axis[k], axis[k + 1]
        return k, k + 1, (x - a) / (b - a) if b != a else 0.0

    def at(self, slew, load):
        x, y = (slew, load) if self.var1.startswith("input") else (load, slew)
        i0, i1, fi = self._seg(self.i1, x)
        j0, j1, fj = self._seg(self.i2, y)
        v = self.v

        def g(i, j):
            return v[i][j] if j < len(v[i]) else v[i][-1]
        a = g(i0, j0) + (g(i0, j1) - g(i0, j0)) * fj
        b = g(i1, j0) + (g(i1, j1) - g(i1, j0)) * fj
        return a + (b - a) * fi


class Cell:
    def __init__(self):
        self.inputs = {}   # pin -> capacitance
        self.outputs = {}  # pin -> [(related, delay tables, transition tables)]


def load_cells(path):
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        lib = parse_liberty(f.read())
    libg = next(g for g in lib.groups if g.kind == "library")
    templates = {}
    for g in libg.groups:
        if g.kind == "lu_table_template" and g.args:
            templates[g.args[0]] = {
                "variable_1": g.attrs.get("variable_1", "input_net_transition"),
                "index_1": _floats(g.attrs["index_1"]) if "index_1" in g.attrs else [],
                "index_2": _floats(g.attrs["index_2"]) if "index_2" in g.attrs else [],
            }
    tscale = 1.0
    tu = libg.attrs.get("time_unit", "1ns").lower()
    if tu.endswith("ps"):
        tscale = 1e-3 * _floats(tu)[0] if _floats(tu) else 1e-3
    elif tu.endswith("ns"):
        tscale = _floats(tu)[0] if _floats(tu) else 1.0
    cap = libg.attrs.get("capacitive_load_unit", ["1", "pf"])
    cscale = 1.0  # to the library's own load unit: loads are given in it
    cells = {}
    for cg in libg.groups:
        if cg.kind != "cell" or not cg.args:
            continue
        c = Cell()
        for pg in cg.groups:
            if pg.kind not in ("pin", "bus"):
                continue
            pins = [pg] if pg.kind == "pin" else [g for g in pg.groups if g.kind == "pin"]
            for p in pins:
                name = p.args[0] if p.args else ""
                d = p.attrs.get("direction", "")
                if d == "input":
                    c.inputs[name] = float(p.attrs.get("capacitance", "0") or 0)
                elif d == "output":
                    arcs = []
                    for t in p.groups:
                        if t.kind != "timing":
                            continue
                        tt = t.attrs.get("timing_type", "combinational")
                        if tt not in ("combinational", "combinational_rise", "combinational_fall"):
                            continue
                        rel = t.attrs.get("related_pin", "")
                        dl = [Table(g, templates) for g in t.groups if g.kind in ("cell_rise", "cell_fall")]
                        tr = [Table(g, templates) for g in t.groups if g.kind in ("rise_transition", "fall_transition")]
                        for r in rel.split():
                            arcs.append((r, dl, tr))
                    c.outputs[name] = arcs
        cells[cg.args[0]] = c
    return cells, tscale, cap, cscale


# ------------------------------------------------------------------------------
# The netlist and its arrival times
# ------------------------------------------------------------------------------

def _is_ff(t):
    return t.startswith("$_") and ("DFF" in t or "DLATCH" in t or "SR_" in t)


# Yosys's own gates (--levels: a netlist mapped by abc -g): a level each, a
# 2-to-1 mux and XOR/XNOR one and a half
_GATE_LEVELS = {
    "$_NOT_": 0.5, "$_BUF_": 0.0, "$_AND_": 1, "$_NAND_": 1, "$_OR_": 1,
    "$_NOR_": 1, "$_ANDNOT_": 1, "$_ORNOT_": 1, "$_XOR_": 1.5, "$_XNOR_": 1.5,
    "$_MUX_": 1.5, "$_NMUX_": 1.5, "$_AOI3_": 1.5, "$_OAI3_": 1.5,
    "$_AOI4_": 1.5, "$_OAI4_": 1.5,
}


class _GateCell:
    """A Yosys gate as a cell of fixed delay (its inputs to Y)."""

    def __init__(self, delay):
        self.inputs = {p: 0.0 for p in "ABCDS"}
        self.outputs = {"Y": [(p, [_Const(delay)], []) for p in "ABCDS"]}


class _Const:
    def __init__(self, v):
        self.v = v

    def at(self, slew, load):
        return self.v


class _LutCell:
    """An AIG node from abc -script +strash;...;balance (a 2-input $lut)."""

    def __init__(self):
        self.inputs = {"A": 0.0}
        self.outputs = {"Y": [("A", [_Const(1.0)], [])]}


def gate_cells():
    c = {t: _GateCell(d) for t, d in _GATE_LEVELS.items()}
    c["$lut"] = _LutCell()
    return c


def analyse(netlist, cells, tscale, wire_ff, unit_ff):
    mod = None
    for name, m in netlist["modules"].items():
        if m.get("attributes", {}).get("top") in (1, "1", "00000000000000000000000000000001"):
            mod = m
    if mod is None:
        mod = max(netlist["modules"].values(), key=lambda m: len(m.get("cells", {})))
    # A name for each net bit
    names = {}
    for n, info in mod.get("netnames", {}).items():
        hidden = info.get("hide_name", 0)
        for k, b in enumerate(info["bits"]):
            if isinstance(b, str):
                continue
            nm = n if len(info["bits"]) == 1 else f"{n}[{k}]"
            old = names.get(b)
            if old is None or (old[0] and not hidden) or (old[0] == hidden and len(nm) < len(old[1])):
                names[b] = (hidden, nm)
    names = {b: v[1].lstrip("\\") for b, v in names.items()}

    drivers = {}            # bit -> (cell, out pin)
    sinks = defaultdict(list)  # bit -> [(cell, in pin)]
    starts = {}             # bit -> kind of start
    ends = []               # (bit, cell, pin, kind)
    for cname, c in mod["cells"].items():
        t = c["type"]
        dirs = c.get("port_directions", {})
        conn = c["connections"]
        if _is_ff(t):
            q = [b for b in conn.get("Q", []) if not isinstance(b, str)]
            for p, bits in conn.items():
                for b in bits:
                    if isinstance(b, str):
                        continue
                    if p == "Q":
                        starts[b] = "ff"
                    else:
                        # named by the register it ends at (its output's name)
                        ends.append((b, cname, p if p == "D" else p, "ff", q[0] if q else None))
            continue
        lc = cells.get(t)
        if lc is None:
            # a macro (black box) or anything the library doesn't know
            for p, bits in conn.items():
                for b in bits:
                    if isinstance(b, str):
                        continue
                    if dirs.get(p) == "output":
                        starts[b] = "macro " + t
                    else:
                        ends.append((b, cname, p, "macro " + t, None))
            continue
        for p, bits in conn.items():
            for b in bits:
                if isinstance(b, str):
                    continue
                if p in lc.outputs:
                    drivers[b] = (cname, p)
                else:
                    sinks[b].append((cname, p))
    for pname, port in mod.get("ports", {}).items():
        for b in port["bits"]:
            if isinstance(b, str):
                continue
            if port["direction"] == "input":
                starts[b] = "input"
            else:
                ends.append((b, None, pname, "output", None))

    def load(b):
        s = sinks.get(b, [])
        tot = 0.0
        for cn, p in s:
            lc = cells.get(mod["cells"][cn]["type"])
            if lc:
                tot += lc.inputs.get(p, 0.0)
        return tot + wire_ff * max(1, len(s)) / unit_ff

    arr, slew, prev = {}, {}, {}
    for b in starts:
        arr[b], slew[b], prev[b] = 0.0, 0.0, None
    # Topological order over the library cells
    pending = {}
    ready = []
    cell_in = {}
    for cn, c in mod["cells"].items():
        lc = cells.get(c["type"])
        if lc is None or _is_ff(c["type"]):
            continue
        ins = [(p, b) for p, bits in c["connections"].items() if p in lc.inputs
               for b in bits if not isinstance(b, str)]
        cell_in[cn] = ins
        pending[cn] = sum(1 for _, b in ins if b in drivers)
        if pending[cn] == 0:
            ready.append(cn)
    users = defaultdict(list)
    for cn, ins in cell_in.items():
        for _, b in ins:
            if b in drivers:
                users[b].append(cn)
    done = 0
    while ready:
        cn = ready.pop()
        done += 1
        c = mod["cells"][cn]
        lc = cells[c["type"]]
        conn = c["connections"]
        for op, arcs in lc.outputs.items():
            for ob in conn.get(op, []):
                if isinstance(ob, str):
                    continue
                L = load(ob)
                best, bslew, bfrom = 0.0, 0.0, None
                for rel, dl, tr in arcs:
                    for ib in conn.get(rel, []):
                        if isinstance(ib, str):
                            continue
                        a0, s0 = arr.get(ib, 0.0), slew.get(ib, 0.0)
                        d = max((t.at(s0, L) for t in dl), default=0.0) * tscale
                        s = max((t.at(s0, L) for t in tr), default=0.0)
                        if a0 + d > best or bfrom is None:
                            best, bslew, bfrom = a0 + d, s, ib
                arr[ob], slew[ob], prev[ob] = best, bslew, (bfrom, c["type"], best)
                for u in users.get(ob, []):
                    pending[u] -= 1
                    if pending[u] == 0:
                        ready.append(u)
    loops = len(cell_in) - done
    return mod, names, arr, prev, ends, starts, loops


def trace(b, prev, names):
    steps = []
    while b is not None and prev.get(b) is not None:
        frm, ctype, at = prev[b]
        steps.append((names.get(b, f"n{b}"), ctype, at))
        b = frm
    steps.append((names.get(b, f"n{b}"), "start", 0.0))
    return list(reversed(steps)), b


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("netlist")
    ap.add_argument("liberty", nargs="?", default="")
    ap.add_argument("--levels", action="store_true",
                    help="the netlist is in Yosys's gates (abc -g): gate levels, not ns")
    ap.add_argument("--top", type=int, default=30)
    ap.add_argument("--paths", type=int, default=3)
    ap.add_argument("--wire-ff", type=float, default=1.0)
    ap.add_argument("--scale", type=float, default=1.1)
    ap.add_argument("--overhead", type=float, default=0.55)
    ap.add_argument("--title", default="")
    ap.add_argument("--groups", type=float, default=None,
                    help="also the endpoints over this, grouped by register")
    ap.add_argument("--budget", type=float, default=None,
                    help="fail (exit 1) if worst logic delay exceeds this (ns)")
    a = ap.parse_args()
    if a.levels:
        cells, tscale, unit_ff = gate_cells(), 1.0, 1.0
        a.wire_ff = 0.0
    else:
        cells, tscale, cap, _ = load_cells(a.liberty)
        unit = str(cap[1] if isinstance(cap, list) and len(cap) > 1 else "pf").lower()
        unit_ff = 1000.0 if unit.startswith("pf") else 1.0
    with open(a.netlist) as f:
        net = json.load(f)
    mod, names, arr, prev, ends, starts, loops = analyse(net, cells, tscale, a.wire_ff, unit_ff)
    if loops:
        print(f"  ({loops} cells in combinational loops left out)")
    rows = []
    for b, cn, pin, kind, q in ends:
        if b not in arr:
            continue
        steps, sb = trace(b, prev, names)
        if q is not None:
            end = names.get(q, f"n{q}") + ("" if pin == "D" else f" ({pin})")
        elif kind.startswith("macro"):
            end = f"{cn}.{pin}"
        else:
            end = names.get(b, f"n{b}")
        rows.append((arr[b], end, steps[0][0], starts.get(sb, "?"), kind, b))
    rows.sort(key=lambda r: -r[0])
    seen, uniq = set(), []
    for r in rows:
        if r[1] in seen:
            continue
        seen.add(r[1])
        uniq.append(r)
    print(f"=== Logic depth{(': ' + a.title) if a.title else ''} ===")
    if not uniq:
        print("  no paths found")
        return 1
    worst = uniq[0][0]
    if a.levels:
        print(f"  Deepest logic: {worst:.1f} gate levels (a 2-input gate 1, XOR and a mux 1.5)")
        print(f"\n  The {a.top} deepest endpoints (gate levels; start -> end)")
    else:
        est = a.scale * worst + a.overhead
        print(f"  Worst logic path: {worst:.3f} ns  ->  estimated period {est:.2f} ns, "
              f"{1000.0 / est:.0f} MHz (period = {a.scale:g} x logic + {a.overhead:g} ns; rough)")
        print(f"\n  The {a.top} worst endpoints (ns of logic; start -> end)")
    for t, end, start, skind, ekind, _ in uniq[:a.top]:
        tag = "" if skind == "ff" and ekind == "ff" else f"  [{skind} -> {ekind}]"
        print(f"  {t:7.3f}  {start} -> {end}{tag}")
    if a.groups is not None:
        groups = {}
        for t, end, start, skind, ekind, b in uniq:
            if t <= a.groups:
                break
            def stem(n):
                n = re.sub(r"\[\d+\]", "", n)
                return re.sub(r"\d+$", "", n)
            k = stem(end)
            if k not in groups:
                groups[k] = [t, 0, stem(start)]
            groups[k][1] += 1
        print(f"\n  Endpoints over {a.groups:g}, by register: "
              f"{sum(g[1] for g in groups.values())}")
        for k, (t, n, st) in groups.items():
            print(f"  {t:7.2f} {n:5d}  {k}  (from {st})")
    for t, end, start, skind, ekind, b in uniq[:a.paths]:
        steps, _ = trace(b, prev, names)
        print(f"\n  Path to {end} ({t:.3f} ns)")
        last = 0.0
        for nm, ctype, at in steps:
            print(f"    {at:7.3f} {at - last:+6.3f}  {ctype:22s} {nm}")
            last = at
    if a.budget is not None:
        over = sum(1 for r in uniq if r[0] > a.budget)
        if worst <= a.budget:
            print(f"\n  BUDGET PASS: worst {worst:.3f} <= {a.budget:.3f} (0 endpoints over)")
        else:
            print(f"\n  BUDGET FAIL: worst {worst:.3f} > {a.budget:.3f} ({over} endpoints over)")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
