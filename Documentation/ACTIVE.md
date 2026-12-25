# Active Step: 12.13 - Action MBOX trap handlers

## Goal
A function in Action that runs when another core sends an `MBOX`, returns with
`RETI` and keeps every register: in bare programs, in an OS, and in programs on
workers. Before this step only assembly could.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-759 (PM-713 open).

## Decided
- PM-756 A: `mbox(N) name(u32 value, u32 source) { ... }`; `trap(N)` stays as it is.
- PM-757 A: the kernel's own `MBOX` handler stays in assembly.
- PM-758 B: programs on workers get handlers now, with a new bitstream.

## What exists
- action-language-guide.md, 3.12 "Mbox handlers"; ParticleMan/kernel.md 6.2, "a program's own handlers".
- The compiler: `_emitMboxSlot`, `_emitMboxEntries`, `_emitProgramHandlers`.
- The stub: `PmStubDispatch`, `HandlerTable`. `particleman.sendMbox`.
- `make test-particleman-mbox` and `test-particleman-mbox-program`: `apps/particleman/mbox/`.

## Tasks
- [x] The compiler, its unit tests, the language guide; tested on the Mac (25 Dec 2026)
- [x] A two-core test: 3000 `MBOX`es into a core that checks its own work
- [x] The stub and `--type program`, with a test
- [ ] The tests on the Mac: `compiler-tests`, `bench-action`, `test-particleman`
- [ ] A new bitstream, and the test on the board: ParticleMan/boards.md 3.7, "Still to do"
- [ ] Record; archive; next step from ROADMAP.md (the ParticleMan cluster on psim's NoC model, PM-631)

## Current State / Blockers
- `test-particleman` failed on the Mac on 25 Dec 2026 in `test-particleman-timed`: a fault of 12.12. A connection's read could end by its time limit while ThinServer's answer, with its data, was on the way; the data was lost. Fixed in the kernel (`limitOver`), and `test-particleman-async` now checks it.
- The stub's change passes every ParticleMan psim target in the container, and `prog_mbox` on the 10-core design in Verilator (25 Dec 2026). StubOS and the I/O core are unchanged.
- The compiler's output is the same as before for every Action source without a handler.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
