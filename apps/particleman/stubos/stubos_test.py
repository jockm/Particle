#!/usr/bin/env python3
"""StubOS's tests (make test-particleman-stubos): runs StubOS in psim with
console input, and checks that what it prints holds the expected lines, in
order.

  stubos_test.py PSIM STUBOS_BIN STUBOS_BOOTMEM_BIN PARTICLE_OS

1. A session (SESSION), at 100 kHz, as `list` waits 10 s for an address
   here (no I/O core): the countdown stopped by the first key, then help,
   list, env and set, mistakes, then bootdev set to mem and boot, which runs
   the test OS (R1=0x600D). (Booting from thinsrv needs the I/O core:
   boot_test.py.)
2. The autoboot: StubOS built with bootdev=mem, no key pressed. psim runs at
   100 kHz, so the 2 s countdown is short.

Standard library only. Exit status 0 when both pass.
"""

import subprocess
import sys

SESSION = (
    "help\n"
    "list\n"
    "env\n"
    "set ip=127.0.0.1\n"
    "env ip\n"
    "env nope\n"
    "set port=\n"
    "set bad\n"
    "env\n"
    "foo bar\n"
    "boot nosuch\n"
    "set bootdev=mem\n"
    "boot\n"
)

EXPECT_SESSION = [
    "StubOS for ParticleMan",
    "Press Enter for the prompt, or bootdev boots in 2 s",
    "stubos> help",
    "boot [device]    boot from the device, or from bootdev",
    "stubos> list",
    "thinsrv  ThinServer at ip (found by a broadcast if not set) and port",
    "mem      PARTICLE.OS already in memory at 0x2000",
    "no address: no DHCP server answered",
    "stubos> env",
    "bootdev=thinsrv",
    "port=9000",
    "stubos> set ip=127.0.0.1",
    "stubos> env ip",
    "ip=127.0.0.1",
    "stubos> env nope",
    "nope: not set",
    "stubos> set port=",
    "stubos> set bad",
    "usage: set key=value",
    "stubos> env",
    "bootdev=thinsrv",
    "ip=127.0.0.1",
    "stubos> foo bar",
    "unknown command: foo bar (try help)",
    "stubos> boot nosuch",
    "boot: no device nosuch (try list)",
    "stubos> set bootdev=mem",
    "stubos> boot",
    "Booting PARTICLE.OS from mem",
    "ParticleMan test OS: loaded whole, booted",
    "R1=0x0000600D",
]

EXPECT_AUTOBOOT = [
    "Press Enter for the prompt, or bootdev boots in 2 s",
    "Booting PARTICLE.OS from mem",
    "ParticleMan test OS: loaded whole, booted",
    "R1=0x0000600D",
]


def run(name, cmd, stdin, expect, forbid=()):
    print(f"Testing: StubOS, {name}")
    out = subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=120)
    text = out.stdout + out.stderr
    pos = 0
    ok = True
    for want in expect:
        at = text.find(want, pos)
        if at < 0:
            print(f"[FAIL] expected, in order: {want!r}")
            ok = False
            break
        pos = at + len(want)
    for bad in forbid:
        if bad in text:
            print(f"[FAIL] not expected: {bad!r}")
            ok = False
    if out.returncode != 0:
        print(f"[FAIL] psim ended with exit {out.returncode}")
        ok = False
    if not ok:
        print(text)
    else:
        print("\n".join(line for line in text.splitlines() if "Trap" in line or "Booting" in line))
    return ok


def main(argv):
    psim, stubos, stubos_bootmem, os_image = argv
    load = ["--load", f"{os_image}@0x2000"]
    ok = run("a session", [psim, "--console-input", "--clock-khz", "100", *load, stubos], SESSION, EXPECT_SESSION,
             forbid=["port=9000\nip=127.0.0.1"])
    ok = run("the autoboot", [psim, "--console-input", "--clock-khz", "100", *load, stubos_bootmem],
             "", EXPECT_AUTOBOOT, forbid=["stubos> "]) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
