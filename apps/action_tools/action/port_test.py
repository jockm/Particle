#!/usr/bin/env python3
"""Compare the Action compiler against the Dart compiler end-to-end by
compiling programs, assembling with Action pasm, and running in Action psim."""

import os
import re
import shutil
import subprocess
import sys

# apps/action_tools/action/port_test.py: the repository it tests
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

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
    ("u64_add", "u32 main() { u64 a = 0x1_0000_0000; u64 b = 0x2_0000_0000; u64 c = a + b; u32 high = u32(c >> 32); return high + u32(c) + 39; }\n", 42),
    ("u64_mul", "u32 main() { u32 a = 0x10000; u32 b = 5; u64 p = u64(a) * b; u64 q = p >> 16; return u32(q) + 37; }\n", 42),
    ("u64_div", "u32 main() { u64 n = 100; u32 q = u32(n / 7); u32 r = u32(n % 7); return q + r + 26; }\n", 42),
    ("u64_shift_var", "u32 main() { u32 k = 4; u64 v = u64(1) << k; return u32(v) + 26; }\n", 42),
    ("u64_truth", "u32 main() { u64 a = 0x1_0000_0000; u64 z = 0; if (a != 0) { if (z == 0) return 42; } return 1; }\n", 42),
    ("s64_neg", "u32 main() { s64 change = -5; u32 n = 3; change += n; if (change < 0) return 42; return 1; }\n", 42),
    ("u64_func", "u64 twice(u64 v) { return v * 2; }\nu32 main() { u64 r = twice(u64(21)); return u32(r); }\n", 42),
    ("u64_inc", "u32 main() { u64 t = 0xFFFFFFFF; t++; u64 u = t >> 32; return u32(u) + 41; }\n", 42),
    ("u64_widen", "u64 add(u64 a, u32 b) { return a + b; }\nu32 main() { u32 x = 40; return u32(add(2, x)); }\n", 42),
    ("f32_arith", "u32 main() { f32 a = 1.5; f32 b = 2.0; f32 c = a * b; return u32(c) + 39; }\n", 42),
    ("f32_div", "u32 main() { f32 h = f32(6) / 4.0; f32 w = h * 2.0; return u32(w) + 39; }\n", 42),
    ("f32_cmp", "u32 main() { f32 c = 3.0; if (c > 2.0 && c == 3.0) return 42; return 1; }\n", 42),
    ("f32_compound", "u32 main() { f32 x = 2.0; x *= 3.0; x += 1.0; return u32(x) + 35; }\n", 42),
    ("init_runs", "u32 g = 0;\nvoid init() { g = 42; }\nu32 main() { return g; }\n", 42),
    ("string_const", "const string NAME = \"particle\";\nu32 use(string s) { return 42; }\nu32 main() { string buf[16] = NAME; return use(buf); }\n", 42),
    ("string_heap", "string g[] = \"hello\";\nu32 use(string s) { return 42; }\nu32 main() { string t[] = \"hi\"; return use(g); }\n", 42),
    ("string_fixed", "u32 use(string s) { return 42; }\nu32 main() { string m[8] = \"hi\"; return use(m); }\n", 42),
    ("trap_handler", "u32 g = 0;\ntrap(5) counted() { g = 42; }\nu32 main() { trap(5); return g; }\n", 42),
    ("trap_handler_skip", "u32 g = 0;\ntrap(5) counted() { g = 1; }\nu32 main() { trap(6); return 42; }\n", 42),
    # Channels (CSP layer 1): ends, send, receive, count, ready, trySend, tryRecv
    ("chan_send_recv", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); o @= 42; return @i; }\n", 42),
    ("chan_count", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); o @= 7; return i.count(); }\n", 1),
    ("chan_ready_true", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); o @= 7; if (i.ready()) return 7; return 0; }\n", 7),
    ("chan_ready_false", "u32 main() { @u32 i = chan.input(2); if (i.ready()) return 1; return 7; }\n", 7),
    ("chan_try_recv", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); o @= 5; u32 v = 0; bool ok = i.tryRecv(v); if (ok && v == 5) return 7; return 0; }\n", 7),
    ("chan_try_send", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); bool ok = o.trySend(9); u32 v = @i; if (ok && v == 9) return 7; return 0; }\n", 7),
    ("chan_drop", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); o @= 4; o @= 5; @i; u32 n = i.count(); u32 v = @i; return n * 10 + v; }\n", 15),
    ("chan_global", "@u32 g = chan.input(2);\nu32@ h = chan.output(2);\nu32 main() { h @= 21; return @g; }\n", 21),
    ("chan_record", "type Job { u32 id; u32 len; }\nu32 main() { Job@ o = chan.output(2); @Job i = chan.input(2); Job j; j.id = 7; j.len = 9; o @= j; Job r = @i; return r.id * 10 + r.len; }\n", 79),
    ("chan_try_send_full", "type Job { u32 id; u32 len; }\nu32 main() { Job@ o = chan.output(2); @Job i = chan.input(2); Job j; j.id = 3; j.len = 4; for (u32 k : 0..128) { o @= j; } bool a = o.trySend(j); u32 n = i.count(); if (!a && n == 128) return 7; return n; }\n", 7),
    # select (CSP layer 2): cases, guards, default, round robin, break
    ("select_recv", "u32 main() { u32@ o1 = chan.output(1); @u32 i1 = chan.input(1); u32@ o2 = chan.output(2); @u32 i2 = chan.input(2); o2 @= 9; u32 got = 0; select { case u32 v = @i1: got = 100 + v; case u32 v = @i2: got = 200 + v; } return got; }\n", 209),
    ("select_default", "u32 main() { @u32 i2 = chan.input(2); u32 got = 0; select { case u32 v = @i2: got = 1; default: got = 7; } return got; }\n", 7),
    ("select_guard", "u32 main() { u32@ o1 = chan.output(1); @u32 i1 = chan.input(1); u32@ o2 = chan.output(2); @u32 i2 = chan.input(2); o1 @= 4; o2 @= 5; bool take2 = false; u32 got = 0; select { case u32 v = @i1 if (take2): got = 100 + v; case u32 v = @i2 if (!take2): got = 200 + v; } return got; }\n", 205),
    ("select_send", "u32 main() { u32@ o2 = chan.output(2); @u32 i2 = chan.input(2); select { case o2 @= 11: return 3; } return 0; }\n", 3),
    ("select_drop", "u32 main() { u32@ o2 = chan.output(2); @u32 i2 = chan.input(2); o2 @= 4; o2 @= 5; select { case @i2: ; } u32 n = i2.count(); u32 v = @i2; return n * 10 + v; }\n", 15),
    ("select_roundrobin", "u32 main() { u32@ oa = chan.output(1); u32@ ob = chan.output(2); @u32 ia = chan.input(1); @u32 ib = chan.input(2); oa @= 1; ob @= 2; u32 a = 0; u32 b = 0; for (u32 k : 0..2) { select { case u32 v = @ia: a = v; case u32 v = @ib: b = v; } } return a * 10 + b; }\n", 12),
    ("select_record", "type Job { u32 id; u32 len; }\nu32 main() { Job@ o = chan.output(2); @Job i = chan.input(2); Job j; j.id = 7; j.len = 9; o @= j; u32 got = 0; select { case Job r = @i: got = r.id * 10 + r.len; } return got; }\n", 79),
    ("select_break", "u32 main() { u32@ o = chan.output(2); @u32 i = chan.input(2); u32 total = 0; for (u32 k : 0..3) { o @= k + 1; select { case u32 v = @i: select { case u32 w = @i: total = total + 100; default: total = total + v; } break; default: total = total + 50; } } return total; }\n", 6),
    ("select_global", "@u32 g = chan.input(2);\nu32 main() { u32@ o = chan.output(2); o @= 6; u32 got = 0; u32 x = 0; select { case x = @g: got = 60 + x; } return got; }\n", 66),
]


def run(cmd, cwd=None, env=None):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                          cwd=cwd, env=env)


def write_file(path, text):
    folder = os.path.dirname(path)
    if folder:
        os.makedirs(folder, exist_ok=True)
    with open(path, "w", encoding="ascii") as f:
        f.write(text)


def write_module(folder, name, requires=None):
    req = ""
    if requires:
        items = ",\n".join(f'      "{p}": {{ {v} }}' for p, v in requires.items())
        req = ',\n    "requires": {\n' + items + "\n    }"
    write_file(os.path.join(folder, "action.json"),
               '{\n  "action": {\n    "module": {\n      "name": "%s"\n    }%s\n  }\n}\n' % (name, req))


def compile_run(name, act_args, want_r1, act_bin, pasm_bin, psim_bin, work,
                env=None, cwd=None, want_asm=None):
    asm_file = os.path.join(work, f"{name}.asm")
    bin_file = os.path.join(work, f"{name}.bin")
    r = run([act_bin] + act_args + ["-o", asm_file], cwd=cwd, env=env)
    if r.returncode != 0:
        print(f"FAIL [{name}]: action compile failed:\n{r.stdout}{r.stderr}")
        return False
    if want_asm is not None:
        with open(asm_file, encoding="ascii") as f:
            if want_asm not in f.read():
                print(f"FAIL [{name}]: '{want_asm}' is not in the assembly")
                return False
    r = run([pasm_bin, asm_file, "-o", bin_file])
    if r.returncode != 0:
        print(f"FAIL [{name}]: pasm failed:\n{r.stdout}{r.stderr}")
        return False
    r = run([psim_bin, bin_file, "--registers"])
    m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r.stdout)
    if r.returncode != 0 or not m or int(m.group(1), 16) != want_r1:
        print(f"FAIL [{name}]: unexpected result:\n{r.stdout}{r.stderr}")
        return False
    print(f"  ok  {name} (R1={want_r1})")
    return True


def driver_source():
    """A `--type driver` source: the driver interface's fifteen calls
    (lib/particleman/device/driver), each with the signature it declares."""
    return """package main;

import "github.com/jockm/Particle/lib/particleman/device";

pub u32 describe(device.DeviceDescription d) { return 0; }

pub (device.DeviceHandle, u32) open(string name, u32 flags, u32 entryType, u32 now) {
    device.DeviceHandle h;
    return (h, 0);
}

pub u32 close(device.DeviceHandle h) { return 0; }

pub (u32, u32) read(device.DeviceHandle h, u8 buffer[]) { return (0, 0); }

pub (u32, u32) write(device.DeviceHandle h, u8 buffer[], u32 now) { return (0, 0); }

pub (u32, u32) position(device.DeviceHandle h) { return (0, 0); }

pub (u32, u32) relocate(device.DeviceHandle h, u32 to) { return (0, 0); }

pub (u32, u32) readEntry(device.DeviceHandle h, device.DeviceContainerEntry entry) { return (0, 0); }

pub u32 delete(string name) { return 0; }

pub u32 rename(string name, string newName, bool replace) { return 0; }

pub u32 meta(string name, device.DeviceMetadata m) { return 0; }

pub u32 metaOf(device.DeviceHandle h, device.DeviceMetadata m) { return 0; }

pub u32 setMeta(string name, device.DeviceMetadata m) { return 0; }

pub (u32, u32) special(device.DeviceSpecialArgs args) { return (0, 0); }

pub u32 unload() { return 0; }
"""


def image_case(name, args, act_bin, work, must, must_not=()):
    """Compiles as `--type` says, then checks the assembly: an image is loaded
    by ParticleMan, so it is not run here."""
    asm_file = os.path.join(work, f"{name}.asm")
    r = run([act_bin] + args + ["-o", asm_file])
    if r.returncode != 0:
        print(f"FAIL [{name}]: action compile failed:\n{r.stdout}{r.stderr}")
        return False
    with open(asm_file, encoding="ascii") as f:
        asm = f.read()
    for want in must:
        if want not in asm:
            print(f"FAIL [{name}]: '{want}' is not in the assembly")
            return False
    for want in must_not:
        if want in asm:
            print(f"FAIL [{name}]: '{want}' is in the assembly, and must not be")
            return False
    print(f"  ok  {name}")
    return True


def error_case(name, args, act_bin, work, want):
    """Compiles as `--type` says, and checks that it is refused, with [want]."""
    asm_file = os.path.join(work, f"{name}.asm")
    r = run([act_bin] + args + ["-o", asm_file])
    if r.returncode == 0:
        print(f"FAIL [{name}]: the build was allowed")
        return False
    if want not in r.stderr:
        print(f"FAIL [{name}]: unexpected message:\n{r.stdout}{r.stderr}")
        return False
    print(f"  ok  {name}")
    return True


def cli_case(name, args, act_bin, cwd, status, must=(), must_not=()):
    """Runs a command of the compiler: checks its status and its output."""
    r = run([act_bin] + args, cwd=cwd)
    out = r.stdout + r.stderr
    if r.returncode != status:
        print(f"FAIL [{name}]: status {r.returncode}, and {status} was wanted:\n{out}")
        return False
    for want in must:
        if want not in out:
            print(f"FAIL [{name}]: '{want}' is not in the output:\n{out}")
            return False
    for want in must_not:
        if want in out:
            print(f"FAIL [{name}]: '{want}' is in the output, and must not be:\n{out}")
            return False
    print(f"  ok  {name}")
    return True


def there_case(name, file, must=None):
    """Checks that a file of a command is there."""
    if not os.path.exists(file):
        print(f"FAIL [{name}]: {file} is not there")
        return False
    if must is not None:
        with open(file, encoding="ascii") as f:
            if must not in f.read():
                print(f"FAIL [{name}]: '{must}' is not in {file}")
                return False
    return True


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
    act_bin = os.path.abspath(act_bin)
    pasm_bin = os.path.abspath(pasm_bin)
    psim_bin = os.path.abspath(psim_bin)
    work = os.path.abspath(work)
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
    # Packages: a folder of .act files, imported by module path (AT 10.16)
    proj = os.path.join(work, "pkgproj")
    geom_dir = os.path.join(proj, "geom")
    util_dir = os.path.join(proj, "util")
    os.makedirs(geom_dir, exist_ok=True)
    os.makedirs(util_dir, exist_ok=True)
    with open(os.path.join(proj, "action.json"), "w", encoding="ascii") as f:
        f.write('{\n  "action": {\n    "module": {\n      "name": "example.com/pkgtest"\n    }\n  }\n}\n')
    with open(os.path.join(geom_dir, "geom.act"), "w", encoding="ascii") as f:
        f.write("package geom;\n"
                "\n"
                "u32 base = 0;\n"
                "\n"
                "u32 doubleIt(u32 v) { return v * 2; }\n"
                "\n"
                "void init() { base = 21; }\n"
                "\n"
                "pub u32 twice(u32 v) { return doubleIt(v); }\n"
                "\n"
                "pub u32 total() { return base + twice(1); }\n")
    with open(os.path.join(util_dir, "util.act"), "w", encoding="ascii") as f:
        f.write("package util;\n\npub u32 pad() { return 19; }\n")
    pkg_main = os.path.join(proj, "pkgmain.act")
    pkg_asm = os.path.join(work, "pkg.asm")
    pkg_bin = os.path.join(work, "pkg.bin")
    with open(pkg_main, "w", encoding="ascii") as f:
        f.write("package main;\n"
                "\n"
                'import "example.com/pkgtest/geom" as geo;\n'
                'import "example.com/pkgtest/util";\n'
                "\n"
                "u32 main() { return geo.total() + util.pad(); }\n")
    r = run([act_bin, pkg_main, "-o", pkg_asm])
    if r.returncode != 0:
        print(f"FAIL [packages]: action compile failed:\n{r.stderr}")
        ok = False
    else:
        asm_text = ""
        with open(pkg_asm, encoding="ascii") as f:
            asm_text = f.read()
        r = run([pasm_bin, pkg_asm, "-o", pkg_bin])
        r2 = run([psim_bin, pkg_bin, "--registers"]) if r.returncode == 0 else r
        m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r2.stdout)
        if r2.returncode != 0 or not m or int(m.group(1), 16) != 42:
            print(f"FAIL [packages]: unexpected result:\n{r2.stdout}{r2.stderr}")
            ok = False
        elif "geom.." not in asm_text or "util.." not in asm_text:
            print("FAIL [packages]: the internal package names are not in the assembly")
            ok = False
        else:
            print("  ok  packages (R1=42)")
    # Modules: action.json requirements, the cache, minimal version selection,
    # vendor/, and --fetch, --vendor, --verify (AT 10.16)
    mods = os.path.join(work, "mods")
    shutil.rmtree(mods, ignore_errors=True)
    cache = os.path.join(mods, "cache")
    menv = dict(os.environ)
    menv["ACTION_CACHE"] = cache
    # A path requirement: a package of the folder beside the main module
    write_module(os.path.join(mods, "pmain"), "example.com/pathmain",
                 {"example.com/dep": '"path": "../dep"'})
    write_module(os.path.join(mods, "dep"), "example.com/dep")
    write_file(os.path.join(mods, "dep", "hello", "hello.act"),
               "package hello;\n\npub u32 twice(u32 v) { return v * 2; }\n")
    write_file(os.path.join(mods, "pmain", "main.act"),
               'package main;\n\nimport "example.com/dep/hello";\n\n'
               "u32 main() { return hello.twice(21); }\n")
    ok &= compile_run("modules_path", [os.path.join(mods, "pmain", "main.act")], 42,
                      act_bin, pasm_bin, psim_bin, work,
                      env=menv, want_asm="example_com.dep.hello..twice")
    # The cache, as --fetch would leave it: a needs c v1.0.0, b needs c v1.2.0,
    # and the build must take the higher of the two, so R1 is c's 120, not 100
    write_module(os.path.join(cache, "example.com", "a@v1.0.0"), "example.com/a",
                 {"example.com/c": '"version": "v1.0.0"'})
    write_file(os.path.join(cache, "example.com", "a@v1.0.0", "a", "a.act"),
               "package a;\n\npub u32 pad() { return 0; }\n")
    write_module(os.path.join(cache, "example.com", "b@v1.0.0"), "example.com/b",
                 {"example.com/c": '"version": "v1.2.0"'})
    write_module(os.path.join(cache, "example.com", "c@v1.0.0"), "example.com/c")
    write_file(os.path.join(cache, "example.com", "c@v1.0.0", "value", "value.act"),
               "package value;\n\npub u32 get() { return 100; }\n")
    write_module(os.path.join(cache, "example.com", "c@v1.2.0"), "example.com/c")
    write_file(os.path.join(cache, "example.com", "c@v1.2.0", "value", "value.act"),
               "package value;\n\npub u32 get() { return 120; }\n")
    cmain = os.path.join(mods, "cmain")
    write_module(cmain, "example.com/cmain",
                 {"example.com/a": '"version": "v1.0.0"',
                  "example.com/b": '"version": "v1.0.0"'})
    write_file(os.path.join(cmain, "main.act"),
               'package main;\n\nimport "example.com/c/value";\n\n'
               "u32 main() { return value.get(); }\n")
    cmain_file = os.path.join(cmain, "main.act")
    r = run([act_bin, "--fetch"], cwd=cmain, env=menv)
    if r.returncode != 0:
        print(f"FAIL [modules_fetch]: --fetch failed:\n{r.stdout}{r.stderr}")
        ok = False
    elif "all required modules are in the cache" not in r.stdout:
        print(f"FAIL [modules_fetch]: unexpected output:\n{r.stdout}{r.stderr}")
        ok = False
    else:
        sum_text = ""
        with open(os.path.join(cmain, "action.sum"), encoding="ascii") as f:
            sum_text = f.read()
        if "example.com/c v1.2.0 sha256:" not in sum_text:
            print(f"FAIL [modules_fetch]: action.sum is wrong:\n{sum_text}")
            ok = False
        else:
            print("  ok  modules_fetch")
    ok &= compile_run("modules_mvs", [cmain_file], 120, act_bin, pasm_bin, psim_bin, work,
                      env=menv, want_asm="example_com.c.value..get")
    r = run([act_bin, "--vendor"], cwd=cmain, env=menv)
    if r.returncode != 0:
        print(f"FAIL [modules_vendor]: --vendor failed:\n{r.stdout}{r.stderr}")
        ok = False
    elif "vendored example.com/a v1.0.0" not in r.stdout \
            or "vendored example.com/c v1.2.0" not in r.stdout:
        print(f"FAIL [modules_vendor]: unexpected output:\n{r.stdout}{r.stderr}")
        ok = False
    else:
        mod_text = ""
        with open(os.path.join(cmain, "vendor", "modules.txt"), encoding="ascii") as f:
            mod_text = f.read()
        if not mod_text.startswith("#") or "example.com/c v1.2.0\n" not in mod_text:
            print(f"FAIL [modules_vendor]: vendor/modules.txt is wrong:\n{mod_text}")
            ok = False
        else:
            print("  ok  modules_vendor")
    novendor = os.path.join(mods, "nocache")
    nenv = dict(os.environ)
    nenv["ACTION_CACHE"] = novendor
    ok &= compile_run("modules_vendored_build", [cmain_file], 120, act_bin, pasm_bin,
                      psim_bin, work, env=nenv)
    r = run([act_bin, "--verify"], cwd=cmain, env=menv)
    if r.returncode != 0:
        print(f"FAIL [modules_verify]: --verify failed:\n{r.stdout}{r.stderr}")
        ok = False
    elif "example.com/c v1.2.0: ok" not in r.stdout \
            or "vendor/example.com/c v1.2.0: ok" not in r.stdout:
        print(f"FAIL [modules_verify]: unexpected output:\n{r.stdout}{r.stderr}")
        ok = False
    else:
        print("  ok  modules_verify")
    # A changed file in vendor/ must be caught, without the network
    tampered = os.path.join(cmain, "vendor", "example.com", "c", "value", "value.act")
    good = "package value;\n\npub u32 get() { return 120; }\n"
    write_file(tampered, good + "// changed\n")
    r = run([act_bin, "--verify"], cwd=cmain, env=menv)
    if r.returncode == 0:
        print(f"FAIL [modules_verify_bad]: --verify passed a changed file:\n{r.stdout}")
        ok = False
    elif "some modules do not match action.sum" not in r.stderr:
        print(f"FAIL [modules_verify_bad]: unexpected output:\n{r.stdout}{r.stderr}")
        ok = False
    else:
        print("  ok  modules_verify_bad")
    write_file(tampered, good)
    # Two major versions of one module in one build is refused
    write_module(os.path.join(cache, "example.com", "b@v1.5.0"), "example.com/b",
                 {"example.com/c": '"version": "v2.0.0"'})
    write_module(os.path.join(cache, "example.com", "c@v2.0.0"), "example.com/c")
    write_file(os.path.join(cache, "example.com", "c@v2.0.0", "value", "value.act"),
               "package value;\n\npub u32 get() { return 200; }\n")
    mmain = os.path.join(mods, "mmain")
    write_module(mmain, "example.com/mmain",
                 {"example.com/a": '"version": "v1.0.0"',
                  "example.com/b": '"version": "v1.5.0"'})
    write_file(os.path.join(mmain, "main.act"),
               'package main;\n\nimport "example.com/c/value";\n\n'
               "u32 main() { return value.get(); }\n")
    r = run([act_bin, os.path.join(mmain, "main.act"), "-o", os.path.join(work, "mm.asm")],
            cwd=mmain, env=menv)
    if r.returncode == 0:
        print("FAIL [modules_one_major]: two major versions were allowed")
        ok = False
    elif "a build can use only one major version of a module" not in r.stderr \
            or "example.com/a needs v1.0.0" not in r.stderr:
        print(f"FAIL [modules_one_major]: unexpected output:\n{r.stdout}{r.stderr}")
        ok = False
    else:
        print("  ok  modules_one_major")
    # --type: the ParticleMan images of SPEC.md section 5. An image is loaded by
    # ParticleMan, so these check the assembly and the refusals, not a run.
    tdir = os.path.join(work, "types")
    shutil.rmtree(tdir, ignore_errors=True)
    os.makedirs(tdir, exist_ok=True)
    prog_src = os.path.join(tdir, "progmain.act")
    write_file(prog_src, "u32 seven = 7;\nu32 main() { return seven; }\n")
    ok &= image_case("type_program", ["--type", "program", prog_src], act_bin, tdir,
                     [".org    PmWorkerProgramBase", ".word   PmImageMagic",
                      "PmImageFormatVersion, PmKindProgram", '.asciz  "progmain"',
                      "_start:", "RJUMP   fn_main, R14", "; LoadAddress", "; Entry"],
                     ["PmModuleBuildBase", "PmKindMiniProgram"])
    mod_src = os.path.join(tdir, "progmodule.act")
    write_file(mod_src, "u32 twice(u32 v) { return v * 2; }\nu32 ModuleMain() { return twice(21); }\n")
    ok &= image_case("type_module", ["--type", "module", mod_src], act_bin, tdir,
                     [".define PmModuleBuildBase PmWorkerProgramBase",
                      "PmImageFormatVersion, PmKindMiniProgram", "BRA     fn_ModuleMain",
                      "fn_ModuleMain - _PmImageStart", "; LoadAddress"],
                     ["_start:", "__heap_ptr", "PmKindProgram"])
    nomain_src = os.path.join(tdir, "nomain.act")
    write_file(nomain_src, "u32 f() { return 1; }\n")
    ok &= error_case("type_no_main", ["--type", "program", nomain_src], act_bin, tdir,
                     "--type program: the program has no 'main'")
    hasmain_src = os.path.join(tdir, "hasmain.act")
    write_file(hasmain_src, "u32 main() { return 1; }\n")
    ok &= error_case("type_module_main", ["--type", "module", hasmain_src], act_bin, tdir,
                     "--type module: a module has no 'main'; its entry is 'ModuleMain'")
    ok &= error_case("type_module_no_entry", ["--type", "module", nomain_src], act_bin, tdir,
                     "--type module: the module has no 'ModuleMain'")
    modstr_src = os.path.join(tdir, "modstr.act")
    write_file(modstr_src, 'string g[] = "hi";\nu32 ModuleMain() { return 1; }\n')
    ok &= error_case("type_module_string", ["--type", "module", modstr_src], act_bin, tdir,
                     "--type module: a module has no startup of its own")
    modinit_src = os.path.join(tdir, "modinit.act")
    write_file(modinit_src, "u32 g = 5;\nvoid init() { g = 6; }\nu32 ModuleMain() { return g; }\n")
    ok &= error_case("type_module_init", ["--type", "module", modinit_src], act_bin, tdir,
                     "--type module: a module has no startup of its own")
    modheap_src = os.path.join(tdir, "modheap.act")
    write_file(modheap_src, 'u32 ModuleMain() { string t[] = "hi"; return 1; }\n')
    ok &= error_case("type_module_heap", ["--type", "module", modheap_src], act_bin, tdir,
                     "--type module: a module has no heap of its own")
    # --type library: the dispatcher, the export table and the .exports file
    lib_src = os.path.join(tdir, "libdemo.act")
    lib_exports = os.path.join(tdir, "libdemo.exports")
    write_file(lib_src, "pub u32 twice(u32 v) { return v * 2; }\n"
                        "pub u32 add(u32 a, u32 b) { return a + b; }\n"
                        "u32 helper() { return 1; }\n")
    ok &= image_case("type_library", ["--type", "library", lib_src], act_bin, tdir,
                     [".define PmModuleBuildBase PmWorkerProgramBase",
                      "PmImageFormatVersion, PmKindLibrary", "BRA     _PmDispatch",
                      "_PmDispatch:", "JTBL    R12, 4", "BRA     _fn_twice",
                      "LD      R2, PmErrBadCall", "_PmExports:",
                      ".word   _PmDispatch - _PmImageStart", '.asciz  "twice"',
                      "; LibVersionMajor, LibVersionMinor (the .exports file)"],
                     ["_start:", "__heap_ptr", "PmKindProgram", '.asciz  "helper"'])
    if os.path.exists(lib_exports):
        with open(lib_exports, encoding="ascii") as f:
            kept = f.read()
        if "version 1.0\n" in kept and "version 1.0\ntwice\nadd\n" in kept:
            print("  ok  type_library_exports")
        else:
            print(f"FAIL [type_library_exports]: unexpected file:\n{kept}")
            ok = False
    else:
        print("FAIL [type_library_exports]: the .exports file was not written")
        ok = False
    # A build whose names have not changed leaves the file as it is
    with open(lib_exports, "a", encoding="ascii") as f:
        f.write("# mine\n")
    r = run([act_bin, "--type", "library", lib_src, "-o", os.path.join(tdir, "kept.asm")])
    with open(lib_exports, encoding="ascii") as f:
        kept = f.read()
    if r.returncode != 0:
        print(f"FAIL [type_library_kept]: action compile failed:\n{r.stdout}{r.stderr}")
        ok = False
    elif "# mine\n" not in kept:
        print(f"FAIL [type_library_kept]: the file was rewritten:\n{kept}")
        ok = False
    else:
        print("  ok  type_library_kept")
    # A new pub function goes at the end, and the indices of the others hold
    write_file(lib_src, "pub u32 twice(u32 v) { return v * 2; }\n"
                        "pub u32 add(u32 a, u32 b) { return a + b; }\n"
                        "pub u32 triple(u32 v) { return v * 3; }\n"
                        "u32 helper() { return 1; }\n")
    ok &= image_case("type_library_grown", ["--type", "library", lib_src], act_bin, tdir,
                     ['.asciz  "triple"'], ['"helper"'])
    with open(lib_exports, encoding="ascii") as f:
        kept = f.read()
    if "version 1.0\ntwice\nadd\ntriple\n" in kept:
        print("  ok  type_library_order")
    else:
        print(f"FAIL [type_library_order]: unexpected file:\n{kept}")
        ok = False
    # An export that is no longer pub is refused, and says which index it is
    write_file(lib_src, "pub u32 twice(u32 v) { return v * 2; }\n"
                        "u32 add(u32 a, u32 b) { return a + b; }\n"
                        "pub u32 triple(u32 v) { return v * 3; }\n")
    ok &= error_case("type_library_gone", ["--type", "library", lib_src], act_bin, tdir,
                     "--type library: 'add' is export 1 in the library's .exports file, "
                     "but is no longer one of its pub functions")
    libmain_src = os.path.join(tdir, "libmain.act")
    write_file(libmain_src, "u32 main() { return 1; }\n")
    ok &= error_case("type_library_main", ["--type", "library", libmain_src], act_bin, tdir,
                     "--type library: a library has no 'main'; it exports its pub functions")
    noexport_src = os.path.join(tdir, "noexport.act")
    write_file(noexport_src, "u32 f() { return 1; }\n")
    ok &= error_case("type_library_empty", ["--type", "library", noexport_src], act_bin, tdir,
                     "--type library: the library has no pub functions to export")
    libinit_src = os.path.join(tdir, "libinit.act")
    write_file(libinit_src, "pub u32 one() { return 1; }\nvoid init() { }\n")
    ok &= error_case("type_library_init", ["--type", "library", libinit_src], act_bin, tdir,
                     "--type library: a library has no startup of its own")
    libheap_src = os.path.join(tdir, "libheap.act")
    write_file(libheap_src, 'pub u32 join() { string t[] = "hi"; return t.len; }\n')
    ok &= error_case("type_library_heap", ["--type", "library", libheap_src], act_bin, tdir,
                     "--type library: a library has no heap of its own")
    # --type driver: the driver interface's calls are the exports, in its
    # order (PM-622). The driver is checked against
    # lib/particleman/device/driver, which the port loads as a reference.
    drv_src = os.path.join(tdir, "drv15.act")
    drv_exports = os.path.join(tdir, "drv15.exports")
    write_file(drv_src, driver_source())
    ok &= image_case("type_driver", ["--type", "driver", drv_src], act_bin, tdir,
                     ["; ParticleMan driver image (--type driver): position-independent",
                      ".define PmModuleBuildBase PmWorkerProgramBase",
                      "PmImageFormatVersion, PmKindDriver", "BRA     _PmDispatch",
                      "_PmDispatch:", "BRA     _fn_describe", "JTBL    R12, 4",
                      "_PmExports:", ".word   15", '.asciz  "describe"',
                      '.asciz  "unload"',
                      "; LibVersionMajor, LibVersionMinor (the .exports file)"],
                     ["_start:", "__heap_ptr", "PmKindProgram", "PmKindLibrary"])
    if os.path.exists(drv_exports):
        with open(drv_exports, encoding="ascii") as f:
            kept = f.read()
        names = ("version 1.0\ndescribe\nopen\nclose\nread\nwrite\nposition\n"
                 "relocate\nreadEntry\ndelete\nrename\nmeta\nmetaOf\nsetMeta\n"
                 "special\nunload\n")
        if names in kept:
            print("  ok  type_driver_exports")
        else:
            print(f"FAIL [type_driver_exports]: unexpected file:\n{kept}")
            ok = False
    else:
        print("FAIL [type_driver_exports]: the .exports file was not written")
        ok = False
    drvmain_src = os.path.join(tdir, "drvmain.act")
    write_file(drvmain_src, "u32 main() { return 1; }\n")
    ok &= error_case("type_driver_main", ["--type", "driver", drvmain_src], act_bin, tdir,
                     "--type driver: a driver has no 'main'; it exports its pub functions")
    drvmiss_src = os.path.join(tdir, "drvmiss.act")
    write_file(drvmiss_src, "pub u32 position(u32 h) { return 0; }\n")
    ok &= error_case("type_driver_missing", ["--type", "driver", drvmiss_src], act_bin, tdir,
                     "--type driver: the driver has no pub 'describe'")
    drvsig_src = os.path.join(tdir, "drvsig.act")
    write_file(drvsig_src, "pub u32 describe(u32 d) { return 0; }\n")
    ok &= error_case("type_driver_signature", ["--type", "driver", drvsig_src], act_bin, tdir,
                     "--type driver: 'describe' is (u32) (u32), and the driver "
                     "interface's is (u32) (DeviceDescription)")
    drvother_src = os.path.join(tdir, "drvother.act")
    write_file(drvother_src, driver_source() + "pub u32 extra() { return 0; }\n")
    ok &= error_case("type_driver_other_pub", ["--type", "driver", drvother_src], act_bin, tdir,
                     "--type driver: 'extra' is pub, and a driver exports only the calls "
                     "of the driver interface (lib/particleman/device/driver): make it not pub")
    drvinit_src = os.path.join(tdir, "drvinit.act")
    write_file(drvinit_src, driver_source() + "void init() { }\n")
    ok &= error_case("type_driver_init", ["--type", "driver", drvinit_src], act_bin, tdir,
                     "--type driver: a driver has no startup of its own")
    drvheap_src = os.path.join(tdir, "drvheap.act")
    write_file(drvheap_src, driver_source().replace(
        "pub u32 describe(device.DeviceDescription d) { return 0; }",
        'pub u32 describe(device.DeviceDescription d) { string t[] = "hi"; return t.len; }'))
    ok &= error_case("type_driver_heap", ["--type", "driver", drvheap_src], act_bin, tdir,
                     "--type driver: a driver has no heap of its own")
    # --type os: the boot image of ParticleMan itself, and its trap handlers
    os_src = os.path.join(tdir, "osmain.act")
    write_file(os_src, "u32 counter = 0;\nu32 main() { counter = 42; return counter; }\n")
    ok &= image_case("type_os", ["--type", "os", os_src], act_bin, tdir,
                     ["; PARTICLE.OS (--type os): the header, then the startup code",
                      ".org    PmBootPoint", "PmImageFormatVersion, PmKindOs",
                      "    .word   PmBootPoint", "_start:",
                      "CPUINFO R15, CPUINFO_TCM_BYTES", "RCALL   fn_main",
                      "TRAP    0", "_PmOsVectors:", "_PmOsUnexpected", "_PmLoaderVectors:",
                      "XCHG    R14", "__heap_ptr"],
                     ["PmKindProgram", "PmKindMiniProgram", ".org    PmWorkerProgramBase"])
    ok &= error_case("type_os_no_main", ["--type", "os", nomain_src], act_bin, tdir,
                     "--type os: the OS has no 'main'")
    ostrap_src = os.path.join(tdir, "ostrap.act")
    write_file(ostrap_src, "u32 hits = 0;\ntrap(7) onClock() { hits = 1; }\n"
                           "u32 main() { trap(7); return hits; }\n")
    ok &= image_case("type_os_handler", ["--type", "os", ostrap_src], act_bin, tdir,
                     ["_PmOsVectors:", "FAST_ENTER_TRAP", "LOAD_R14_32 fn_onClock",
                      "_PmLoaderVectors:"])
    # A bare program's vector table is at 0x100, so trap(N) reaches a slot
    bare_src = os.path.join(tdir, "baretrap.act")
    write_file(bare_src, "u32 hits = 0;\ntrap(5) hit() { hits = 1; }\n"
                         "u32 main() { trap(5); return hits; }\n")
    ok &= image_case("type_bare_handler", ["--type", "bare", bare_src], act_bin, tdir,
                     [".org 0x0100", "_vector_reset:", "LOAD_R14_32 _start",
                      "_vector_1:", "_vector_5:", "LOAD_R14_32 fn_hit",
                      "XCHGMOST"],
                     ["_PmLoaderVectors", "_PmOsVectors", "_PmHandlers"])
    # A program's handlers are the worker stub's: it jumps to the entry for the
    # vector, and the startup code tells it where the table is
    progtrap_src = os.path.join(tdir, "progtrap.act")
    write_file(progtrap_src, "u32 hits = 0;\ntrap(6) onClock() { hits = 1; }\n"
                             "u32 main() { return hits; }\n")
    ok &= image_case("type_program_handler", ["--type", "program", progtrap_src], act_bin, tdir,
                     ["_trap_entry_6:", "POP32   R14", "LOAD_R14_32 fn_onClock",
                      "_PmHandlers:", ".word   _trap_entry_6",
                      "LDI     R1, _PmHandlers",
                      "PmStubZeroPageBase + PmStubZpHandlerTableOffset"],
                     ["_PmOsVectors", "_PmLoaderVectors"])
    # The refusals: a vector that is not the image's, a vector twice, and the
    # language's rules for how a handler is written
    progvec_src = os.path.join(tdir, "progvec.act")
    write_file(progvec_src, "trap(3) early() { }\nu32 main() { return 1; }\n")
    ok &= error_case("type_program_vector", ["--type", "program", progvec_src], act_bin, tdir,
                     "--type program: 'early' is bound to vector 3; a program has vectors 5 "
                     "to 13, and the others are the worker stub's")
    modtrap_src = os.path.join(tdir, "modtrap.act")
    write_file(modtrap_src, "trap(6) onIt() { }\nu32 ModuleMain() { return 1; }\n")
    ok &= error_case("type_module_handler", ["--type", "module", modtrap_src], act_bin, tdir,
                     "--type module: a module has no trap handlers: the vectors belong to its host")
    vectwice_src = os.path.join(tdir, "vectwice.act")
    write_file(vectwice_src, "trap(6) first() { }\ntrap(6) second() { }\n"
                             "u32 main() { return 1; }\n")
    ok &= error_case("type_handler_twice", ["--type", "bare", vectwice_src], act_bin, tdir,
                     "trap 6 is bound to both 'first' and 'second'")
    vecreset_src = os.path.join(tdir, "vecreset.act")
    write_file(vecreset_src, "trap(0) boot() { }\nu32 main() { return 1; }\n")
    ok &= error_case("type_handler_reset", ["--type", "bare", vecreset_src], act_bin, tdir,
                     "'boot': binding trap 0 (reset) is not supported yet; vector 0 runs the "
                     "startup code")
    vecrange_src = os.path.join(tdir, "vecrange.act")
    write_file(vecrange_src, "trap(16) far() { }\nu32 main() { return 1; }\n")
    ok &= error_case("type_handler_range", ["--type", "bare", vecrange_src], act_bin, tdir,
                     "'far': trap 16 is out of range (0-15)")
    vecconst_src = os.path.join(tdir, "vecconst.act")
    write_file(vecconst_src, "trap(1 + 5) odd() { }\nu32 main() { return 1; }\n")
    ok &= error_case("type_handler_const", ["--type", "bare", vecconst_src], act_bin, tdir,
                     "'odd': the trap number must be a constant")
    veccall_src = os.path.join(tdir, "veccall.act")
    write_file(veccall_src, "trap(5) hit() { }\nu32 main() { hit(); return 1; }\n")
    ok &= error_case("type_handler_call", ["--type", "bare", veccall_src], act_bin, tdir,
                     "'hit' is a trap handler; it runs only when its trap is taken")
    vecpub_src = os.path.join(tdir, "vecpub.act")
    write_file(vecpub_src, "pub trap(5) hit() { }\nu32 main() { return 1; }\n")
    ok &= error_case("type_handler_pub", ["--type", "bare", vecpub_src], act_bin, tdir,
                     "a trap handler cannot be 'pub': it runs only as a trap")
    vecargs_src = os.path.join(tdir, "vecargs.act")
    write_file(vecargs_src, "trap(5) hit(u32 v) { }\nu32 main() { return 1; }\n")
    ok &= error_case("type_handler_args", ["--type", "bare", vecargs_src], act_bin, tdir,
                     "trap handler 'hit' cannot take arguments")
    vecnobody_src = os.path.join(tdir, "vecnobody.act")
    write_file(vecnobody_src, "trap(5) hit();\nu32 main() { return 1; }\n")
    ok &= error_case("type_handler_body", ["--type", "bare", vecnobody_src], act_bin, tdir,
                     "trap handler 'hit' needs a body")
    # A .exports file the compiler writes is read back: a bad one is refused
    write_file(os.path.join(tdir, "badver.act"), "pub u32 one() { return 1; }\n")
    write_file(os.path.join(tdir, "badver.exports"), "# hand written\nversion 1.0\nNot A Name\n")
    ok &= error_case("exports_bad_name", ["--type", "library", os.path.join(tdir, "badver.act")],
                     act_bin, tdir, "is not the name of a function")
    write_file(os.path.join(tdir, "badver.exports"), "version 1.0\nversion 2.0\none\n")
    ok &= error_case("exports_two_versions", ["--type", "library", os.path.join(tdir, "badver.act")],
                     act_bin, tdir, "the version line comes once, before the exports")
    write_file(os.path.join(tdir, "badver.exports"), "version 1.0\none\none\n")
    ok &= error_case("exports_listed_twice", ["--type", "library", os.path.join(tdir, "badver.act")],
                     act_bin, tdir, "is listed twice")
    write_file(os.path.join(tdir, "badver.exports"), "version 1.0\none(u32)\n")
    ok &= error_case("exports_overload", ["--type", "library", os.path.join(tdir, "badver.act")],
                     act_bin, tdir, "the port has no overloads")
    write_file(os.path.join(tdir, "badver.exports"), "one\n")
    ok &= error_case("exports_no_version", ["--type", "library", os.path.join(tdir, "badver.act")],
                     act_bin, tdir, "there is no version line")
    ok &= error_case("type_unknown", ["--type", "bogus", nomain_src], act_bin, tdir,
                     "argument --type: invalid choice: 'bogus'")
    # Channels and select: the misuse messages
    chan_src = "u32 main() { @u32 i = chan.input(2); i @= 1; return 0; }\n"
    write_file(os.path.join(tdir, "chansend.act"), chan_src)
    ok &= error_case("chan_send_in", ["--type", "program", os.path.join(tdir, "chansend.act")],
                     act_bin, tdir, "'c @= x' sends, and 'i' is @u32")
    write_file(os.path.join(tdir, "chanrecv.act"), "u32 main() { u32@ o = chan.output(2); u32 v = @o; return 0; }\n")
    ok &= error_case("chan_recv_out", ["--type", "program", os.path.join(tdir, "chanrecv.act")],
                     act_bin, tdir, "'@c' receives, and 'o' is u32@")
    write_file(os.path.join(tdir, "chantry.act"), "u32 main() { @u32 i = chan.input(2); bool b = i.trySend(1); return 0; }\n")
    ok &= error_case("chan_try_send_in", ["--type", "program", os.path.join(tdir, "chantry.act")],
                     act_bin, tdir, "trySend sends, and 'i' is @u32")
    write_file(os.path.join(tdir, "chantryr.act"), "u32 main() { @u32 i = chan.input(2); u32 n = i.tryRecv(); return 0; }\n")
    ok &= error_case("chan_try_recv_arg", ["--type", "program", os.path.join(tdir, "chantryr.act")],
                     act_bin, tdir, "tryRecv(x) puts the message in x")
    write_file(os.path.join(tdir, "selnocase.act"), "u32 main() { @u32 i = chan.input(2); select { } return 0; }\n")
    ok &= error_case("select_no_case", ["--type", "program", os.path.join(tdir, "selnocase.act")],
                     act_bin, tdir, "a select needs at least one case")
    write_file(os.path.join(tdir, "seltwo.act"),
               "u32 main() { @u32 i = chan.input(2); select { default: ; default: ; } return 0; }\n")
    ok &= error_case("select_two_defaults", ["--type", "program", os.path.join(tdir, "seltwo.act")],
                     act_bin, tdir, "a select has one default")
    write_file(os.path.join(tdir, "selbadop.act"),
               "u32 main() { @u32 i = chan.input(2); u32 x = 0; select { case x + 1: ; } return 0; }\n")
    ok &= error_case("select_bad_case", ["--type", "program", os.path.join(tdir, "selbadop.act")],
                     act_bin, tdir, "a select case receives or sends")
    write_file(os.path.join(tdir, "selcont.act"),
               "u32 main() { @u32 i = chan.input(2); u32 x = 0; select { case x = @i: continue; } return 0; }\n")
    ok &= error_case("select_continue", ["--type", "program", os.path.join(tdir, "selcont.act")],
                     act_bin, tdir, "continue directly in a select's case")
    write_file(os.path.join(tdir, "selguard.act"),
               "u32 main() { @u32 i = chan.input(2); select { case u32 v = @i if (1): ; } return 0; }\n")
    ok &= error_case("select_guard", ["--type", "program", os.path.join(tdir, "selguard.act")],
                     act_bin, tdir, "a select case's guard must be bool")
    write_file(os.path.join(tdir, "seldir.act"),
               "u32 main() { u32@ o = chan.output(2); select { case u32 v = @o: ; } return 0; }\n")
    ok &= error_case("select_recv_out", ["--type", "program", os.path.join(tdir, "seldir.act")],
                     act_bin, tdir, "'@c' receives, and 'o' is u32@")
    # --float hard: the FPU of the core, so psim needs one too
    hf_file = os.path.join(work, "hardfloat_main.act")
    hf_asm = os.path.join(work, "hardfloat.asm")
    hf_bin = os.path.join(work, "hardfloat.bin")
    with open(hf_file, "w", encoding="ascii") as f:
        f.write("u32 main() { f32 a = 1.5; f32 b = 2.0; f32 c = a * b; return u32(c) + 39; }\n")
    r = run([act_bin, "--float", "hard", hf_file, "-o", hf_asm])
    if r.returncode != 0:
        print(f"FAIL [float_hard]: action compile failed:\n{r.stderr}")
        ok = False
    else:
        r = run([pasm_bin, hf_asm, "-o", hf_bin])
        r2 = run([psim_bin, "--fpu32", hf_bin, "--registers"]) if r.returncode == 0 else r
        m = re.search(r"\[SIM\] R1 = 0x([0-9A-Fa-f]+)", r2.stdout)
        if r2.returncode != 0 or not m or int(m.group(1), 16) != 42:
            print(f"FAIL [float_hard]: unexpected result:\n{r2.stdout}{r2.stderr}")
            ok = False
        else:
            print("  ok  float_hard (R1=42)")
    # AT 10.17a: the commands, and the options the port lacks. A build needs
    # lib/common.inc beside it, as a program of this repository has it.
    cli_dir = os.path.join(work, "cli")
    with open(os.path.join(REPO, "lib", "common.inc"), encoding="ascii") as f:
        write_file(os.path.join(cli_dir, "lib", "common.inc"), f.read())
    write_file(os.path.join(cli_dir, "p.act"), "u32 main() { return 7; }\n")
    write_file(os.path.join(cli_dir, "proj", "sub", "m.act"), "u32 main() { return 9; }\n")
    write_file(os.path.join(cli_dir, "proj", "sub", "m_test.act"), "u32 junk() { return 1; }\n")
    ok &= cli_case("cli_version", ["version"], act_bin, cli_dir, 0, ["action 1.0.0"])
    ok &= cli_case("cli_version_args", ["version", "1.0"], act_bin, cli_dir, 2,
                   ["'version' takes no arguments"])
    ok &= cli_case("cli_help", ["help"], act_bin, cli_dir, 0,
                   ["usage: action <command> [arguments]", "  build ", "  help "])
    ok &= cli_case("cli_help_build", ["help", "build"], act_bin, cli_dir, 0,
                   ["usage: action build", "--stack-top ADDR"])
    ok &= cli_case("cli_help_run", ["help", "run"], act_bin, cli_dir, 0, ["--max-cycles N"])
    ok &= cli_case("cli_no_command", ["frobnicate"], act_bin, cli_dir, 2,
                   ["there is no command 'frobnicate' (see action help)"])
    ok &= cli_case("cli_test_help", ["test", "-h"], act_bin, cli_dir, 0,
                   ["usage: action test [options] [folders]",
                    "--stack-top ADDR      where the stack starts (default 0x00100000"])
    ok &= cli_case("cli_test_no_tests", ["test"], act_bin, cli_dir, 1,
                   ["there are no tests in '.': no file ends _test.act"])
    ok &= cli_case("cli_test_no_folder", ["test", "nope"], act_bin, cli_dir, 2,
                   ["there is no folder 'nope': action test takes folders"])
    # m_test.act has no test in it, so the package has none for particle
    ok &= cli_case("cli_test_no_particle_tests", ["test", "proj/sub"], act_bin, cli_dir, 1,
                   ["there are no tests for particle in 'proj/sub'"])
    # ... is every folder with tests in it and below it
    ok &= cli_case("cli_test_walk", ["test", "..."], act_bin, cli_dir, 1,
                   ["there are no tests for particle in 'proj/sub'"])
    ok &= cli_case("cli_test_output", ["test", "--output", "x"], act_bin, cli_dir, 2,
                   ["argument --output: it is not for 'action test'"])
    ok &= cli_case("cli_test_exec", ["test", "--exec", "x"], act_bin, cli_dir, 2,
                   ["the port has no --exec yet"])
    ok &= cli_case("cli_lsp_refused", ["lsp"], act_bin, cli_dir, 2,
                   ["'lsp' is not in the port yet"])
    ok &= cli_case("cli_plain_help", ["-h"], act_bin, cli_dir, 0,
                   ["usage: action [options] file.act", "--                    the end of the options"])
    ok &= cli_case("cli_plain_no_sources", [], act_bin, cli_dir, 2,
                   ["the following arguments are required: sources"])
    # build: the steps, and where they write
    ok &= cli_case("cli_build", ["build", "p.act", "-v"], act_bin, cli_dir, 0,
                   ["==> [action] Compiling: p.act -> build/p.asm",
                    "==> [action] Linting: build/p.asm -I lib -I .",
                    "==> [action] Assembling: build/p.asm -> build/p.bin"])
    ok &= there_case("cli_build", os.path.join(cli_dir, "build", "p.bin"))
    ok &= there_case("cli_build", os.path.join(cli_dir, "build", "p.asm"), "_vector_reset:")
    ok &= cli_case("cli_build_folder", ["build", "proj/sub", "-v"], act_bin, cli_dir, 0,
                   ["Compiling: proj/sub/m.act -> build/sub.asm"],
                   ["m_test.act"])
    ok &= there_case("cli_build_folder", os.path.join(cli_dir, "build", "sub.bin"))
    # build: the options, -oFILE and --opt=FILE among them
    ok &= cli_case("cli_output_attached", ["build", "p.act", "-oout_attached.bin"],
                   act_bin, cli_dir, 0, ["Assembly succeeded"])
    ok &= there_case("cli_output_attached", os.path.join(cli_dir, "out_attached.bin"))
    ok &= cli_case("cli_output_equals", ["build", "p.act", "--output=out_eq.bin"],
                   act_bin, cli_dir, 0, ["Assembly succeeded"])
    ok &= there_case("cli_output_equals", os.path.join(cli_dir, "out_eq.bin"))
    ok &= cli_case("cli_symbols", ["build", "p.act", "--symbols", "sym.txt"],
                   act_bin, cli_dir, 0, ["Assembly succeeded"])
    ok &= there_case("cli_symbols", os.path.join(cli_dir, "sym.txt"), "_vector_reset")
    ok &= cli_case("cli_stack_top", ["build", "p.act", "--stack-top", "0x400000"],
                   act_bin, cli_dir, 0, ["Assembly succeeded"])
    # run: the image, in psim
    ok &= cli_case("cli_run", ["run", "p.act"], act_bin, cli_dir, 0, ["[SIM] Reset Trap 0"])
    ok &= cli_case("cli_run_max_cycles", ["run", "p.act", "--max-cycles", "100"],
                   act_bin, cli_dir, 0, ["[SIM] Reset Trap 0"])
    # asm, lint and sim: the programs beside the compiler, with these arguments
    ok &= cli_case("cli_asm", ["asm", "build/p.asm", "-o", "a2.bin"], act_bin, cli_dir, 0,
                   ["Assembly succeeded"])
    ok &= there_case("cli_asm", os.path.join(cli_dir, "a2.bin"))
    ok &= cli_case("cli_lint", ["lint", "build/p.asm"], act_bin, cli_dir, 0)
    ok &= cli_case("cli_sim", ["sim", "build/p.bin"], act_bin, cli_dir, 0, ["[SIM] Reset Trap 0"])
    # the options the port lacks, each refused by name
    ok &= cli_case("cli_stack_top_odd", ["build", "p.act", "--stack-top", "7"],
                   act_bin, cli_dir, 2,
                   ["argument --stack-top: '7' is not an address that is a multiple of 4"])
    ok &= cli_case("cli_stack_top_kind",
                   ["build", "--type", "program", "--stack-top", "0x1000", "p.act"],
                   act_bin, cli_dir, 2,
                   ["argument --stack-top: not allowed with --type program"])
    ok &= cli_case("cli_core", ["build", "--core", "1", "p.act"], act_bin, cli_dir, 2,
                   ["the port has no networks or processes yet"])
    ok &= cli_case("cli_cluster", ["build", "--cluster", "2", "p.act"], act_bin, cli_dir, 2,
                   ["the port has no networks or processes yet"])
    ok &= cli_case("cli_process", ["build", "--process", "3", "p.act"], act_bin, cli_dir, 2,
                   ["the port has no networks or processes yet"])
    ok &= cli_case("cli_debug", ["build", "--debug", "p.act"], act_bin, cli_dir, 2,
                   ["the port has no debug information yet"])
    ok &= cli_case("cli_format", ["build", "--format", "hex", "p.act"], act_bin, cli_dir, 2,
                   ["argument --format: the port writes the 'bin'"])
    ok &= cli_case("cli_target_llvm", ["build", "--target", "llvm", "p.act"], act_bin, cli_dir, 2,
                   ["the port makes Particle images only"])
    ok &= cli_case("cli_no_option", ["build", "--nope", "p.act"], act_bin, cli_dir, 2,
                   ["there is no option '--nope' (see action help build)"])
    # '--': the end of the options, or what a program in psim is given
    ok &= cli_case("cli_end_of_options", ["--", "p.act"], act_bin, cli_dir, 0, [])
    ok &= cli_case("cli_build_after_dashdash", ["build", "--", "p.act"], act_bin, cli_dir, 2,
                   ["arguments after '--' are for 'action run'"])
    ok &= cli_case("cli_run_after_dashdash", ["run", "--", "p.act", "1"], act_bin, cli_dir, 2,
                   ["a program in psim takes no arguments"])
    # the module options of the plain compiler
    ok &= cli_case("cli_fetch_sources", ["--fetch", "p.act"], act_bin, cli_dir, 2,
                   ["--fetch: takes no source files"])
    ok &= cli_case("cli_fetch_verify", ["--fetch", "--verify"], act_bin, cli_dir, 2,
                   ["argument --verify: not allowed with argument --fetch"])
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
