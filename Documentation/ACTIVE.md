# Active Step: AT 3.1, template functions

Phase 3 of the Road to Action Tools (PM-755): generics (road_to_generics.md, section 4;
road_to_action_tools.md, 4.4). The other steps are in ROADMAP.md.

## Goal
`[T] T max(T left, T right) { ... }` declares a template; `type maxByte = [T = u8] T max(T, T);`,
`static Port.lookup = ...` and `Port.get = [Self, ...] ...` make functions of it. In both compilers,
the language server and the guide.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program that uses no template compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- Questions: the Road to Action Tools' continue at AT-749, ParticleMan's at PM-766 (PM-713 open).

## Tasks
- [ ] Answers to AT-747 (where `pub` goes) and AT-748 (an array as a template's type)
- [ ] Templates and their aliases in the parser and the package loader
- [ ] Error messages that name the alias and its types; a direct call of a template is an error
- [ ] The language server: hover and go to definition
- [ ] Tests in `apps/act`, unit tests, a line in `make lldb-tests`, the guide

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/InProgress/ThinServerWindowLayout.md): the user sends it.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
