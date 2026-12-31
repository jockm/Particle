# Working with Agents on Particle

## Start here

These files hold everything an agent needs; nothing depends on one LLM or on
an earlier chat. At the start of a session, read in this order:

1. This file.
2. `Documentation/working_rules.md`: the two lines of work, their rules, and
   how questions are numbered.
3. The current task. For the ParticleMan line: `Documentation/ACTIVE.md`. For
   the speed line: "Biggest wins" in `Documentation/road_to_ghz.md`, then
   "Where this stopped" in `Documentation/deep_core.md`.
4. Only the sections of `Documentation/SPEC.md` that the task needs (section 1
   always).

Decisions already made, with their numbers, are in
`Documentation/decisions.md`. Record each new one there.

## Handing work back

Edit repository files directly when local filesystem access is available. If
it is not, deliver updates as a zip file. Either way, end every reply that
hands over work with these sections, in this order, with these headings. A
section with nothing in it says "None."

1. **Install**: the commands to unpack the delivered zip into the repository.
   "None." when the files were edited directly.
2. **Add and commit**: `git add`, the commit (a heredoc message), and
   `git push`.
3. **Run locally**: the commands to run on the Mac. The merge into `main`
   comes last here, after the tests it waits for.
4. **Send back from local runs**: exactly what to send back (which output,
   which file), if anything.
5. **Run on the remote system**: the commands for the Windows machine, run in
   pdev.cmd, each line starting with `git pull`; or, for the Pano board, the
   commands to build, load and test it, which run on the Mac.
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
* The user keeps a terminal tab open for each repository. Commands for each
  one go in their own blocks, labelled with the repository's name, without
  `cd`.
* Explanations and results come before these sections, never mixed into them.
* When the user must tell another team something (ThinServer's, for example),
  say so plainly, and give the message ready to copy. Say who does each thing
  that is left: the user, the other team, or the agent.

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
* Never run anything on the ISE VM or the boards: give the commands instead.
  Editing files and running tests on the local Mac is allowed. On the Windows
  machine (`jock@jock-zen.local`, `D:\Projects\Particle`, via `pdev.cmd`), running
  tasks expected to finish in 30 minutes or less is allowed over SSH; for
  anything longer, give the commands instead.
* The user has dyslexia: use the same names and wording every time.
* When asking for output back from any run (local or remote), never use vague
  phrases like "the summary lines" or "the top worst paths". Always give a
  ready-to-copy command or script that extracts the exact lines needed, or
  explicit start/end markers telling the user how to identify them.
* Priorities: the software and OS tasks first, for the whole project
  (PM-720; Documentation/ROADMAP.md, "Order after phase 10"). Then Particle,
  then Parcore, then firmware (Documentation/road_to_ghz.md, "Priorities").
  Each line's rules are in Documentation/working_rules.md.

## The user's setup

* The Mac has two checkouts of this repository, side by side in
  `/Volumes/Sidcar/Projects/StuffLabs`: `Particle` (branch `main`) and
  `Particle-ParticleMan` (a worktree, branch `particleman`). `ThinServer` is
  beside them.
* `/Volumes/Sidcar` doesn't keep file permissions, and makes `._` files.
  Ignore those files, and never commit them.
* Before writing a file, check that your copy matches the one on disk (md5, or
  read it again). Check again after writing.
* The ISE VM (`ise-vm`) and the Pano board are driven from the Mac by `make`.
  A board build takes 15 to 40 minutes: run the unit tests and the Verilator
  tests first. A failed build brings its reports back to `build/panog2`. The
  steps of a board test are in `Documentation/ParticleMan/boards.md`, 3.7.
* Run tests with `./runtest`. "They passed" from the user is enough; don't ask
  for the output of tests that passed.
* The Windows machine runs the long ASIC (ORFS) jobs, from `main`.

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
