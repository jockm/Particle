#!/usr/bin/env python3
"""Compare the Action compiler against the Dart compiler end-to-end by
compiling programs, assembling with Action pasm, and running in Action psim."""

import os
import re
import subprocess
import sys

CASES = [
    ("add_call", "u32 add(u32 a, u32 b) { return a + b; }\nu32 main() { u32 r = add(20, 22); return r; }\n", 42),
    ("for_sum", "u32 main() { u32 s = 0; for (u32 i : 0..10) { s = s + i; } return s; }\n", 45),
    ("for_step", "u32 main() { u32 s = 0; for (u32 i : 0..10: 2) { s = s + i; } return s; }\n", 20),
    ("for_break_continue", "u32 main() { u32 s = 0; for (u32 i : 0..10) { if (i == 3) continue; if (i == 7) break; s = s + i; } return s; }\n", 18),
    ("while_loop", "u32 main() { u32 i = 0; u32 s = 0; while (i <= 5) { s = s + i; i++; } return s; }\n", 15),
    ("logic_cmp", "u32 main() { u32 a = 5; u32 b = 10; if (a >= 5 && b <= 10) return 7; return 1; }\n", 7),
    ("logic_or", "u32 main() { u32 a = 1; if (a == 2 || a == 1) return 9; return 0; }\n", 9),
    ("compound_assign", "u32 main() { u32 x = 10; x += 5; x *= 2; x -= 3; return x; }\n", 27),
    ("switch_basic", "u32 main() { u32 x = 2; u32 r = 0; switch (x) { case 1: r = 10; case 2: r = 22; default: r = 99; } return r; }\n", 22),
    ("switch_stacked", "u32 main() { u32 x = 3; u32 r = 0; switch (x) { case 2: case 3: r = 33; default: r = 99; } return r; }\n", 33),
    ("global_init", "u32 base = 40;\nu32 main() { base += 2; return base; }\n", 42),
    ("defer_lifo", "u32 g = 0;\nu32 main() { defer g = g * 10 + 1; defer g = g * 10 + 2; g = 3; return g; }\n", 3),
    ("defer_global", "u32 g = 0;\nvoid work() { defer g = g * 10 + 1; defer g = g * 10 + 2; g = 3; }\nu32 main() { work(); return g; }\n", 321),
    ("char_lit", "u32 main() { return 'A' + '\\n'; }\n", 75),
    ("unary_ops", "u32 main() { u32 x = 5; bool y = !false; if (y) return x + 1; return 0; }\n", 6),
    ("array_rw", "u32 main() { u32 a[4]; a[0] = 10; a[1] = 20; a[2] = 12; return a[0] + a[1] + a[2]; }\n", 42),
    ("array_len", "u32 main() { u32 a[7]; return a.len; }\n", 7),
    ("struct_rw", "type Point { u32 x; u32 y; }\nu32 main() { Point p; p.x = 19; p.y = 23; return p.x + p.y; }\n", 42),
    ("string_lit", "u32 useStr(string s) { return 42; }\nu32 main() { return useStr(\"hi\"); }\n", 42),
    ("enum_vals", "enum Mode { IDLE, RUN = 5, STOP }\nu32 main() { return IDLE + RUN + STOP; }\n", 11),
    ("const_fold", "const u32 BASE = 40;\nu32 main() { return BASE + 2; }\n", 42),
    ("sizeof_type", "type Vec { u32 x; u32 y; u32 z; }\nu32 main() { return sizeof(Vec) + sizeof(u16); }\n", 14),
    ("inline_asm", "u32 main() { u32 r = 0; asm(\"LD R1, 9\"); asm(\"TRAP 0\"); return r; }\n", 9),
    ("recursive_fib", "u32 fib(u32 n) { if (n <= 1) return n; return fib(n - 1) + fib(n - 2); }\nu32 main() { return fib(8); }\n", 21),
    ("nested_calls", "u32 dbl(u32 x) { return x * 2; }\nu32 inc(u32 x) { return x + 1; }\nu32 main() { return inc(dbl(inc(10))); }\n", 23),
    ("heap_create", "type Box { u32 v; }\nu32 main() { Box b = Box.create(); if (b.exists()) return 42; return 0; }\n", 42),
    ("ref_unset", "type Box { u32 v; }\nu32 main() { Box b = Box.create(); b.unset(); if (b.exists()) return 1; return 42; }\n", 42),
    ("array_bounds_ok", "u32 main() { u32 a[3]; a[2] = 42; return a[2]; }\n", 42),
    ("tuple_return", "(u32, u32) pair() { return (19, 23); }\nu32 main() { (u32 a, u32 b) = pair(); return a + b; }\n", 42),
    ("tuple_discard", "(u32, u32) pair() { return (42, 99); }\nu32 main() { (u32 a, _) = pair(); return a; }\n", 42),
    ("tuple_3", "(u32, u32, u32) triple() { return (10, 20, 12); }\nu32 main() { (u32 a, u32 b, u32 c) = triple(); return a + b + c; }\n", 42),
    ("method_call", "type Counter { u32 n; }\nu32 Counter.get() { return this.n; }\nu32 main() { Counter c; c.n = 42; return c.get(); }\n", 42),
    ("method_mutate", "type Counter { u32 n; }\nvoid Counter.add(u32 d) { this.n = this.n + d; }\nu32 Counter.get() { return this.n; }\nu32 main() { Counter c; c.n = 30; c.add(12); return c.get(); }\n", 42),
    ("method_compound", "type Counter { u32 n; }\nvoid Counter.addTwo(u32 a, u32 b) { this.n += a * b; }\nu32 main() { Counter c; c.n = 6; c.addTwo(3, 12); return c.n; }\n", 42),
    ("method_result", "type Counter { u32 n; }\nu32 Counter.get() { return this.n; }\nu32 twice(u32 v) { return v * 2; }\nu32 main() { Counter c; c.n = 21; return twice(c.get()); }\n", 42),
    ("method_heap", "type Counter { u32 n; }\nvoid Counter.add(u32 d) { this.n += d; }\nu32 Counter.get() { return this.n; }\nu32 main() { Counter c = Counter.create(); c.n = 30; c.add(12); return c.get(); }\n", 42),
]


def run(cmd):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def run_case(name, src, want_r1, act_bin, pasm_bin, psim_bin, work):
    act_file = os.path.join(work, f"{name}.act")
    asm_file = os.path.join(work, f"{name}.asm")
    bin_file = os.path.join(work, f"{name}.bin")
    with open(act_file, "w", encoding="ascii") as f:
        f.write(src)

    r = run([act_bin, act_file, "-o", asm_file])
    if r.returncode != 0:
        print(f"FAIL [{name}]: action compile failed:\n{r.stderr}")
        return False

    r = run([pasm_bin, asm_file, "-o", bin_file])
    if r.returncode != 0:
        print(f"FAIL [{name}]: pasm failed:\n{r.stdout}{r.stderr}")
        return False

    r = run([psim_bin, bin_file, "--registers"])
    if r.returncode != 0:
        print(f"FAIL [{name}]: psim failed (exit {r.returncode}):\n{r.stdout}{r.stderr}")
        return False

    m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r.stdout)
    if not m:
        print(f"FAIL [{name}]: no R1 in psim output:\n{r.stdout}")
        return False
    got = int(m.group(1), 16)
    if got != want_r1:
        print(f"FAIL [{name}]: R1 got {got}, want {want_r1}")
        return False
    print(f"  ok  {name} (R1={got})")
    return True


def main():
    if len(sys.argv) != 5:
        print("usage: port_test.py <action> <pasm> <psim> <work_dir>", file=sys.stderr)
        return 2
    act_bin, pasm_bin, psim_bin, work = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
    os.makedirs(work, exist_ok=True)
    ok = True
    for name, src, want in CASES:
        ok &= run_case(name, src, want, act_bin, pasm_bin, psim_bin, work)
    # Multi-file compilation test
    lib_file = os.path.join(work, "multi_lib.act")
    main_file = os.path.join(work, "multi_main.act")
    asm_file = os.path.join(work, "multi.asm")
    bin_file = os.path.join(work, "multi.bin")
    with open(lib_file, "w", encoding="ascii") as f:
        f.write("u32 helper(u32 x) { return x + 12; }\n")
    with open(main_file, "w", encoding="ascii") as f:
        f.write("u32 main() { return helper(30); }\n")
    r = run([act_bin, lib_file, main_file, "-o", asm_file])
    if r.returncode != 0:
        print(f"FAIL [multi_file]: action compile failed:\n{r.stderr}")
        ok = False
    else:
        r = run([pasm_bin, asm_file, "-o", bin_file])
        if r.returncode != 0:
            print(f"FAIL [multi_file]: pasm failed:\n{r.stdout}{r.stderr}")
            ok = False
        else:
            r = run([psim_bin, bin_file, "--registers"])
            m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r.stdout)
            if r.returncode != 0 or not m or int(m.group(1), 16) != 42:
                print(f"FAIL [multi_file]: unexpected psim result:\n{r.stdout}{r.stderr}")
                ok = False
            else:
                print("  ok  multi_file (R1=42)")
    # -I include + import "file.act" test
    inc_dir = os.path.join(work, "inc")
    os.makedirs(inc_dir, exist_ok=True)
    with open(os.path.join(inc_dir, "defs.act"), "w", encoding="ascii") as f:
        f.write("const u32 INC_VAL = 35;\n")
    imp_main = os.path.join(work, "imp_main.act")
    imp_asm = os.path.join(work, "imp.asm")
    imp_bin = os.path.join(work, "imp.bin")
    with open(imp_main, "w", encoding="ascii") as f:
        f.write("import \"defs.act\";\nu32 main() { return INC_VAL + 7; }\n")
    r = run([act_bin, "-I", inc_dir, imp_main, "-o", imp_asm])
    if r.returncode != 0:
        print(f"FAIL [import_file]: action compile failed:\n{r.stderr}")
        ok = False
    else:
        r = run([pasm_bin, imp_asm, "-o", imp_bin])
        r2 = run([psim_bin, imp_bin, "--registers"]) if r.returncode == 0 else r
        m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r2.stdout)
        if r2.returncode != 0 or not m or int(m.group(1), 16) != 42:
            print(f"FAIL [import_file]: unexpected result:\n{r2.stdout}{r2.stderr}")
            ok = False
        else:
            print("  ok  import_file (R1=42)")
    # -D define test
    def_main = os.path.join(work, "def_main.act")
    def_asm = os.path.join(work, "def.asm")
    def_bin = os.path.join(work, "def.bin")
    with open(def_main, "w", encoding="ascii") as f:
        f.write("u32 main() { return ANSWER; }\n")
    r = run([act_bin, "-D", "ANSWER=42", def_main, "-o", def_asm])
    if r.returncode != 0:
        print(f"FAIL [define_flag]: action compile failed:\n{r.stderr}")
        ok = False
    else:
        r = run([pasm_bin, def_asm, "-o", def_bin])
        r2 = run([psim_bin, def_bin, "--registers"]) if r.returncode == 0 else r
        m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r2.stdout)
        if r2.returncode != 0 or not m or int(m.group(1), 16) != 42:
            print(f"FAIL [define_flag]: unexpected result:\n{r2.stdout}{r2.stderr}")
            ok = False
        else:
            print("  ok  define_flag (R1=42)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
