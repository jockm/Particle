# Active Step: AT 3.3, interfaces

Phase 3 of the Road to Action Tools (PM-755; road_to_generics.md, section 3; road_to_action_tools.md, 4.4 and 4.7).
The other steps are in ROADMAP.md.

## Goal
`interface Shape { u32 area(); }` names methods and fields, and a parameter, variable, field or array
of type `Shape` holds a value of any user-defined type that has them. In both compilers, the language
server, LLDB and the guide. The type switch on it is the next step (AT 3.4).

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program without an interface compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-761, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [x] AT-758 (a type doesn't say that it fits), AT-759 (interfaces made of others), AT-760 (no `pub` in an interface)
- [x] Interfaces as parameters, results, variables, fields and array elements; ownership
- [x] Modules and dynamic libraries: the tables of methods there
- [x] Error messages that name what is missing; the language server and LLDB
- [x] Tests on both targets; the guide (3.21)
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To do some time: a method can't be called on a string written in place (`"abc".hash()`); the message is misleading.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
