# Active Step: AT 10.11, `-D` defines, `-I` includes, and file imports

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Support `-D NAME[=VALUE]` predefined constants, `-I DIR` include search paths, and `import "file.act";` (with cycle/dedup tracking) in `apps/action_tools/action/action.act` and `lib/tools/action/codegen_particle.act`, verified by `test-port-action`.

## Remaining Phase 10 stages (estimate)
- AT 10.11: `-D` defines, `-I` includes, and `import "file.act"`
- AT 10.12: Heap memory, dynamic arrays/strings, bounds/null checks
- AT 10.13: Tuples, multiple returns, `Err`, and `onerror`
- AT 10.14: Methods, generics, iterators, interfaces, and type switch
- AT 10.15: `u64`/`s64`, `f32` (`soft`/`hard`), `init`/`teardown`, global strings
- AT 10.16: Packages, modules, `--type` builds, CSP channels/networks
- AT 10.17: Debug info, CLI subcommands, optimisation passes
- AT 10.18: Full corpus check and self-hosting bootstrap

## Tasks
- [ ] Add `predefinedConsts` support to `codegen_particle.act`
- [ ] Add `-D`, `-I`, and recursive `import "file.act"` loading to `apps/action_tools/action/action.act`
- [ ] Add `define_flag` and `import_file` tests to `port_test.py`
- [ ] Run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.10 are done (1 Jan 2027; `test-port-action` PASS, 26/26).
- Blockers: none.
