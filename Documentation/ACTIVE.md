# Active Step: Speed Line - Clear RAS, RedirectTarget, and PQ Critical Paths

Resuming the speed line ([road_to_ghz.md](road_to_ghz.md), [deep_core.md](deep_core.md)) in the `Particle-Speed` worktree.

## Current Baseline (IHP SG13G2, 2-cycle SRAM reads)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`, IF4): **297.24 MHz** at `-5.1%` cycles (**313.2** work-done index). Parked at the 5-stage core's wall.
- **Deep core** (`ParticleDeepCore`, no BTB): **330.69 MHz** at `+77.6%` cycles (**186.2** work-done index).
- **Deep core + BTB-16** (`5ce8bf3`): `304.53 MHz` overall / `324.8 MHz` reg-to-reg, `+33.0%` cycles (**244.2** work-done).
- **Deep core + BTB-16 + pre-adder bounds & `pq` fix** (`96eab50`): `318.60 MHz` overall / `334.3 MHz` reg-to-reg, `+30.2%` cycles (**244.7** overall / **256.8** reg-to-reg work-done).
- **Deep core + return stack + `buildSlotRegMask` + `ParticleKeepReg` mirrors** (`9ec62b9`, 2026-12-30):
  - Overall fmax: **325.59 MHz** (3.07 ns, WNS `-1.07 ns`, TNS `-2297.31 ns`, **`+2.2%`** — new best overall)
  - Reg-to-reg fmax (1-cycle): **325.7 MHz** (slack `-1.071 ns` at 2.0 ns -> 3.071 ns)
  - Cycles (`make bench-ghz`): **`+27.5%`** (`fib` **-23.9%**, taken bubbles `37% -> 17%`) -> overall work-done **`255.4`**
  - `make asic-depth`: **2.451 ns** worst logic path (`ringHead[0] -> pq3/pqCount/pq0`)
  - SRAM 2-cycle path (`3b`): `dmem_bank1/A_DOUT[54]` -> `tasRaw[22]`, slack `-0.470 ns` at 4.0 ns (**447 MHz** ceiling)
  - Area/power/DRC: `1,259,744 um^2` (46% util), `260 mW`, 0 DRC violations

## Measured Critical Paths (`9ec62b9`)
- Cleared: all `m1Fifo[0] -> hold/exFire/ioRe`, all D1 `sk0Hw0[10] -> d2Wm/d2Lm/d2Sm`, all `exFa -> m1StData/m1R2/m1Addr`.
- Remaining top 30:
  1. **25/30:** `redirectValid -> rasBase -> ras[2..7]` (`-1.04` to `-1.07 ns`).
  2. **5/30:** `exFa[2] -> isZero/isEq -> exRedirectTo -> redirectTarget[4..22]` (`-1.04` to `-1.07 ns`).

## Ranked Next Wins
1. **Pull `redirectValid` out of `rasBase` + mirror `exFa` for branch zero/eq + decouple `ringHead -> pq`** (immediate, cycle-neutral): clears all 30/30 remaining top paths and the `2.451 ns` `asic-depth` wall.
2. **Decoupled `sramDiv` + coherent flop L0 buffer** (row 2 / 43): breaks the **447 MHz** 2-cycle SRAM ceiling needed to reach 700 MHz.
3. **Balanced 8-stage `KoggeStoneHalf1`/`Half2` split** (row 44): removes the staggered add's `+12%` cycle penalty.

## Guardrails & Notes
- Goal: **700 MHz or more at 130 nm** (`ihp-sg13g2`), measured as work done (clock / cycles).
- Question numbering: speed line uses plain numbers; next free is **616**.
- Blockers: waiting for decision **615**.
