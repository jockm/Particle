# Active Step: AT 10.15, 64-bit integers, `f32`, `init`/`teardown` and global strings in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add `u64`/`s64`, `f32` (`soft`/`hard`), package `init`/`teardown` and global strings with starting values to `lib/tools/action`, verified by `test-port-action`.

## Remaining Phase 10 stages (estimate)
- AT 10.15: `u64`/`s64`, `f32` (`soft`/`hard`), `init`/`teardown`, global strings
- AT 10.16: Packages, modules, `--type` builds, CSP channels/networks
- AT 10.17: Debug info, CLI subcommands, optimisation passes
- AT 10.18: Full corpus check and self-hosting bootstrap

## Tasks
- [ ] Add `u64`/`s64` to `checker.act`: 8-byte slots, and two argument or result slots (low word first)
- [ ] Emit `u64`/`s64` in `codegen_particle.act`: add, subtract, multiply, compare and shifts; divide and a shift by a variable through `lib/int64.asm` (AT-717)
- [ ] Add `f32` to `codegen_particle.act`: soft (`--float=soft`) and hard (`--float=hard`, `F0`-`F15`)
- [ ] Run package `init` before `main` and `teardown` after it in `codegen_particle.act`
- [ ] Add global strings with starting values to `codegen_particle.act`
- [ ] Add `u64`, `f32`, `init`/`teardown` and global string tests to `port_test.py` and run `./runtest test-port-action`

## Current State / Blockers
- AT 10.1–10.14 are done and merged (1 Jan 2027; `test-port-action` PASS, 39/39).
- Blockers: none.
