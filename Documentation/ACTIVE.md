# Active Step: 12.10 - driver load and driver unload

## Goal
Load and unload drivers from the shell while the system runs (PM-660). Today
only `boot.cfg` loads them, at boot, and they stay until the next boot.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-752 (PM-713 open).

## What exists
- `loadDriver` in the kernel loads up to 4 drivers from `boot.cfg` (devices_and_files.md 8.1). A driver's number is its place in the tables.
- `ram.mod` takes 256 KiB from the kernel's heap when it is first asked to describe itself, and has no call in which to give it back.
- A driver's libraries are freed once `drvLibs` no longer has them (12.9, `sweepLibs`).
- ThinServer's driver is built into the kernel (PM-658), so it can't be unloaded.

## Questions
- PM-749: the order of the three items that shared one line in ROADMAP.md.
- PM-750: what `driver unload` does when the device is in use.
- PM-751: how a driver gives back its memory.

## Tasks
- [ ] Agree PM-749 to PM-751; write the design in devices_and_files.md 8.1 and shell.md
- [ ] The kernel, the shell's `driver` command, and the tests
- [ ] Test on the board; record; archive; next step from ROADMAP.md

## Current State / Blockers
- 12.9 is done on the board and the Mac (23 Dec 2026).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; the next run was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-749 to PM-751.
