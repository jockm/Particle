# Active Step: AT 9.1, `lib/tools/build` and Action `pbuild`

Phase 9 of the Road to Action Tools (sections 7.4 and 9).
The other steps are in ROADMAP.md.

## Goal
Build the shared `lib/tools/build` package and `apps/action_tools/pbuild` in Action, matching today's bash `pbuild` flags, outputs, and exit codes on both POSIX (`build/action_tools/pbuild`) and ParticleMan (`/boot/prog/pbuild.prg`).

## Constraints
- On POSIX, prefer `build/action_tools/` (`pasm_lint`, `pasm`, `psim`) when present, falling back to `build/tools/`; use `build/tools/action` for `.act` until Phase 10 (AT-792).
- Port today's `pbuild` flags and checks first (AT-793); `action.json` configs/tasks/targets come in AT 9.2, and dynamic libraries in `action_llvm` in AT 9.3 (AT-791).
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Questions: AT-794 next free (PM-767, PM-713 open).

## Tasks
- [ ] Write `lib/tools/build/build.act` (options, validation, tool lookup, running compile/lint/assemble/sim, network builds)
- [ ] Write `apps/action_tools/pbuild/pbuild.act` (CLI wrapper calling `lib/tools/build`)
- [ ] Add `build/action_tools/pbuild` and `test-port-pbuild` to `make/particleman.mk`
- [ ] Run `test-port-pbuild` to compare Action `pbuild` against bash `pbuild`

## Current State / Blockers
- Phase 8 is done and merged (1 Jan 2027), including the PM-761 documents' check.
- AT-791 (A), AT-792 (A), AT-793 (A) agreed (1 Jan 2027).
- Blockers: none.
