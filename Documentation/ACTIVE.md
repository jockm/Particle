# Active Step: Road to FPU — Phase 4 (`lib/std/math` & `f32` Formatting)

Phases 0, 1, 2, and 3 of [road_to_fpu.md](road_to_fpu.md) are done and verified.

## Goal
Add `lib/std/math` (shared `f32` math API for `particle` and `llvm`) and
`f32` decimal formatting/parsing.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII, CamelCase for new identifiers.
- Parcore's generated SystemVerilog stays byte-identical (all FPU flags default `false`).
- Questions: FPU continues at FPU-6, Road to Action Tools at AT-768, ParticleMan at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] Phase 0: `road_to_fpu.md`, `decisions.md` (FPU-1..FPU-5), `particle_spec.md` (4.10-4.11)
- [x] Phase 1: `lib/common.inc`, `psim` (`--fpu32`, `--fpu32-fma`), `pasm`/`pasm_lint`, `lib/float32.asm`, 148/148 IEEE 754 checks
- [x] Phase 2: Action `f32` on Particle (`--float=soft|hard`, `test_f32.act` 21/21 both modes, `bench-action` pass)
- [x] Phase 3: `CpuConfig` flags (default `false`), `hdl/particle/lib/fpu32.dart`, `cpu_core.dart` integration, `fpu32_hw_test.dart` pass (29/29), `test-particle-isa` pass (174/174), Parcore SV byte-identical
- [ ] Phase 4: `lib/std/math` & `f32` formatting/parsing
- [ ] Phase 3 follow-up (when desired): measure Pano G2 LUT/DSP/timing before enabling `enableFpu32` or `enableFpu32Fma` on board builds

## Current State / Blockers
- Previous active step AT 5.6 (`json` and `sha256`): code and guide done; Mac tests and end-of-phase-5 docs check (PM-761) still pending.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- Blockers: none.
