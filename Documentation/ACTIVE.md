# Active Step: AT 10.13, Tuples, multiple returns, `Err`, and `onerror`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add multiple return values / tuple unpacking (`(a, b) = pair();` in R1-R4), basic `Err` (`Err.none`, `.ok()`, `.failed()`), and `onerror` to `lib/tools/action`, verified by `test-port-action`.

## Remaining Phase 10 stages (estimate)
- AT 10.13: Tuples, multiple returns, `Err`, and `onerror`
- AT 10.14: Methods, generics, iterators, interfaces, and type switch
- AT 10.15: `u64`/`s64`, `f32` (`soft`/`hard`), `init`/`teardown`, global strings
- AT 10.16: Packages, modules, `--type` builds, CSP channels/networks
- AT 10.17: Debug info, CLI subcommands, optimisation passes
- AT 10.18: Full corpus check and self-hosting bootstrap

## Tasks
- [ ] Parse tuple return types `(u32, u32) pair()` and tuple unpacking `(u32 a, u32 b) = pair();` in `parser.act`
- [ ] Emit multi-value returns in R1-R4 and tuple unpacking in `codegen_particle.act`
- [ ] Add `tuple_return` test to `port_test.py` and run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.12 are done and merged (1 Jan 2027; `test-port-action` PASS, 31/31).
- Blockers: none.
