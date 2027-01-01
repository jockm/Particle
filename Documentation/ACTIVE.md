# Active Step: Phase 10, the `action` compiler in Action

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Port the `action` compiler (front end, Particle back end, modules) to Action in `lib/tools/action` and `apps/action_tools/action`, checked against the Dart compiler, and bootstrap it so it builds itself on the host and under ParticleMan.

## Constraints
- Agree on the plan and any real questions with the user before writing code (next free: AT-794; ParticleMan: PM-767, PM-713 open).
- Port order from section 7.5: (1) front end (lexer, parser, AST, checker), (2) Particle back end (with `--type` builds), (3) modules (`action.json`, `action.sum`, cache, `vendor/`, `verify`, `fetch`), (4) bootstrap.
- Every output `.asm` and error message matches the Dart compiler.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII, CamelCase, no `cd` in hand-back commands.

## Tasks
- [ ] Survey the Dart compiler (`apps/tools/action/lib/src/`) and plan Phase 10 steps
- [ ] Agree on Phase 10 plan/questions with the user (AT-794+)
- [ ] Step 10.1: lexer and tokens (`lib/tools/action/lexer.act`)
- [ ] Step 10.2: AST and parser
- [ ] Step 10.3: checker
- [ ] Step 10.4: Particle back end
- [ ] Step 10.5: modules and bootstrap

## Current State / Blockers
- Phase 9 is done and merged (1 Jan 2027): AT 9.1 (`lib/tools/build`, Action `pbuild`), AT 9.2 (`action.json` builds), AT 9.3 (dynamic libraries in `action_llvm`).
- Blockers: none.
