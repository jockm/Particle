# Active Step: Phase 2b of the Road to Action Tools: debugging with LLDB

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md, section 8.3; AT-742).
The other steps are in ROADMAP.md.

## Goal
LLDB shows a program built with `action_llvm` as Action has it, and a test checks that.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- The code of programs doesn't change, only what is said about it (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-747, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [ ] AT 2b.1 Debug information, the LLDB script, `llbuild --debug`, `make lldb-tests`, breakpoints in VS Code; a `string` field without a size is an error: built; to be tested on the Mac
- [x] The documents (the guide's 2.10, SPEC.md, README.md, GettingStarted.md)

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
