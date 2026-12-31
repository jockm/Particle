#!/usr/bin/env python3
"""ParticleMan's image packer: checks an image's header and fills in its checksums.

The Action compiler (`--type program`, `--type module`) writes the header itself, in
assembly, with both checksums 0; the assembler resolves its offsets. pasm writes its
binary from PASM_ORIGIN (0x0100), so a binary holds zeros before the image. This
finishes the image:

  pm_image.py extract RAW --base ADDR -o IMAGE
        the image built at ADDR, cut out of pasm's binary RAW (a program: ADDR is
        PmWorkerProgramBase)
  pm_image.py link RAW_A RAW_B --bases A B [--symbols FILE] -o IMAGE
        a position-independent module from two builds of the same assembly, at
        bases A and B: every word that differs by B - A holds an address, and goes
        in the relocation table (as an offset from the image's start); any other
        difference is position-dependent code, an error. Then sealed. --symbols,
        for a library: as for seal, the symbols of the build at base A
  pm_image.py seal  IMAGE [--symbols FILE] [--debug FILE]
        check the header, then fill in both checksums. With --symbols, pasm's
        symbols of the same build (pasm --symbols), the file also gets a
        section table after the image, with the names of its functions: the
        kernel reads them for a fault report, and never loads them. With --debug,
        pasm's debug information of the same build (pasm --debug-info; a program
        built with action --debug), it gets a section with that too
  pm_image.py sources IMAGE FOLDER
        copies the source that a program's debug section names into FOLDER, under
        the paths it has there (from the folder this runs in), for ParticleMan's
        debug: a file outside this folder goes in by its name alone
  pm_image.py check IMAGE   check the header and both checksums
  pm_image.py dump  IMAGE   print the header
  pm_image.py place IMAGE --at ADDR -o OUT
        a module as a loader puts it at ADDR: each relocated word gets ADDR added
        (for psim's --load; the checksums no longer match, as in memory)
  pm_image.py bind IMAGE [--library LIB@ADDR ...] [--host HOST@ADDR] -o OUT
        an image's imports linked as a loader links them: for each library it
        imports, the library given with that name, its version checked (the same
        major version, a minor version at least the one imported), and its
        dispatcher's address (with the library at ADDR) written into the import's
        slot. The import named "host" is the allocator of whoever loaded it (a
        program that imports libraries exports it), given with --host. Place a
        module first, then bind it.
  pm_image.py embed IMAGE --name NAME -o OUT.act
        a checked image as an Action array of its words, `const u32 NAME[]`, in
        package main: the kernel's compiled-in program (phase 6, step 1)

The header's layout and every number come from
firmware/particleman/abi/particleman_abi.json (the PmImage group), through gen_abi.py.
The format is in Documentation/ParticleMan/contracts.md, "Images".

Standard library only, Python 3.8 or later. Exit status 0 on success, 1 otherwise.
"""

import argparse
import shutil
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
# Position-independent kinds: loaded anywhere, LoadAddress 0 (modules.md, 7.3)
MODULE_KINDS = {C[f"PmKind{k}"] for k in ("MiniProgram", "Monitor", "Driver", "Library")}
# pasm writes its binary from the vector table's address, whatever the code's .org
PASM_ORIGIN = C["PmVectorTableBase"]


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
    """The header's checksum and the image's (its Size bytes: not the sections)."""
    zeroed = {C["PmImageHeaderChecksumOffset"], C["PmImageFileChecksumOffset"]}
    return sum32(data, 0, HEADER, zeroed), sum32(data, 0, field(data, "Size"), zeroed)


def has_sections(data):
    return bool(field(data, "Flags") & C["PmImageHasSections"])


def sections_of(data):
    """The section table's entries: (kind, offset, bytes, checksum) for each, in order."""
    if not has_sections(data):
        return []
    at = field(data, "Size")
    out = []
    for i in range(u32(data, at + C["PmSectionsCountOffset"])):
        entry = at + C["PmSectionsFixedBytes"] + C["PmSectionEntryBytes"] * i
        out.append((u16(data, entry + C["PmSectionKindOffset"]), u32(data, entry + C["PmSectionAtOffset"]),
                    u32(data, entry + C["PmSectionBytesOffset"]),
                    u32(data, entry + C["PmSectionChecksumOffset"])))
    return out


def section_problems(data):
    """What is wrong with the section table and its sections, checksums included."""
    size = field(data, "Size")
    if size % 4 or size < HEADER or size + C["PmSectionsFixedBytes"] > len(data):
        return [f"the section table, at offset 0x{size:X}, is not inside the file"]
    count = u32(data, size + C["PmSectionsCountOffset"])
    end = size + C["PmSectionsFixedBytes"] + C["PmSectionEntryBytes"] * count
    if end > len(data):
        return [f"the section table's {count} entries run past the file's end"]
    problems = []
    check_at = size + C["PmSectionsChecksumOffset"]
    if sum32(data, size, end, {check_at}) != u32(data, check_at):
        problems.append("the section table's checksum doesn't match")
    sections = sections_of(data)
    if not sections or sections[0][:3] != (C["PmSectionKindImage"], 0, size):
        problems.append("the first section is not the image")
    for i, (kind, at, length, check) in enumerate(sections[1:], 1):
        if at % 4 or length % 4 or at < end or at + length > len(data):
            problems.append(f"section {i} is not inside the file, after the table")
        elif sum32(data, at, at + length, ()) != check:
            problems.append(f"section {i}'s checksum doesn't match")
        elif kind == C["PmSectionKindNames"]:
            problems.extend(names_problems(data[at:at + length], size))
        elif kind == C["PmSectionKindDebug"]:
            problems.extend(debug_problems(data[at:at + length]))
    return problems


def names_problems(section, size):
    """What is wrong with a names section of an image of `size` bytes."""
    fixed, entry = C["PmNamesFixedBytes"], C["PmNameEntryBytes"]
    count = u32(section, 0) if len(section) >= fixed else 0
    texts = fixed + entry * count
    if len(section) < fixed or texts > len(section):
        return ["the names section's entries run past its end"]
    last = -1
    for i in range(count):
        at = u32(section, fixed + entry * i + C["PmNameAtOffset"])
        text = u32(section, fixed + entry * i + C["PmNameTextOffset"])
        if not last < at < size:
            return [f"name {i} is out of order, or outside the image"]
        if not texts <= text < len(section) or b"\0" not in section[text:]:
            return [f"name {i}'s text is not a string inside the section"]
        last = at
    return []


def names_of(data):
    """The functions' names: (offset in the image, name) for each, in order of address."""
    for kind, at, length, _ in sections_of(data):
        if kind == C["PmSectionKindNames"]:
            s = data[at:at + length]
            out = []
            for i in range(u32(s, 0)):
                entry = C["PmNamesFixedBytes"] + C["PmNameEntryBytes"] * i
                text = u32(s, entry + C["PmNameTextOffset"])
                out.append((u32(s, entry + C["PmNameAtOffset"]),
                            s[text:s.index(b"\0", text)].decode("utf-8", "replace")))
            return out
    return []


BASIC_TYPES = {"u8", "s8", "u16", "s16", "u32", "s32", "bool", "string"}


def shown_name(label):
    """A label of the compiler's as a fault report shows it: _main is main,
    _lib.particleman.term..putNum..u32 (a package's function, and its arguments'
    types when there is more than one of that name) is term.putNum."""
    parts = label[1:].split("..")
    if len(parts) > 1 and all(t in BASIC_TYPES for t in parts[-1].split(".")):
        parts.pop()
    if len(parts) > 1:
        parts[0] = parts[0].rsplit(".", 1)[-1]
    return ".".join(parts)


def names_section(text, base, size):
    """The names section, from pasm's symbols (`text`) of an image of `size` bytes at
    `base`. A label that starts with '_' is a function (or a table after the code,
    which ends the last function); the compiler's own, inside one, start with '.'."""
    at = {}
    for line in text.splitlines():
        value, _, label = line.partition(" ")
        off = int(value, 16) - base
        if label.startswith("_") and HEADER <= off < size:
            name = shown_name(label.strip())
            if off not in at or (len(name), name) < (len(at[off]), at[off]):
                at[off] = name
    entries, texts = b"", b""
    first = C["PmNamesFixedBytes"] + C["PmNameEntryBytes"] * len(at)
    for off in sorted(at):
        entries += struct.pack("<II", off, first + len(texts))
        texts += at[off].encode("utf-8") + b"\0"
    out = struct.pack("<I", len(at)) + entries + texts
    return out + bytes(-len(out) % 4)


def debug_section(info, base):
    """The debug section, from pasm's debug file (`info`), for an image built at `base`:
    the same, with the addresses counted from the image's start."""
    out = bytearray(info)
    problems = debug_problems(out)
    if problems:
        raise ImageError(problems)
    less = base - u32(out, C["PmDebugBaseOffset"])
    struct.pack_into("<III", out, C["PmDebugBaseOffset"], base, 0, 0)       # Base, CodeBytes, CodeSum

    def move(table, entry, names, of=lambda word: True):
        at, step = u32(out, C[f"PmDebug{table}AtOffset"]), C[f"PmDebug{entry}Bytes"]
        for i in range(u32(out, C[f"PmDebug{table}Offset"])):
            for name in names:
                if of(at + step * i):
                    word = at + step * i + C[f"PmDebug{entry}{name}Offset"]
                    struct.pack_into("<I", out, word, (u32(out, word) - less) & 0xFFFFFFFF)

    def is_global(v):
        return u32(out, v + C["PmDebugVariableUntilOffset"]) == C["PmDebugEverywhere"]

    def in_program(v):
        place = struct.unpack_from("<H", out, v + C["PmDebugVariablePlaceOffset"])[0]
        return place & ~C["PmDebugHidden"] == C["PmDebugPlaceProgram"]

    move("Functions", "Function", ("At", "Body", "Leave", "End"))
    move("Lines", "Line", ("At",))
    move("Variables", "Variable", ("At",), in_program)
    move("Variables", "Variable", ("From", "Until"), lambda v: not is_global(v))
    move("Kinds", "KindOf", ("At",))
    return bytes(out)


def debug_problems(section):
    """What is wrong with a debug section, or a debug file."""
    if len(section) < C["PmDebugBytes"] or u32(section, 0) != C["PmDebugMagic"]:
        return ["the debug information doesn't start with PmDebugMagic"]
    version = struct.unpack_from("<H", section, C["PmDebugVersionOffset"])[0]
    if version != C["PmDebugVersion"]:
        return [f"the debug information is of version {version}, not {C['PmDebugVersion']}"]
    if struct.unpack_from("<H", section, C["PmDebugHeaderBytesOffset"])[0] < C["PmDebugBytes"]:
        return ["the debug information has no variables: build the program again"]
    for name, each in (("Files", 4), ("Functions", C["PmDebugFunctionBytes"]), ("Lines", C["PmDebugLineBytes"]),
                       ("Types", C["PmDebugTypeBytes"]), ("Fields", C["PmDebugFieldBytes"]),
                       ("Variables", C["PmDebugVariableBytes"]), ("Kinds", C["PmDebugKindOfBytes"])):
        count, at = u32(section, C[f"PmDebug{name}Offset"]), u32(section, C[f"PmDebug{name}AtOffset"])
        if at + each * count > len(section):
            return [f"the debug information's {name} run past its end"]
    return []


def add_sections(data, sections):
    """The image in `data` (its Size bytes) with a section table and `sections`, a
    list of (kind, bytes), after it. Its checksums are to be filled in after this."""
    size = field(data, "Size")
    out = bytearray(data[:size])
    struct.pack_into("<H", out, C["PmImageFlagsOffset"], field(data, "Flags") | C["PmImageHasSections"])
    at = size + C["PmSectionsFixedBytes"] + C["PmSectionEntryBytes"] * (len(sections) + 1)
    table = struct.pack("<II", len(sections) + 1, 0)
    table += struct.pack("<HHIII", C["PmSectionKindImage"], 0, 0, size, 0)
    for kind, body in sections:
        table += struct.pack("<HHIII", kind, 0, at, len(body), sum32(body, 0, len(body), ()))
        at += len(body)
    table = bytearray(table)
    struct.pack_into("<I", table, C["PmSectionsChecksumOffset"], sum32(table, 0, len(table), ()))
    return out + table + b"".join(body for _, body in sections)


def validate(data):
    """Checks everything but the header's two checksums; returns a list of problems."""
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
    if has_sections(data):
        problems.extend(section_problems(data))
        if size > len(data) or kind not in (C["PmKindProgram"], C["PmKindLibrary"]):
            problems.append("only a program or a library has sections yet, after its image")
            return problems
        data = data[:size]
    elif size != len(data):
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
    relocs = field(data, "Relocs")
    if relocs and HEADER <= relocs < len(data) and relocs % 4 == 0:
        problems.extend(reloc_problems(data, relocs))
    exports = field(data, "Exports")
    if exports and HEADER <= exports < len(data) and exports % 4 == 0:
        problems.extend(export_problems(data, exports, entry))
    imports = field(data, "Imports")
    if imports and HEADER <= imports < len(data) and imports % 4 == 0:
        problems.extend(import_problems(data, imports))
    if kind == C["PmKindLibrary"] and not exports:
        problems.append("a library has no export table")
    if kind in MODULE_KINDS and field(data, "LoadAddress") != 0:
        problems.append(f"a module loads anywhere: LoadAddress is 0x{field(data, 'LoadAddress'):X}, not 0")
    if kind == C["PmKindProgram"]:
        if field(data, "LoadAddress") != C["PmWorkerProgramBase"]:
            problems.append(f"a program loads at 0x{C['PmWorkerProgramBase']:X}, "
                            f"not 0x{field(data, 'LoadAddress'):X}")
        if field(data, "Relocs"):
            problems.append("a program has no relocs yet")
        if field(data, "Exports") and HEADER <= field(data, "Exports") < len(data) and \
                u32(data, field(data, "Exports")) != C["PmHostExportCount"]:
            problems.append("a program's only exports are its allocator, as a host: "
                            f"{C['PmHostExportCount']} of them")
    if kind == C["PmKindOs"]:
        if field(data, "LoadAddress") != C["PmBootPoint"]:
            problems.append(f"PARTICLE.OS loads at 0x{C['PmBootPoint']:X}, "
                            f"not 0x{field(data, 'LoadAddress'):X}")
        if field(data, "Exports") or field(data, "Imports") or field(data, "Relocs"):
            problems.append("PARTICLE.OS has no exports, imports or relocs yet")
    return problems


def reloc_problems(data, relocs):
    """What is wrong with the relocation table at `relocs`, if anything."""
    count = u32(data, relocs)
    end = relocs + C["PmRelocsFixedBytes"] + 4 * count
    if end > len(data):
        return [f"the relocation table's {count} entries run past the image's end"]
    problems = []
    for i in range(count):
        off = u32(data, relocs + C["PmRelocsFixedBytes"] + 4 * i)
        if off % 4 or not HEADER <= off <= relocs - 4:
            problems.append(f"relocation {i} is at offset 0x{off:X}: not a word between "
                            f"the header and the table")
    return problems


def export_problems(data, exports, entry):
    """What is wrong with the export table at `exports`, if anything."""
    count = u32(data, exports + C["PmExportsCountOffset"])
    names_at = exports + C["PmExportsFixedBytes"]
    if names_at + 4 * count > len(data):
        return [f"the export table's {count} entries run past the image's end"]
    problems = []
    dispatcher = u32(data, exports + C["PmExportsDispatcherOffset"])
    if dispatcher % 2 or not HEADER <= dispatcher < len(data):
        problems.append(f"the dispatcher's offset 0x{dispatcher:X} is not code inside the image")
    elif field(data, "Kind") == C["PmKindLibrary"] and dispatcher != entry:
        problems.append(f"a library's entry is its dispatcher (0x{dispatcher:X}), not 0x{entry:X}")
    for i in range(count):
        off = u32(data, names_at + 4 * i)
        if not HEADER <= off < len(data) or b"\0" not in data[off:]:
            problems.append(f"export {i}'s name, at offset 0x{off:X}, is not a string inside the image")
    return problems


def import_problems(data, imports):
    """What is wrong with the import table at `imports`, if anything."""
    count = u32(data, imports)
    first = imports + 4
    if first + C["PmImportEntryBytes"] * count > len(data):
        return [f"the import table's {count} entries run past the image's end"]
    problems = []
    for i in range(count):
        entry = first + C["PmImportEntryBytes"] * i
        slot = u32(data, entry + C["PmImportSlotOffset"])
        name = u32(data, entry + C["PmImportNameOffset"])
        if slot % 4 or not HEADER <= slot <= len(data) - 4:
            problems.append(f"import {i}'s slot, at offset 0x{slot:X}, is not a word inside the image")
        if not HEADER <= name < len(data) or b"\0" not in data[name:]:
            problems.append(f"import {i}'s name, at offset 0x{name:X}, is not a string inside the image")
    return problems


def imports_of(data):
    """The image's imports: (name, major, minor, slot offset) for each, in order."""
    imports = field(data, "Imports")
    if not imports:
        return []
    out = []
    for i in range(u32(data, imports)):
        entry = imports + 4 + C["PmImportEntryBytes"] * i
        name = u32(data, entry + C["PmImportNameOffset"])
        out.append((data[name:data.index(b"\0", name)].decode("utf-8", "replace"),
                    u16(data, entry + C["PmImportVersionMajorOffset"]),
                    u16(data, entry + C["PmImportVersionMinorOffset"]),
                    u32(data, entry + C["PmImportSlotOffset"])))
    return out


HOST = "host"


def bind(data, libraries, host=None):
    """`data` (an image, or a module already placed) with each import's slot holding
    the dispatcher's address of the library of that name. `libraries` is a list of
    (library image, address it is loaded at); each library must be a good, sealed
    library of a version the import accepts. `host` is (image, address) of whoever
    loads `data`, for its import named "host": an image that exports the
    allocator (PmHostExportCount exports), its version in LibVersion."""
    problems = validate(data)
    if problems:
        raise ImageError(problems)
    by_name = {}
    for lib, at in libraries:
        lib_problems = validate(lib)
        if field(lib, "Kind") != C["PmKindLibrary"]:
            lib_problems.append(f"{name_of(lib)} is a {KINDS.get(field(lib, 'Kind'), '?')}, not a library")
        if lib_problems:
            raise ImageError([f"library {name_of(lib)}: {q}" for q in lib_problems])
        by_name[name_of(lib)] = (lib, at)
    if host is not None:
        image, at = host
        host_problems = validate(image)
        exports = field(image, "Exports")
        if not exports or u32(image, exports) != C["PmHostExportCount"]:
            host_problems.append("it doesn't export an allocator (a program does when it imports libraries)")
        if host_problems:
            raise ImageError([f"host {name_of(image)}: {q}" for q in host_problems])
        by_name[HOST] = (image, at)
    out = bytearray(data)
    for name, major, minor, slot in imports_of(data):
        if name not in by_name:
            problems.append("it allocates, so it needs a host (--host)" if name == HOST
                            else f"it imports library '{name}', which was not given")
            continue
        lib, at = by_name[name]
        have = (field(lib, "LibVersionMajor"), field(lib, "LibVersionMinor"))
        if have[0] != major or have[1] < minor:
            problems.append(f"it was built against library '{name}' {major}.{minor}, and this one is "
                            f"{have[0]}.{have[1]}: the major version must be the same, the minor at least {minor}")
            continue
        dispatcher = u32(lib, field(lib, "Exports") + C["PmExportsDispatcherOffset"])
        struct.pack_into("<I", out, slot, (at + dispatcher) & 0xFFFFFFFF)
    if problems:
        raise ImageError(problems)
    return out


def export_names(data):
    """The names in the image's export table, in index order."""
    exports = field(data, "Exports")
    if not exports:
        return []
    names_at = exports + C["PmExportsFixedBytes"]
    count = u32(data, exports + C["PmExportsCountOffset"])
    out = []
    for i in range(count):
        off = u32(data, names_at + 4 * i)
        out.append(data[off:data.index(b"\0", off)].decode("utf-8", "replace"))
    return out


def relocations(data):
    """The offsets in the image's relocation table."""
    relocs = field(data, "Relocs")
    if not relocs:
        return []
    first = relocs + C["PmRelocsFixedBytes"]
    return [u32(data, first + 4 * i) for i in range(u32(data, relocs))]


def extract(raw, base):
    """The image built at `base`, cut out of pasm's binary `raw`, which starts at
    PASM_ORIGIN; everything before `base` must be zero. An image whose last file
    (an assembly routine, say) doesn't end on a word is padded with zeros to one,
    as `__image_end` is."""
    if base < PASM_ORIGIN:
        raise ImageError([f"the base 0x{base:X} is below pasm's origin 0x{PASM_ORIGIN:X}"])
    cut = base - PASM_ORIGIN
    if len(raw) <= cut:
        raise ImageError([f"pasm's binary ends at 0x{PASM_ORIGIN + len(raw):X}, "
                          f"before the base 0x{base:X}: was it built at another base?"])
    stray = next((i for i in range(cut) if raw[i]), None)
    if stray is not None:
        raise ImageError([f"pasm's binary has a byte at 0x{PASM_ORIGIN + stray:X}, before the "
                          f"base 0x{base:X}: was it built at another base?"])
    data = bytearray(raw[cut:])
    data += bytes(-len(data) % 4)
    return data


def link(raw_a, raw_b, base_a, base_b, symbols=None):
    """A module, with its relocation table, from two builds at different bases; sealed."""
    if base_a == base_b:
        raise ImageError(["the two bases must differ"])
    a, b = extract(raw_a, base_a), extract(raw_b, base_b)
    if len(a) != len(b):
        raise ImageError([f"the two builds differ in length ({len(a)} and {len(b)} bytes): "
                          "not the same assembly?"])
    problems = validate(a)
    if problems:
        raise ImageError(problems)
    if field(a, "Kind") not in MODULE_KINDS:
        raise ImageError([f"a {KINDS[field(a, 'Kind')]} is not position-independent; "
                          "link is for modules"])
    if field(a, "Relocs"):
        raise ImageError(["the image already has a relocation table"])
    delta = (base_b - base_a) & 0xFFFFFFFF
    offsets, wrong = [], []
    for off in range(0, len(a), 4):
        wa, wb = u32(a, off), u32(b, off)
        if wa == wb:
            continue
        target = (wa - base_a) & 0xFFFFFFFF
        if (wb - wa) & 0xFFFFFFFF == delta and off >= HEADER and target <= len(a):
            offsets.append(off)
            struct.pack_into("<I", a, off, target)
        else:
            wrong.append(f"the word at offset 0x{off:X} is 0x{wa:08X} at base 0x{base_a:X} and "
                         f"0x{wb:08X} at base 0x{base_b:X}: position-dependent code "
                         "(an address loaded with LDI or LOAD32?)")
    if wrong:
        raise ImageError(wrong)
    if offsets:
        table = len(a)
        a += struct.pack("<I", len(offsets)) + b"".join(struct.pack("<I", o) for o in offsets)
        struct.pack_into("<I", a, C["PmImageRelocsOffset"], table)
    struct.pack_into("<I", a, C["PmImageSizeOffset"], len(a))
    if symbols is not None:
        names = names_section(Path(symbols).read_text(), base_a, len(a))
        a = add_sections(a, [(C["PmSectionKindNames"], names)])
    problems = validate(a)
    if problems:
        raise ImageError(problems)
    head, whole = checksums(a)
    struct.pack_into("<I", a, C["PmImageHeaderChecksumOffset"], head)
    struct.pack_into("<I", a, C["PmImageFileChecksumOffset"], whole)
    return a


def place(data, at):
    """A checked module as a loader puts it at `at`: each relocated word gets `at` added."""
    problems = validate(data)
    head, whole = checksums(data)
    if (field(data, "HeaderChecksum"), field(data, "FileChecksum")) != (head, whole):
        problems.append("the checksums don't match: seal or link it first")
    if field(data, "Kind") not in MODULE_KINDS:
        problems.append(f"a {KINDS.get(field(data, 'Kind'), '?')} is not placed: it loads at its LoadAddress")
    if at % 4:
        problems.append(f"0x{at:X} is not a multiple of 4")
    if problems:
        raise ImageError(problems)
    out = bytearray(data)
    for off in relocations(data):
        struct.pack_into("<I", out, off, (u32(out, off) + at) & 0xFFFFFFFF)
    return out


def name_of(data):
    off = field(data, "Name")
    if not HEADER <= off < len(data):
        return "?"
    return data[off:data.index(b"\0", off)].decode("utf-8", "replace") if b"\0" in data[off:] else "?"


def seal(path, symbols=None, debug=None):
    data = bytearray(Path(path).read_bytes())
    problems = validate(data)
    sections = []
    if symbols is not None and not problems:
        names = names_section(Path(symbols).read_text(), field(data, "LoadAddress"), field(data, "Size"))
        sections.append((C["PmSectionKindNames"], names))
    if debug is not None and not problems:
        sections.append((C["PmSectionKindDebug"], debug_section(Path(debug).read_bytes(), field(data, "LoadAddress"))))
    if sections:
        data = add_sections(data, sections)
        problems = validate(data)
    if problems:
        raise ImageError(problems)
    head, whole = checksums(data)
    struct.pack_into("<I", data, C["PmImageHeaderChecksumOffset"], head)
    struct.pack_into("<I", data, C["PmImageFileChecksumOffset"], whole)
    Path(path).write_bytes(bytes(data))
    return data


def checksum_problems(data):
    head, whole = checksums(data)
    problems = []
    if field(data, "HeaderChecksum") != head:
        problems.append(f"HeaderChecksum is 0x{field(data, 'HeaderChecksum'):08X}, should be 0x{head:08X}")
    if field(data, "FileChecksum") != whole:
        problems.append(f"FileChecksum is 0x{field(data, 'FileChecksum'):08X}, should be 0x{whole:08X}")
    return problems


def check(path):
    data = Path(path).read_bytes()
    problems = validate(data)
    if not problems:
        problems = checksum_problems(data)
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
    if field(data, "Exports") and not validate(data):
        lines.append("exports: " + ", ".join(f"{i} {n}" for i, n in enumerate(export_names(data))))
    if field(data, "Imports") and not validate(data):
        lines.append("imports: " + ", ".join(f"{n} {a}.{b}" for n, a, b, _ in imports_of(data)))
    if field(data, "Relocs") and not validate(data):
        lines.append(f"relocations: {len(relocations(data))}")
    if has_sections(data) and not validate(data):
        kinds = {C["PmSectionKindImage"]: "image", C["PmSectionKindNames"]: "names",
                 C["PmSectionKindDebug"]: "debug"}
        lines.append("sections: " + ", ".join(f"{kinds.get(k, k)} ({n} bytes at 0x{a:X})"
                                              for k, a, n, _ in sections_of(data)))
        lines.append(f"names: {len(names_of(data))}")
    return "\n".join(lines)


def source_paths(data):
    """The paths of the source files in an image's debug section."""
    for kind, at, length, _ in sections_of(data):
        if kind == C["PmSectionKindDebug"]:
            sec = data[at:at + length]
            paths = u32(sec, C["PmDebugFilesAtOffset"])
            starts = [u32(sec, paths + 4 * i) for i in range(u32(sec, C["PmDebugFilesOffset"]))]
            return [bytes(sec[s:sec.index(0, s)]).decode() for s in starts]
    raise ImageError(["it has no debug information: build it with --debug, and seal it with --debug"])


def copy_sources(data, folder):
    """Copies them into `folder`; how many there were."""
    copied = 0
    for name in source_paths(data):
        source = Path(name)
        if not source.is_file():
            continue
        inside = not source.is_absolute() and ".." not in source.parts
        to = Path(folder) / (source if inside else source.name)
        to.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, to)
        copied += 1
    return copied


def embed(data, name):
    """The Action source of a const u32 array NAME holding the image's words."""
    problems = validate(data) + checksum_problems(data)
    if has_sections(data):
        problems.append("it has sections, which the kernel's compiled-in programs don't: seal it without --symbols")
    if problems:
        raise ImageError(problems)
    words = [u32(data, i) for i in range(0, len(data), 4)]
    rows = [", ".join(f"0x{w:08X}" for w in words[i:i + 8]) for i in range(0, len(words), 8)]
    return (f"// Generated by pm_image.py embed from the image {name_of(data)!r}: don't edit.\n"
            "package main;\n\n"
            f"const u32 {name}[{len(words)}] = {{\n    " + ",\n    ".join(rows) + "\n};\n")


def number(text):
    return int(text, 0)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="action", required=True)
    for name in ("seal", "check", "dump"):
        p = sub.add_parser(name)
        p.add_argument("image")
        if name == "seal":
            p.add_argument("--symbols", metavar="FILE")
            p.add_argument("--debug", metavar="FILE")
    p = sub.add_parser("extract")
    p.add_argument("raw")
    p.add_argument("--base", type=number, required=True)
    p.add_argument("-o", "--output", required=True)
    p = sub.add_parser("sources")
    p.add_argument("image")
    p.add_argument("folder")
    p = sub.add_parser("link")
    p.add_argument("raw_a")
    p.add_argument("raw_b")
    p.add_argument("--bases", type=number, nargs=2, required=True, metavar=("A", "B"))
    p.add_argument("--symbols", metavar="FILE")
    p.add_argument("-o", "--output", required=True)
    p = sub.add_parser("place")
    p.add_argument("image")
    p.add_argument("--at", type=number, required=True)
    p.add_argument("-o", "--output", required=True)
    p = sub.add_parser("embed")
    p.add_argument("image")
    p.add_argument("--name", required=True)
    p.add_argument("-o", "--output", required=True)
    p = sub.add_parser("bind")
    p.add_argument("image")
    p.add_argument("--library", action="append", default=[], metavar="LIB@ADDR")
    p.add_argument("--host", metavar="HOST@ADDR")
    p.add_argument("-o", "--output", required=True)
    args = ap.parse_args(argv)
    shown = getattr(args, "image", None) or getattr(args, "raw", None) or args.raw_a
    try:
        if args.action == "seal":
            data = seal(args.image, args.symbols, args.debug)
            print(f"pm_image: sealed {args.image} ({name_of(data)}, {len(data)} bytes)")
        elif args.action == "check":
            data = check(args.image)
            print(f"pm_image: {args.image} is a good image ({name_of(data)}, {len(data)} bytes)")
        elif args.action == "sources":
            n = copy_sources(check(args.image), args.folder)
            print(f"pm_image: {args.folder}: {n} source files of {args.image}")
        elif args.action == "dump":
            print(dump(Path(args.image).read_bytes()))
        elif args.action == "extract":
            data = extract(Path(args.raw).read_bytes(), args.base)
            Path(args.output).write_bytes(bytes(data))
            print(f"pm_image: {args.output}: {len(data)} bytes from 0x{args.base:X}")
        elif args.action == "link":
            data = link(Path(args.raw_a).read_bytes(), Path(args.raw_b).read_bytes(), *args.bases,
                        symbols=args.symbols)
            Path(args.output).write_bytes(bytes(data))
            print(f"pm_image: linked {args.output} ({name_of(data)}, {len(data)} bytes, "
                  f"{len(relocations(data))} relocations)")
        elif args.action == "embed":
            data = Path(args.image).read_bytes()
            Path(args.output).write_text(embed(data, args.name))
            print(f"pm_image: {args.output}: {name_of(data)} as {args.name} ({len(data) // 4} words)")
        elif args.action == "place":
            data = place(Path(args.image).read_bytes(), args.at)
            Path(args.output).write_bytes(bytes(data))
            print(f"pm_image: {args.output}: {name_of(data)} placed at 0x{args.at:X}")
        else:
            def image_at(option, spec):
                path, sep, at = spec.rpartition("@")
                if not sep or not path:
                    raise ImageError([f"{option} {spec}: give it as FILE@ADDRESS"])
                return Path(path).read_bytes(), number(at)

            libraries = [image_at("--library", spec) for spec in args.library]
            host = image_at("--host", args.host) if args.host else None
            data = bind(Path(args.image).read_bytes(), libraries, host)
            Path(args.output).write_bytes(bytes(data))
            names = ", ".join(f"{n} {a}.{b}" for n, a, b, _ in imports_of(data))
            print(f"pm_image: {args.output}: {name_of(data)} bound to {names}")
    except ImageError as e:
        for p in e.args[0]:
            print(f"pm_image: {shown}: {p}", file=sys.stderr)
        return 1
    except OSError as e:
        print(f"pm_image: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
