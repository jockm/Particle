# Active Step: AT 10.12, Heap memory, dynamic arrays, and bounds/null checks

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add heap allocation (`lib/alloc.asm` or bump allocator), `T.create()` / `T.createArray(n)` / `string.create(n)`, `.exists()`, `.unset()`, `.destroy()`, and runtime bounds checks (`TRAP 15`) to `lib/tools/action`.

## Remaining Phase 10 stages (estimate)
- AT 10.12: Heap memory, dynamic arrays/strings, bounds/null checks
- AT 10.13: Tuples, multiple returns, `Err`, and `onerror`
- AT 10.14: Methods, generics, iterators, interfaces, and type switch
- AT 10.15: `u64`/`s64`, `f32` (`soft`/`hard`), `init`/`teardown`, global strings
- AT 10.16: Packages, modules, `--type` builds, CSP channels/networks
- AT 10.17: Debug info, CLI subcommands, optimisation passes
- AT 10.18: Full corpus check and self-hosting bootstrap

## Tasks
- [ ] Emit simple heap allocator helper (`__alloc_zero`, `__free_noop`) in `codegen_particle.act`
- [ ] Support `T.create()`, `T.createArray(n)`, `string.create(n)`, `.exists()`, `.unset()`, `.destroy()`
- [ ] Add runtime bounds check (`TRAP 15`) for fixed-size array indexing
- [ ] Add tests to `port_test.py` and run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.11 are done and merged (1 Jan 2027; `test-port-action` PASS, 28/28).
- Blockers: none.
