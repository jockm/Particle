# Active Step: AT 10.5, Control flow & `test-port-action` in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add `for` range loops, `break`/`continue`, `<=`/`>=`, and `&&`/`||` short-circuiting to `lib/tools/action`, plus `build/action_tools/action` and `test-port-action` in `make/particleman.mk`, verified end-to-end through Action `action` -> `pasm` -> `psim`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Add `for` range loop parsing in `parser.act`
- [ ] Add `ForRangeStmt` checking in `checker.act`
- [ ] Add `for`, `break`, `continue`, `<=`, `>=`, `&&`, `||` in `codegen_particle.act`
- [ ] Add `build/action_tools/action` and `test-port-action` to `make/particleman.mk`
- [ ] Run `test-port-action`

## Current State / Blockers
- AT 10.1–10.4 are done and merged (1 Jan 2027).
- Blockers: none.
