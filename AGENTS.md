# Working with Agents on Particle

## Handing work back

Edit repository files directly when local filesystem access is available. If 
access to the local filesystem is not available, deliver updates as a zip file 
and end every reply that hands over work with these sections, in this order, 
with these headings. A section with nothing in it says "None."

1. **Install**: the commands to unpack the delivered zip into the repository.
2. **Add and commit**: `git add`, the commit (a heredoc message), and
   `git push`.
3. **Run locally**: the commands to run on the Mac.
4. **Send back from local runs**: exactly what to send back (which output,
   which file), if anything.
5. **Run on the remote system**: the commands for the Windows machine, run in
   pdev.cmd, each line starting with `git pull`.
6. **Send back from remote runs**: exactly what to send back, if anything.

Rules for commands:

* Commands are always in fenced code blocks, so they can be copied with the
  copy icon. Never put a command inside a sentence, a table or a bullet.
* Install is one block: both `ditto` commands.
* Add and commit is one block: `git add`, the commit with its heredoc message,
  and `git push`.
* For runs, the commands meant to be run together go in one block.
* Nothing in a block but commands: no punctuation after a command, and
  nothing to edit before running it.
* Explanations and results come before these sections, never mixed into them.

Install, for a zip `X.zip`:

```
ditto -x -k --noextattr --norsrc ~/Downloads/X.zip /tmp/X
ditto --noextattr --norsrc /tmp/X/particle-update .
```

## Standing rules

* Questions are numbered, continuing from the last number used. The
  ParticleMan line numbers its own with `PM-`
  (Documentation/working_rules.md, "Question numbers").
* No code until we agree on everything; stop and ask on a real question,
  otherwise keep going.
* Leave `Documentation/Notes/` alone.
* Never run anything on the Windows machine: give the commands instead.
* Priorities: the software and OS tasks first, for the whole project
  (PM-720; Documentation/ROADMAP.md, "Order after phase 10"). Then Particle,
  then Parcore, then firmware (Documentation/road_to_ghz.md, "Priorities").
  Each line's rules are in Documentation/working_rules.md.

## Task tracking

- Read ONLY `Documentation/ACTIVE.md` for current task state and scope.
- Never read `Documentation/ROADMAP.md` or `Documentation/Archived/*` unless explicitly instructed.
- Keep `Documentation/ACTIVE.md` under ~80 lines and scoped to one active step.
- On step completion, append a 2-3 line summary to `Documentation/Archived/Road_to_ParticleMan_Log.md`; never paste raw terminal logs.

## Architecture & Specs

Read the relevant section of `Documentation/SPEC.md` before modifying code:
- Read-first guardrails (invariants, naming, additive rules, whose documents): `Documentation/SPEC.md` §1
- ISA, Registers, Vectors & MMIO: `Documentation/SPEC.md` §2
- Action Language & CSP, and its grammar (§3.1): `Documentation/SPEC.md` §3
- pasm & psim: `Documentation/SPEC.md` §4
- ParticleMan OS, Memory Maps & ABI v2: `Documentation/SPEC.md` §5
- Hardware & Board Targets: `Documentation/SPEC.md` §6
- Build & Test Workflows (`pbuild`, `llbuild`, `runtest`): `Documentation/SPEC.md` §7
- Intel ROHD conventions (hardware in Dart, tests, Verilator): `Documentation/SPEC.md` §8
