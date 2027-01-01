# Active Step: AT 9.2, `action.json` builds in `lib/tools/build`

Phase 9 of the Road to Action Tools (sections 7.4 and 9; road_to_build.md).
The other steps are in ROADMAP.md.

## Goal
Support `action.json` `build`, `configs`, `tasks`, and `targets` (AT-777, AT-778) in `lib/tools/build`, with unit tests on both targets.

## Constraints
- Relative paths resolved relative to the directory containing `action.json`.
- Precedence: CLI -> selected config -> `build` -> legacy `action.target` -> built-in defaults.
- Tasks run via `/bin/sh -c` on POSIX and ParticleMan's shell on ParticleMan.
- Don't edit `road_to_ghz.md`, `Roadmaps/road_to_build.md`, or `Documentation/Notes/`.
- Questions: AT-794 next free (PM-767, PM-713 open).

## Tasks
- [x] `lib/tools/build/project.act`: parse, validate, merge, cycle check, task/target runner
- [x] `lib/tools/build/project_test.act`: unit tests
- [ ] Add `runShellCommand` to `platform_posix.act` and `platform_particleman.act`
- [ ] Run `action test` on `lib/tools/build` for both `llvm` and `particle`

## Current State / Blockers
- AT 9.1 is done and merged (1 Jan 2027).
- Blockers: none.
