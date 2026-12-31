"""Made-up programs for the test of psim in Action (port_test.py): machine
code of instructions picked at random, which at its end writes all that the core
holds to the console, byte by byte: the registers and their shadows, the FPU's,
and a piece of memory. The same number always gives the same program."""

import json
import random
import struct

START = 0x100
CODE = 0x200                    # The instructions, after the traps' places
SHOW = 0x3000                   # The part that writes everything
VALUES = 0x4000                 # What the registers start with
DATA = 0x4800                   # The memory that is written at the end
DATA_SIZE = 256
FPU_VALUES = 0x5000
TRAPPED = 0x6F00                # In a program of arithmetic
OPERANDS = 0x7000
ALL_OPTIONS = ["--no-multiplier", "--no-divider", "--no-pointer-modes", "--no-subword", "--no-shadow-bank",
               "--no-mbox-receive", "--no-long-branches", "--no-imm-bextr", "--no-wait-halt", "--load-overlap",
               "--wide-fetch"]

NUMBERS = [0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 33, 0x7F, 0x80, 0xFF, 0x7FFF, 0x8000, 0xFFFF, 0x10000, 0x7FFFFFFF,
           0x80000000, 0x80000001, 0xFFFFFF80, 0xFFFF8000, 0xFFFFFFFE, 0xFFFFFFFF, 0xAAAAAAAA, 0x12345678]
FLOATS = [0, 1, 2, 3, 0x400000, 0x7FFFFE, 0x7FFFFF, 0x800000, 0x800001, 0x3F800000, 0x3F800001, 0x3F7FFFFF, 0x3F000000,
          0x40000000, 0x40490FDB, 0x4B000000, 0x4B7FFFFF, 0x4B800000, 0x4EFFFFFF, 0x4F000000, 0x4F7FFFFF, 0x4F800000,
          0x7F000000, 0x7F7FFFFE, 0x7F7FFFFF, 0x7F800000, 0x7F800001, 0x7FBFFFFF, 0x7FC00000, 0x7FC00001, 0x7FFFFFFF,
          0x00FFFFFF, 0x33800000, 0x34000000, 0x1A000000, 0x20000000, 0x5F000000]

# Instructions with two registers, or a register and a number, that go on to
# the next one
PLAIN = [*range(0x00, 0x07), *range(0x10, 0x1A), *range(0x20, 0x2A), *range(0x30, 0x3A), *range(0x40, 0x49),
         *range(0x50, 0x58), *range(0x60, 0x74), *range(0x78, 0x81), *range(0x82, 0x8D), *range(0x90, 0x9E),
         0xD0, 0xD1, 0xD2, 0xE1, 0xE2, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEC]
POINTERS = [*range(0x10, 0x1A), *range(0x20, 0x2A), *range(0x30, 0x3A), 0x8B]
SHORT_BRANCHES = [0xB0, *range(0xB4, 0xBC)]
LONG = [0x07, 0x08, 0x09, 0x8D]
LONG_BRANCHES = [0xBC, 0xBD, 0xBE, 0xBF, 0xCC, 0xCD, 0xCE, 0xCF]
RARE = [0x81, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xB1, 0xB2, 0xB3, *range(0xC0, 0xCC), 0xE0, 0xE3, 0xEA, 0xEB]
FPU = [*range(0x00, 0x1A)]


def number(r):
    kind = r.randrange(4)
    if kind == 0:
        return r.choice(NUMBERS)
    if kind == 1:
        return r.getrandbits(32) >> r.randrange(32)
    if kind == 2:
        return DATA + r.randrange(DATA_SIZE // 4) * 4       # An address
    return r.getrandbits(32)


def fpu_number(r):
    """The bits of an f32: a special one, one near it, or any."""
    kind = r.randrange(4)
    v = r.choice(FLOATS)
    if kind == 1:
        v = v + r.randrange(-4, 5) & 0x7FFFFFFF
    elif kind == 2:
        v = r.randrange(100, 156) << 23 | r.getrandbits(23) & r.choice([0x7FFFFF, 0x700000, 0x7FF000, 0x00000F])
    elif kind == 3:
        v = r.getrandbits(31)
    return v | r.getrandbits(1) << 31


class Program:
    def __init__(self):
        self.memory = bytearray(0x8000)
        self.at = CODE

    def half(self, value):
        struct.pack_into("<H", self.memory, self.at, value & 0xFFFF)
        self.at += 2

    def op(self, code, a=0, b=0):
        self.half(code << 8 | a << 4 | b)

    def number(self, register, value):
        """Puts value (16 bits) in the register."""
        self.op(0x07, 0, register)
        self.half(value)

    def fpu(self, what, d=0, s=0, t=0, low=0):
        self.op(0xF0, d, s)
        self.half(what << 8 | t << 4 | low)

    def branch(self, to):
        here = self.at
        self.op(0xCC)
        self.half((to - here) // 2)

    def write(self, register):
        """Writes the register to the console, the low byte first, and loses it."""
        for _ in range(4):
            self.op(0xE1, register, 0)
            self.op(0x6B, register, 8)

    def words(self, at, values):
        for i, v in enumerate(values):
            struct.pack_into("<I", self.memory, at + 4 * i, v & 0xFFFFFFFF)

    def traps(self, back):
        """Every trap goes to back; the first one is the program's start."""
        self.at = START
        self.branch(CODE)
        for n in range(1, 16):
            self.at = START + 16 * n
            self.branch(back)

    def bytes(self):
        return bytes(self.memory[START:])


def show(p, shadows, fpu):
    """The part at the end, which writes everything."""
    p.at = SHOW
    for i in range(1, 16):
        p.write(i)
    if shadows:
        p.op(0xD1)
        for i in range(1, 16):
            p.write(i)
    if fpu:
        for i in range(16):
            p.fpu(0x17, 1, i)
            p.write(1)
        p.fpu(0x14, 1)
        p.write(1)
    p.number(1, DATA)
    p.number(2, DATA + DATA_SIZE)
    loop = p.at
    p.op(0x30, 3, 1)
    p.op(0x44, 1, 4)
    p.write(3)
    p.op(0x00, 14, 1)
    p.op(0x68, 14, 2)
    p.half(0xCB00 | (p.at - loop) // 2)     # Back while R1 isn't R2
    p.op(0xE6, 4, 0)            # What is in the channels
    p.write(4)
    p.op(0xA3, 0, 0)


def instructions(n):
    """Program number n: (bytes, options)."""
    r = random.Random(f"psim {n}")
    options = [] if n % 3 else r.sample(ALL_OPTIONS, r.randrange(1, 4))
    fpu = n % 2 == 0
    if fpu:
        options.append(r.choice(["--fpu32", "--fpu32-fma"]))
    if n % 7 == 0:
        options += ["--no-exit-on-reset"]
    if n % 5 == 0:
        options += ["--mem-size", hex(1 << r.randrange(15, 21)), "--core-id", str(r.randrange(255)), "--clock-khz", "125000"]
    # What the program itself needs is there
    shadows = "--no-shadow-bank" not in options
    options = [o for o in options if o not in ("--no-long-branches", "--no-subword", "--no-pointer-modes") or n % 6 == 0]
    p = Program()
    p.traps(SHOW)
    show(p, shadows, fpu)
    p.words(VALUES, [number(r) for _ in range(64)])
    p.words(DATA, [number(r) for _ in range(DATA_SIZE // 4)])
    p.words(FPU_VALUES, [fpu_number(r) for _ in range(16)])
    p.at = CODE
    if fpu:
        p.number(1, FPU_VALUES)
        for i in range(16):
            p.fpu(0x18, i, 1, 0, i)
        p.op(0x01, 1, r.randrange(6))
        p.fpu(0x15, 2, 1)
    for part in range(1 + shadows):
        p.number(15, VALUES + 64 * part)
        for i in range(1, 16):
            p.op(0x30, i, 15)
            if i < 15:
                p.op(0x44, 15, 4)
        if shadows:
            p.op(0xD1)
    kinds = r.choice([(PLAIN,), (PLAIN, POINTERS), (PLAIN, SHORT_BRANCHES, LONG, LONG_BRANCHES), (PLAIN, RARE)])
    for _ in range(r.randrange(20, 200)):
        group = r.choice(kinds) if r.randrange(3) else PLAIN
        if fpu and r.randrange(2):
            p.fpu(r.choice(FPU), r.randrange(16), r.randrange(16), r.randrange(16), r.choice([0, 0, 1, 2, 3, 4, 5, r.randrange(16)]))
            continue
        if r.randrange(200) == 0:
            p.half(r.getrandbits(16))                       # Whatever it is
            continue
        code = r.choice(group)
        p.op(code, r.randrange(16), r.randrange(16))
        if code in LONG:
            p.half(r.getrandbits(16))
        elif code in LONG_BRANCHES:
            p.half(r.randrange(2, 12))
        elif code in SHORT_BRANCHES:
            p.memory[p.at - 2] = p.memory[p.at - 2] & 0xF0 | r.randrange(1, 9)
            if code in (0xB0, 0xB7, 0xB8, 0xB9, 0xBB):
                p.memory[p.at - 2] = r.randrange(1, 12)
    p.branch(SHOW)
    return p.bytes(), options


def arithmetic(n, count=300):
    """Program number n of the FPU's arithmetic: each result is written, and
    the flags."""
    r = random.Random(f"fpu {n}")
    p = Program()
    p.traps(TRAPPED)
    p.at = TRAPPED
    p.op(0xA3, 0, 15)
    values = []
    p.at = CODE
    p.number(1, OPERANDS)
    for i in range(count):
        a, b, c = fpu_number(r), fpu_number(r), fpu_number(r)
        close = r.randrange(6)
        if close == 0:                      # Nearly the same: little is left when they are subtracted
            b = a ^ r.getrandbits(3) ^ r.getrandbits(1) << 31
        elif close == 1:                    # And an exponent close by
            b = (a & 0x7F800000) + (r.randrange(-26, 27) << 23) & 0x7F800000 | b & 0x807FFFFF
        values += [a, b, c]
        what = r.choice([0, 1, 2, 3, 4, 7, 8, 0, 1, 2, 3, 4, 7, 8, 5, 6, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19])
        p.op(0x01, 2, r.randrange(5) if r.randrange(9) else r.randrange(8))
        p.fpu(0x15, 0, 2)
        for k in range(3):
            p.fpu(0x18, 1 + k, 1, 0, k)
        p.op(0x44, 1, 12)
        p.op(0x30, 2, 1)                    # The operand of what works on a register
        p.op(0x00, 5, 0)
        source = 2 if what in (0x10, 0x11) else 1
        low = 3 if what in (7, 8) else 0 if r.randrange(4) else r.randrange(6)
        p.fpu(what, 5 if what in (12, 13, 14, 15, 18, 19) else 4, source, 2, low)
        if what not in (12, 13, 14, 15, 18, 19):
            p.fpu(0x17, 5, 4)
        p.write(5)
        p.fpu(0x14, 5)
        p.op(0xE1, 5, 0)
    p.op(0xEB)
    assert p.at <= TRAPPED
    p.words(OPERANDS, values + [number(r)])
    return p.bytes(), ["--fpu32-fma"]


# -------------------------------------------------------------- clusters

HANDLER = 0x2800                # Takes an MBOX
SHARED = 0x80000000


def talker(r, cores, ring, resets):
    """A program for a core of a cluster: a loop of random instructions, most
    of which send or take something."""
    p = Program()
    p.traps(SHOW)
    for n in range(1, 14):
        p.at = START + 16 * n
        p.branch(HANDLER)
    show(p, False, False)
    p.at = HANDLER
    p.op(0x08, 0, 13)           # R13 = the register with the MBOX's value
    p.half(0xFF04)
    p.op(0x30, 12, 13)
    p.op(0x40, 11, 12)
    p.op(0x44, 13, 4)
    p.op(0x30, 12, 13)          # And its sender
    p.op(0x40, 10, 12)
    p.op(0xE3)
    p.words(VALUES, [number(r) for _ in range(64)])
    p.words(DATA, [number(r) for _ in range(DATA_SIZE // 4)])
    p.at = CODE
    p.number(15, VALUES)
    for i in range(1, 15):
        p.op(0x30, i, 15)
        p.op(0x44, 15, 4)
    p.number(9, r.choice([5, 20, 60, 300]))             # How many times round
    loop = p.at
    words = 0
    # On a ring, another way for a channel often loses a credit, which stops psim
    entries = [0, 1, 2, 2, 2] if not ring or r.randrange(12) == 0 else [2]
    for _ in range(r.randrange(5, 40)):
        kind = r.randrange(12)
        if kind < 6:                                    # A channel
            p.op(0x01, 8, r.randrange(4))
            p.op(0xE0 if r.randrange(40) == 0 else r.choice([0xE1, 0xE1, 0xE4, 0xE6, 0xE6, 0xE7]), r.randrange(1, 8), 8)
        elif kind < 8:                                  # An MBOX
            if r.randrange(2):
                p.op(0xE5, r.randrange(8), r.randrange(1, 14))
            else:
                p.number(8, r.randrange(1, 14) << 8 | r.choice([*cores, *cores, 0xFF, 77]))
                p.op(0xE2, r.randrange(8), 8)
        elif kind == 8:
            p.op(0xEA if r.randrange(12) == 0 else r.choice([0xE8, 0xE8, 0xE9, 0xEC]), r.randrange(1, 8), r.randrange(8))
        elif kind == 9:                                 # The memory they share
            p.op(0x01, 8, 8)
            p.op(0x69, 8, 14)
            p.op(0x69, 8, 14)
            p.op(0x44, 8, r.randrange(16))
            p.op(r.choice([0x10, 0x10, 0x15, 0x15, 0x32, 0x37]), *r.choice([(8, 8), (3, 8), (8, 3)]))
        elif kind == 10 and r.randrange(3) == 0:        # The network interface's registers
            what = r.choice([0, 0x0C, 0x0C, 0x10 if resets else 0x0C])
            word = r.randrange(4)
            if what == 0x0C:
                word = r.choice([*cores, 0xFF, 99]) << 24 | r.choice(entries) << 20 | r.randrange(4) << 16 \
                    | r.choice([*cores, 99]) << 8 | r.randrange(4)
            elif what == 0x10:
                word = 1 << r.choice(cores) if r.randrange(4) == 0 else 0
            p.words(FPU_VALUES + 4 * words, [word])
            p.number(8, FPU_VALUES + 4 * words)
            p.op(0x30, 7, 8)
            p.op(0x08, 0, 8)
            p.half(0xFF00 | what)
            p.op(0x35, 8, 7)
            words += 1
        else:
            code = r.choice([0x40, 0x41, 0x68, 0x78, 0x64, 0x44, 0x9A])
            p.op(code, r.randrange(1, 8), r.randrange(8))
    p.op(0x45, 9, 1)
    p.op(0x00, 14, 9)
    p.op(0xBD, 14, 0)
    p.half((loop - (p.at - 2)) // 2)
    p.branch(SHOW)
    return p.bytes()


def cluster(n, folder):
    """Cluster number n, written into folder: (its file, options)."""
    r = random.Random(f"cluster {n}")
    count = r.choice([1, 2, 2, 3, 3, 4, 5, 6])
    ids = list(range(count)) if n % 4 else r.sample(range(0, 31), count)
    ring = n % 2 == 1
    file = {"cores": []}
    if ring:
        file["topology"] = "ring"
        if n % 3 == 0:
            file["two_way_channels"] = True
    elif n % 3 == 0:
        file["topology"] = "point_to_point_fifo"
    resets = n % 5 == 0 and 0 in ids
    if resets:
        file["ni_reset"] = True
    if n % 7 == 0:
        file["report_cores"] = True
    if n % 3 != 1:
        file["shared_memory_size"] = r.choice([64, "0x100", 4096])
    if n % 9 == 0:
        file["shared_memory_base"] = r.choice(["0x80000000", 0x20000000, "0x4900"])
    taken = set()
    for i in range(count):
        name = f"c{n}_{i}.bin"
        (folder / name).write_bytes(talker(r, ids, ring, resets))
        core = {"id": ids[i], "binary": name}
        if r.randrange(3):
            core["name"] = f"core-{'abcdef'[i]}"
        if r.randrange(4) == 0:
            core["mem_size"] = r.choice(["0x8000", 32768, 262144])
        if r.randrange(5) == 0:
            core["initial_registers"] = {"R9": "0x10", "SP": 64, "r3": -1}
        for feature in ("mbox_receive", "wait_halt", "divider"):
            if r.randrange(12) == 0:
                core[feature] = False
        if r.randrange(4) == 0:
            core["clock_khz"] = 31250
        if r.randrange(3) == 0 and count > 1:
            core["mbox_target"] = r.choice(ids)
        routes = []
        for ch in range(4):
            to = (r.randrange(count), r.randrange(4))
            if r.randrange(4) == 0 or (ring and "two_way_channels" not in file and to in taken):
                continue
            taken.add(to)
            routes.append({"channel": ch, "target_core": ids[to[0]], "target_channel": to[1]})
        core["fifo_connections"] = {"tx": routes}
        if r.randrange(8) == 0:
            free = [c for c in (1, 2, 3) if c not in [t["channel"] for t in routes]]
            if free:
                core["spi_flash"] = {"channel": free[0], "bytes": "0x10000", "image": f"c{n}_0.bin", "at": 64}
        file["cores"].append(core)
    file["cores"][0]["fpu32"] = n % 11 == 0
    path = folder / f"c{n}.json"
    path.write_text(json.dumps(file, indent=1))
    options = ["-C", str(path), "--max-cycles", str(r.choice([500, 3000, 20000]))]
    names = [c.get("name", f"core{c['id']}") for c in file["cores"]]
    if n % 6 == 0:
        options += ["--core-stats", f"{r.choice(names)}:{hex(CODE + 2 * r.randrange(40, 60))}",
                    "--core-idle", f"{r.choice(names)}:{hex(CODE + 80)}-{hex(CODE + 120)}"]
    if n % 8 == 0:
        options += ["--no-exit-on-reset"]
    return path, options, r.choice(names)


def wrong_clusters(good):
    """Cluster files (their text) with one mistake each, from a right one."""
    def change(what):
        file = json.loads(json.dumps(good))
        what(file)
        return json.dumps(file)

    def core(key, value):
        return change(lambda f: f["cores"][1].update({key: value}))

    def top(key, value):
        return change(lambda f: f.update({key: value}))

    def route(**fields):
        return core("fifo_connections", {"tx": [{"channel": 1, "target_core": 0, "target_channel": 1} | fields]})

    flash = {"channel": 2, "image": "none.bin"}
    files = ["", "[]", "{", '{"cores": [}', "7", "{}", top("cores", []), top("cores", {}), top("cores", [1]), top("topology", "star"),
             top("shared_memory_size", "many"), top("shared_memory_base", True), top("report_cores", 1), top("two_way_channels", True),
             top("two_way_channels", 0), top("ni_reset", "yes"), core("id", 0), core("id", "x"), core("mem_size", 3000), core("mem_size", 0),
             core("mem_size", "0x"), core("divider", 1), core("fpu32", "on"), core("trap_15_to_vector", 2), core("clock_khz", 2.5),
             core("binary", "none.bin"), core("binary", "/none/at/all"), core("base_addr", "here"), core("initial_registers", {"R16": 1}),
             core("initial_registers", {"X": 1}), core("initial_registers", {"R1": "x"}), core("mbox_target", 9), core("mbox_target", "a"),
             route(channel=4), route(channel="z"), route(target_core=9), route(target_channel=-1), route(target_core=None),
             core("spi_flash", 1), core("spi_flash", {}), core("spi_flash", {"channel": 0}), core("spi_flash", {"channel": 1}),
             core("spi_flash", flash), core("spi_flash", flash | {"image": 3}),
             core("spi_flash", {"channel": 2, "image": good["cores"][0]["binary"], "at": "0x7FFFFF"}),
             change(lambda f: (f.update({"topology": "ring"}), [c.update({"fifo_connections": {"tx": [
                 {"channel": 1, "target_core": 0}]}}) for c in f["cores"]])),
             change(lambda f: [c.update({"id": c["id"] + 3}) for c in f["cores"]] and f.update({"ni_reset": True}))]
    udp = {"channel": 2}
    for name in ("udp_device", "frame_device"):
        files += [core(name, 1), core(name, {}), core(name, {"channel": 4}), core(name, {"channel": "x"}), core(name, udp | {"port": "x"}),
                  change(lambda f, name=name: f["cores"][1].update({name: {"channel": 0}, "console_input": True}))]
    files += [core("udp_device", udp | {"dest_core": "x"}), core("frame_device", udp | {"mdio_channel": 2}),
              core("frame_device", udp | {"mdio_channel": 5}), core("frame_device", udp | {"pings": "x"}),
              core("frame_device", udp | {"dhcp_lose": ["x"]}), core("frame_device", udp | {"host_ip": "1.2.3"}),
              core("frame_device", udp | {"host_ip": "1.2.3.256"}), core("frame_device", udp | {"host_mac": "1:2:3"}),
              change(lambda f: f["cores"][1].update({"udp_device": udp, "frame_device": udp})),
              change(lambda f: f["cores"][1].update({"udp_device": udp, "spi_flash": udp})),
              core("console_input", 1), change(lambda f: [c.update({"console_input": True}) for c in f["cores"]])]
    return files + [json.dumps(good)]
