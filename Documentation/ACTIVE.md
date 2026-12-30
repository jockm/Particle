# Active Step: Road to FPU — Phase 1 (Tooling & Soft-Float)

Phase 1 of [road_to_fpu.md](road_to_fpu.md) (decisions FPU-1 through FPU-5 in
[decisions.md](decisions.md); spec in [particle_spec.md](particle_spec.md)
4.10-4.11).

## Goal
Add the `CPUINFO` capability defines, `XTRA` (`0xF0`) FPU32 + `F0`-`F15` +
`FPCSR` support in `psim` and `pasm` (off by default / guarded), and the full
IEEE 754 `lib/float32.asm` soft-float library.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `psim` and `pasm` stay byte-compatible for existing code; new FPU32 behavior is behind flags (`--fpu32`, `--fpu32-fma`, `--no-fpu32`).
- Pure ASCII, CamelCase for new identifiers.
- Never run anything on the user's machines: give commands.
- No hardware changes in `hdl/particle` or `hdl/parcore` until Phase 3 (and default `false`).
- Questions: FPU continues at FPU-6, Road to Action Tools at AT-768, ParticleMan at PM-767 (PM-713 open; decisions.md).

## Tasks
- [x] Phase 0: `road_to_fpu.md`, `decisions.md` (FPU-1..FPU-5), `particle_spec.md` (4.10-4.11)
- [x] `lib/common.inc`: `CPUINFO_HAS_XTRA` and `CPUINFO_HAS_FPU32*` (bits 11-18)
- [x] `psim`: `F0`-`F15`, `FPCSR`, `XTRA` FPU32 ops + `FMADD.S`/`FMSUB.S`, debugger float view
- [x] `pasm` & `pasm_lint`: `F0`-`F15`, FPU32 mnemonics, `FLW`/`FSW`, `.float`, `--no-fpu32`
- [x] `lib/float32.asm`: full IEEE 754 binary32 soft-float library + tests (`apps/asm/fpu/`)
- [x] Differential & FPU32 tests on the Mac (`make test-sim`, `make test-sim-cluster`, `make test-particle-isa`, `pasm_lint`, 28/28 `fpu32_hw_test.asm`, 15/15 `float32_soft_test.asm`, 148/148 IEEE 754 edge-case matrix)

## Current State / Blockers
- Previous active step AT 5.6 (`json` and `sha256`): code and guide done; Mac tests and end-of-phase-5 docs check (PM-761) still pending.
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). It matters when `pasm_lint` is ported (phase 7).
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
