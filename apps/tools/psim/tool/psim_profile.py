#!/usr/bin/env python3
# psim_profile.py (Road to fast Action, step 0): where a program's cycles
# went, by function. Reads psim's --profile output (an address and its
# cycles a line) and the pasm listing of the same image, and gives each
# address to the function whose label comes last before it (a label not
# starting with '.': pasm's local labels do).
#
#   python3 psim_profile.py PROFILE LISTING [--top N] [--lines FUNCTION]
#
# --lines FUNCTION also prints that function's instructions with their
# cycles, the hottest first. Cycles at addresses outside the listing (a
# ParticleMan worker's stub, where it waits for a program or for input) are
# counted apart, and the percentages are of the program's own cycles.
import re
import sys


def read_listing(path):
    labels = []                     # (address, name)
    lines = {}                      # address -> source text
    for line in open(path, errors="replace"):
        m = re.match(r"^([0-9A-Fa-f]{8})\s+(\S.*?):\s*$", line)
        if m and not m.group(2).startswith("."):
            labels.append((int(m.group(1), 16), m.group(2)))
            continue
        m = re.match(r"^([0-9A-Fa-f]{8})\s+[0-9A-Fa-f]+\s+\d+\s+(.*)$", line)
        if m:
            lines.setdefault(int(m.group(1), 16), m.group(2).rstrip())
    labels.sort()
    return labels, lines


def main(argv):
    if len(argv) < 2:
        print(__doc__ or "usage: psim_profile.py PROFILE LISTING [--top N] [--lines FUNCTION]")
        return 2
    top = 20
    show = None
    rest = argv[2:]
    while rest:
        if rest[0] == "--top" and len(rest) > 1:
            top = int(rest[1])
            rest = rest[2:]
        elif rest[0] == "--lines" and len(rest) > 1:
            show = rest[1]
            rest = rest[2:]
        else:
            print(f"psim_profile.py: unknown option {rest[0]}")
            return 2
    counts = []
    for line in open(argv[0]):
        a, n = line.split()
        counts.append((int(a, 16), int(n)))
    labels, text = read_listing(argv[1])
    total = sum(n for _, n in counts)
    by_fn = {}
    at_fn = {}
    outside = 0
    j = 0
    for addr, n in counts:
        while j + 1 < len(labels) and labels[j + 1][0] <= addr:
            j += 1
        name = labels[j][1] if labels and labels[j][0] <= addr and addr in text else None
        if name is None:
            outside += n
            continue
        by_fn[name] = by_fn.get(name, 0) + n
        at_fn.setdefault(name, []).append((addr, n))
    inside = total - outside
    print(f"{total} cycles: {inside} in the program, {outside} outside its listing "
          f"(a worker's stub: waiting, mostly)")
    for name, n in sorted(by_fn.items(), key=lambda x: -x[1])[:top]:
        print(f"  {n:12d}  {100.0 * n / max(inside, 1):5.1f}%  {name}")
    if show is not None:
        print(f"\n{show}, its hottest instructions:")
        for addr, n in sorted(at_fn.get(show, []), key=lambda x: -x[1])[:40]:
            print(f"  {n:10d}  {addr:08X}  {text.get(addr, '')}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
