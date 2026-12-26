# Active Step: AT 1.1b - Compound assignment only on numbers

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1.
Found with AT 1.1. The other steps are in ROADMAP.md.

## Goal
`+=` and the other compound operators are errors on what isn't a number, on both
sides, as the language guide already says (3.5) and as `++` does. Before this step both
compilers accepted an array, a string, a record, a reference, a function value and
`.len`.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A program that is still accepted compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-725, ParticleMan's at PM-761 (PM-713 open).

## Decided
- AT-724 A: on a `bool`, only `&=`, `|=` and `^=` work.

## What exists
- In the checker, so for both compilers: `_checkCompoundOperands` and `_checkIsTarget` (`expr_rules.dart`); `_checkWritable` refuses `.len` and `.capacity`.
- Also refused now: `x.len = 1;`, `3 = 1;` and `f() = 1;`.
- `test_bool.act` uses `|=`, `&=` and `^=` in place of `+=`; unit tests in `checker_test.dart`.

## Tasks
- [x] AT-724 answered
- [x] The rule in the checker, for both compilers, and for `.len = ...`
- [x] Unit tests; `test_bool.act`; the Action language guide
- [ ] The tests on the Mac: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (AT 1.1c)

## Current State / Blockers
- Every program in the container is still accepted, and its assembly is the same byte for byte (all but `test_bool.act`, which changed).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
