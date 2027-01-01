# Active Step: AT 10.7, `defer`, char literals, and unary tests in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add block-scoped LIFO `defer` (running on block exit, `return`, `break`, and `continue`) and character literal codegen (`'A'`, `'\n'`, `'\x41'`) to `lib/tools/action/codegen_particle.act`, and verify end-to-end through `test-port-action`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Add `CharLitExpr` codegen using `decodeEscapes` in `codegen_particle.act`
- [ ] Add block-scoped LIFO `defer` stack in `codegen_particle.act`
- [ ] Add `defer`, `char_lit`, and `unary_ops` tests to `port_test.py`
- [ ] Run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.6 are done and merged (1 Jan 2027; `test-port-action` PASS).
- Blockers: none.
