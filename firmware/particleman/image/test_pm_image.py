#!/usr/bin/env python3
"""Tests of pm_image.py. Run: python3 firmware/particleman/image/test_pm_image.py"""

import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pm_image  # noqa: E402

C = pm_image.C


def program_image(name=b"hello", code=b"\x00\x00" * 6, entry_pad=0):
    """An image laid out as the compiler's --emit program lays it out: the header,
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
    put("Kind", "<H", C["PmKindProgram"])
    put("AbiVersion", "<H", C["PmAbiVersion"])
    put("Size", "<I", size)
    put("LoadAddress", "<I", C["PmWorkerProgramBase"])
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


if __name__ == "__main__":
    unittest.main(verbosity=1)
