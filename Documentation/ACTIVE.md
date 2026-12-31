# Active Step: AT 7.2, `pasm` in Action

Phase 7 of the Road to Action Tools (its section 7.2).
The other steps are in ROADMAP.md.

## Goal
The assembler in Action makes the same files as the Dart one, byte for byte, on this computer and under ParticleMan.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on bare Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-785, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] `lib/tools/pasm` and `apps/action_tools/pasm`
- [x] `make test-port-pasm` and `make test-port-pasm-particleman`
- [x] The Dart tool: a real parser for expressions, and small fixes
- [x] The compiler: slices as arguments of overloaded functions; `~` in a string on Particle
- [x] `apps/act/test_*.act` are in `apps/act/test`
- [ ] The tests on the Mac

Then the documents' check at the end of phase 7 (PM-761).

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). The compiler's port uses 31 of them.
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- To do some time: passing a string literal to a method can be refused because another type has a method of the same name that changes its argument (`readLine`).
- Blockers: none.
