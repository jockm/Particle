# Active Step: AT 5.6, `json` and `sha256`

Phase 5 of the Road to Action Tools (PM-755; road_to_action_tools.md, 5; AT-721).
The other steps are in ROADMAP.md.

## Goal
`lib/std/json` (reading and writing JSON) and `lib/std/sha256` (SHA-256 of bytes and files), on both targets.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-768, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] `sha256` and its tests
- [x] `json`, checked against Dart's with random texts, right and wrong, and its tests
- [x] Found on the way: `\xHH` in a string didn't work on Particle, and text that isn't ASCII was wrong on both targets
- [x] The guide (2.14)
- [ ] The tests on the Mac
- [ ] After them: the documents' check at the end of phase 5 (PM-761)

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
