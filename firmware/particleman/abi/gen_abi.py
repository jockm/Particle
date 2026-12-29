#!/usr/bin/env python3
"""Generates ParticleMan's constants for Action, pasm and the documentation.

One source, firmware/particleman/abi/particleman_abi.json, holds every number the
compiler, the assembler, StubOS, the worker stub, the kernel and the I/O core share.
This script checks it and writes:

  lib/particleman/abi/abi.act              the Action package `abi`
  lib/particleman/abi/abi.inc              the same constants for pasm
  apps/tools/action/lib/src/particleman_abi.dart   the same constants for the compiler
  apps/particleman/tests/abi_check.act     an Action program that verifies every value
  apps/particleman/tests/abi_check.asm     a pasm program that traps on a wrong value
  Documentation/ParticleMan/abi_constants.md   the reference table

Usage (from the repository's root):
  python3 firmware/particleman/abi/gen_abi.py           write the files
  python3 firmware/particleman/abi/gen_abi.py --check   fail if any file is out of date

Standard library only, Python 3.8 or later.
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SOURCE = ROOT / "firmware/particleman/abi/particleman_abi.json"
SOURCE_REL = "firmware/particleman/abi/particleman_abi.json"
OUTPUTS = {
    "act": ROOT / "lib/particleman/abi/abi.act",
    "inc": ROOT / "lib/particleman/abi/abi.inc",
    "dart": ROOT / "apps/tools/action/lib/src/particleman_abi.dart",
    "act_check": ROOT / "apps/particleman/tests/abi_check.act",
    "asm_check": ROOT / "apps/particleman/tests/abi_check.asm",
    "doc": ROOT / "Documentation/ParticleMan/abi_constants.md",
    "c_header": ROOT / "llvm/runtime/particleman/include/particleman_abi.h",
}
IMPORT_PATH = "github.com/jockm/Particle/lib/particleman/abi"
NAME_RE = re.compile(r"^[A-Z][A-Za-z0-9]*$")
U32_MAX = 0xFFFFFFFF


class AbiError(Exception):
    pass


def number(v, where):
    if isinstance(v, bool):
        raise AbiError(f"{where}: a value must be a number, not {v!r}")
    if isinstance(v, int):
        return v
    if isinstance(v, str):
        try:
            return int(v, 0)
        except ValueError:
            pass
    raise AbiError(f"{where}: {v!r} is not a number (write 12 or \"0x0C\")")


def hex_or_dec(raw, value):
    """Keep the source's spelling: hex if it was written in hex."""
    if isinstance(raw, str) and raw.lower().startswith("0x"):
        return raw[:2].lower() + raw[2:].upper()
    return str(value)


def load(path):
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        raise AbiError(f"{path}: not valid JSON: {e}")
    return data


def build(data):
    """Checks the source and returns a list of sections:
    (group, [(name, value, spelling, doc)])."""
    names = {}
    sections = []

    def add(group, name, value, spelling, doc, out):
        if not NAME_RE.match(name):
            raise AbiError(f"{group}: '{name}' is not CamelCase (letters and digits, starting with a capital)")
        if name in names:
            raise AbiError(f"{group}: '{name}' is already defined in {names[name]}")
        if not 0 <= value <= U32_MAX:
            raise AbiError(f"{group}: {name} = {value} doesn't fit an unsigned 32-bit word")
        names[name] = group
        out.append((name, value, spelling, doc))

    for g in data.get("groups", []):
        gname = g.get("name", "?")
        kind = g.get("kind")
        out = []
        if kind == "constants":
            for c in g["constants"]:
                v = number(c["value"], f"{gname}.{c['name']}")
                add(gname, c["name"], v, hex_or_dec(c["value"], v), c.get("doc", ""), out)
        elif kind == "enum":
            seen = {}
            for m in g["members"]:
                v = number(m["value"], f"{gname}.{m['name']}")
                if v in seen:
                    raise AbiError(f"{gname}: {m['name']} and {seen[v]} both have the value {v}")
                seen[v] = m["name"]
                add(gname, m["name"], v, str(v), m.get("doc", ""), out)
        elif kind == "layout":
            prefix = g["prefix"]
            offset = 0
            for f in g["fields"]:
                size = number(f["bytes"], f"{gname}.{f['name']}")
                if size not in (1, 2, 4):
                    raise AbiError(f"{gname}.{f['name']}: a field is 1, 2 or 4 bytes, not {size}")
                if offset % size:
                    raise AbiError(f"{gname}.{f['name']}: offset {offset} isn't a multiple of its size {size}")
                add(gname, f"{prefix}{f['name']}Offset", offset, str(offset),
                    f"{f.get('doc', '')} ({size} bytes)", out)
                offset += size
            if offset % 4:
                raise AbiError(f"{gname}: {offset} bytes isn't a whole number of words")
            if "max_bytes" in g and offset > g["max_bytes"]:
                raise AbiError(f"{gname}: {offset} bytes is more than its limit, {g['max_bytes']}")
            add(gname, g["size_name"], offset, str(offset), "Bytes in all.", out)
        elif kind == "bitfield":
            prefix = g["prefix"]
            used = 0
            for f in g["fields"]:
                shift = number(f["shift"], f"{gname}.{f['name']}")
                bits = number(f["bits"], f"{gname}.{f['name']}")
                if bits < 1 or shift < 0 or shift + bits > 32:
                    raise AbiError(f"{gname}.{f['name']}: bits {shift}..{shift + bits - 1} don't fit a word")
                mask = ((1 << bits) - 1) << shift
                if used & mask:
                    raise AbiError(f"{gname}.{f['name']}: overlaps another field")
                used |= mask
                doc = f.get("doc", "")
                add(gname, f"{prefix}{f['name']}Shift", shift, str(shift), f"{doc} Bit {shift} up.", out)
                add(gname, f"{prefix}{f['name']}Mask", (1 << bits) - 1, f"0x{(1 << bits) - 1:X}",
                    f"{bits} bits, before shifting.", out)
        else:
            raise AbiError(f"{gname}: unknown kind {kind!r} (constants, enum, layout or bitfield)")
        sections.append((g, out))

    abi = number(data.get("abi_version"), "abi_version")
    pm_abi = [v for s in sections for (n, v, _, _) in s[1] if n == "PmAbiVersion"]
    if pm_abi != [abi]:
        raise AbiError("abi_version must equal the PmAbiVersion constant")
    return sections


HEADER_NOTE = f"Generated from {SOURCE_REL} by gen_abi.py: don't edit; edit the source and run `make particleman-abi`."


def gen_act(sections):
    lines = [
        "// " + HEADER_NOTE,
        "//",
        "// ParticleMan's binary contracts (Documentation/ParticleMan/contracts.md).",
        "",
        "package abi;",
        "",
    ]
    for g, items in sections:
        lines.append(f"// {g['name']}: {g.get('doc', '')}")
        if g["kind"] == "enum":
            lines.append(f"pub enum {g['name']} {{")
            for i, (n, v, _, doc) in enumerate(items):
                comma = "," if i + 1 < len(items) else ""
                lines.append(f"    {n} = {v}{comma}    // {doc}")
            lines.append("}")
        else:
            width = max(len(n) for n, _, _, _ in items)
            for n, v, sp, doc in items:
                lines.append(f"pub const u32 {n.ljust(width)} = {sp};    // {doc}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def gen_inc(sections):
    lines = [
        "; " + HEADER_NOTE,
        ";",
        "; ParticleMan's binary contracts (Documentation/ParticleMan/contracts.md).",
        "",
        ".ifndef _PARTICLEMAN_ABI_INC_",
        ".define _PARTICLEMAN_ABI_INC_ 1",
        "",
    ]
    for g, items in sections:
        lines.append(f"; {g['name']}: {g.get('doc', '')}")
        width = max(len(n) for n, _, _, _ in items)
        for n, v, sp, doc in items:
            lines.append(f".define {n.ljust(width)} {sp}    ; {doc}")
        lines.append("")
    lines.append(".endif")
    return "\n".join(lines) + "\n"


def gen_dart(sections):
    """The same constants for the Action compiler (it needs a few, such as where a
    program's zero page starts). The names are the same as everywhere else."""
    lines = [
        "// " + HEADER_NOTE,
        "//",
        "// ParticleMan's binary contracts (Documentation/ParticleMan/contracts.md), for the",
        "// Action compiler. The names are the same as in Action and pasm.",
        "",
        "// ignore_for_file: constant_identifier_names",
        "",
    ]
    for g, items in sections:
        lines.append(f"// {g['name']}: {g.get('doc', '')}")
        for n, v, sp, doc in items:
            lines.append(f"const int {n} = {sp}; // {doc}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def gen_act_check(sections):
    lines = [
        "// " + HEADER_NOTE,
        "//",
        "// Checks that the Action package `abi` has every value the source gives.",
        "// It fails to compile if one is wrong; if all are right it runs and ends at once",
        "// with trap(0), which psim reports as success.",
        "",
        "package main;",
        "",
        f'import "{IMPORT_PATH}";',
        "",
    ]
    for g, items in sections:
        for n, v, _, _ in items:
            lines.append(f'verify(abi.{n} == {v}, "abi.{n} should be {v}");')
    # A main that returns idles forever (today's startup code); trap(0) ends the
    # psim run with success, as every Action test does.
    lines += ["", "void main() {", "    trap(0);", "}"]
    return "\n".join(lines) + "\n"


def gen_asm_check(sections):
    lines = [
        "; " + HEADER_NOTE,
        ";",
        "; Checks that lib/particleman/abi/abi.inc has every value the source gives:",
        "; a wrong value assembles a TRAP 15, which psim reports as a failure.",
        "; (pasm has no comparisons, so `(a) ^ (b)` is non-zero, and true, when they differ.)",
        "",
        '.include "lib/particleman/abi/abi.inc"',
        "",
        ".org 0x00000100",
    ]
    for g, items in sections:
        for n, v, _, _ in items:
            lines += [f".if ({n}) ^ ({v})", "    TRAP    15", ".endif"]
    lines += ["    TRAP    0"]
    return "\n".join(lines) + "\n"


def gen_doc(data, sections):
    lines = [
        "# ParticleMan: ABI Constants",
        "",
        f"<!-- {HEADER_NOTE} -->",
        "",
        "Part of [Road to ParticleMan](../road_to_particleman.md). Every number ParticleMan's "
        "programs share, generated from "
        f"[`{SOURCE_REL}`](../../{SOURCE_REL}). "
        "What they mean, and the formats built from them, are in [contracts.md](contracts.md). "
        "Action code imports them as the package "
        f"`{IMPORT_PATH}` (`abi.PmVectorOsCall`); assembly includes `lib/particleman/abi/abi.inc`.",
        "",
        f"ABI version: **{data['abi_version']}**.",
        "",
    ]
    for g, items in sections:
        lines += [f"## {g['name']}", "", g.get("doc", ""), ""]
        if g["kind"] == "enum":
            lines += [f"An Action `enum {g['name']}`.", ""]
        lines += ["| Name | Value | Meaning |", "|---|---|---|"]
        for n, v, sp, doc in items:
            shown = sp if sp.startswith("0x") else str(v)
            lines.append(f"| `{n}` | `{shown}` | {doc} |")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def gen_c_header(sections):
    lines = [
        "/* " + HEADER_NOTE + " */",
        "",
        "#ifndef PARTICLEMAN_ABI_H",
        "#define PARTICLEMAN_ABI_H",
        "",
    ]
    for g, items in sections:
        lines.append(f"/* {g['name']} */")
        for n, v, sp, doc in items:
            shown = sp if sp.startswith("0x") else str(v)
            lines.append(f"#define {n} {shown}u")
        lines.append("")
    lines.append("#endif /* PARTICLEMAN_ABI_H */")
    return "\n".join(lines) + "\n"


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true", help="fail if a generated file is out of date")
    args = ap.parse_args(argv)
    try:
        data = load(SOURCE)
        sections = build(data)
    except (AbiError, KeyError) as e:
        print(f"gen_abi: {e}", file=sys.stderr)
        return 1

    texts = {
        "act": gen_act(sections),
        "inc": gen_inc(sections),
        "dart": gen_dart(sections),
        "act_check": gen_act_check(sections),
        "asm_check": gen_asm_check(sections),
        "doc": gen_doc(data, sections),
        "c_header": gen_c_header(sections),
    }
    stale = []
    for key, text in texts.items():
        path = OUTPUTS[key]
        old = path.read_text(encoding="utf-8") if path.exists() else None
        if old == text:
            continue
        if args.check:
            stale.append(path.relative_to(ROOT))
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
            print(f"gen_abi: wrote {path.relative_to(ROOT)}")
    if stale:
        for p in stale:
            print(f"gen_abi: {p} is out of date; run `make particleman-abi`", file=sys.stderr)
        return 1
    count = sum(len(items) for _, items in sections)
    print(f"gen_abi: {count} constants in {len(sections)} groups, all files current")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
