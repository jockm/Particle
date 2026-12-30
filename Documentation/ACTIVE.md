# Active Step: Speed Line - Deep Core BTB-16 Measurement & Next Big Win

Resuming the speed line ([road_to_ghz.md](road_to_ghz.md), [deep_core.md](deep_core.md)) in the `Particle-Speed` worktree.

## Current Baseline (IHP SG13G2, 2-cycle SRAM reads)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`, IF4): **297.24 MHz** at `-5.1%` cycles (~313 work-done index). Parked at the 5-stage core's wall.
- **Deep core** (`ParticleDeepCore`, no BTB): **330.69 MHz** at `+77.6%` cycles (~186 work-done index).
- **Deep core + BTB-16** (596a, commit `5ce8bf3`): cycles cut from `+77.6%` to **`+33.0%`**. **IHP clock not yet recorded.**

## This Step
1. Check whether `/tmp/deep-btb.txt` exists on the Windows machine; if not, run the IHP ORFS baseline + paths for `ASIC_CORE=deep ASIC_SRAM_CYCLES=2 ASIC_BTB_ENTRIES=16`.
2. Compare the measured clock (and work-done index) against 330.69 MHz (deep core without BTB) and ~313 (GHz core).
3. Update the ranked **Biggest wins** table in [road_to_ghz.md](road_to_ghz.md) and start the next biggest win.

## Ranked Next Wins (pending BTB-16 IHP measurement)
1. **Finish deep-core branch prediction & 8-stage balance** (row 1 / 44): return stack for `fib`/`interp`, evaluate balanced 2-stage `KoggeStoneHalf1`/`Half2` split with pure-FF EX2 resolution vs staggered add (`+12%` cycle penalty).
2. **Decoupled `sramDiv` + coherent flop L0 buffer** (row 2 / 43): breaks the 3.2 ns SRAM cap with divided `sram_clk_q`, 2-stage banked L0 lookup, pure-FF miss replay (`portAReplay`).
3. **Cycle-neutral fanout isolation & one-hot structures** (row 3 / 44): `KeepConstSyncReg` mirrors (incl. 3x BTB index mirrors), one-hot IQ + `iqThermQ`, flat one-hot RF read, pre-registered `exLoadHazQ`, non-reset datapath FFs.
4. **Data buffer / late-result reduction**: L0 data buffer in front of the data SRAM (loads are 24-37% of deep-core cycles).
5. **Later:** ASAP7 `mixed` Vt & banked 2-stage boot ROM (row 46); 5-port XY 2D Mesh/Torus NoC & hierarchical hardening (row 45).

## Guardrails & Notes
- Goal: **700 MHz or more at 130 nm** (`ihp-sg13g2`), measured as work done (clock / cycles).
- Question numbering: speed line uses plain numbers; next free is **611**.
- Keep `ParticleGhzCore` unchanged as comparison; differential ISA test against `psim` passes at every step.
- Verify `make asic-depth ASIC_CORE=deep` and `make bench-ghz` locally before long ORFS runs.
- `ghz_core_test.dart` passes alone; known to fail when run as part of `test-particle` on Mac (`boards.md` 4.4).
- Blockers: waiting on IHP BTB-16 clock measurement (and decision on next win if starting in parallel).
