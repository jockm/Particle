# Active Step: AT 8.2, psim in Action: clusters

Phase 8 of the Road to Action Tools (its section 7.3), the second of four steps.
The other steps are in ROADMAP.md.

## Goal
`psim -C CLUSTER.json` in Action runs several cores as the Dart one does, with channels straight to each other or over the ring.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on bare Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-789, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] The machine, the ring, the flash device, and the cluster file
- [x] `--core-stats` and `--core-idle`
- [x] `make test-port-psim` compares clusters, made-up ones too
- [x] The compiler: a heap string copied into a buffer isn't moved
- [ ] The tests on the Mac

Then AT 8.3, the computer's side: raw keys (`os.consoleMode`), the UDP and frame devices.

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). The compiler's port uses 31 of them.
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- To do some time: passing a string literal to a method can be refused because another type has a method of the same name that changes its argument (`readLine`).
- The Dart psim writes a console byte from 128 on as UTF-8, in two bytes (found in AT 8.1; not changed).
- Blockers: none.
