# Active Step: AT 1.1c - Libraries with overloaded functions

The Road to Action Tools (PM-755; Documentation/road_to_action_tools.md), phase 1.
Found with AT 1.1b. The other steps are in ROADMAP.md.

## Goal
A library may export an overloaded function, and builds again and again. Before
this step it was refused from the second build on: the compiler couldn't read back
the name it wrote in the `.exports` file. And a listed function that got a second
version was said to be gone.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- A library or program without an overloaded export compiles byte for byte as before (`make particleman-bench-asm`, `diff -r`); `make bench-action` passes before the commit.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-725, ParticleMan's at PM-761 (PM-713 open).

## What exists
- The `.exports` file lists a version with its parameter types, as the source writes them: `total(u32, u32)` (`exportedName` in `ast.dart`, `_listedExport` in `codegen.dart`; modules.md 7.4).
- A listed function that gets another version, or has only one left: the compiler says what to write in its line (`_relisted`), so indices stay as they were.
- `calc`, the test library, has `total` in three versions; `apps/particleman/tests/imp_overloads.act` calls each through the import slot (`make test-particleman-imports`). Unit tests in `codegen_test.dart`.

## Tasks
- [x] The `.exports` file, both ways; importing
- [x] Tests; modules.md
- [ ] The tests on the Mac: `compiler-tests`, `bench-action`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (AT 1.2)

## Current State / Blockers
- The assembly of every library, module and program in the container is the same byte for byte (all but `calc`, which changed).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
