# Active Step: Speed Line - Big Swing 1 Complete (Measure on IHP)

Resuming the speed line ([road_to_ghz.md](road_to_ghz.md), [deep_core.md](deep_core.md)) in the `Particle-Speed` worktree.

## Current Baseline (IHP SG13G2, 2-cycle SRAM reads)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`, IF4): **297.24 MHz** at `-5.1%` cycles (**313.2** work-done index). Parked.
- **Deep core** (`9ec62b9`, BTB-16 + return stack + `buildSlotRegMask` + `ParticleKeepReg` mirrors):
  - Overall fmax: **325.59 MHz**; reg-to-reg **325.7 MHz**; cycles **`+27.5%`** (`fib` **-23.9%**); work-done **`255.4`**; 0 DRC.
  - SRAM 2-cycle bank path (`3b`): **447 MHz hard ceiling** (`dmem_bank1/A_DOUT[54]` 3.155 ns -> `tasRaw[22]`, `-0.470 ns`).

## Big Swing 1 (Row 43): Decoupled `sramDiv` + Coherent Flop L0 Buffer — BUILT & VERIFIED
- [x] **Phase 1:** `ParticleSramDivClock` (`div = 2, 3, 4`) + `ParticleMulticycleSram` (pure-FF request/capture isolation + coherent 16-word direct-mapped flop L0 instruction buffer). `multicycle_sram_test.dart`: **4/4 passed**.
- [x] **Phase 2:** Wired into `ParticleGhzTop`, `ParticleGhzCore`, `ParticleDeepCore` (`coreRun = ~sramWait`, `mboxStrobeIn` always active, `retireValid` gated), `constraint.sdc` (`create_generated_clock` + `set_multicycle_path`, no `set_dont_touch`), `config.mk` (`SYNTH_KEEP_MODULES`), `generate_asic_core.dart` (`--sram-div`), `Makefile` (`ASIC_SRAM_DIV`).
  - `deep_sram_div_test.dart` (`sramDiv=4, BTB-16+RAS` vs `psim`): **7/7 passed** (`00_smoke`, `01_alu`, `04_mem_modes`, `05_branches`, `07_traps`, `09_fifo`, `20_pipeline`).
- [ ] **Next:** Run `make asic-preflight` & `make asic-depth` (`ASIC_SRAM_DIV=4 ASIC_READ_CYCLES=3 ASIC_BTB_ENTRIES=16`) on Windows over SSH, then measure full IHP ORFS (`r3-d4-btb16`, `ASIC_CLOCK_PERIOD=1.43` -> 700 MHz target!).

## Big Swing 2 (Row 44, next)
- Balanced 2-stage Kogge-Stone split (`Half1`/`Half2`) + pure-FF EX2 resolution (removes staggered add's `+12%` cycle penalty).

## Guardrails & Notes
- Goal: **700 MHz or more at 130 nm** (`ihp-sg13g2`), measured as work done (clock / cycles).
- Question numbering: speed line uses plain numbers; next free is **618**.
- Windows SSH (`jock@jock-zen.local`, `D:\Projects\Particle`): tasks <= 30 min allowed; longer tasks, ISE VM, and boards are command-only.
