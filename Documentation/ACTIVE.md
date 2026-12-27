# Active Step: AT 1.3 - Global strings with starting values

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1.
The other steps are in ROADMAP.md.

## Goal
A global string can start with any constant string, as road_to_action_tools.md
section 4.6 proposes: a string buffer with a `const string`, a heap string
(`string g[] = "text";`), and the elements of a `ref string g[N]`. In both compilers.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A program that doesn't use the new forms compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-735, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [x] Read section 4.6 against the compiler; ask what it leaves open (AT-731, AT-732)
- [ ] A library's start code (AT-732): agree on the design
- [ ] The faults below, each with a test
- [ ] Both compilers: the starting values, made before `main` and before a module's or library's entry
- [ ] Tests in `apps/act`, for `make compiler-tests` and `make llvm-tests`
- [ ] The Action language guide; SPEC.md
- [ ] The tests on the Mac: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (AT 1.4)

## Current State / Blockers
- Waiting for the user's answers to AT-733 (when a library's start code runs) and AT-734 (a library's heap strings when the kernel frees it).
- Found while reading (26 Dec 2026), both compilers unless said, to be fixed in this step:
  - `g = "text";` into a heap string variable or a record's field keeps the text's own address; `destroy()` then frees memory that isn't the heap's.
  - The same for a heap array given an array that is not on the heap.
  - Particle only: `.len` of a global heap string scans the reference, not the string.
  - `string.create("abc")` and `T.createArray("abc")` compile, with the text's address as the size.
- Section 4.6 is wrong on one point: `ref string w[2] = {"a", "b"};` is an error in a function too.
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
