# Active Step: The documents' check at the end of phase 1 (PM-761)

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md).
The other steps are in ROADMAP.md.

## Goal
A small check: the documents say what phase 1 built, and nothing that is no
longer true. No code.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-739, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [ ] `README.md`, the guide, SPEC.md, the tools' READMEs, `ParticleMan/`: phase 1's new forms, and old forms still shown
- [ ] The examples in the guide compile
- [ ] Links; status lines of the `road_to_...` documents
- [ ] Record; archive; then phase 2 (`Err`, `onerror`, tuples of any size): read sections 4.2 and 4.8 against the compiler

## Current State / Blockers
- AT 1.5 (`defer`) and AT 1.5b (a type's own `destroy`, AT-738): built, in both compilers; to be tested on the Mac.
- Kernel fix (kept calls, kernel.md 6.3) and ThinServer started minimized by the tests: built; to be tested on the Mac and the board.
- To watch: in `r[f()].arr[g()] = x`, Particle works out `g()` first and LLVM `f()` first. The guide doesn't promise an order yet.
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
