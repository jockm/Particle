# Active Step: AT 6.2, `particleman` gives `Err`

Phase 6 of the Road to Action Tools (PM-755; road_to_action_tools.md, 4.2; AT-770).
The other steps are in ROADMAP.md.

## Goal
Every call of the `particleman` package that can fail gives an `Err` of the `os` package's kinds, and every program, the shell and the `log` monitor use it.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-771, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] The package, `text`, `term`, the shell, `log`, the programs and the test programs
- [x] New kinds: `os.IsDirectory`, `os.ReadOnly` (everywhere), `os.NoAnswer` (ParticleMan)
- [x] The compiler leaves out the functions of imported packages that nothing uses
- [x] What ParticleMan lacks: ParticleMan/missing.md. Add to it when something turns up
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
