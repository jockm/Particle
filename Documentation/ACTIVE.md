# Active Step: 12.12 - Asynchronous calls for blocking drivers

## Goal
Core 0 goes on serving the other programs while one call waits for
ThinServer's answer (PM-638). Today they all wait for it.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-756 (PM-713 open: road_to_particleman.md, section 2).

## Decided
- PM-752 A: while a call waits for ThinServer, everything that doesn't need ThinServer goes on; its own calls take turns.

## What exists
- Every wait for ThinServer goes through `waitMessage` in `lib/particleman/thinsrv/thinsrv.act`, where core 0 sleeps in `WAIT`. A request without an answer is sent again after 10 ticks, at most 6 times.
- Requests from other workers are recorded meanwhile (`pending`) and served afterwards. The tasks in core 0 (the shell, the log monitor) stand still too.
- The driver has one buffer to send from and one to receive in, and the kernel's path and data buffers are shared by all calls.
- Tasks in core 0 have stacks of their own, and the kernel can switch to one and back (`runTasks`, `HwToTask`).

## Tasks
- [ ] First a test that measures it: how long other programs wait while ThinServer is slow
- [ ] The design in kernel.md 6.3: the waiting call runs as a task of its own
- [ ] The kernel and the ThinServer driver, with tests
- [ ] Test on the board; record; archive; next step from ROADMAP.md

## Current State / Blockers
- 12.11 is done on the board and the Mac (24 Dec 2026).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; the next run was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- StubOS, the workers' stub and the I/O core are byte for byte the same: no board build.
- The kernel's tick was 75 ms on the board, not 50 (boards.md; PM-754 A): fixed in the I/O core's firmware; its tests pass on the Mac (24 Dec 2026), not tested on the board yet. It needs a new bitstream (`make particleman-pano PM_PANO_DDR=1 PM_PANO_WORKERS=8`), then `/boot/test/prog_timed.prg keys` on the board: `it took` should be about 500 to 570.
- Blockers: none.
