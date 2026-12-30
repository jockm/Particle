# Active Step: Road to FPU — Phase 3 (Hardware FPU32)

Phase 2 of [road_to_fpu.md](road_to_fpu.md) is done and verified. Ready for
Phase 3 (`hdl/particle/lib/fpu32.dart`, `CpuConfig` flags default `false`).

## Goal
Add optional `XTRA` (`0xF0`) + full IEEE 754 FPU32 hardware support in
`hdl/particle`, keeping Parcore's generated SystemVerilog byte-identical when
`enableXtra` / `enableFpu32` are `false`.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- New `CpuConfig` flags (`enableXtra`, `enableFpu32`, `enableFpu32Fma`) default `false`.
- Parcore's generated SystemVerilog must stay byte-identical.
- Pure ASCII, CamelCase for new identifiers.
- Questions: FPU continues at FPU-6, Road to Action Tools at AT-768, ParticleMan at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] Phase 0: `road_to_fpu.md`, `decisions.md` (FPU-1..FPU-5), `particle_spec.md` (4.10-4.11)
- [x] Phase 1: `lib/common.inc`, `psim` (`--fpu32`, `--fpu32-fma`), `pasm`/`pasm_lint`, `lib/float32.asm`, 148/148 IEEE 754 edge-case checks
- [x] Phase 2: Action `f32` on Particle (`--float=soft|hard`, `apps/act/fpu/test_f32.act` 21/21 both modes, `bench-action` pass)
- [ ] Phase 3: `CpuConfig` flags + `hdl/particle/lib/fpu32.dart` (ROHD) + differential test vs `psim --fpu32`
- [ ] Phase 4: `lib/std/math` & `f32` formatting/parsing

## Current State / Blockers
- Previous active step AT 5.6 (`json` and `sha256`): code and guide done; Mac tests and end-of-phase-5 docs check (PM-761) still pending.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- Blockers: none.
