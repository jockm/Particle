# Active Step: AT 3.5, `u64` and `s64` on Particle

Phase 3 of the Road to Action Tools (PM-755; road_to_action_tools.md, 4.7; AT-717).
The other steps are in ROADMAP.md.

## Goal
64-bit integers with the Particle compiler, everywhere the LLVM compiler has them, with the same results.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program without 64-bit integers compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-764, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] A value in two registers; variables, fields, elements, globals and `fast` globals
- [x] Every operator, conversion and condition; dividing and shifting in `lib/int64.asm`
- [x] Arguments (two slots), results, tuples, inline functions, function values, interfaces
- [x] `for` loops with a 64-bit variable; `switch` on a 64-bit value
- [x] Error messages; LLVM faults found on the way
- [x] Tests on both targets, in a module and across a dynamic library; the guide (3.3)
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To do some time: a method can't be called on a string written in place (`"abc".hash()`); the message is misleading.
- To do some time: calling an `inline` method on Particle gives an assembler error (its code is never made).
- To do some time: a function and a global variable of the same name are found by the assembler, not the compiler.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
