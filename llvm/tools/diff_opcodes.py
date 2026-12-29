#!/usr/bin/env python3
"""Compare opcodes in llvm/backend/ParticleInstrInfo.td against particle_spec.md."""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC_PATH = ROOT / "Documentation" / "particle_spec.md"
TD_PATH = ROOT / "llvm" / "backend" / "ParticleInstrInfo.td"


def parse_spec_opcodes(text: str) -> set[int]:
    """Extract all defined 8-bit opcodes from section 4 of particle_spec.md."""
    m = re.search(r"^## 4\.", text, re.MULTILINE)
    if not m:
        raise SystemExit("Could not find section 4 in particle_spec.md")
    end = re.search(r"^## 5\.", text[m.start():], re.MULTILINE)
    sec = text[m.start(): m.start() + end.start()] if end else text[m.start():]

    opcodes: set[int] = set()
    for line in sec.splitlines():
        if "Reserved for future" in line:
            continue
        hit = re.match(r"^\s*-\s*`(0x[0-9A-Fa-f]{2})`:", line)
        if hit:
            opcodes.add(int(hit.group(1), 16))
    return opcodes


def parse_td_opcodes(text: str) -> set[int]:
    """Extract all 8-bit opcodes from ParticleInstrInfo.td."""
    opcodes: set[int] = set()

    # Direct hex opcode arguments in instruction class instantiations.
    for m in re.finditer(
        r"\b(?:FRR|FRI4|FR|FI4|FI8|FN|FI16|FBR16|FRBR16|FRLBR16|FRRBR16|FBEXTR16|ALU_rr|ALU_ri|ALU_r|ALU_r14i)\s*<\s*(0x[0-9A-Fa-f]{2})",
        text,
    ):
        opcodes.add(int(m.group(1), 16))

    # CondBranch<op4, op8, ...>
    for m in re.finditer(r"CondBranch\s*<\s*(0x[0-9A-Fa-f]{2})\s*,\s*(0x[0-9A-Fa-f]{2})", text):
        opcodes.add(int(m.group(1), 16))
        opcodes.add(int(m.group(2), 16))

    # defm "" : MemOps<base, ...> expands to base+0..base+9
    for m in re.finditer(r"MemOps\s*<\s*(0x[0-9A-Fa-f]{2})", text):
        base = int(m.group(1), 16)
        for off in range(10):
            opcodes.add(base + off)

    return opcodes


def main() -> int:
    spec_ops = parse_spec_opcodes(SPEC_PATH.read_text(encoding="utf-8"))
    td_ops = parse_td_opcodes(TD_PATH.read_text(encoding="ascii"))

    missing = sorted(spec_ops - td_ops)
    extra = sorted(td_ops - spec_ops)

    print(f"spec opcodes: {len(spec_ops)}")
    print(f"td opcodes:   {len(td_ops)}")

    if missing:
        print("MISSING in ParticleInstrInfo.td:", ", ".join(f"0x{o:02X}" for o in missing))
    if extra:
        print("EXTRA in ParticleInstrInfo.td:  ", ", ".join(f"0x{o:02X}" for o in extra))

    if missing or extra:
        return 1
    print("OK: opcode sets match exactly.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
