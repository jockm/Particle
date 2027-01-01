# Active Step: AT 10.14, Methods (`Type.m`) and `this` in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add struct method declarations (`u32 Counter.next()`), implicit `this` parameter passing (in `R1`), `this.field` read/write, and `c.next()` method calls to `lib/tools/action`, verified by `test-port-action`.

## Remaining Phase 10 stages (estimate)
- AT 10.14: Methods (`this`, `c.m()`), then generics/interfaces/type switch
- AT 10.15: `u64`/`s64`, `f32` (`soft`/`hard`), `init`/`teardown`, global strings
- AT 10.16: Packages, modules, `--type` builds, CSP channels/networks
- AT 10.17: Debug info, CLI subcommands, optimisation passes
- AT 10.18: Full corpus check and self-hosting bootstrap

## Tasks
- [ ] Register and check methods (`Type.m` and `this`) in `checker.act`
- [ ] Emit methods (`fn_Type__m`, implicit `this` in `R1`) and `c.m(...)` calls in `codegen_particle.act`
- [ ] Add `method_call` and `method_mutate` tests to `port_test.py` and run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.13 are done and merged (1 Jan 2027; `test-port-action` PASS, 34/34).
- Blockers: none.
