# Active Step: AT 6.3, the kernel's files and messages

Phase 6 of the Road to Action Tools (AT-768, AT-771, AT-772; ParticleMan/missing.md).
The other steps are in ROADMAP.md.

## Goal
ParticleMan gives the time a file was written, empties and appends to files, and keeps a program's messages apart from its output, so `os` needs no work-arounds there.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-773, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] The kernel and the drivers: file times, `PmOpenTruncate`, `PmOpenAppend`, `PmRenameReplace`
- [x] Messages: `PmWriteMessage`; `err>`, `err>>`, `all>`, `all>>` and `all|` in the shell; the programs' errors
- [x] What a program runs prints where the program prints
- [x] `os` without its work-arounds, `os.runWith` with a file for the messages
- [ ] The tests on the Mac
- [ ] After this step: the documents' check at the end of phase 6 (PM-761)

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
