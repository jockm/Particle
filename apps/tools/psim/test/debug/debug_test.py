#!/usr/bin/env python3
"""p4db, psim's debugger, on Action source: make test-p4db.

  debug_test.py ACTION PSIM WORK_DIR [--update]

Each NAME.txt beside this script is a session: lines that start with "(p4db) "
are typed, and what follows each is what p4db must answer. Its first line says
what is debugged: "program FILE.act", or "network FILE.act". --update writes
the answers that p4db gives now; read what changed.

Run it in the project's folder: the answers have paths from there. Addresses and
cycles are shown as dots. Standard
library only. Exit status 0 when every answer is right.
"""

import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROMPT = "(p4db) "


def main(argv):
    update = "--update" in argv
    argv = [a for a in argv if a != "--update"]
    if len(argv) != 3:
        print(__doc__)
        return 2
    action, psim, work = argv[0], argv[1], Path(argv[2])
    work.mkdir(parents=True, exist_ok=True)
    bad = 0
    for session in sorted(p for p in HERE.glob("*.txt") if not p.name.startswith("._")):
        lines = session.read_text().split("\n")
        kind, source = lines[0].split()
        binary = work / f"{session.stem}.bin"
        made = subprocess.run([action, "build", "--debug", source, "-o", str(binary)],
                              capture_output=True, text=True)
        if made.returncode != 0:
            print(f"[FAIL] {source} didn't build:\n{made.stdout}{made.stderr}")
            return 1
        run = ["-C", str(work / f"{session.stem}.json")] if kind == "network" else [str(binary)]
        typed = [x[len(PROMPT):] for x in lines if x.startswith(PROMPT)]
        said = subprocess.run([psim, "-d", *run], input="\n".join(typed) + "\n",
                              capture_output=True, text=True, timeout=120).stdout
        # What comes before the first prompt says (p4db) too
        answers = said[said.find("\n" + PROMPT) + 1:].split(PROMPT)[1:]
        text = lines[0] + "\n" + "".join(f"{PROMPT}{t}\n{a}" for t, a in zip(typed, answers))
        # Addresses and cycles change with the compiler, and say nothing here
        text = re.sub(r"0x[0-9A-F]{8}", "0x........", text)
        text = re.sub(r"(Cycles: |Cycles=|in )\d+\b", r"\1...", text)
        text = text.rstrip("\n") + "\n"
        if update:
            session.write_text(text)
            print(f"wrote {session.name}")
            continue
        want = session.read_text()
        if text == want:
            print(f"{session.stem}: {len(typed)} commands show what they must")
            continue
        bad += 1
        got, need = text.split("\n"), want.split("\n")
        at = next((i for i, (a, b) in enumerate(zip(got, need)) if a != b), min(len(got), len(need)))
        print(f"[FAIL] {session.name}, line {at + 1}: expected\n" + "\n".join(need[max(0, at - 3):at + 4])
              + "\n--- and p4db said\n" + "\n".join(got[max(0, at - 3):at + 4]))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
