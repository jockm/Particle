# Active Step: AT 10.3, Semantic checker in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Build the core semantic checker (`checker.act`) in `lib/tools/action` covering scopes, declarations, name resolution, type checking for expressions/statements, and duplicate/undefined/mismatch diagnostics, tested on both `llvm` and `particle`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Write `lib/tools/action/checker.act` (scopes, symbols, decl registration, expr/stmt type checking)
- [ ] Write `lib/tools/action/checker_test.act` and test on both `llvm` and `particle`

## Current State / Blockers
- AT 10.1 and AT 10.2 are done and merged (1 Jan 2027; 6/6 tests PASS on both targets).
- Blockers: none.
