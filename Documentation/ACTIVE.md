# Active Step: Phase 2 of the Road to Action Tools: `Err`, `onerror`, tuples of any size

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md).
The other steps are in ROADMAP.md.

## Goal
Functions return errors that say what they are, and as many values as they need.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Both compilers and the language server; programs without the new forms compile byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-747, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [x] AT-739 to AT-741 answered (road_to_action_tools.md, section 11)
- [x] AT 2.1 The order of evaluation, left to right (AT-739; the guide's 3.5); tested on the Mac (28 Dec 2026)
- [x] AT 2.2 Tuples of any size (AT-723; section 4.8); tested on the Mac (28 Dec 2026)
- [x] AT 2.3 `Err` and `error` kinds (AT-711, AT-712, AT-740, AT-741, AT-745; the guide's 3.17), and small results keep their low bits (AT-744); tested on the Mac (28 Dec 2026)
- [x] AT 2.4 `onerror` (AT-713; the guide's 3.6), and records of another type are reported; tested on the Mac (28 Dec 2026)
- [ ] AT 2.5 References that come with an error (AT-746; the guide's 3.17): built; to be tested on the Mac
- [x] The documents' check at the end of the phase (PM-761; 28 Dec 2026)

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
