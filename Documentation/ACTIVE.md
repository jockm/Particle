# Active Step: Road to FPU — Complete (Phases 0–4 Done)

Phases 0 through 4 of [road_to_fpu.md](Archived/road_to_fpu.md) are complete and verified.

## Summary
- [x] Phase 0: `Archived/road_to_fpu.md`, `decisions.md` (FPU-1..FPU-5), `particle_spec.md` (4.10-4.11)
- [x] Phase 1: `lib/common.inc`, `psim` (`--fpu32`, `--fpu32-fma`), `pasm`/`pasm_lint`, `lib/float32.asm`, 148/148 IEEE 754 checks
- [x] Phase 2: Action `f32` on Particle (`--float=soft|hard`, `test_f32.act` 21/21 both modes, `bench-action` pass)
- [x] Phase 3: `CpuConfig` flags (default `false`), `hdl/particle/lib/fpu32.dart`, `cpu_core.dart` integration, `fpu32_hw_test.dart` (29/29), `test-particle-isa` (174/174), Parcore SV byte-identical
- [x] Phase 4: `lib/std/math` (`math.act`, `math_test.act`), `strings.toF32`, `fmt.fixed`/`fmt.put(f32)`, `test_math.act` (34/34 both modes)

## Follow-ups (when desired)
- Measure Pano G2 LUT/DSP/timing before enabling `enableFpu32` or `enableFpu32Fma` on board builds.
- Phase 5 (reserved): `fam=001` FP64, `fam=010` Vector/SIMD, `fam=011` Matrix, `INT64`, `f16`/`bf16`.

## Current State / Blockers
- Previous active step AT 5.6 (`json` and `sha256`): code and guide done; Mac tests and end-of-phase-5 docs check (PM-761) still pending.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- Questions: FPU continues at FPU-6, Road to Action Tools at AT-768, ParticleMan at PM-767 (PM-713 open; decisions.md).
- Blockers: none.
