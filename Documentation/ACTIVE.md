# Active Step: AT 6b.3, stopping a program in ParticleMan

Phase 6b of the Road to Action Tools (AT-742, AT-743; its section 8.3).
The other steps are in ROADMAP.md.

## Goal
A program on one worker stops, looks at, changes and steps through a program on another, in psim and on the Pano.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-777, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] How a program is stopped, tried in psim: a `TRAP` where a line starts, `JMP Rx, Rx` for one instruction (no change to the hardware)
- [x] The debugger's part on the worker, and the kernel's calls (kernel.md, 6.7)
- [x] The packages `lib/particleman/debug` and `lib/particleman/step`; `make test-particleman-debug`
- [ ] The tests on the Mac
- [ ] `test/debug.do` on the Pano: its caches see a changed instruction at once

For AT 6b.4: Ctrl-C goes to the debugger, not to the program; in psim, `trap(15)` ends the run instead of going to its vector, so a failed check can't be looked at there; the lines of a running program are put in 3 at a time.

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
