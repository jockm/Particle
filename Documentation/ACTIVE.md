# Active Step: 12.9 - A linking loader

## Goal
Decide what is still missing from ParticleMan's loader to call it a linking
loader (596), then build that.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the workers' stub are in the bitstream: a change there needs a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; pasm's output for a source stays the same; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-749 (PM-713 open).

## What exists
- Programs: the kernel finds, checks, relocates and links the libraries a program imports, and sends them to its worker (phase 9, step 1; modules.md 7.5). `sum` with `numbers` uses it.
- Modules in core 0 are relocated, but can import only `host`, the kernel's allocator. Any other library is refused.
- A fault in a library names no function: only program files have names (12.8).
- Most programs hold their own copy of `particleman`, `term`, `text` and the allocator: about 12.5 KB of `wc`'s 14.3 KB.

## Questions
- PM-746: what this step builds.
- PM-747: how long a shared library stays in core 0.
- PM-748: whether the standard packages become libraries.

## Tasks
- [ ] Agree PM-746 to PM-748; write the design in modules.md 7.5
- [ ] Build it, with tests
- [ ] Test on the board; record; archive; next step from ROADMAP.md

## Current State / Blockers
- 12.8 is done on the board (23 Dec 2026). Its tests on the Mac are not reported yet.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; the next run was complete.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-746 to PM-748.
