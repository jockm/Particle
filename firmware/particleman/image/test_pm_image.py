#!/usr/bin/env python3
"""Tests of pm_image.py. Run: python3 firmware/particleman/image/test_pm_image.py"""

import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pm_image  # noqa: E402

C = pm_image.C


def program_image(name=b"hello", code=b"\x00\x00" * 6, entry_pad=0, kind=None):
    """An image laid out as the compiler's --type program lays it out: the header,
    the name (NUL-terminated, then padded to a word), then the code."""
    name_off = C["PmImageHeaderBytes"]
    name_bytes = name + b"\0"
    name_bytes += b"\0" * (-len(name_bytes) % 4)
    entry = name_off + len(name_bytes) + entry_pad
    body = name_bytes + b"\0" * entry_pad + code
    body += b"\0" * (-(C["PmImageHeaderBytes"] + len(body)) % 4)
    size = C["PmImageHeaderBytes"] + len(body)
    h = bytearray(C["PmImageHeaderBytes"])

    def put(name, fmt, value):
        struct.pack_into(fmt, h, C[f"PmImage{name}Offset"], value)

    put("Magic", "<I", C["PmImageMagic"])
    branch_at = C["PmImageEntryBranchOffset"]
    struct.pack_into("<Hh", h, branch_at, pm_image.BRA_OPCODE << 8, (entry - branch_at) // 2)
    put("FormatVersion", "<H", C["PmImageFormatVersion"])
    put("Kind", "<H", C["PmKindProgram"] if kind is None else kind)
    put("AbiVersion", "<H", C["PmAbiVersion"])
    put("Size", "<I", size)
    load = {None: C["PmWorkerProgramBase"], C["PmKindOs"]: C["PmBootPoint"]}.get(kind, 0)
    put("LoadAddress", "<I", load)
    put("Entry", "<I", entry)
    put("Name", "<I", name_off)
    return bytearray(h + body)


class Packer(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = Path(self.dir.name) / "hello.prg"

    def tearDown(self):
        self.dir.cleanup()

    def write(self, data):
        self.path.write_bytes(bytes(data))

    def problems(self, data):
        return " / ".join(pm_image.validate(data))

    def test_seal_then_check(self):
        self.write(program_image())
        pm_image.seal(self.path)
        data = pm_image.check(self.path)
        self.assertEqual(pm_image.name_of(data), "hello")
        head, whole = pm_image.checksums(data)
        self.assertEqual(pm_image.field(data, "HeaderChecksum"), head)
        self.assertEqual(pm_image.field(data, "FileChecksum"), whole)
        self.assertNotEqual(head, 0)

    def test_seal_is_idempotent(self):
        self.write(program_image())
        first = bytes(pm_image.seal(self.path))
        second = bytes(pm_image.seal(self.path))
        self.assertEqual(first, second)

    def test_check_finds_a_changed_byte(self):
        self.write(program_image())
        pm_image.seal(self.path)
        data = bytearray(self.path.read_bytes())
        data[-1] ^= 0x01
        self.write(data)
        with self.assertRaises(pm_image.ImageError) as cm:
            pm_image.check(self.path)
        self.assertIn("FileChecksum", " ".join(cm.exception.args[0]))

    def test_unsealed_fails_check(self):
        self.write(program_image())
        with self.assertRaises(pm_image.ImageError):
            pm_image.check(self.path)

    def test_bad_magic(self):
        data = program_image()
        data[0] ^= 0xFF
        self.assertIn("magic", self.problems(data))

    def test_wrong_size(self):
        data = program_image() + b"\0\0\0\0"
        self.assertIn("Size says", self.problems(data))

    def test_not_whole_words(self):
        data = program_image() + b"\0\0"
        self.assertIn("whole number of words", self.problems(data))

    def test_branch_must_reach_entry(self):
        data = program_image()
        struct.pack_into("<h", data, C["PmImageEntryBranchOffset"] + 2, 1)
        self.assertIn("entry branch goes to", self.problems(data))

    def test_branch_must_be_bra(self):
        data = program_image()
        struct.pack_into("<H", data, C["PmImageEntryBranchOffset"], 0x0000)
        self.assertIn("not a BRA", self.problems(data))

    def test_versions(self):
        data = program_image()
        struct.pack_into("<H", data, C["PmImageAbiVersionOffset"], 99)
        struct.pack_into("<H", data, C["PmImageFormatVersionOffset"], 98)
        text = self.problems(data)
        self.assertIn("ABI version 99", text)
        self.assertIn("format version 98", text)

    def test_program_load_address(self):
        data = program_image()
        struct.pack_into("<I", data, C["PmImageLoadAddressOffset"], 0x2000)
        self.assertIn("a program loads at", self.problems(data))

    def test_os_image(self):
        data = program_image(kind=C["PmKindOs"])
        self.assertEqual("", self.problems(data))

    def test_os_load_address(self):
        data = program_image(kind=C["PmKindOs"])
        struct.pack_into("<I", data, C["PmImageLoadAddressOffset"], C["PmWorkerProgramBase"])
        self.assertIn("PARTICLE.OS loads at 0x2000", self.problems(data))

    def test_extract_pads_to_a_word(self):
        raw = bytes(0x0F00) + bytes(program_image())[:-2]
        data = pm_image.extract(raw, 0x1000)
        self.assertEqual(len(data) % 4, 0)

    def test_embed(self):
        self.write(program_image())
        sealed = pm_image.seal(self.path)
        text = pm_image.embed(bytes(sealed), "Boot")
        self.assertIn("package main;", text)
        self.assertIn(f"const u32 Boot[{len(sealed) // 4}] = {{", text)
        self.assertIn("0x54524150", text)    # 'PART'
        with self.assertRaises(pm_image.ImageError):
            pm_image.embed(bytes(program_image()), "Boot")    # not sealed

    def test_offsets_inside(self):
        data = program_image()
        struct.pack_into("<I", data, C["PmImageNameOffset"], 0x10000)
        self.assertIn("Name offset", self.problems(data))

    def test_program_has_no_tables(self):
        data = program_image()
        struct.pack_into("<I", data, C["PmImageRelocsOffset"], C["PmImageHeaderBytes"])
        self.assertIn("no relocs", self.problems(data))

    def test_dump(self):
        text = pm_image.dump(program_image())
        self.assertIn("name: hello", text)
        self.assertIn("Kind: Program", text)

    def test_header_layout_matches_the_compiler(self):
        # The compiler writes the header field by field (codegen.dart,
        # _emitProgramImage): 4+4+2+2+4+2+2+4*9+2+2+4+4 bytes, in this order.
        order = ["Magic", "EntryBranch", "FormatVersion", "Kind", "CapsRequired",
                 "AbiVersion", "Flags", "Size", "BssBytes", "StackBytes", "LoadAddress",
                 "Entry", "Name", "Exports", "Imports", "Relocs", "LibVersionMajor",
                 "LibVersionMinor", "HeaderChecksum", "FileChecksum"]
        offsets = [C[f"PmImage{n}Offset"] for n in order]
        self.assertEqual(offsets, sorted(offsets))
        self.assertEqual(C["PmImageHeaderBytes"], 68)



def module_build(base, pointers=(0x50,), extra=b""):
    """pasm's binary of a mini program built at `base`: zeros from PASM_ORIGIN, then a
    module image whose data holds the address `base + p` for each p in `pointers`
    (as a .word of a label does), then `extra`."""
    data = b"".join(struct.pack("<I", base + q) for q in pointers) + b"\x11\x22\x33\x44" + extra
    image = program_image(code=b"\x00\x00" * 2 + data, kind=C["PmKindMiniProgram"])
    return bytes(base - pm_image.PASM_ORIGIN) + bytes(image)


A, B = 0x1000, 0x3A00


class Modules(unittest.TestCase):
    def test_extract(self):
        image = pm_image.extract(module_build(A), A)
        self.assertEqual(pm_image.field(image, "Magic"), C["PmImageMagic"])
        self.assertEqual(pm_image.validate(image), [])

    def test_extract_refuses_a_byte_before_the_base(self):
        raw = bytearray(module_build(A))
        raw[0x10] = 1
        with self.assertRaisesRegex(pm_image.ImageError, "another base"):
            pm_image.extract(raw, A)

    def test_extract_refuses_a_short_binary(self):
        with self.assertRaisesRegex(pm_image.ImageError, "before the base"):
            pm_image.extract(bytes(0x10), A)

    def test_extract_refuses_a_base_below_the_origin(self):
        with self.assertRaisesRegex(pm_image.ImageError, "below pasm"):
            pm_image.extract(bytes(0x100), 0x80)

    def test_link_finds_the_addresses(self):
        image = pm_image.link(module_build(A, (0x50, 0x0)), module_build(B, (0x50, 0x0)), A, B)
        offsets = pm_image.relocations(image)
        self.assertEqual(len(offsets), 2)
        # Each relocated word now holds its target's offset from the image's start
        self.assertEqual([pm_image.u32(image, o) for o in offsets], [0x50, 0x0])
        self.assertEqual(pm_image.field(image, "Size"), len(image))
        self.assertEqual(pm_image.field(image, "Relocs"), len(image) - 12)
        self.assertEqual(pm_image.validate(image), [])
        head, whole = pm_image.checksums(image)
        self.assertEqual((pm_image.field(image, "HeaderChecksum"), pm_image.field(image, "FileChecksum")),
                         (head, whole))

    def test_link_without_addresses_has_no_table(self):
        image = pm_image.link(module_build(A, ()), module_build(B, ()), A, B)
        self.assertEqual(pm_image.field(image, "Relocs"), 0)
        self.assertEqual(pm_image.relocations(image), [])

    def test_link_refuses_position_dependent_code(self):
        raw_b = bytearray(module_build(B))
        raw_b[-2] ^= 0x40  # a byte that differs, but not by B - A
        with self.assertRaisesRegex(pm_image.ImageError, "position-dependent"):
            pm_image.link(module_build(A), raw_b, A, B)

    def test_link_refuses_an_address_outside_the_image(self):
        far = 0x10000
        with self.assertRaisesRegex(pm_image.ImageError, "position-dependent"):
            pm_image.link(module_build(A, (far,)), module_build(B, (far,)), A, B)

    def test_link_refuses_builds_of_different_lengths(self):
        with self.assertRaisesRegex(pm_image.ImageError, "differ in length"):
            pm_image.link(module_build(A), module_build(B, extra=b"\0" * 4), A, B)

    def test_link_refuses_a_program(self):
        raw = bytes(A - pm_image.PASM_ORIGIN) + bytes(program_image())
        raw_b = bytes(B - pm_image.PASM_ORIGIN) + bytes(program_image())
        with self.assertRaisesRegex(pm_image.ImageError, "not position-independent"):
            pm_image.link(raw, raw_b, A, B)

    def test_link_refuses_equal_bases(self):
        with self.assertRaisesRegex(pm_image.ImageError, "must differ"):
            pm_image.link(module_build(A), module_build(A), A, A)

    def test_place_adds_the_address(self):
        image = pm_image.link(module_build(A, (0x50,)), module_build(B, (0x50,)), A, B)
        off = pm_image.relocations(image)[0]
        for at in (0x2000, 0x7A40):
            placed = pm_image.place(image, at)
            self.assertEqual(pm_image.u32(placed, off), at + 0x50)
            # Nothing else changes
            changed = [i for i in range(0, len(image), 4) if pm_image.u32(placed, i) != pm_image.u32(image, i)]
            self.assertEqual(changed, [off])

    def test_place_needs_a_sealed_module(self):
        image = pm_image.link(module_build(A), module_build(B), A, B)
        image[-1] ^= 1
        with self.assertRaisesRegex(pm_image.ImageError, "checksums"):
            pm_image.place(image, 0x2000)
        program = program_image()
        with self.assertRaisesRegex(pm_image.ImageError, "not placed"):
            pm_image.place(program, 0x2000)

    def test_place_needs_a_word_address(self):
        image = pm_image.link(module_build(A), module_build(B), A, B)
        with self.assertRaisesRegex(pm_image.ImageError, "multiple of 4"):
            pm_image.place(image, 0x2002)

    def test_module_load_address_is_zero(self):
        data = program_image(kind=C["PmKindMiniProgram"])
        struct.pack_into("<I", data, C["PmImageLoadAddressOffset"], 0x1000)
        self.assertIn("loads anywhere", " / ".join(pm_image.validate(data)))

    def test_relocation_must_be_inside_the_image(self):
        image = pm_image.link(module_build(A), module_build(B), A, B)
        table = pm_image.field(image, "Relocs")
        struct.pack_into("<I", image, table + 4, 0x2)
        self.assertIn("relocation 0", " / ".join(pm_image.validate(image)))
        struct.pack_into("<I", image, table, 99)
        self.assertIn("run past", " / ".join(pm_image.validate(image)))

    def test_command_line(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            (d / "a.bin").write_bytes(module_build(A))
            (d / "b.bin").write_bytes(module_build(B))
            argv = ["link", str(d / "a.bin"), str(d / "b.bin"), "--bases", hex(A), hex(B),
                    "-o", str(d / "m.mod")]
            self.assertEqual(pm_image.main(argv), 0)
            self.assertEqual(pm_image.main(["check", str(d / "m.mod")]), 0)
            self.assertEqual(pm_image.main(["place", str(d / "m.mod"), "--at", "0x2000",
                                            "-o", str(d / "m.bin")]), 0)
            raw = bytes(A - pm_image.PASM_ORIGIN) + bytes(program_image())
            (d / "p.bin").write_bytes(raw)
            self.assertEqual(pm_image.main(["extract", str(d / "p.bin"), "--base", hex(A),
                                            "-o", str(d / "p.prg")]), 0)
            self.assertEqual((d / "p.prg").read_bytes(), bytes(program_image()))


def library_image(names=(b"add", b"count"), kind=C["PmKindLibrary"]):
    """A library laid out as the compiler's --type library lays it out: the header,
    the name, the dispatcher (its entry), then the export table and the names. With
    kind None, a program that exports its allocator as a host (the names given)."""
    data = program_image(code=b"\x00\x00" * 4, kind=kind)
    dispatcher = pm_image.field(data, "Entry")
    table = len(data)
    fixed = C["PmExportsFixedBytes"]
    strings = len(data) + fixed + 4 * len(names)
    offsets, blob = [], b""
    for n in names:
        offsets.append(strings + len(blob))
        blob += n + b"\0"
    blob += b"\0" * (-len(blob) % 4)
    data += struct.pack("<II", len(names), dispatcher) + b"".join(struct.pack("<I", o) for o in offsets)
    data += blob
    struct.pack_into("<I", data, C["PmImageExportsOffset"], table)
    struct.pack_into("<I", data, C["PmImageSizeOffset"], len(data))
    return data


class Libraries(unittest.TestCase):
    def test_a_good_library(self):
        data = library_image()
        self.assertEqual(pm_image.validate(data), [])
        self.assertEqual(pm_image.export_names(data), ["add", "count"])
        self.assertIn("exports: 0 add, 1 count", pm_image.dump(data))

    def test_a_library_with_names(self):
        names = pm_image.names_section(f"0x{A + pm_image.HEADER + 4:08X} _apps.lib.calc..add\n", A, 0x100)
        data = pm_image.add_sections(library_image(), [(C["PmSectionKindNames"], names)])
        self.assertEqual(pm_image.validate(data), [])
        self.assertEqual(pm_image.names_of(data), [(pm_image.HEADER + 4, "calc.add")])
        self.assertEqual(pm_image.export_names(data), ["add", "count"])
        struct.pack_into("<H", data, C["PmImageKindOffset"], C["PmKindDriver"])
        self.assertIn("only a program or a library has sections", " / ".join(pm_image.validate(data)))

    def test_a_program_with_debug_information(self):
        # A function "f" of a.act, its one line, a local "x" and a global "g" of
        # one type, and what has the address of a table, as pasm writes them: from 0x100
        at = 0x1000 - 0x100 + pm_image.HEADER
        info = struct.pack("<IHHIII", C["PmDebugMagic"], 1, C["PmDebugBytes"], 0x100, 8, 99)
        types = C["PmDebugBytes"] + 4 + C["PmDebugFunctionBytes"] + C["PmDebugLineBytes"]
        variables = types + C["PmDebugTypeBytes"]
        kinds = variables + 2 * C["PmDebugVariableBytes"]
        texts = kinds + C["PmDebugKindOfBytes"]
        info += struct.pack("<IIIIII", 1, 76, 1, 80, 1, 80 + 28)
        info += struct.pack("<IIIIIIII", 1, types, 0, variables, 2, variables, 1, kinds)
        info += struct.pack("<I", texts)
        info += struct.pack("<IIIIIHHI", at, at + 2, at + 4, at + 6, texts + 6, 0, 0, 7)
        info += struct.pack("<IHH", at + 2, 0, 8)
        info += struct.pack("<HHIIII", C["PmDebugKindUnsigned"], C["PmDebugNoType"], 4, 0, 0, texts + 8)
        info += struct.pack("<IIiHHI", at + 2, at + 4, -4, 0, C["PmDebugPlaceFrame"], texts + 12)
        info += struct.pack("<IIIHHI", 0, C["PmDebugEverywhere"], at + 8, 0, C["PmDebugPlaceProgram"], texts + 14)
        info += struct.pack("<IHH", at + 12, 0, 0) + b"a.act\0f\0u32\0x\0g\0"
        section = pm_image.debug_section(info, 0x1000)
        self.assertEqual(pm_image.debug_problems(section), [])
        self.assertEqual(struct.unpack_from("<III", section, 8), (0x1000, 0, 0))
        self.assertEqual(struct.unpack_from("<IIII", section, 80),
                         tuple(pm_image.HEADER + i for i in (0, 2, 4, 6)))
        self.assertEqual(struct.unpack_from("<I", section, 108), (pm_image.HEADER + 2,))
        self.assertEqual(struct.unpack_from("<IIi", section, variables), (pm_image.HEADER + 2, pm_image.HEADER + 4, -4))
        self.assertEqual(struct.unpack_from("<III", section, variables + 20), (0, C["PmDebugEverywhere"], pm_image.HEADER + 8))
        self.assertEqual(struct.unpack_from("<I", section, kinds), (pm_image.HEADER + 12,))
        # Its source, by the paths it has: one outside the folder by its name
        image = bytearray(pm_image.add_sections(program_image(), [(C["PmSectionKindDebug"], section)]))
        self.assertEqual(pm_image.source_paths(image), ["a.act"])
        self.assertRaises(pm_image.ImageError, pm_image.source_paths, program_image())
        here = os.getcwd()
        with tempfile.TemporaryDirectory() as folder:
            os.chdir(folder)
            try:
                self.assertEqual(pm_image.copy_sources(image, "out"), 0)
                Path("a.act").write_text("package main;\n")
                self.assertEqual(pm_image.copy_sources(image, "out/source"), 1)
                self.assertEqual(Path("out/source/a.act").read_text(), "package main;\n")
            finally:
                os.chdir(here)
        old = section[:6] + struct.pack("<H", 44) + section[8:]
        self.assertIn("no variables", pm_image.debug_problems(old)[0])
        self.assertEqual(pm_image.debug_problems(section[:90]), ["the debug information's Functions run past its end"])
        self.assertIn("PmDebugMagic", pm_image.debug_problems(b"\0" * 90)[0])

    def test_a_library_needs_exports(self):
        data = library_image()
        struct.pack_into("<I", data, C["PmImageExportsOffset"], 0)
        self.assertIn("no export table", " / ".join(pm_image.validate(data)))

    def test_the_entry_is_the_dispatcher(self):
        data = library_image()
        table = pm_image.field(data, "Exports")
        struct.pack_into("<I", data, table + C["PmExportsDispatcherOffset"], pm_image.field(data, "Entry") + 2)
        self.assertIn("entry is its dispatcher", " / ".join(pm_image.validate(data)))

    def test_export_names_inside(self):
        data = library_image()
        table = pm_image.field(data, "Exports")
        struct.pack_into("<I", data, table + C["PmExportsFixedBytes"] + 4, 0x9999)
        self.assertIn("export 1's name", " / ".join(pm_image.validate(data)))
        struct.pack_into("<I", data, table + C["PmExportsCountOffset"], 500)
        self.assertIn("run past", " / ".join(pm_image.validate(data)))

    def test_a_library_links(self):
        base_a, base_b = 0x1000, 0x3A00
        raw_a = bytes(base_a - pm_image.PASM_ORIGIN) + bytes(library_image())
        raw_b = bytes(base_b - pm_image.PASM_ORIGIN) + bytes(library_image())
        image = pm_image.link(raw_a, raw_b, base_a, base_b)
        self.assertEqual(pm_image.export_names(image), ["add", "count"])
        self.assertEqual(pm_image.field(image, "Relocs"), 0)


def with_version(data, major, minor):
    struct.pack_into("<HH", data, C["PmImageLibVersionMajorOffset"], major, minor)
    return data


def importer_image(library=b"calc", major=1, minor=2):
    """A program laid out as the compiler lays out one with a dynamic import: then the
    import table (the count, one entry), the library's name, and the slot."""
    data = program_image()
    table = len(data)
    name_at = table + 4 + C["PmImportEntryBytes"]
    name = library + b"\0"
    name += b"\0" * (-len(name) % 4)
    slot = name_at + len(name)
    data += struct.pack("<IIIHH", 1, slot, name_at, major, minor)[:4 + C["PmImportEntryBytes"]]
    data += name + struct.pack("<I", 0)
    struct.pack_into("<I", data, C["PmImageImportsOffset"], table)
    struct.pack_into("<I", data, C["PmImageSizeOffset"], len(data))
    return data


class Imports(unittest.TestCase):
    def setUp(self):
        self.lib = with_version(library_image(), 1, 3)
        self.lib = bytearray(pm_image.link(bytes(0x1000 - pm_image.PASM_ORIGIN) + bytes(self.lib),
                                           bytes(0x3A00 - pm_image.PASM_ORIGIN) + bytes(self.lib),
                                           0x1000, 0x3A00))
        # The library's name is its image name; the importer asks for "hello"
        self.prog = importer_image(b"hello")

    def test_a_program_may_have_imports(self):
        self.assertEqual(pm_image.validate(self.prog), [])
        self.assertEqual([i[:3] for i in pm_image.imports_of(self.prog)], [("hello", 1, 2)])
        self.assertIn("imports: hello 1.2", pm_image.dump(self.prog))

    def test_bind_writes_the_dispatcher_address_into_the_slot(self):
        bound = pm_image.bind(self.prog, [(self.lib, 0x6000)])
        slot = pm_image.imports_of(self.prog)[0][3]
        dispatcher = pm_image.u32(self.lib, pm_image.field(self.lib, "Exports") + C["PmExportsDispatcherOffset"])
        self.assertEqual(pm_image.u32(bound, slot), 0x6000 + dispatcher)
        changed = [i for i in range(0, len(bound), 4) if pm_image.u32(bound, i) != pm_image.u32(self.prog, i)]
        self.assertEqual(changed, [slot])

    def test_bind_checks_the_version(self):
        for major, minor in ((2, 0), (1, 2)):
            lib = with_version(bytearray(self.lib), major, minor)
            if (major, minor) == (1, 2):
                pm_image.bind(self.prog, [(lib, 0x6000)])  # an equal minor version is enough
                continue
            with self.assertRaisesRegex(pm_image.ImageError, "major version must be the same"):
                pm_image.bind(self.prog, [(lib, 0x6000)])
        old = with_version(bytearray(self.lib), 1, 1)
        with self.assertRaisesRegex(pm_image.ImageError, "the minor at least 2"):
            pm_image.bind(self.prog, [(old, 0x6000)])

    def test_bind_needs_every_library(self):
        with self.assertRaisesRegex(pm_image.ImageError, "which was not given"):
            pm_image.bind(importer_image(b"other"), [(self.lib, 0x6000)])

    def test_bind_needs_a_library(self):
        with self.assertRaisesRegex(pm_image.ImageError, "not a library"):
            pm_image.bind(self.prog, [(program_image(), 0x6000)])

    def test_import_table_inside(self):
        data = importer_image()
        table = pm_image.field(data, "Imports")
        struct.pack_into("<I", data, table + 4 + C["PmImportSlotOffset"], 0x99999)
        self.assertIn("import 0's slot", " / ".join(pm_image.validate(data)))

    def test_command_line(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            (d / "calc.mod").write_bytes(bytes(self.lib))
            (d / "prog.prg").write_bytes(bytes(self.prog))
            argv = ["bind", str(d / "prog.prg"), "--library", f"{d / 'calc.mod'}@0x6000",
                    "-o", str(d / "prog.bound")]
            self.assertEqual(pm_image.main(argv), 0)
            self.assertNotEqual((d / "prog.bound").read_bytes(), bytes(self.prog))


class Host(unittest.TestCase):
    def setUp(self):
        self.host = with_version(library_image((b"allocZero", b"free", b"realloc"), kind=None),
                                 C["PmHostVersionMajor"], C["PmHostVersionMinor"])
        self.module = importer_image(b"host", C["PmHostVersionMajor"], C["PmHostVersionMinor"])

    def test_a_program_may_export_its_allocator(self):
        self.assertEqual(pm_image.validate(self.host), [])
        two = library_image((b"allocZero", b"free"), kind=None)
        self.assertIn("only exports are its allocator", " / ".join(pm_image.validate(two)))

    def test_bind_writes_the_hosts_dispatcher(self):
        bound = pm_image.bind(self.module, [], (self.host, 0x1000))
        slot = pm_image.imports_of(self.module)[0][3]
        dispatcher = pm_image.u32(self.host, pm_image.field(self.host, "Exports") + C["PmExportsDispatcherOffset"])
        self.assertEqual(pm_image.u32(bound, slot), 0x1000 + dispatcher)

    def test_bind_needs_the_host(self):
        with self.assertRaisesRegex(pm_image.ImageError, "needs a host"):
            pm_image.bind(self.module, [])

    def test_the_host_exports_an_allocator(self):
        with self.assertRaisesRegex(pm_image.ImageError, "doesn't export an allocator"):
            pm_image.bind(self.module, [], (program_image(), 0x1000))

    def test_the_host_interface_version(self):
        newer = with_version(bytearray(self.host), C["PmHostVersionMajor"] + 1, 0)
        with self.assertRaisesRegex(pm_image.ImageError, "major version must be the same"):
            pm_image.bind(self.module, [], (newer, 0x1000))


class Sections(unittest.TestCase):
    """The section table and the names (phase 12, step 8; PM-743, PM-744)."""

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = Path(self.dir.name) / "hello.prg"
        self.syms = Path(self.dir.name) / "hello.sym"
        self.image = bytes(program_image(code=b"\x11\x22" * 40))
        self.path.write_bytes(self.image)
        base = C["PmWorkerProgramBase"] + pm_image.HEADER
        self.syms.write_text("".join(f"0x{v:08X} {n}\n" for v, n in [
            (4, "_PmBefore"), (base - 4, "_inHeader"), (base + 8, "_main"), (base + 16, "._epilogue_main"),
            (base + 20, "_lib.particleman.term..putNum..u32"), (base + 40, "_Alias"), (base + 40, "_Al"),
            (base + 44, "Plain"), (base + 0x10000, "_bss")]))
        self.at = pm_image.HEADER

    def tearDown(self):
        self.dir.cleanup()

    def sealed(self):
        pm_image.seal(self.path, self.syms)
        return bytearray(self.path.read_bytes())

    def test_names(self):
        data = self.sealed()
        pm_image.check(self.path)
        self.assertEqual(pm_image.names_of(data),
                         [(self.at + 8, "main"), (self.at + 20, "term.putNum"), (self.at + 40, "Al")])

    def test_the_image_stays_the_same(self):
        data = self.sealed()
        size = len(self.image)
        self.assertEqual(pm_image.field(data, "Size"), size)
        self.assertEqual(bytes(data[pm_image.HEADER:size]), self.image[pm_image.HEADER:])
        self.assertGreater(len(data), size)

    def test_seal_again(self):
        first = bytes(self.sealed())
        self.assertEqual(bytes(pm_image.seal(self.path)), first)
        self.assertEqual(bytes(pm_image.seal(self.path, self.syms)), first)

    def test_every_damaged_byte_after_the_image_is_found(self):
        data = self.sealed()
        for at in range(len(self.image), len(data)):
            bad = bytearray(data)
            bad[at] ^= 0x10
            self.assertTrue(pm_image.validate(bad), f"byte {at}")

    def test_cut_short(self):
        data = self.sealed()
        for size in range(len(self.image), len(data), 4):
            self.assertTrue(pm_image.validate(data[:size]), f"{size} bytes")

    def test_a_kind_it_does_not_know(self):
        data = pm_image.add_sections(bytearray(self.image), [(999, b"abcd")])
        self.assertEqual([], pm_image.validate(data))
        self.assertEqual([], pm_image.names_of(data))

    def test_shown_names(self):
        for label, name in [("_main", "main"), ("_rt_alloc", "rt_alloc"), ("_Point.sum", "Point.sum"),
                            ("_lib.particleman.text..Reader.open", "text.Reader.open"),
                            ("_string.equals..string.string", "string.equals"),
                            ("___spawn", "__spawn")]:
            self.assertEqual(pm_image.shown_name(label), name)

    def test_not_embedded(self):
        with self.assertRaises(pm_image.ImageError) as cm:
            pm_image.embed(self.sealed(), "BootProgram")
        self.assertIn("sections", " ".join(cm.exception.args[0]))

    def test_dump(self):
        text = pm_image.dump(self.sealed())
        self.assertIn("sections: image (", text)
        self.assertIn("names: 3", text)


if __name__ == "__main__":
    unittest.main(verbosity=1)
