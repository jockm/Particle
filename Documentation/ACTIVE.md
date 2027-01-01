# Active Step: AT 10.8, Fixed arrays, string literals, and structs in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add fixed-size local arrays (`u32 a[4];`, `a[i]`, `a[i] = v`, `a.len`), string literals (`.asciz`), and local structs (`Point p;`, `p.x`, `p.x = v`) to `lib/tools/action`, tested end-to-end by `test-port-action`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Record `arrayLen` in `ast.act` / `parser.act`
- [ ] Type-check `IndexExpr` and `FieldExpr` in `checker.act`
- [ ] Emit fixed arrays, `.asciz` string literals, and struct field access in `codegen_particle.act`
- [ ] Add `array_rw`, `array_len`, `string_lit`, and `struct_rw` tests to `port_test.py`
- [ ] Run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.7 are done and merged (1 Jan 2027; `test-port-action` PASS, 15/15).
- Blockers: none.
