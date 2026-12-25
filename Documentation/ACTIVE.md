# Active Step: 12.12 - Asynchronous calls for blocking drivers

## Goal
Core 0 goes on serving the other programs while one call waits for
ThinServer's answer (PM-638). Before this step they all waited for it.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-756 (PM-713 open: road_to_particleman.md, section 2).

## Decided
- PM-752 A: while a call waits for ThinServer, everything that doesn't need ThinServer goes on; its own calls take turns.

## What exists
- The design, as built: ParticleMan/kernel.md 6.3, the last "As built".
- `meanwhile`, `needsServer`, `serveKept` and `waitTurn` in `firmware/particleman/kernel/kernel.act`; `HwMeanwhile` and the news flag in `kernel_hw.asm`; the calls to it in `lib/particleman/thinsrv/thinsrv.act`.
- `make test-particleman-async`: `apps/particleman/shell/async_test.py` and `prog_async.act`.

## Tasks
- [x] First a test that measures it: with the old kernel no answer got its beats
- [x] The design in kernel.md 6.3
- [x] The kernel and the ThinServer driver, with tests
- [ ] The tests on the Mac: `make test-particleman`
- [ ] Test on the board: ParticleMan/boards.md 3.7, "Still to do"
- [ ] Record; archive; next step from ROADMAP.md (Action `MBOX` trap handlers)

## Current State / Blockers
- 12.12 passes every ParticleMan psim target in the container, and the shell's sequence on the 10-core design in Verilator (24 Dec 2026).
- The tick fix (PM-754) is done on the board: 500 ms takes 518.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- StubOS, the workers' stub and the I/O core are byte for byte the same as in the bitstream of 24 Dec 2026: no board build.
- Blockers: none.
