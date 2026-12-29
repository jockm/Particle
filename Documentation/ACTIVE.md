# Active Step: AT 3.1b, steps in for loops

Phase 3 of the Road to Action Tools (PM-755; road_to_action_tools.md). The user's proposal, between
AT 3.1 (template functions) and AT 3.2 (generic types). The other steps are in ROADMAP.md.

## Goal
`for (u32 i : 0..14: 2)` counts by 2, and `for (u32 i : a.len..0: -1)` counts down (AT-749, AT-750;
the guide's 3.6), in both compilers.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program without the new form compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-751, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [x] The step and the `-` in the parser and the checker; the loops in both compilers, which never wrap
- [x] A small loop variable's range is cut to its type, the same in both compilers (`0..256` on a `u8` never ended with LLVM)
- [x] `apps/act/test_for_steps.act`, unit tests, the guide
- [ ] Test on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
