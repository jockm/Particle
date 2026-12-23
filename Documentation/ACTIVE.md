# Active Step: 12.8 - A proper executable format

## Goal
Decide whether ParticleMan's image format grows into a proper executable
format (596), and what it carries that today's doesn't, then build that. The
linking loader (596) is the step after it.

## Constraints
- No code until the questions below are agreed.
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
- A fault report gives a trap's name and its address, but not the function. pasm can already write a program's symbols (`--symbols`).

## Questions
- PM-743: which format.
- PM-744: what it adds for fault reports.
- PM-745: whether programs can load at any address.

## Tasks
- [ ] Agree PM-743 to PM-745; write the design in modules.md and contracts.md
- [ ] The packer, the kernel's loader, and the tests
- [ ] Test on the board; record; archive; next step from ROADMAP.md

## Current State / Blockers
- 12.7 done (23 Dec 2026).
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-743 to PM-745.
