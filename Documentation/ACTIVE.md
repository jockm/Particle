# Active Step: AT 10.6, `switch`, compound assignment, and global initializers

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add `switch`/`case`/`default` (implicit break), compound assignment (`+=`, `-=`, `*=`, `/=`, `%=`, `&=`, `|=`, `^=`, `<<=`, `>>=`), and integer global variable initializers to `lib/tools/action`, tested end-to-end by `test-port-action`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Add compound assignment (`+=`, `-=`, etc.) in `codegen_particle.act`
- [ ] Add `switch`/`case`/`default` (implicit break + stacked labels) in `codegen_particle.act`
- [ ] Emit constant integer global initializers in `codegen_particle.act`
- [ ] Add `switch`, compound assign, and global init tests to `port_test.py`
- [ ] Run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.5 are done and merged (1 Jan 2027; `test-port-action` PASS).
- Blockers: none.
