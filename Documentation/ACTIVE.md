# Active Step: Speed Line — Clean-Sheet Roadmap (Phase 0 & Phase 1)

Rewritten roadmap agreed in decision **619** ([road_to_ghz.md](road_to_ghz.md), [fast_core.md](fast_core.md), [noc_design.md](noc_design.md)).

## Current Baselines (IHP SG13G2)
- **GHz core** (`ParticleGhzCore`, BTB-16, `r3-s2-btb16-ks`): **297.24 MHz** at `-5.1%` cycles (**313.2** work-done). Parked.
- **Deep core** (`9ec62b9`, `r3-s2-btb16`): **325.59 MHz** overall (325.7 MHz reg-to-reg), `+27.5%` cycles (**255.4** work-done); SRAM `3b` capped at **447 MHz**.
- **Deep core + `sramDiv=4`** (`76c7c83`, `r3-d4-btb16`, `1.43 ns` target): **`core_clk` 315.89 MHz** (`-1.74 ns`), **`sram_clk` `+4.44 ns` MET** (SRAM ceiling removed!), `1,341,570 um^2` (49%), `413 mW`, 0 DRC.
  - Why we stopped patching `particle_deep_core.dart`: three `3.12-3.17 ns` walls remain (`redirectValid -> imem_mc/rdRegQ`, `m1R1 -> m1R2/m1StData`, `mulRowsB0 -> mulProd` 64-bit add) in a 2,950-line monolith.

## New Roadmap (Decision 619 — Scale: 256 cores/node, 256 nodes/cluster+)
- **Phase 0 (done):** `make bench-ghz` with `deepd4` (`sramDiv=4`, 16-word L0): **`+113.1%` geomean cycles** (`crc32` `+23.7%`, `list_chase` `+132.1%`, `qsort` **`+321.7%` and wrong `R2`**, `particles` **`+425.0%`**). **Key insight:** 16-word L0 is too small and global `coreRun = ~sramWait` stalls everything; `ParticleFastCore` needs a larger banked L0 (64–128 words) and non-global miss handling.
- **Phase 1 (done):** Added `--budget NS` gate to `asic/asic_depth.py` and `ASIC_DEPTH_BUDGET` to `Makefile` (`<= 1.0 ns` / `<= 6-7` cells per stage on IHP in `< 30 s`).
- **Phase 2 (7/7 stage blocks PASS):** Clean-sheet modular `ParticleFastCore` under `hdl/particle/lib/fast/`:
  - [x] `rf_flat.dart`: **`0.271 ns` PASS** (~1,179 MHz rough, 3 cells)
  - [x] `d1_decode.dart`: **`0.700 ns` PASS** (~757 MHz rough, 5 cells)
  - [x] `shift_split.dart`: **`0.733 ns` PASS** (~738 MHz rough)
  - [x] `mesh_router.dart` (Phase 4 XY 5-port 64b NoC): **`0.855 ns` PASS** (~671 MHz rough)
  - [x] `l0_icache_2s.dart` (64 words, 4-banked): **`0.867 ns` PASS** (~665 MHz rough)
  - [x] `mul_split64.dart` (Booth + 4x16 KS): **`0.993 ns` PASS** (~609 MHz rough)
  - [x] `ks_split32.dart` (2x16 KS + XNOR): **`1.008 ns`** (6 cells, ~603 MHz rough)
  - [x] Unit tests: `fast_blocks_test.dart` (3/3), `fast_blocks2_test.dart` (3/3), `fast_d1_test.dart` (16/16 opcodes)
  - [x] `particle_fast_core.dart` (R5: D1 + RfFlat16 + KsSplit32Pipe + ShiftSplit32Pipe + `MulSplit64` + `simpleSelQ` + `useKsQ`/`isShiftQ`/`writesAnyQ`): **`fast_core_smoke_test.dart` passed**
  - [x] **Real ORFS `ihp-sg13g2` build (`r5`, `1.43 ns` target, 0 DRC): `531.51 MHz` (`1.88 ns`), TNS `-8.32 ns`**, `405,999 um^2` (57%), `204 mW` (vs `asic-depth` `1.266 ns` / `515 MHz` — **within 3.1%!**). Worst path: `isBbraQ -> xor2 -> br_ks_pipe/sumLoQ[15]` (`-0.45 ns`).
  - [x] `particle_fast_top.dart`: wraps `ParticleFastCore` (R7 + `isTwoWordQ`) + **`L0Icache2s` (64-word, 4-banked)** + **`ParticleSramDivClock` (`sramDiv=4`)** + `ParticleMulticycleSram` + IHP `ParticleSram1p` macros.
  - [x] End-to-end tests: `fast_core_smoke/isa/mem` + **`fast_top_test.dart` (4/4 passed — verified L0 hits on loop + `ST32`/`LD32`)**.
  - [x] **Real ORFS `ihp-sg13g2` build (`d4w64`, real SRAM macros + 64-word L0 + `sramDiv=4`, `1.43 ns` target, 0 DRC): `601.79 MHz` (`1.66 ns`!!), WNS `-0.23 ns`, TNS `-236.57 ns`**, `1,100,255 um^2` (63%), `395 mW` (**+84.8% vs `ParticleDeepCore` 325.59 MHz, 2.02x vs `ParticleGhzCore` 297.24 MHz, -12.7% area!**).
  - [x] R10 update: replaced legacy `ParticleDivider` (539 KB SV, 1.530 ns) with clean-sheet 16+16 split **`DivSplit32`** (232 KB SV, **`1.329 ns`** ~497 MHz rough!). `fast_core_div_test.dart` passed (`100/7=14, 100%7=2, -100/s7=-14, -100%s7=-2`).
- **Phase 4 (started — tile verified!):**
  - [x] `fast_tile.dart` (`ParticleFastTile`): wraps `ParticleFastTop` (core + 64w 4-banked L0 + `sramDiv=4` + IHP SRAM macros + `MulSplit64` + `DivSplit32`) + **`MeshRouterXY`** (5-port turn-pruned pipelined 2D XY mesh NoC, registered hops, zero inter-tile comb paths).
  - [x] `fast_tile_test.dart` passed (concurrent `6*7=42` + W->E transit flit `0xBEEF`).
  - [x] **Real ORFS `ihp-sg13g2` build (`ParticleFastTile_x2_y3`, core + 64w L0 + `rfBankOhQ` + `sramDiv=4` + SRAM macros + `MulSplit64` + `DivSplit32` + `MeshRouterXY`, `1.43 ns` target, 0 DRC): `510.06 MHz` (`1.96 ns`), WNS `-0.53 ns`, TNS `-240.47 ns`**, **`1,265,585 um^2` (59%)**, **`492 mW`** (`asic-depth` predicted 494 MHz — within 3.2%!).
  - [x] **Real ORFS `ihp-sg13g2` build (`d4w64r3`, `1.43 ns` target, 0 DRC): `584.98 MHz` (`1.71 ns`, +49.9 MHz vs R2!), WNS `-0.28 ns`, TNS `-236.92 ns`**, **`1,263,972 um^2` (59%)**, **`492 mW`** (**+79.7% vs `ParticleDeepCore` 325.59 MHz, 1.97x vs `ParticleGhzCore` 297.24 MHz!**).
  - [x] **ZERO** `div_split32`, `MeshRouterXY`, `sramDiv`, `MulSplit64`, `ShiftSplit32Pipe`, or `KsSplit32Pipe` paths! Worst path (`-0.28 ns`): `l0_icache/s0AddrQ[0] -> l0_icache/bTagEqQ0` (tag mux + compare in 1 cycle).
  - [x] **45 nm `asic-depth` (`nangate45`):** **`0.518 ns` (~1,441 MHz / 1.44 GHz rough!)**, balanced within 22 ps.
  - [x] **R4 `l0_icache_2s.dart`:** split `bTagQ` from tag compare (zero extra cycles; **5/5** L0/top/tile tests passed) — **`0.759 ns` (`722 MHz` rough!)**, down from `0.867 ns`.
  - [x] **Real ORFS `ihp-sg13g2` build (`d4w64r4`, `1.43 ns` target, 0 DRC): `562.96 MHz` (`1.78 ns`), WNS `-0.35 ns`, TNS `-168.17 ns` (-29% vs R3!)**, **`1,270,123 um^2` (59%)**, **`493 mW`**. Cleared the R3 `l0_icache/s0AddrQ[0] -> bTagEqQ0` path; new worst path is `opAQ[3] -> ks_split_h1 -> sumLoQ[15]` (`2.36 ns`).
  - [x] **Real ORFS `nangate45` (45 nm) build (`d4w64r4`, `0.65 ns` target, `480x480 um` die): `1,439.20 MHz` (`1.44 GHz`, `0.69 ns`!!), WNS `-0.04 ns`, TNS `-0.17 ns`**, **`112,837 um^2` (54%, `98,024` cells)**, **`139 mW`**, 3 minor DRC (`asic-depth` predicted `1,441 MHz` — within **0.12%!**). Worst setup path is external input `inLocalFlit[46] -> noc_router.s0G2_0` (256-core node ≈ `~28.9 mm^2`, `~5.4x5.4 mm` die!).
  - [x] **ISA Batch A complete (`fast_core_isa2_test.dart` + `fast_core_ctrl_test.dart` + 6 existing tests = 8/8 PASS):** added `PUSH4`/`PUSH8`, `LEA`, all 24 pre/post inc/dec memory modes, `BEXTR`/`BEXTR.I` (+sign-extend), `CLZ`, `JTBL`, `BRANCH`, `RJUMP.D16`, `BEQ.D16`/`BNE.D16`/`BRA*Disp16`, `FBRA*/BBRA* Imm4/Imm8`, `sltNegImm4`/`sltR14*`/`sslt*`, fixed `JMP` link & PC-relative `RJUMP`.
  - [x] **ISA Batch B complete (`fast_core_sys_test.dart` + all 9 `fast_*` tests = 9/9 PASS in 3 s):** added `EI`/`DI`/`WAIT`/`RETI`/`TRAP R`/`TRAP imm4` (pure-FF `ieQ`/`epcQ`/`waitingQ`/`mboxPendQ`), `CPUINFO`, atomic `TAS`, `XCHG`/`XCHG.ALL`/`XCHG.MOST` (shadow bank in `RfFlat16`), and `FIFO.R`/`FIFO.W`/`FIFO.TRYR`/`FIFO.TRYW`/`FIFO.STAT`/`MBOX`/`MBOX.R` pure-FF handshake ports. **Full Particle ISA now implemented!**
  - [x] **Real ORFS `nangate45` FULL-ISA (`d4w64full`, 0 DRC):** `1,337.68 MHz` (`0.75 ns`), WNS `-0.10 ns`, TNS `-3.28 ns`, `122,769 um^2` (58%), `151 mW`, **0 DRC**.
  - [x] **Real ORFS `nangate45` FULL-ISA r2 (`d4w64full2`, `memPtrUpd` on idle `ks`, 0 DRC!): `1,433.35 MHz` (`1.43 GHz`, `0.70 ns`!!, +95.7 MHz!), WNS `-0.05 ns`, TNS `-0.38 ns` (-88%!)**, **`121,557 um^2` (58%, `105,870` cells)**, **`152 mW`**, **0 DRC**. Worst path is external input `inWFlit[46] -> noc_router.s0VQ0` (zero internal reg-to-reg bottleneck worse than 50 ps!). 256-core node ≈ `~31.1 mm^2` (`~5.6x5.6 mm` die).
  - [x] **Differential ISA equivalence (`fast_isa_diff_test.dart` vs `psim`): `12/12` = 100% PASS!** (`00_smoke`, `01_alu`, `02_shift_bit`, `03_muldiv`, `04_mem_modes`, `05_branches`, `06_imm`, `08_regs`, `14_long_branches`, `16_bextr_jtbl`, `17_halt`, `19_cpuinfo`). Caught & fixed real `rr`/`rl` encoding, `LDI`/`LDIS`/`TAS` dst/swap, `negImm4/8` two's complement, `divImm4` sign-extend, `BEXTR` len=0 & logical shift `>>>`, `ST (ptr++), ptr` fresh `ks.sum`, `LD (ptr++)` dst-wins, `condVal`/`brOff` for reg-cond branches, and `FBRA`/`BBRA`/`JTBL` base PC offset.
  - [x] **Real ORFS `ihp-sg13g2` FULL-ISA `psim`-verified (`d4w64psim`, 0 DRC):** `491.30 MHz` (`2.04 ns`), WNS `-0.61 ns`, TNS `-398.93 ns`, `1,388,282 um^2` (64%), `528 mW`, **0 DRC**.
  - [x] **Real ORFS `ihp-sg13g2` FULL-ISA `psim`-verified r2 (`d4w64psim2`, `brBaseAQ` pure FF, 0 DRC!): `544.48 MHz` (`1.84 ns`, +53.2 MHz, +67.2% vs `ParticleDeepCore`!), WNS `-0.41 ns`, TNS `-442.72 ns`**, **`1,387,520 um^2` (64%, `158,772` cells)**, **`528 mW`**, **0 DRC**. Worst path is `rlQ[0] -> epcQ[23]` (fanout/enable, zero arithmetic/NoC/L0/SRAM/mul/div/KS!).
  - [x] **Overlapped pipeline Phase 1 (`particle_fast_pipe.dart`): `12/12` PASS vs `psim`!** Baseline CPI: `4.89–7.45` non-div.
  - [x] **Phase 2A (dropped `d2ValidQ` bubble; `rfA/rfB` directly into EX Phase 1): `12/12` PASS in 6 s!** Cut **−1.00 full CPI across EVERY program** (`08_regs`: `4.89 → 3.89`, `06_imm`: `5.03 → 4.03`, `02_shift_bit`: `5.54 → 4.54`, `01_alu`: `5.80 → 4.80`, `00_smoke`: `6.22 → 5.22`, `05_branches`: `6.44 → 5.44`, `19_cpuinfo`: `6.53 → 5.53`).
  - [x] **Phase 2B (true overlapped `D1 -> RF1 -> EX` + `r1` RF refresh + WAW guard): `12/12` PASS in 8 s!** Peak **1.0 CPI** on independent 1-cycle ops; **`−25% to −34%` cycles vs Phase 1**.
  - [x] **Phase 2D (ALL 4 units — `Mul`, `Div`, `KS`, `Shift` — non-blocking out-of-order completion via `busyQ`!): `12/12` PASS!** **`−20% to −34%` total cycles vs Phase 1** (`08_regs`: `3.25`, `06_imm`: `3.33`, `02_shift_bit`: `3.76`, `01_alu`: `4.09`, `00_smoke`: `4.83`, `19_cpuinfo`: `4.85`, `05_branches`: `4.91`, `16_bextr_jtbl`: `5.28`, `14_long_branches`: `5.54`, `03_muldiv`: `24.37`).
  - [ ] Next: **add `BTB-16 + RAS` in `F0`** (proven `−19.7%` cycles on `bench-ghz`), **non-blocking `dmem` loads**, explore **2-wide in-order dual-issue**, and run ORFS `nangate45` / `ihp-sg13g2` / `asap7` (7 nm).
- **Phase 3:** First `ParticleFastCore` ORFS run at `1.43 ns` on IHP SG13G2.
- **Phase 4:** MR4-style pipelined 2D mesh NoC router stage (replaces 1D ring for many-core nodes & Parcore groups).
- **Phase 5:** Push **700+ MHz** at 130 nm, then sweep 45 nm (`nangate45`) & 7 nm (`asap7`) + 256-core node projection.

## Guardrails & Notes
- Goal: **700 MHz+ at 130 nm** (`ihp-sg13g2`), measured as work done (`clock / cycles`), scalable to 256 cores/node and 256 nodes/cluster+.
- Update docs at every phase (`road_to_ghz.md`, `fast_core.md`, `noc_design.md`, `decisions.md`, `ACTIVE.md`).
- Question numbering: speed line uses plain numbers; next free is **620**.
- Windows SSH (`jock@jock-zen.local`, `D:\Projects\Particle`): tasks <= 30 min allowed; longer tasks, ISE VM, and boards are command-only.
