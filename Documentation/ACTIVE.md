# Active Step: 12.8 - A proper executable format

## Goal
Give ParticleMan's image format a table of sections (596), and its first
section, the names of a program's functions, so a fault report names the
function. The linking loader (596) is the step after it.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-746 (PM-713 open).

## What exists
- One flat image with a header (`PART`; modules.md 7.2, contracts.md "Images"): kind, versions, sizes, BSS, stack, checksums, and tables of exports, imports and relocations.
- Modules are relocated by the loader. Programs aren't: they always load at `0x1000`.
- The loader already links libraries into programs (phase 9, step 1).
- StubOS jumps to `+4` of `PARTICLE.OS` (decision F), so any new format keeps that for the OS.
- Loading 32 KiB takes 49,349 of the 50,000 cycles allowed (contracts.md).
- The section table follows the image's `Size` bytes in the file, so loading is unchanged, and StubOS, the workers' stub and the I/O core are byte for byte the same: no board build.

## Decided
- PM-743 A: keep `PART`, add a table of sections; a reader skips a kind it doesn't know.
- PM-744 A: the names are a section of the program's file, not sent to the worker.
- PM-745 A: programs load at `0x1000`; the linking loader may change that.

## Tasks
- [x] The design (modules.md 7.2, contracts.md "Images", kernel.md 6.2)
- [x] The packer (`seal --symbols`), the kernel's fault report, and the tests; passed in the container
- [ ] The tests on the Mac
- [ ] Test on the board; record; archive; next step from ROADMAP.md

## Current State / Blockers
- 12.7 done (23 Dec 2026).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
