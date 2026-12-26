# Active Step: AT 1.1 - `++` and `--` in Action

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1,
the small language changes, first of five. The others are in ROADMAP.md.

## Goal
`++` and `--` work in Action, in the Particle compiler and in the LLVM one, as
road_to_action_tools.md section 4 says.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A program that doesn't use the new form compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-724, ParticleMan's at PM-761 (PM-713 open).

## Decided
- AT-710: `x++;` and `x--;` are statements, after the variable only, on anything `+=` works on that is a number.

## What exists
- The parser makes `x++;` the same tree as `x += 1;` (`CompoundAssignNode.isStep`), so both compilers give the code of `+= 1`. The two signs stay two tokens: `a--b` is `a - (-b)`, as before.
- The checker refuses `++` on what isn't a number (`_checkStepTarget`). `+=` itself still accepts a `bool`, a record and a whole array, as before.
- A fault of the Particle compiler, found by the test and fixed: `m[i][j] += v` changed the wrong element (two indexes or more; LLVM was right).
- Tests: `test_inc_dec`, `test_inc_dec_bound`, `test_inc_dec_llvm`, `test_compound_assign_rows` in `apps/act`; unit tests of the compiler and the language server.

## Tasks
- [x] `road_to_action_tools.md` in this branch
- [x] Its section 4.1 and section 9: nothing left open
- [x] Both compilers; the language server and the editor's colours
- [x] Tests in `apps/act`, for `make compiler-tests` and `make llvm-tests`
- [x] The Action language guide
- [ ] The tests on the Mac: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (AT 1.2)

## Current State / Blockers
- The assembly of every program without `++` that is in the container is the same byte for byte, `apps/bench` and ParticleMan's included.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
