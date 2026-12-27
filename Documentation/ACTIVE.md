# Active Step: AT 1.4 - Package `init`

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1.
The other steps are in ROADMAP.md.

## Goal
Each package may declare `void init()`, run once before `main`, in the order of
imports, as road_to_action_tools.md section 4.7 proposes ("Package `init`
functions"). In both compilers.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A program that doesn't use the new form compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-738, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [x] Read section 4.7 against the compiler; ask what it leaves open (AT-735 to AT-737)
- [ ] Both compilers: `init`, called by the start (start_values.dart)
- [ ] Tests in `apps/act`, for `make compiler-tests` and `make llvm-tests`
- [ ] The Action language guide; SPEC.md
- [ ] The tests on the Mac: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (AT 1.5)

## Current State / Blockers
- Waiting for the user's answers to AT-735 (which `init` it is), AT-736 (OS calls in a library's `init`) and AT-737 (a function for the end).
- Two files have a function called `init`: `apps/act/test_global_array_ref.act` (`void init()`, called by `main`) and `apps/act/packages/geometry/geometry.act` (`pub void init(Point p, u32 x, u32 y)`).
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
