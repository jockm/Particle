# Fast Core: Clean-Sheet High-Clock Particle Architecture

Status: **design agreed (decision 619)** — Phase 2 of the rewritten [road_to_ghz.md](road_to_ghz.md) roadmap.

## Purpose & Scale

`ParticleFastCore` is a clean-sheet implementation of the **Particle ISA** built to meet:

- **130 nm (`ihp-sg13g2`, `sky130hd`):** **700 MHz+** (`1.43 ns` period), replacing `ParticleDeepCore`'s ~315–326 MHz wall.
- **45 nm (`nangate45`):** **≥ 1.5–2 GHz** target.
- **7 nm (`asap7`):** **≥ 2.5–3 GHz** target.
- **Scale without limit on core count:** each tile is small, identical, and connected through a **dedicated pipelined NoC router stage** ([noc_design.md](noc_design.md)), so it scales to **256 cores per die (a node)**, **256 nodes per package (a cluster)**, and beyond — or multiple **Parcore** RISC-V-emulating groups on a die.

`ParticleGhzCore` and `ParticleDeepCore` stay untouched as reference baselines. `ghz_isa_diff_test.dart` against `psim` is the exact ISA oracle.

## The Iron Rule

On IHP SG13G2 (130 nm), a pipeline stage carries **~0.45 ns** fixed overhead (clock-to-Q, skew/uncertainty, setup) and **~0.15 ns** per standard cell:

- **700 MHz (`1.43 ns`) = `≤ 0.95–1.0 ns` of logic = `≤ 6–7` standard cells between pure flip-flops.**

Every stage lives in its own small Dart file under `hdl/particle/lib/fast/` (~150–300 lines/file) and must pass `asic/asic_depth.py --budget 1.0` individually in **< 30 s** before any 30-minute ORFS run is started.

## Planned Stage Breakdown

| Stage | Responsibility | Key design rules (why it stays ≤ 6–7 cells) |
|---|---|---|
| **F0** | `pcQ` + BTB-16 / RAS index | Redirects are **registered** (`redirectValidQ`, `redirectTargetQ`); zero combinational fanout from EX/MEM into fetch or SRAM. |
| **F1** | 2-stage banked flop L0 buffer + miss replay | Tag compare & data read in their own registered stage (never chained behind `imemCe`). Backed by `ParticleSramDivClock` (`sramDiv=4`, `+4.44 ns` SRAM slack) + `ParticleMulticycleSram`. |
| **D1** | Pre-decode / tiny-op decode | Raw instruction word → compact fixed-width op & register-index FFs. Pre-decode on L0 refill where profitable. |
| **D2** | Register file read + operand select | Flat one-hot read mux (`readRfFlat()`), no bounds checks, no redirect or FIFO stall logic mixed into D2. |
| **EX1** | ALU half 1 / shift-low / mul row gen | Balanced **2-stage 16+16 Kogge-Stone** (`Half1`), barrel shift 1/2/4, Booth partial products + CSA. |
| **EX2** | ALU half 2 / shift-high / mul final add | Kogge-Stone `Half2` with XNOR `~sum`, rotate 8/16 + mask, **2×32-bit split mul adder** (0 cost to non-mul code). Pure-FF branch/redirect resolution. |
| **M1** | Data memory / I/O / bounds | Pre-registered address & controls; decoupled from `sramDiv` via pure-FF request registers. |
| **M2** | Load align / FIFO / MBOX / trap | Clean muxing of registered memory/IO/FIFO results; no combinational loop back to EX/F0. |
| **WB** | Register writeback + retire | Pure writeback + `retireValid` gated on `coreRun`. |
| **NoC** | Pipelined 2D mesh router stage | Registered hop per tile (credit-based, XY turn-pruned, hierarchical tile → node → cluster addressing). Tile-to-tile wires never touch `core_clk` logic. |

## Verification Gate

1. **Per-stage depth:** `python3 asic/asic_depth.py ... --budget 1.0` returns `0` for every stage module.
2. **ISA correctness:** `ghz_isa_diff_test.dart` passes **100% vs `psim`**.
3. **Benchmarks:** `make bench-ghz` checks all 12 programs and tracks `cycles`, `CPI`, and `work-done` (`MHz / cycles`).
4. **Silicon:** IHP SG13G2 ORFS run at `1.43 ns` target with 0 DRC violations, then `sky130hd`, `nangate45`, and `asap7`.

## Measured Building Blocks (IHP SG13G2 `asic-depth`, 18 s per batch)

| Module | Old monolith (`particle_deep_core.dart`) | Round 1 | Round 2 (current) | Est. clock (rough) |
|---|---:|---:|---:|---:|
| `l0_icache_2s` (64 words, 4-banked) | `1.680 ns` (16 words) | `1.201 ns` | **`0.867 ns` (PASS)** | **665 MHz** |
| `ks_split32_pipe` (2×16 KS) | `~2.45 ns` (32b + fwd) | `1.249 ns` | **`1.008 ns`** (6 cells) | **603 MHz** |
| `mul_split64` (Booth + 4×16 KS) | `3.120 ns` (64b `mulSum`) | `1.131 ns` | **`0.993 ns` (PASS)** | **609 MHz** |
| `rf_flat16` (16×32 flat one-hot RF) | — | **`0.271 ns` (PASS)** | — | **1,179 MHz** |
| `shift_split32_pipe` (2-stage barrel) | — | **`0.733 ns` (PASS)** | — | **738 MHz** |
| `mesh_router_xy` (5-port XY 64b NoC) | — | `1.364 ns` | **`0.855 ns` (PASS)** | **671 MHz** |
| `d1_decode` (registered D1 decode) | — | **`0.700 ns` (PASS)** | — | **757 MHz** |
| `particle_fast_core` (vertical slice + `MulSplit64`) | `2.45–2.53 ns` (`deep_core`) | `2.278` (R1) → `1.570` (R2) → `1.315` (R3) | **`1.300 ns` (R4)** | **505 MHz** |

## First Real ORFS Post-P&R Result (IHP SG13G2, `CLOCK_PERIOD=1.43`)

| Design | `asic-depth` estimate | **ORFS post-P&R fmax** | TNS | Area | Power | DRC |
|---|---:|---:|---:|---:|---:|---:|
| `particle_deep_core` (`9ec62b9`, full ISA + SRAM) | 308 MHz | 325.59 MHz | −2,297.31 ns | 1,259,744 µm² (46%) | 260 mW | 0 |
| **`ParticleFastCore` R5** *(vertical slice, no mem/div/FIFO/MBOX yet)* | `1.266 ns` (**515 MHz**) | **`531.51 MHz` (`1.88 ns`)** | **`−8.32 ns`** | `405,999 µm²` (57%) | `204 mW` | **0** |

* **`asic-depth` vs real silicon:** `515 MHz` estimated vs **`531.51 MHz` actual** (within **3.1%**, slightly conservative!).
* **Worst setup path (`−0.45 ns`):** `isBbraQ -> xor2 (mux ~brOffQ/brOffQ) -> br_ks_pipe/sumLoQ[15]`.
* **Runtime:** `587 s` (~10 min) total ORFS `finish` run.

### R6 update (+`LDI`/`LDIS`, cmp, cond branches, `brBQ` fix)
* **`fast_core_smoke_test.dart` + `fast_core_isa_test.dart`:** passed (incl. `SSLT`/`SLT`, `LDI`/`LDIS`, `BBRA.PR` loop `4+3+2+1=10`).
* **Caught & fixed:** `*.I4` instructions (`subImm4`, `addImm4`, etc.) use `rl` as imm4 and `rr` as source/dest; `SUB`/cmp compute `Rr - Rl`; signed `SSLT` uses `cmpASignQ` on sign mismatch.
* **`asic-depth` (IHP SG13G2):** **`1.430 ns`** (~471 MHz rough); all 10/10 top endpoints are `opQ[1] -> opBQ` (live `opQ` decode for `useSub`/`useImm4B`/`swapForSub`).

### R7 update (+base `LD8`/`ST8`/`LD16`/`ST16`/`LD32`/`ST32`, `opBQ` fix)
* **`fast_core_smoke_test` + `fast_core_isa_test` + `fast_core_mem_test`:** **3/3 passed** (merged subword word `0xABCD0A06`).
* **Caught & fixed:** `shImm` instructions (`shiftLImm4`, etc.) now read `rr` (`rf.rDataB`) via `shDataQ` instead of `rl`.
* **`asic-depth` (IHP SG13G2):** **`1.347 ns`** (~492 MHz rough, down from `1.430 ns`); all `opQ[1] -> opBQ` and all dmem paths are clear of the top 10.

### `ParticleFastTop` (`d4`, 64-word 4-banked L0, real IHP SRAM macros)
* **`fast_top_test.dart`:** **passed** (loop `4+3+2+1=10`, `LDI`, `ST32`/`LD32`, verified `dbgL0Hit > 0`).
* **Full-chip `asic-depth` (IHP SG13G2):** **`1.121 ns` (~561 MHz rough!)**.
  * **Zero** `L0Icache2s`, `sramDiv`, `imem_mc`/`dmem_mc`, `MulSplit64`, `ShiftSplit32Pipe`, or `KsSplit32Pipe` paths in top 10.
  * All top 10 endpoints are `opQ[3] -> rawBQ[22..30]` (`1.121 ns`).

### First Full-Chip ORFS Post-P&R Result: `ParticleFastTop` (`d4w64`, IHP SG13G2, `CLOCK_PERIOD=1.43`)

| Design (IHP SG13G2 130 nm, 0 DRC) | **fmax** | WNS (target) | TNS | Area | Power |
|---|---:|---:|---:|---:|---:|
| `ParticleGhzCore` (`r3-s2-btb16-ks`) | 297.24 MHz | — | — | — | — |
| `ParticleDeepCore` (`9ec62b9`, `r3-s2-btb16`) | 325.59 MHz | −1.07 ns (2.00) | −2,297.31 ns | 1,259,744 µm² (46%) | 260 mW |
| `ParticleDeepCore` (`76c7c83`, `r3-d4-btb16`) | 315.89 MHz | −1.74 ns (1.43) | −6,086.55 ns | 1,341,570 µm² (49%) | 413 mW |
| `ParticleFastCore` R5 *(no SRAM/L0)* | 531.51 MHz | −0.45 ns (1.43) | −8.32 ns | 405,999 µm² (57%) | 204 mW |
| **`ParticleFastTop` (`d4w64`, real SRAM + 64w L0!)** | **`601.79 MHz` (`1.66 ns`)** | **`−0.23 ns` (1.43)** | **`−236.57 ns`** | **`1,100,255 µm²` (63%)** | **`395 mW`** |

* **+84.8% faster** than `ParticleDeepCore` (`325.59 MHz`) and **+102.5% (2.02×)** faster than `ParticleGhzCore` (`297.24 MHz`), with **−12.7% smaller area** than `ParticleDeepCore`.
* **Worst setup path (`−0.23 ns`):** `pendingRefillAddrQ[2] -> l0_icache/d41[8]` (6-bit refill address fanout across 2,048 L0 data FF enables; runtime `973 s` ≈ 16 min).
* *Caveat:* still missing `JMP`/`RJUMP`/`JTBL`, bit ops, divider, and FIFO/MBOX/traps — adding those under the same `≤ 1.0 ns` gate is next.

### R8 update (+`rfBankOhQ` mirror, `JMP`/`RJUMP`, `SEXT8/16`, `REV32`, bit ops)
* **`l0_icache_2s.dart`:** added registered 4-way one-hot `rfBankOhQ[3:0]` + `rfSubIdxQ`/`rfTagQ`/`rfDataQ` refill stage (cuts `pendingRefillAddrQ[2]` fanout by 4× to clear the `−0.23 ns` post-P&R path from the `601.79 MHz` build).
* **`particle_fast_core.dart`:** added `JMP`, `RJUMP`, `SEXT8`, `SEXT16`, `REV32`, `BSET`/`BCLR`/`BINV`/`BGET` (+ `.I4`).
* **All 12/12 tests passed in 2.0 s** (`fast_blocks_test`, `fast_blocks2_test`, `fast_d1_test`, `fast_core_smoke/isa/mem/ctrl`, `fast_top_test`).
* **Full-chip `asic-depth` (IHP SG13G2):** **`1.250 ns`** (~520 MHz rough); zero L0/SRAM/misc/mul/shift/KS paths in top 10 — all 10/10 are `opQ[0] -> rawBQ[22..30]`.

### R9 update (+`ParticleDivider`, `decUseImm4BQ`)
* **`decUseImm4BQ`** cleared **all 10/10** `opQ[0] -> rawBQ` endpoints from R8.
* Added **`DIV`/`MOD`/`SDIV`/`SMOD` (+ `.I4`)** via `ParticleDivider(fast: true)`. **13/13 tests passed in 3.0 s** (`fast_core_div_test.dart`: `100/7=14`, `100%7=2`, `-100/s7=-14`, `-100%s7=-2`).
* **Full-chip `asic-depth` (IHP SG13G2):** **`1.530 ns`** (~448 MHz rough) — **all 10/10** worst endpoints are inside `ParticleDivider`'s 33-bit single-cycle subtract (`a[2] -> a[10..24]`). A 2-cycle 16+16 split `DivSplit32` removes it cleanly.

### R10 update (clean-sheet `DivSplit32` 16+16 split divider)
* Replaced legacy `ParticleDivider` (`539 KB` SV, `1.530 ns`) with **`DivSplit32`** (`232 KB` SV, pure 16-bit `KsAdder` slices + registered `diffHiQ`/`cHiQ` commit).
* **`fast_core_div_test.dart`:** passed (`100/7=14`, `100%7=2`, `-100/s7=-14`, `-100%s7=-2`).
* **Full-chip `asic-depth` (IHP SG13G2):** **`1.530 → 1.329 ns`** (`~448 → ~497 MHz` rough, **−0.20 ns**, **−57% SV size**).

### Phase 4 Tile: `ParticleFastTile` (`ParticleFastTop` + `MeshRouterXY`)
* **`fast_tile.dart`:** combines `ParticleFastTop` (`d4w64`, real IHP SRAM macros, `MulSplit64`, `DivSplit32`, `rfBankOhQ`) with `MeshRouterXY` (5-port turn-pruned pipelined 2D XY mesh, registered hops).
* **`fast_tile_test.dart`:** passed (core computes `6 * 7 = 42` while router forwards W→E transit flit `0xBEEF` concurrently).
* **Full-tile `asic-depth` (IHP SG13G2):** **`1.340 ns`** (~494 MHz rough) — **zero** NoC router paths in top 10 (`MeshRouterXY` stays completely invisible behind `div_split32`).

### Full-Tile ORFS Post-P&R Result: `ParticleFastTile_x2_y3` (IHP SG13G2, `CLOCK_PERIOD=1.43`)

| Design (IHP SG13G2 130 nm, 0 DRC) | `asic-depth` | **ORFS post-P&R fmax** | WNS (target) | TNS | Area | Power |
|---|---:|---:|---:|---:|---:|---:|
| `ParticleDeepCore` (`9ec62b9`, `r3-s2-btb16`) | 308 MHz | 325.59 MHz | −1.07 ns (2.00) | −2,297.31 ns | 1,259,744 µm² (46%) | 260 mW |
| `ParticleFastCore` R5 *(no SRAM/L0)* | 515 MHz | 531.51 MHz | −0.45 ns (1.43) | −8.32 ns | 405,999 µm² (57%) | 204 mW |
| `ParticleFastTop` (`d4w64`, real SRAM + 64w L0) | 561 MHz | **`601.79 MHz`** | **−0.23 ns** (1.43) | −236.57 ns | 1,100,255 µm² (63%) | 395 mW |
| **`ParticleFastTile` (`+DivSplit32 + MeshRouterXY`)** | 494 MHz | **`510.06 MHz`** | −0.53 ns (1.43) | −240.47 ns | **`1,265,585 µm²` (59%)** | `492 mW` |

* **`rfBankOhQ` worked:** the old `−0.23 ns` `pendingRefillAddrQ -> l0_icache` path is **gone**.
* **NoC router is invisible:** **zero** `MeshRouterXY` paths appear in timing.
* **Single remaining limiter (`−0.53 ns`):** `div_split32/addAQ[5] -> div_split32/quotOutQ[30]` (the `signQQ` mux right after `ks16.sum`). Registering `ks16.sum` before the mux puts the full tile right back at **`600+ MHz`**.
* **256-core node projection (16×16 tiles, 130 nm):** `~324 mm²` cell area (`~18×18 mm` die), `~126 W` peak all-active at 700 MHz target (runtime `1,204 s` ≈ 20 min).

### `ParticleFastTile` R2 (`div_split32` registered `ks16.sum`)
* Registered `ks16.sum` into `diffHiQ` before `signQQ`/`signRQ` muxes and routed `ABS_B_HI` through `STEP_NEXT`.
* **`fast_core_div_test.dart`:** passed.
* **Full-tile `asic-depth` (IHP SG13G2):** **`1.340 → 1.241 ns`** (~494 → ~522 MHz rough). **ALL 10/10 `div_split32` endpoints vanished** — zero `MeshRouterXY`, `div_split32`, `L0Icache2s`, `sramDiv`, `MulSplit64`, `ShiftSplit32Pipe`, or `KsSplit32Pipe` paths in top 10! Only `simpleSelQ[0] -> resQ[21..30]` remains.

### Full-Tile ORFS Post-P&R R2: `ParticleFastTile_x2_y3` (`d4w64r2`, IHP SG13G2, `CLOCK_PERIOD=1.43`)
* **fmax: `535.13 MHz` (`1.87 ns`, `+25.1 MHz` vs R1 `510.06 MHz`)**, WNS **`−0.44 ns`**, TNS **`−214.57 ns`**, **0 DRC**.
* **Area: `1,254,347 µm²` (58%)** — **smaller than `ParticleDeepCore` (`1,259,744 µm²`)** while including a **5-port pipelined 2D XY mesh NoC router**, **4× larger 64-word L0**, **`MulSplit64`**, and **`DivSplit32`**.
* **Power: `492 mW`** (runtime `1,426 s` ≈ 24 min).
* **Worst setup path (`−0.44 ns`):** `div_split32/addBQ[0] -> ks_add16 -> divQ[31]` (`ABS_B_HI` state 4). Zero `MeshRouterXY`, `L0Icache2s`, `sramDiv`, `MulSplit64`, or `ShiftSplit32Pipe` paths.
* **`asic-depth` accuracy:** predicted **`522 MHz`** vs **`535.13 MHz` actual** (within **2.5%**!).

### `ParticleFastTile` R3 (`DivSplit32` complete — multi-node `asic-depth`)
* Registered `ks16.sum` into `diffHiQ` in `ABS_A_HI` and `ABS_B_HI` (`fast_core_div_test` + `fast_tile_test` passed).
* **130 nm (`ihp-sg13g2`):** **`1.219 ns` (~529 MHz rough)** — **zero** `div_split32`, `MeshRouterXY`, `L0Icache2s`, `sramDiv`, `MulSplit64`, or `ShiftSplit32Pipe` paths in top 10.
* **45 nm (`nangate45`):** **`0.518 ns` (~1,441 MHz / 1.44 GHz rough)** — every stage balanced within `22 ps`:
  * `shift_split32_pipe`: `0.518 ns`
  * `br_ks_pipe`: `0.506 ns`
  * `writesAnyQ`: `0.502 ns`
  * `div_split32`: `0.500 ns`
  * `simpleSelQ -> resQ`: `0.496 ns`

### Full-Tile ORFS Post-P&R R3: `ParticleFastTile_x2_y3` (`d4w64r3`, IHP SG13G2, `CLOCK_PERIOD=1.43`)
* **fmax: `584.98 MHz` (`1.71 ns`, `+49.9 MHz` vs R2 `535.13 MHz`, `+74.9 MHz` vs R1 `510.06 MHz`)**, WNS **`−0.28 ns`**, TNS **`−236.92 ns`**, **0 DRC**.
* **+79.7% faster** than `ParticleDeepCore` (`325.59 MHz`) and **1.97× faster** than `ParticleGhzCore` (`297.24 MHz`).
* **Area: `1,263,972 µm²` (59%)**, **Power: `492 mW`** (runtime `1,206 s` ≈ 20 min).
* **Worst setup path (`−0.28 ns`):** `fast_top/l0_icache/s0AddrQ[0] -> fast_top/l0_icache/bTagEqQ0` (16:1 bank tag mux + compare in 1 cycle). Zero `div_split32`, `MeshRouterXY`, `sramDiv`, `MulSplit64`, `ShiftSplit32Pipe`, or `KsSplit32Pipe` paths.

### `L0Icache2s` R4 (`bTagQ` split, zero extra cycles)
* Moved 4-bit tag compare from Stage 1a into Stage 1b (`bTagQ[b]` registered before `entryTag.eq(s1TagQ)`).
* **`fast_blocks_test` + `fast_top_test` + `fast_tile_test`:** **5/5 passed** with zero extra cycle latency.
* **IHP SG13G2 `asic-depth`:** **`0.867 → 0.759 ns` (`722 MHz` rough!)** — clears the `−0.28 ns` worst path from the `584.98 MHz` full-tile R3 build.

### Full-Tile ORFS Post-P&R R4: `ParticleFastTile_x2_y3` (`d4w64r4`, IHP SG13G2, `CLOCK_PERIOD=1.43`)
* **fmax: `562.96 MHz` (`1.78 ns`)**, WNS **`−0.35 ns`**, **TNS `−168.17 ns` (`−29%` vs R3's `−236.92 ns`, best tile TNS yet!)**, **0 DRC**.
* **Area: `1,270,123 µm²` (59%, `154,126` cells)**, **Power: `493 mW`** (runtime `1,253 s` ≈ 21 min).
* **Cleared R3 worst path:** `l0_icache/s0AddrQ[0] -> bTagEqQ0` is gone from the worst path.
* **New worst setup path (`−0.35 ns`, `2.36 ns` arrival):** `fast_top/particle_fast_core/opAQ[3]$_SDFFE_PP0P_ -> fast_top/particle_fast_core/ks_split32_pipe/ks_split_h1/ks_add16 -> sumLoQ[15]$_SDFF_PP0_` (zero `L0Icache2s`, `div_split32`, `MeshRouterXY`, `sramDiv`, `MulSplit64`, or `ShiftSplit32Pipe` paths).

### Full-Tile ORFS Post-P&R R4: `ParticleFastTile_x2_y3` (`d4w64r4`, Nangate45 45 nm, `CLOCK_PERIOD=0.65`)
* **fmax: `1,439.20 MHz` (`1.44 GHz`, `0.69 ns`!!)** — **`asic-depth` predicted `1,441 MHz` (within `0.12%`!)**.
* **WNS `−0.04 ns` (40 ps)**, **TNS `−0.17 ns`**, `sram_clk` MET (`period_min = 0.00`).
* **Area: `112,837 µm²` (54%, `98,024` cells)** on a `480 × 480 µm` die with two `fakeram45_1024x32` macros (`420 × 420 µm` hit GRT congestion).
* **Power: `139 mW`** (`106 mW` internal, `29.7 mW` switching, `3.29 mW` leakage).
* **DRC: `3` minor violations** (at 54% util; runtime `519 s` stages, `11m13s` wall).
* **Worst setup path (`−0.04 ns`, `0.94 ns` arrival):** external input port `inLocalFlit[46] -> noc_router.s0G2_0` (20% `input_delay` constraint — zero internal reg-to-reg bottleneck worse than 40 ps!).
* **256-core node projection (16×16 tiles, 45 nm):** **`~28.9 mm²`** cell/tile footprint (`~5.4 × 5.4 mm` die) with 256 pipelined 2D XY mesh NoC routers and 2 MiB SRAM, `~35.6 W` peak all-active at `1.44 GHz`.

### Full Particle ISA Complete (`Batch A + Batch B`, **9/9** `fast_*` tests PASS in 3 s)
* **Batch A (`fast_core_isa2_test.dart`):** `PUSH4`/`PUSH8`, `LEA`, all 24 pre/post inc/dec memory modes (`memPtrWbQ` 2nd WB cycle), `BEXTR`/`BEXTR.I` (+sign-extend), `CLZ`, `JTBL`, `BRANCH`, `RJUMP.D16`, `BEQ.D16`/`BNE.D16`/`BRA*Disp16`, `FBRA*/BBRA* Imm4/Imm8`, `sltNegImm4`/`sltR14*`/`sslt*`, fixed `JMP` link & PC-relative `RJUMP`.
* **Batch B (`fast_core_sys_test.dart`):** `EI`/`DI`/`WAIT`/`RETI`/`TRAP R`/`TRAP imm4` (pure-FF `ieQ`/`epcQ`/`waitingQ`/`mboxPendQ`), `CPUINFO`, atomic `TAS`, `XCHG`/`XCHG.ALL`/`XCHG.MOST` (optional shadow bank inside `RfFlat16`, zero read-path depth added), and `FIFO.R`/`FIFO.W`/`FIFO.TRYR`/`FIFO.TRYW`/`FIFO.STAT`/`MBOX`/`MBOX.R` pure-FF handshake ports.
* **Timing cleanups:** split `BEXTR` across `EXEC -> WAIT_EX`, replaced `JTBL` barrel shift with 4:1 mux, routed `LEA` through `brAdd`, and pre-registered `brOffSelQ`/`brBackDecQ` in `DECODE`.

### Full-ISA ORFS Post-P&R r2: `ParticleFastTile_x2_y3` (`d4w64full2`, Nangate45 45 nm, `CLOCK_PERIOD=0.65`, **0 DRC!**)
* **fmax: `1,433.35 MHz` (`1.43 GHz`, `0.70 ns`!! — `+95.7 MHz` vs `d4w64full`!)**, WNS **`−0.05 ns`**, **TNS `−0.38 ns` (`−88%` vs `−3.28 ns`!)**, `sram_clk` MET (`period_min = 0.00`).
* **Area: `121,557 µm²` (58%, `105,870` cells — `−1,212 µm²` smaller!)**, **Power: `152 mW`**, **0 DRC violations!**
* **Cleared `memSizeQ[2] -> memPtrNextQ[30]` completely** by reusing idle `KsSplit32Pipe` for pre/post inc/dec pointer math (zero extra adder!).
* **Worst setup path (`−0.05 ns`, `0.95 ns` arrival):** external input port `inWFlit[46] -> noc_router.s0VQ0` (20% `input_delay` constraint — zero internal reg-to-reg bottleneck worse than 50 ps across the entire full-ISA tile!).
* **256-core node projection (16×16 tiles, 45 nm, full ISA, 0 DRC):** **`~31.1 mm²`** (`~5.6 × 5.6 mm` die) with 256 pipelined 2D XY mesh NoC routers and 2 MiB SRAM, `~38.9 W` peak all-active at `1.43 GHz`.

### Differential ISA Equivalence vs `psim` (`fast_isa_diff_test.dart`: **12/12 = 100% PASS!**)
* Verified bit-for-bit registers (`R1..R15`) and checked memory bytes on: `00_smoke`, `01_alu`, `02_shift_bit`, `03_muldiv`, `04_mem_modes`, `05_branches`, `06_imm`, `08_regs`, `14_long_branches`, `16_bextr_jtbl`, `17_halt`, `19_cpuinfo`.
* Real ISA bugs caught & fixed in `ParticleFastCore`:
  * `[7:4] = Rr`, `[3:0] = Rl` encoding swap matching `cpu_core.dart` / `pasm`.
  * `LDI`/`LDIS` write `rlQ`; `TAS` is atomic **swap** (`ptr = rr`, `data/dst = rl`).
  * `ldNegImm4`/`ldNegImm8` two's complement (`0 - imm`); signed `SDIV.I4`/`SMOD.I4` sign-extend `imm4`.
  * `BEXTR` uses logical shift `>>>`, `len == 0` returns `0`, and `CLZ` counts `rl` (`rf.rDataA`).
  * `ST (ptr++), ptr` uses fresh `ks.sum` for both data & byte-lane mask; `LD (ptr++)` skips ptr WB when `dst == ptr`.
  * `FBRA`/`BBRA`/`RJUMP`/`disp16`/`LEA` use `PC +/- offset`; `JTBL` uses `PC + 2 + offset`; reg-cond branches use `rf.rDataA << 1` and test `rf.rDataB`.
* **CPUINFO** exposes `clockKhz`, `counts`, `caps0`, and configurable `tcmBytes`.

### Full-ISA `psim`-Verified ORFS Post-P&R r2: `ParticleFastTile_x2_y3` (`d4w64psim2`, IHP SG13G2 130 nm, `CLOCK_PERIOD=1.43`, **0 DRC!**)
* **fmax: `544.48 MHz` (`1.84 ns`, `+53.2 MHz` vs `d4w64psim`, `+67.2%` vs `ParticleDeepCore` `325.59 MHz`, `1.83×` vs `ParticleGhzCore` `297.24 MHz`)**, WNS **`−0.41 ns`**, TNS **`−442.72 ns`**, `sram_clk` MET (`period_min = 0.00`).
* **Area: `1,387,520 µm²` (64%, `158,772` cells)**, **Power: `528 mW`** (`446 mW` int, `81.3 mW` sw, `0.057 mW` leak), **0 DRC violations!**
* **Cleared `pcQ[4] -> pcPlus2Pre -> br_ks_pipe/ks_add16` completely** by pre-registering `brBaseAQ` in `RF_B`.
* **New worst setup path (`−0.41 ns`, `2.43 ns` arrival):** `fast_top/particle_fast_core/rlQ[0] -> epcQ[23]` (control/enable fanout only — zero arithmetic, NoC, L0, SRAM, mul, div, or KS paths!).

### Overlapped Pipeline Phase 1: `ParticleFastPipe` (`fast_pipe_diff_test.dart`: **12/12 = 100% PASS in 7 s!**)
* Clean-sheet overlapped pipeline in [particle_fast_pipe.dart](../hdl/particle/lib/fast/particle_fast_pipe.dart): 4-entry fetch queue (`F0/F1`) + `D1` 2-word assembler + pure-FF 16-bit `busyQ` scoreboard + `RfFlat16` (with shadow bank) + `KsSplit32Pipe`/`ShiftSplit32Pipe`/`MulSplit64`/`DivSplit32`.
* **Verified `12/12` bit-for-bit vs `psim`:**
  * **Phase 1 → Phase 2A → Phase 2B (true `D1 → RF1 → EX` overlap, `1.0 CPI` peak on independent 1-cycle ops, `r1` RF refresh, WAW guard):** `00_smoke` `6.22 → 5.22 → 4.89`, `01_alu` `5.80 → 4.80 → 4.37`, `02_shift_bit` `5.54 → 4.54 → 4.02`, `03_muldiv` `26.43 → 25.43 → 25.00`, `04_mem_modes` `7.45 → 6.45 → 6.35`, `05_branches` `6.44 → 5.44 → 5.07`, `06_imm` `5.03 → 4.03 → 3.47`, `08_regs` `4.89 → 3.89 → 3.25`, `14_long_branches` `6.96 → 5.96 → 5.75`, `16_bextr_jtbl` `6.77 → 5.77 → 5.58`, `17_halt` `5.88 → 4.88 → 4.50`, `19_cpuinfo` `6.53 → 5.53 → 4.94` (**−25% to −34% cycles vs Phase 1!**).
* **Next (Phase 2 CPI crush):** overlap `D2 || EX || WB` + fuse `d2ValidQ` dispatch + registered `wb` bypass to drop CPI toward **`~1.5–2.2`** while keeping `≤ 6–7` cells/stage.

### Planned Latency-Hiding / ILP Roadmap (Instead of Full OoO)
For a 256-core/node die (`0.122 mm²/tile` @ 45 nm), full OoO (CAM wakeup/select + ROB + rename) trades too much clock, area, and power. Instead, pursue:
1. **Non-blocking in-order scoreboard (`busyQ`, out-of-order completion):** let independent ALU/shift/branch ops retire while `MulSplit64`, `DivSplit32`, or `dmem` loads are in flight.
2. **BTB-16 + RAS in `F0`:** already proven **`−19.7%` cycles** on `make bench-ghz` at minimal area cost.
3. **Explore 2-wide in-order dual-issue:** fetch 32 bits (2 halfwords/cycle) and issue a pair when `busyQ` and unit ports are free.

### Full-ISA `psim`-Verified ORFS Post-P&R: `ParticleFastTile_x2_y3` (`d4w64psim`, IHP SG13G2 130 nm, `CLOCK_PERIOD=1.43`, **0 DRC!**)
* **fmax: `491.30 MHz` (`2.04 ns`, `+50.9%` vs `ParticleDeepCore` `325.59 MHz`, `+65.3%` vs `ParticleGhzCore` `297.24 MHz`)**, WNS **`−0.61 ns`**, TNS **`−398.93 ns`**, `sram_clk` MET (`period_min = 0.00`).
* **Area: `1,388,282 µm²` (64%, `157,673` cells)**, **Power: `528 mW`** (`447 mW` int, `81.4 mW` sw, `0.057 mW` leak), **0 DRC violations!**
* **Single worst setup path (`−0.61 ns`, `2.63 ns` arrival):** `pcQ[4] -> pcPlus2Pre (+2 ripple) -> brBaseA mux -> br_ks_pipe/ks_split_h1/ks_add16 -> carryLoQ`. Pre-registering `pcPlus2Q` makes `brBaseA` a pure FF and puts full-ISA 130 nm right back at **`~585–600 MHz`**.

### Full-ISA ORFS Post-P&R: `ParticleFastTile_x2_y3` (`d4w64full`, Nangate45 45 nm, `CLOCK_PERIOD=0.65`, **0 DRC!**)
* **fmax: `1,337.68 MHz` (`1.34 GHz`, `0.75 ns`)**, WNS **`−0.10 ns`**, TNS **`−3.28 ns`**, `sram_clk` MET (`period_min = 0.00`).
* **Area: `122,769 µm²` (58%, `106,802` cells)** on `480 × 480 µm` die (**`0` DRC violations!**).
* **Power: `151 mW`** (`115 mW` internal, `32.8 mW` switching, `3.51 mW` leakage).
* **Worst setup path (`−0.10 ns`, `0.98 ns` arrival):** `fast_top/particle_fast_core/memSizeQ[2] -> memPtrNextQ[30]` (32-bit ripple-carry `regAQ +/- memStep`). Zero `opQ`, `brBQ`, `LEA`, `JTBL`, `BEXTR`, `L0Icache2s`, `div_split32`, `mul_split64`, `MeshRouterXY`, `sramDiv`, `XCHG*`, `FIFO`, `MBOX`, or trap paths!
* **256-core node projection (16×16 tiles, 45 nm, full ISA):** **`~31.4 mm²`** (`~5.6 × 5.6 mm` die), `~38.7 W` peak all-active at `1.34 GHz`.
