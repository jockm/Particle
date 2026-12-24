# Active Step: 12.11 - Reads with a time limit

## Goal
A program can ask whether a key has been pressed, or wait only so long for
one; the same for a pipe and a connection (PM-753). The asynchronous calls
(12.12, PM-752 A) come after it.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-754 (PM-713 open).

## Decided
- PM-752 A: while a call waits for ThinServer, everything that doesn't need ThinServer goes on; its own calls take turns. For 12.12.
- PM-753 B: a time limit for every read that waits: keys, pipes and connections. First, before 12.12.

## What exists
- `PmReadTimed` in R2 of `PmCallConsoleRead` and `PmCallRead` (contracts.md); `limitRead` and `checkLimits` in the kernel (kernel.md 6.5).
- `particleman.readWithin`, `readKeysWithin`, `readFileWithin`; `term.keyWithin`.
- `prog_timed.prg` and `mod_timed.mod` in `/boot/test`.

## Tasks
- [x] The design, the kernel, the packages, and the tests; passed in the container
- [ ] The tests on the Mac
- [ ] Test on the board; record; archive; next step 12.12

## Current State / Blockers
- 12.10 is done on the board and the Mac (24 Dec 2026).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; the next run was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- StubOS, the workers' stub and the I/O core are byte for byte the same: no board build.
- Blockers: none.
