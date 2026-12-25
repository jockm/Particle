# Active Step: 12.13 - Action MBOX trap handlers

## Goal
A function in Action that runs when another core sends an `MBOX`, returns with
`RETI` and keeps every register. Before this step only assembly could.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-759 (PM-713 and PM-758 open).

## Decided
- PM-756 A: `mbox(N) name(u32 value, u32 source) { ... }`; `trap(N)` stays as it is.
- PM-757 A: the kernel's own `MBOX` handler stays in assembly.

## Open
- PM-758: handlers for programs on workers (`--type program`). They need a change in the workers' stub, so a board build.

## What exists
- action-language-guide.md, 3.12 "Mbox handlers".
- The compiler: `_parseMboxHandler`, `isMbox`, `_emitMboxSlot`, `_emitMboxEntries` (registers go on the stack: a trap handler may be using the shadow ones).
- `make test-particleman-mbox`: `apps/particleman/mbox/`.

## Tasks
- [x] The compiler, its unit tests, the language guide
- [x] A two-core test: 3000 `MBOX`es into a core that checks its own work
- [ ] The tests on the Mac: `compiler-tests`, `bench-action`, `test-particleman-mbox`
- [ ] Record; archive; next step from ROADMAP.md (the ParticleMan cluster on psim's NoC model, PM-631)

## Current State / Blockers
- The compiler's output is the same as before for every Action source of ParticleMan without an mbox handler, so the kernel and the programs are the same: no board test.
- `driver_test.dart` had not followed the driver interface's 15th call, `unload` (12.10): fixed.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
