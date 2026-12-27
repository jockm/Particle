# Active Step: AT 1.5 - `defer` and `onerror`

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1.
The other steps are in ROADMAP.md.

## Goal
Code that runs when a block is left, however it is left, as
road_to_action_tools.md section 4.5 proposes and AT-713 decides: `defer`, with
block scope. In both compilers.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A program that doesn't use the new form compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-738, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [ ] Read section 4.5 against the compiler; ask what it leaves open. `onerror` needs the `Err` type (4.2), which is a later step: what is done now?
- [ ] Both compilers: `defer`; the ownership checker
- [ ] Tests in `apps/act`, for `make compiler-tests` and `make llvm-tests`
- [ ] The language server; the Action language guide; SPEC.md
- [ ] The tests on the Mac: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; then the documents check at the end of phase 1 (PM-761)

## Current State / Blockers
- AT 1.4 (package `init` and `teardown`): built, in both compilers; to be tested on the Mac and the board.
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
