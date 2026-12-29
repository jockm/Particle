# Active Step: AT 3.4, the type switch

Phase 3 of the Road to Action Tools (PM-755; road_to_action_tools.md, 4.2 and 4.7; AT-716).
The other steps are in ROADMAP.md.

## Goal
`switch (x.kind) { case Binary b: ... default: ... }` and `x.kind == Binary`, on the type of a value of
an interface, and the same `switch` on the kind of an `Err`. In both compilers, the language server,
LLDB and the guide.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- A program without a type switch compiles byte for byte as before (`make bench-action`).
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-764, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] AT-761 (the name in a `case` borrows the value) and AT-762 (`as` on an interface)
- [x] `x.kind == T` on an interface; `switch (x.kind)` on an interface and on an `Err`
- [x] The name in a `case`; `default` required; ownership
- [x] Error messages; the language server and LLDB
- [x] Tests on both targets, and across a dynamic library; the guide (3.22)
- [x] The tests on the Mac (29 Dec 2026)
- [x] AT-763: labels of a `switch` that stand together share the statements after them (the guide's 3.6)
- [ ] The tests on the Mac for AT-763

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To do some time: a method can't be called on a string written in place (`"abc".hash()`); the message is misleading.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
