#!/usr/bin/env python3
"""ParticleMan's image packer: checks an image's header and fills in its checksums.

The Action compiler (`--emit program`) writes the header itself, in assembly, with
both checksums 0; the assembler resolves its offsets. This finishes the image:

  pm_image.py seal  IMAGE   check the header, then fill in both checksums
  pm_image.py check IMAGE   check the header and both checksums
  pm_image.py dump  IMAGE   print the header

The header's layout and every number come from
firmware/particleman/abi/particleman_abi.json (the PmImage group), through gen_abi.py.
The format is in Documentation/ParticleMan/contracts.md, "Images".

Standard library only, Python 3.8 or later. Exit status 0 on success, 1 otherwise.
"""

import argparse
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "abi"))
import gen_abi  # noqa: E402

BRA_OPCODE = 0xCC  # BRA disp16 (particle_spec.md, long branches): the EntryBranch


def constants():
    """Every ABI constant, by name."""
    sections = gen_abi.build(gen_abi.load(gen_abi.SOURCE))
    return {n: v for _, items in sections for n, v, _, _ in items}


C = constants()
HEADER = C["PmImageHeaderBytes"]
KINDS = {v: n[len("PmKind"):] for n, v in C.items() if n.startswith("PmKind")}


class ImageError(Exception):
    pass


def u16(data, off):
    return struct.unpack_from("<H", data, off)[0]


def u32(data, off):
    return struct.unpack_from("<I", data, off)[0]


def field(data, name):
    """A header field by its PmImage name, such as 'Size'."""
    off = C[f"PmImage{name}Offset"]
    nxt = sorted(v for n, v in C.items() if n.startswith("PmImage") and n.endswith("Offset") and v > off)
    size = (nxt[0] if nxt else HEADER) - off
    return u16(data, off) if size == 2 else u32(data, off)


def sum32(data, start, end, zeroed):
    """Sum32: the little-endian words of data[start:end], modulo 2^32, with the words
    at the offsets in `zeroed` counted as 0."""
    total = 0
    for off in range(start, end, 4):
        if off not in zeroed:
            total += u32(data, off)
    return total & 0xFFFFFFFF


def checksums(data):
    zeroed = {C["PmImageHeaderChecksumOffset"], C["PmImageFileChecksumOffset"]}
    return sum32(data, 0, HEADER, zeroed), sum32(data, 0, len(data), zeroed)


def validate(data):
    """Checks everything but the checksums; returns a list of problems."""
    problems = []
    if len(data) < HEADER:
        return [f"the image is {len(data)} bytes, shorter than its header ({HEADER})"]
    if len(data) % 4:
        problems.append(f"the image is {len(data)} bytes, not a whole number of words")
    if field(data, "Magic") != C["PmImageMagic"]:
        problems.append(f"magic is 0x{field(data, 'Magic'):08X}, not 0x{C['PmImageMagic']:08X} ('PART')")
        return problems
    if field(data, "FormatVersion") != C["PmImageFormatVersion"]:
        problems.append(f"format version {field(data, 'FormatVersion')}, not {C['PmImageFormatVersion']}")
    if field(data, "AbiVersion") != C["PmAbiVersion"]:
        problems.append(f"ABI version {field(data, 'AbiVersion')}, not {C['PmAbiVersion']}")
    kind = field(data, "Kind")
    if kind not in KINDS:
        problems.append(f"kind {kind} is not a PmKind value")
    size = field(data, "Size")
    if size != len(data):
        problems.append(f"Size says {size} bytes; the image is {len(data)}")

    def inside(name, value, align):
        if value == 0 and name in ("Exports", "Imports", "Relocs"):
            return
        if not HEADER <= value < len(data):
            problems.append(f"{name} offset 0x{value:X} is outside the image (after the header)")
        elif value % align:
            problems.append(f"{name} offset 0x{value:X} is not a multiple of {align}")

    entry = field(data, "Entry")
    inside("Entry", entry, 2)
    word = u16(data, C["PmImageEntryBranchOffset"])
    if word >> 8 != BRA_OPCODE or word & 0xFF:
        problems.append(f"the entry branch is 0x{word:04X}, not a BRA (0x{BRA_OPCODE:02X}00)")
    else:
        disp = struct.unpack_from("<h", data, C["PmImageEntryBranchOffset"] + 2)[0]
        target = C["PmImageEntryBranchOffset"] + disp * 2
        if target != entry:
            problems.append(f"the entry branch goes to 0x{target:X}, not to Entry (0x{entry:X})")
    name = field(data, "Name")
    inside("Name", name, 1)
    if HEADER <= name < len(data) and b"\0" not in data[name:]:
        problems.append("the name has no NUL at its end")
    for table in ("Exports", "Imports", "Relocs"):
        inside(table, field(data, table), 4)
    if kind == C["PmKindProgram"]:
        if field(data, "LoadAddress") != C["PmWorkerProgramBase"]:
            problems.append(f"a program loads at 0x{C['PmWorkerProgramBase']:X}, "
                            f"not 0x{field(data, 'LoadAddress'):X}")
        for table in ("Exports", "Imports", "Relocs"):
            if field(data, table):
                problems.append(f"a program has no {table.lower()} yet")
    return problems


def name_of(data):
    off = field(data, "Name")
    if not HEADER <= off < len(data):
        return "?"
    return data[off:data.index(b"\0", off)].decode("utf-8", "replace") if b"\0" in data[off:] else "?"


def seal(path):
    data = bytearray(Path(path).read_bytes())
    problems = validate(data)
    if problems:
        raise ImageError(problems)
    head, whole = checksums(data)
    struct.pack_into("<I", data, C["PmImageHeaderChecksumOffset"], head)
    struct.pack_into("<I", data, C["PmImageFileChecksumOffset"], whole)
    Path(path).write_bytes(bytes(data))
    return data


def check(path):
    data = Path(path).read_bytes()
    problems = validate(data)
    head, whole = checksums(data)
    if field(data, "HeaderChecksum") != head:
        problems.append(f"HeaderChecksum is 0x{field(data, 'HeaderChecksum'):08X}, should be 0x{head:08X}")
    if field(data, "FileChecksum") != whole:
        problems.append(f"FileChecksum is 0x{field(data, 'FileChecksum'):08X}, should be 0x{whole:08X}")
    if problems:
        raise ImageError(problems)
    return data


def dump(data):
    names = [n[len("PmImage"):-len("Offset")] for n, _ in
             sorted(((n, v) for n, v in C.items() if n.startswith("PmImage") and n.endswith("Offset")),
                    key=lambda x: x[1])]
    lines = [f"name: {name_of(data)}"]
    for n in names:
        v = field(data, n)
        shown = KINDS.get(v, "?") if n == "Kind" else f"0x{v:X}"
        lines.append(f"{n}: {shown}")
    return "\n".join(lines)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("action", choices=["seal", "check", "dump"])
    ap.add_argument("image")
    args = ap.parse_args(argv)
    try:
        if args.action == "seal":
            data = seal(args.image)
            print(f"pm_image: sealed {args.image} ({name_of(data)}, {len(data)} bytes)")
        elif args.action == "check":
            data = check(args.image)
            print(f"pm_image: {args.image} is a good image ({name_of(data)}, {len(data)} bytes)")
        else:
            print(dump(Path(args.image).read_bytes()))
    except ImageError as e:
        for p in e.args[0]:
            print(f"pm_image: {args.image}: {p}", file=sys.stderr)
        return 1
    except OSError as e:
        print(f"pm_image: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
