# Active Step: AT 3.2, generic types

Phase 3 of the Road to Action Tools (PM-755; road_to_action_tools.md, section 4.4; AT-715).
The other steps are in ROADMAP.md.

## Goal
`[K, V] type Map { ... }` with methods `[K, V] V Map.get(K key) { ... }` declares a generic type;
`type Symbols = [K = string, V = Symbol] Map;` makes a type of it, with its methods. In both
compilers, the language server, LLDB and the guide.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program without a generic type compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-754, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [ ] Answers to AT-751 (hashing and comparing keys), AT-752 (`ref T`), AT-753 (when a method is checked)
- [ ] Generic types and their aliases, in packages and library interfaces too
- [ ] Error messages that name the alias and its types
- [ ] The language server and LLDB
- [ ] Tests: `Map` and `List` for several types, on both targets; the guide

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
