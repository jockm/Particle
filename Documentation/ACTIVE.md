# Active Step: AT 6.2b, `f32` from `main`

Phase 6 of the Road to Action Tools (asked for on 30 December 2026). What `main` did is in Archived/road_to_fpu.md.
The other steps are in ROADMAP.md.

## Goal
`particleman` has all of `main`, and `f32` works in the tools, the libraries and ParticleMan as the integer types do.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-771, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] Merge `main`
- [x] `--float soft|hard` for `action build`, `run` and `test`, and for networks
- [x] The faults found: very small results in `lib/float32.asm`, integer constants given to an `f32`, constants worked out differently on the two targets, `fmt.fixed` and `strings.toF32`
- [x] A program pays for `lib/float32.asm` and `lib/int64.asm` only when it uses them
- [x] `make test-f32`, and unit tests
- [ ] The tests on the Mac

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
