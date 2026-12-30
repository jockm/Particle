# Active Step: AT 4.2, tests

Phase 4 of the Road to Action Tools (PM-755; road_to_action_tools.md, 8.1 and 8.2; AT-719, AT-720).
The other steps are in ROADMAP.md.

## Goal
`action test` builds and runs a package's tests, on this computer and in psim. The documents' check at the end of phase 4 is next.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-765, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] The package `testing` (lib/std/testing)
- [x] `action test` (apps/tools/action/lib/src: tests.dart, test_report.dart, commands.dart); a normal build leaves test files out
- [x] The language server checks a test file with its folder
- [x] Tests; the guide (2.13)
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
