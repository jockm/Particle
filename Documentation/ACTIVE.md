# Active Step: AT 10.4, Particle code generator and `apps/action_tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Build the initial Particle assembly code generator (`lib/tools/action/codegen_particle.act`) and CLI entry point (`apps/action_tools/action/action.act`), and verify end-to-end compile -> assemble -> simulate using Action `action`, Action `pasm`, and Action `psim`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Write `lib/tools/action/codegen_particle.act` (startup, functions, frames, locals, exprs, stmts, globals)
- [ ] Write `lib/tools/action/codegen_test.act` and test on both `llvm` and `particle`
- [ ] Write `apps/action_tools/action/action.act` (CLI entry point; builds for both host and ParticleMan)
- [ ] Verify end-to-end: compile `.act` -> `pasm` -> `psim`

## Current State / Blockers
- AT 10.1, AT 10.2, AT 10.3 are done and merged (1 Jan 2027; 10/10 tests PASS on both targets).
- Blockers: none.
