# Active Step: AT 3.6, faults found on the way

Phase 3 of the Road to Action Tools (PM-755). The user asked for these before the road is done (29 Dec 2026).
The other steps are in ROADMAP.md.

## Goal
Three faults of the compiler that were on the list below are gone, in both compilers.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program that has none of these forms compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-764, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] Methods on a string written in place (`"abc".hash()`), and its `.len` and `.capacity`, which were 0
- [x] An `inline` method is put in place of its call on Particle; an inline function that is a function value has code
- [x] An inline function is checked when nothing calls it
- [x] A global variable with the name of a function, a constant or another one is an error of the compiler
- [x] Tests on both targets; the guide (3.4, 3.7, 3.9)
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
