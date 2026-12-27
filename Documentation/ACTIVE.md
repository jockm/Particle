# Active Step: AT 1.2 - Enums that name a type

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1.
The other steps are in ROADMAP.md.

## Goal
`enum Mode { ... }` also declares `Mode` as a type, as road_to_action_tools.md
section 4.3 says (AT-714): another integer type (`enum Mode : u8`), `Mode.IDLE`,
`Mode.name(v)`, and a warning for a `switch` that misses members. In both compilers.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A program that doesn't use the new forms compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-729, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [ ] Read section 4.3 against the compiler; ask what it leaves open
- [ ] Both compilers, and the language server
- [ ] Tests in `apps/act`, for `make compiler-tests` and `make llvm-tests`
- [ ] The Action language guide; SPEC.md 3.1
- [ ] The tests on the Mac: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (AT 1.3)

## Current State / Blockers
- AT 1.6 (the channels' new syntax): `compiler-tests`, `test-csp`, `llvm-tests` and `bench-action` pass on the Mac. `test-particleman` found an older kernel fault (a program's exit put off while a mini program is busy with a slow ThinServer); fixed, to be tested on the Mac and the board.
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
