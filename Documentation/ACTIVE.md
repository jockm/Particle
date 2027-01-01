# Active Step: AT 10.9, Enums, `const`, `sizeof`, and `asm("...")` in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add enum member values (`Mode.IDLE` / `IDLE`), `const` integer folding, `sizeof(T)`, and inline `asm("...")` statements to `lib/tools/action/codegen_particle.act`, verified by `test-port-action`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Track `const` and `enum` member integer values in `codegen_particle.act`
- [ ] Emit `sizeof(T)` and `asm("...")` in `codegen_particle.act`
- [ ] Add `enum_vals`, `const_fold`, `sizeof_type`, and `inline_asm` tests to `port_test.py`
- [ ] Run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.8 are done and merged (1 Jan 2027; `test-port-action` PASS, 19/19).
- Blockers: none.
