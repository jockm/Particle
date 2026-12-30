# Active Step: AT 5.1, `os` and `io`

Phase 5 of the Road to Action Tools (PM-755; road_to_action_tools.md, 5; AT-709, AT-718).
The other steps are in ROADMAP.md.

## Goal
`lib/std/os` (files, directories, the environment, running a program, the time) and `lib/std/io` (readers, writers, lines, whole files) on macOS and Linux, with tests that `action test --target llvm` runs.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-767, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] AT-765, AT-766
- [x] `os`, for macOS and Linux and for bare Particle; a package's C file is compiled and linked by `action` and `llbuild`
- [x] `io`
- [x] Tests in Action, `make test-std`; the guide (2.14)
- [x] A fault found on the way: a string given as bytes (`u8 b[]`), and slices of strings (apps/act/test_string_bytes.act)
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To do some time: on a Mac, `lldb-tests` waits 180 s for the system's approval window; its message should say so.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
