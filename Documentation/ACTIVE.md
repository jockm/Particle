# Active Step: 12.9 - A linking loader

## Goal
Finish libraries (596): modules in core 0 can import them and share them, and
a fault in a program's library names the function.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-749 (PM-713 open).

## What exists
- Programs: the kernel finds, checks, relocates and links the libraries a program imports, and sends them to its worker (phase 9, step 1; modules.md 7.5). `sum` with `numbers` uses it.
- Built in this step: `coreFind`, `linkImports` and `sweepLibs` in the kernel; `link --symbols` in the packer; the test library `tally` (`apps/particleman/shell/libs`), in `/boot/test` on the board too.
- Most programs hold their own copy of `particleman`, `term`, `text` and the allocator: about 12.5 KB of `wc`'s 14.3 KB.

## Decided
- PM-746 A: finish libraries; programs still load at `0x1000`.
- PM-747 A: a library stays in core 0 until the last module that uses it ends.
- PM-748 A: the standard packages stay inside each program.
- No software MMU: it waits for a hardware MMU.

## Tasks
- [x] The design (modules.md 7.5), the kernel, the packer, and the tests; passed in the container
- [ ] The tests on the Mac
- [ ] Test on the board; record; archive; next step from ROADMAP.md

## Current State / Blockers
- 12.8 is done on the board and the Mac (23 Dec 2026).
- StubOS, the workers' stub and the I/O core are byte for byte the same: no board build.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; the next run was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
