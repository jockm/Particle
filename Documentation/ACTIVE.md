# Active Step: AT 6b.4, `debug`, the debugger program in ParticleMan

Phase 6b of the Road to Action Tools (AT-742, AT-743; its section 8.3).
The other steps are in ROADMAP.md.

## Goal
`debug wc poem.txt` in ParticleMan stops `wc` at a line, steps through it and shows its variables and source, in psim and on the Pano.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on bare Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-778, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] `debug` (`apps/particleman/prog/debug`), with p4db's commands and answers
- [x] The kernel: Ctrl-C goes to the debugger; the console says that a program ended before the debugger does
- [x] psim: `trap_15_to_vector`, on for ParticleMan's workers, so a failed check is a fault there as on a board
- [x] `PM_DEBUG_PROGRAMS`: standard programs with debug information, their source in `/boot/source`
- [x] The compiler: `resize` gives new elements the value zero on Particle too; a global named as another function's parameter keeps its own type; a global of an interface type in a `--type program`
- [x] `make test-particleman-debugger`; the manual page
- [ ] The tests on the Mac
- [ ] `debug wc` on the Pano, with the program in a window

Then the documents' check at the end of phase 6b (PM-761).

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
