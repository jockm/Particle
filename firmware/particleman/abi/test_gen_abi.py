#!/usr/bin/env python3
"""Tests of gen_abi.py's checks. Run: python3 firmware/particleman/abi/test_gen_abi.py"""

import copy
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_abi  # noqa: E402

BASE = {
    "abi_version": 1,
    "groups": [
        {"name": "V", "kind": "constants",
         "constants": [{"name": "PmAbiVersion", "value": 1}]},
    ],
}


def with_group(group):
    d = copy.deepcopy(BASE)
    d["groups"].append(group)
    return d


class Checks(unittest.TestCase):
    def assertRejected(self, data, words):
        with self.assertRaises(gen_abi.AbiError) as cm:
            gen_abi.build(data)
        self.assertIn(words, str(cm.exception))

    def test_the_real_source_is_valid(self):
        sections = gen_abi.build(gen_abi.load(gen_abi.SOURCE))
        self.assertGreater(sum(len(i) for _, i in sections), 100)

    def test_duplicate_name(self):
        self.assertRejected(with_group({"name": "G", "kind": "constants",
            "constants": [{"name": "PmAbiVersion", "value": 2}]}), "already defined")

    def test_not_camel_case(self):
        self.assertRejected(with_group({"name": "G", "kind": "constants",
            "constants": [{"name": "PM_THING", "value": 2}]}), "CamelCase")

    def test_value_too_big(self):
        self.assertRejected(with_group({"name": "G", "kind": "constants",
            "constants": [{"name": "PmBig", "value": "0x100000000"}]}), "32-bit")

    def test_not_a_number(self):
        self.assertRejected(with_group({"name": "G", "kind": "constants",
            "constants": [{"name": "PmOdd", "value": "twelve"}]}), "not a number")

    def test_enum_values_unique(self):
        self.assertRejected(with_group({"name": "E", "kind": "enum", "members": [
            {"name": "EA", "value": 1}, {"name": "EB", "value": 1}]}), "both have")

    def test_layout_alignment(self):
        self.assertRejected(with_group({"name": "L", "kind": "layout", "prefix": "PmL",
            "size_name": "PmLBytes", "fields": [
                {"name": "A", "bytes": 2}, {"name": "B", "bytes": 4}]}), "multiple of its size")

    def test_layout_whole_words(self):
        self.assertRejected(with_group({"name": "L", "kind": "layout", "prefix": "PmL",
            "size_name": "PmLBytes", "fields": [{"name": "A", "bytes": 2}]}), "whole number of words")

    def test_layout_limit(self):
        self.assertRejected(with_group({"name": "L", "kind": "layout", "prefix": "PmL",
            "size_name": "PmLBytes", "max_bytes": 4, "fields": [
                {"name": "A", "bytes": 4}, {"name": "B", "bytes": 4}]}), "more than its limit")

    def test_bitfield_overlap(self):
        self.assertRejected(with_group({"name": "B", "kind": "bitfield", "prefix": "PmB",
            "fields": [{"name": "A", "shift": 0, "bits": 8},
                       {"name": "C", "shift": 4, "bits": 8}]}), "overlaps")

    def test_bitfield_fits_word(self):
        self.assertRejected(with_group({"name": "B", "kind": "bitfield", "prefix": "PmB",
            "fields": [{"name": "A", "shift": 24, "bits": 16}]}), "don't fit a word")

    def test_abi_version_matches(self):
        d = copy.deepcopy(BASE)
        d["abi_version"] = 2
        self.assertRejected(d, "abi_version")

    def test_layout_and_bitfield_values(self):
        sections = gen_abi.build(with_group({"name": "L", "kind": "layout", "prefix": "PmL",
            "size_name": "PmLBytes", "fields": [
                {"name": "A", "bytes": 2}, {"name": "B", "bytes": 2}, {"name": "C", "bytes": 4}]}))
        got = {n: v for _, items in sections for n, v, _, _ in items}
        self.assertEqual((got["PmLAOffset"], got["PmLBOffset"], got["PmLCOffset"], got["PmLBytes"]),
                         (0, 2, 4, 8))
        sections = gen_abi.build(with_group({"name": "B", "kind": "bitfield", "prefix": "PmB",
            "fields": [{"name": "Lo", "shift": 0, "bits": 12}, {"name": "Hi", "shift": 12, "bits": 20}]}))
        got = {n: v for _, items in sections for n, v, _, _ in items}
        self.assertEqual((got["PmBLoShift"], got["PmBLoMask"], got["PmBHiShift"], got["PmBHiMask"]),
                         (0, 0xFFF, 12, 0xFFFFF))


if __name__ == "__main__":
    unittest.main(verbosity=1)
