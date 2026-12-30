# Active Step: Speed Line - Cut Deep Core EX Address/Decode Path & Advance to Next Big Win

Resuming the speed line ([road_to_ghz.md](road_to_ghz.md), [deep_core.md](deep_core.md)) in the `Particle-Speed` worktree.

## Current Baseline (IHP SG13G2, 2-cycle SRAM reads)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`, IF4): **297.24 MHz** at `-5.1%` cycles (~313.2 work-done index). Parked at the 5-stage core's wall.
- **Deep core** (`ParticleDeepCore`, no BTB): **330.69 MHz** at `+77.6%` cycles (~186.2 work-done index).
- **Deep core + BTB-16** (596a, `r3-s2-btb16`, 2026-12-30):
  - Overall fmax (incl. `ioRe`): **304.53 MHz** (3.28 ns, WNS `-1.28 ns`, TNS `-2195.76 ns`)
  - Reg-to-reg fmax (1-cycle): **324.8 MHz** (slack `-1.079 ns` at 2.0 ns -> 3.079 ns, only `-1.8%` vs no BTB)
  - Cycles: **`+33.0%`** -> work-done index **`244.2`** (**+31.2%** vs no BTB; still 22% behind GHz core's `313.2`)
  - SRAM 2-cycle path (`3b`): `imem_bank0/A_DOUT[2]` -> `mux4_1` -> `w2ImemWord[2]`, slack `-0.204 ns` at 4.0 ns (**475.7 MHz** ceiling)
  - Area/power/DRC: `1,213,127 um^2` (45% util), `243 mW`, 0 DRC violations

## Measured Critical Paths (`r3-s2-btb16`)
1. `exFa[0..2]` -> `ks_add32c_8/9` -> `m1Ni[0..1]` (`-1.08 ns`), `m1Io` (`-1.03`), `m1StData`/`m1ShFill`/`m1R2` (`-1.02`), `redirectTarget` (`-0.99`).
2. `redirectValid` -> `pq1[0..7]` / `pq2[0..7]` (`-0.99` to `-1.02 ns`).
3. `m1Fifo[0]` -> `d2LateSel[6]` (`-0.99 ns`).

## Ranked Next Wins
1. **Cut deep-core EX address/decode path + `redirectValid` fanout** (immediate): split or move `m1Ni`/`m1Io` decode off `exFa -> ks_add32c_8/9`, isolate `redirectValid` into `pq1`/`pq2`. Unlocks ~380-450 MHz on the 1-cycle core logic (still under the 476 MHz 2-cycle SRAM ceiling).
2. **Return stack in `ParticleDeepCore`** (row 1): cuts remaining taken-transfer bubbles (`fib` 37%, `interp` 32%).
3. **Decoupled `sramDiv` + coherent flop L0 buffer** (row 2 / 43): breaks the 475.7 MHz 2-cycle SRAM cap needed to reach 700 MHz.
4. **Balanced 8-stage `KoggeStoneHalf1`/`Half2` split + cycle-neutral fanout isolation** (row 3 / 44): removes the staggered add's `+12%` cycle penalty and adds `KeepConstSyncReg` mirrors, one-hot IQ + `iqThermQ`, flat one-hot RF read, `exLoadHazQ`.

## Guardrails & Notes
- Goal: **700 MHz or more at 130 nm** (`ihp-sg13g2`), measured as work done (clock / cycles).
- Question numbering: speed line uses plain numbers; next free is **612**.
- Keep `ParticleGhzCore` unchanged as comparison; differential ISA test against `psim` passes at every step.
- Blockers: waiting for decision **612** on which win to build next.
