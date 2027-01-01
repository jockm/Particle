# Active Step: AT 10.10, Multi-file compilation & recursion in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Support multiple `.act` input files in `apps/action_tools/action/action.act` (merging declarations into one `Program`), and verify recursive functions and multi-file builds in `test-port-action`.

## Constraints
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Accept multiple `.act` input files in `apps/action_tools/action/action.act`
- [ ] Add `recursive_fib` and `nested_calls` tests to `apps/action_tools/action/port_test.py`
- [ ] Run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.9 are done and merged (1 Jan 2027; `test-port-action` PASS, 23/23).
- Blockers: none.
