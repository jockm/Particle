# Active Step: Speed Line - Deep Core Return Stack & Fanout Isolation

Resuming the speed line ([road_to_ghz.md](road_to_ghz.md), [deep_core.md](deep_core.md)) in the `Particle-Speed` worktree.

## Current Baseline (IHP SG13G2, 2-cycle SRAM reads)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`, IF4): **297.24 MHz** at `-5.1%` cycles (**313.2** work-done index). Parked at the 5-stage core's wall.
- **Deep core** (`ParticleDeepCore`, no BTB): **330.69 MHz** at `+77.6%` cycles (**186.2** work-done index).
- **Deep core + BTB-16** (`5ce8bf3`): **324.8 MHz** reg-to-reg (304.53 overall) at `+33.0%` cycles (**244.2** work-done index).
- **Deep core + BTB-16 + pre-adder bounds & `pq` fix** (`96eab50`, 2026-12-30):
  - Overall fmax (incl. `ioRe`): **318.60 MHz** (3.14 ns, WNS `-1.14 ns`, TNS `-1956.13 ns`, `+4.6%`)
  - Reg-to-reg fmax (1-cycle): **334.3 MHz** (slack `-0.991 ns` at 2.0 ns -> 2.991 ns, `+2.9%`, new best)
  - Cycles (`make bench-ghz`): **`+30.2%`** -> work-done index **`256.8`** (`+5.2%` vs `5ce8bf3`, `+38%` vs no BTB)
  - `make asic-depth`: **2.402 ns** worst logic path (down from `2.478 ns`); all 30 worst in D1 (`sk0Hw0[10] -> d2Wm/d2Lm/d2Sm`)
  - SRAM 2-cycle path (`3b`): `imem_bank0/A_DOUT[52]` -> `tasRawI[20]`, slack `-0.255 ns` at 4.0 ns (**469.9 MHz** ceiling)
  - Area/power/DRC: `1,210,950 um^2` (45% util), `242 mW`, 0 DRC violations

## Measured Critical Paths (`96eab50`)
- Cleared from top 30: `m1Ni[0..1]`, `m1Io`, `m1ShFill`, and all 14 `redirectValid -> pq1/pq2` endpoints.
- New worst 1-cycle reg-to-reg paths:
  1. `m1Fifo[0]` -> `hold`/`exFire` -> `m1MulA[5]` (`-0.991 ns`) and `btb*6` (`-0.91` to `-0.93 ns`).
  2. `exFa[2..1]` -> `redirectTarget[17..30]` (`-0.94` to `-0.97 ns`), `m1StData` (`-0.93` to `-0.95`), `m1R2` (`-0.91` to `-0.95`), `m1Addr[19]` (`-0.93`).

## Ranked Next Wins
1. **Return stack in `ParticleDeepCore`** (row 1): cuts remaining taken-transfer bubbles (`fib` 37%, `interp` 32%), pushing work-done index close to/past GHz core's `313.2`.
2. **Fanout isolation + D1 `buildSlotRegMask`** (row 3 / 44): isolate `m1Fifo[0]`/`hold`/`exFire` and `exFa` fanout (hits `-0.99` and `-0.97 ns` post-route paths) + precompute `rrOH`/`rlOH`/`r14OH` in D1 (hits `2.402 ns` `asic-depth`).
3. **Decoupled `sramDiv` + coherent flop L0 buffer** (row 2 / 43): breaks the **469.9 MHz** 2-cycle SRAM cap needed to reach 700 MHz.
4. **Balanced 8-stage `KoggeStoneHalf1`/`Half2` split** (row 44): removes the staggered add's `+12%` cycle penalty.

## Guardrails & Notes
- Goal: **700 MHz or more at 130 nm** (`ihp-sg13g2`), measured as work done (clock / cycles).
- Question numbering: speed line uses plain numbers; next free is **615**.
- Local Mac tests (`make bench-ghz`, `ghz_isa_diff_test.dart`) are allowed; Windows, ISE VM, and boards are command-only.
- Blockers: waiting for decision **614** (return stack vs fanout isolation / `buildSlotRegMask` vs both).
