# Active Step: Speed Line - Big Swing 1 (sramDiv + Coherent Flop L0 Buffer)

Resuming the speed line ([road_to_ghz.md](road_to_ghz.md), [deep_core.md](deep_core.md)) in the `Particle-Speed` worktree.

## Current Baseline (IHP SG13G2, 2-cycle SRAM reads)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`, IF4): **297.24 MHz** at `-5.1%` cycles (**313.2** work-done index). Parked.
- **Deep core** (`9ec62b9`, BTB-16 + return stack + `buildSlotRegMask` + `ParticleKeepReg` mirrors):
  - Overall fmax: **325.59 MHz** (`+2.2%`, new best); reg-to-reg **325.7 MHz**; cycles **`+27.5%`** (`fib` **-23.9%**); work-done **`255.4`**; 0 DRC.
  - SRAM 2-cycle bank path (`3b`): **447 MHz hard ceiling** (`dmem_bank1/A_DOUT[54]` 3.155 ns -> `tasRaw[22]`, `-0.470 ns`).
- **615 (A)** (`rasBase` parallel read + `exFaBr` mirror): verified locally (`make asic-preflight` pass, `ghz_isa_diff_test.dart` 29/29 pass); skipped standalone Windows run to jump straight to big swings.

## Big Swing 1 (Row 43): Decoupled `sramDiv` + Coherent Flop L0 Buffer
- [x] **Phase 1 (done, 4/4 tests passed):**
  - `hdl/particle/lib/ghz/multicycle_sram.dart`: `ParticleSramDivClock` (`div = 2, 3, 4`) and `ParticleMulticycleSram` (pure-FF request/capture isolation + coherent 16-word direct-mapped flop L0 instruction buffer, invalidated on writes).
  - `hdl/particle/test/multicycle_sram_test.dart`: `sramDiv=2, 3, 4` read/write/byte-mask + L0 1-cycle hit & write invalidation (**4/4 passed**).
  - Wired `CpuConfig.sramDiv` / `withSramDiv`, `asic/particle_core/constraint.sdc` (`create_generated_clock` + `set_multicycle_path`, no `set_dont_touch`), and `hdl/parcore/bin/generate_asic_core.dart --sram-div`.
- [ ] **Phase 2 (next):** Wire `ParticleSramDivClock` + `ParticleMulticycleSram` into `ParticleGhzTop` and add `imemWait`/`dmemWait` stall handshake in `ParticleDeepCore` (off when `sramDiv == 1`), verify with `ghz_isa_diff_test.dart` + `make bench-ghz`, then run ORFS on Windows with `ASIC_SRAM_DIV=4` at `1.43 ns` (700 MHz target).

## Big Swing 2 (Row 44, after Big Swing 1)
- Balanced 2-stage Kogge-Stone split (`Half1`/`Half2`) + pure-FF EX2 resolution (removes staggered add's `+12%` cycle penalty).

## Guardrails & Notes
- Goal: **700 MHz or more at 130 nm** (`ihp-sg13g2`), measured as work done (clock / cycles).
- Question numbering: speed line uses plain numbers; next free is **617**.
- Local Mac tests are allowed; Windows, ISE VM, and boards are command-only.
