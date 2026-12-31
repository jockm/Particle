# The deep core (`ParticleDeepCore`, step D, 587c–589)

A new Particle core, built beside the GHz core (`ParticleGhzCore`), for the 130 nm clock: **500 MHz on IHP SG13G2** first (588a), with 700 MHz or more as the goal (see [road_to_ghz.md](road_to_ghz.md), Priorities). The GHz core stays as it is, as the comparison. Same ISA, same ports, same tops and harnesses: the differential ISA test against psim checks it at every step.

## Why a new core

The GHz core runs at 253 MHz on IHP with its SRAM given two cycles (row 37). Its limits are many paths of 3.5–3.9 ns at once: the instruction memory's enable from MEM1's address, EX's forwarding and adder into the memory address, the SRAM's 3.24 ns read followed by the fetch queue's predecode. Cutting them one by one moves the clock only to the next (586, 587). So the stages are laid out again, for about 1 ns of logic each.

## What fits in a stage

Logic delays on IHP's typical cells (Yosys and ABC, no wires; 588):

| Block | Delay |
|---|---|
| 32-bit add, Kogge-Stone (Yosys's own adder: 1.20 ns) | 0.86 ns |
| 16-bit add, Kogge-Stone | 0.62 ns |
| A 4-way forwarding select, then a 32-bit add | 1.44 ns |
| 32-bit rotate | 0.87 ns |
| 32-bit equality | 0.42 ns |
| 16-entry branch target buffer lookup and next PC | 1.55 ns |
| 16-register read (a 16-way mux) | 0.47 ns |
| 16 x 16 multiply | 2.48 ns |
| The SRAM (`RM_IHPSG13_1P_256x64`), clock to output | 3.24 ns |

`make asic-depth` measures a whole core the same way, with loads from the fanout (`asic/asic_depth.py`). Fitted to the GHz core's IHP run, the clock is about **1.1 x its worst logic path + 0.55 ns** (flip-flops, clock skew and uncertainty, and the wires). So 500 MHz (2.0 ns) allows about **1.3 ns of logic** a stage by that measure, and 700 MHz (1.43 ns) about 0.8.

The rules that follow:
* **The SRAM's pins only to and from registers.** Its address, enable and write data come straight from registers; its output goes straight into a register. Its 3.24 ns read gets two whole cycles (CpuConfig.sramCycles 2, the two banks of row 37), with nothing else in them.
* **One 2-way bypass mux in front of the ALU,** its select registered a stage earlier. All other forwarding happens a stage before, into the operand registers.
* **A Kogge-Stone adder,** written out, not left to synthesis.
* **No stage both decides and acts:** a stall, a redirect or a hazard is decided into a register, and acted on the cycle after.

## The stages

| Stage | Work |
|---|---|
| F1 | The fetch address register, which drives the instruction SRAM's pins (and picks the bank). The next address: a redirect, the branch target buffer's target, or the next word. Reads the buffer's entry for this address |
| F2 | The SRAM's first cycle. Compares the buffer entry's tag: a predicted taken transfer sends F1 to its target (the word fetched behind it is dropped: one bubble, which the queue hides) |
| F3 | The SRAM's second cycle; the word into a register |
| AL | The halfword queue (a ring, 8 halfwords): the word written at its tail; the instruction at its head (1 or 2 halfwords) and its length taken out |
| D1 | Decode: the controls, the source and destination registers, the immediate. Checks the instruction's sources against the writers in flight, for the cycle it will be in D2: the stall is a register |
| D2 | The register file read, and forwarding into the operand registers (from EX2's result, M1's results, WB's load result). The select for EX's bypass. A PC-relative branch's target (its own adder) |
| EX | The bypass mux, then the ALU (adder, logic, compare, zero test) or the address adder. A branch's direction: a wrong prediction is a redirect, registered |
| EX2 | Rotates and shifts finish (two cycles). A memory access's address decoded: the window, I/O, the bank, whether the bank is free; the request into registers |
| M1 | The request registers drive the data SRAM's pins (or the I/O port). ALU and shift results written to the register file at its end |
| M2, M3 | The SRAM's two cycles; the word into a register |
| WB | A load's word aligned and sign-extended, written to the register file, and forwarded |

With a one-cycle SRAM (FakeRAM45, FakeRAM7) F3 and M3 go: the memory stages are a parameter, as the GHz core's read cycles are.

## What things cost, in cycles

| | Deep core | GHz core (row 37) |
|---|---|---|
| A dependent ALU instruction | none | none |
| A rotate or shift used at once | 1 | none |
| A load used at once | 5 | 3 |
| A transfer the buffer predicts taken | 0–1 | 0 |
| A wrong direction, or a taken transfer it doesn't know | 6 | 4 |

The estimate: about 30–45% more cycles than the GHz core with BTB-16, at about twice its IHP clock: **about 1.3–1.5 times as fast**. Loads are its largest cost (the SRAM is 1.6 cycles of 2.0 ns); a small flip-flop data buffer in front of the SRAM, which answers in one or two cycles, is the next swing after it.

## Hazards and forwarding

* **Register writes:** ALU and shift results at the end of M1, loads at the end of WB (two write ports). A younger instruction that writes a register an older load still has to write waits in D1 (so writes stay in order).
* **Forwarding into D2's operands:** from EX2 (an ALU result made last cycle), M1 (any ALU or shift result, as it is written), WB (a load's word); the register file otherwise. An AND-OR with one-hot selects, as the GHz core's.
* **EX's bypass:** only the result EX made the cycle before (the instruction just ahead), for back-to-back dependent instructions.
* **Stalls:** D1 compares the next D2 instruction's sources with registered masks of what each later stage will have ready; the stall is a register, so it never runs through the decode.

## Memory

* **Both memories:** two banks of `RM_IHPSG13_1P_256x64` on IHP (row 37's banks), the core keeping each memory's last bank. Fetch reads a word a cycle; a data access in the instruction window takes the instruction SRAM's port for that cycle.
* **Loads and stores in order,** one at a time down one memory pipe: no store-to-load forwarding needed. `TAS` is a read and then a write, two passes.
* **The I/O port:** driven from the same request registers in M1; its read data registered at M1's end.

## Building it (589a)

`CpuConfig.deepCore` (`ASIC_CORE=deep`, `generate_asic_core --config deep`) builds `ParticleGhzCore` with the deep pipeline (`lib/ghz/particle_deep_core.dart`), so every top, harness, test and tool that takes the GHz core takes the deep core too. It began as a copy of the GHz core's pipeline: the same SystemVerilog but for its name, the differential ISA test passing. It is restaged one step at a time toward the layout above, the differential ISA test and `make asic-depth` run at each step (rather than written anew: the GHz core's handling of every instruction, trap and MBOX case carries over, checked).

Where it starts (`make asic-depth` on IHP, D1's options: 2.92 ns of logic, about 266 MHz): over 3,000 endpoints above the 1.3 ns a stage has, in groups:

| Logic | Endpoints | Where | The step that cuts it |
|---|---|---|---|
| 2.92 ns | 960 | The register file and the shadow bank, written by `XCHG` from ID's decode | Swaps from registered decode, a stage later |
| 2.85 | ~560 | The fetch queue and its predecode, from the redirect | Fetch: the address register on the SRAM's pins, the word into a register, a ring without predecode (AL) |
| 2.75 | 32 | EX's branch target into the redirect | The target made in D2 |
| 2.74, 2.72 | ~340 | The multiplier's rows, the divider | More multiplier stages; the divider's step split |
| 2.61 | ~60 | ID's decode into EX's registers | D1 and D2 |
| 2.54 | ~170 | EX's forwarding and ALU into MEM1 | One bypass mux; the Kogge-Stone adder; rotates in EX2 |
| 2.25–2.5 | ~120 | Traps, MBOX, `epc`; a load's word through WB's align into ID's forwarding | Trap decisions registered; the memory pipe (request registers, the word into a register) |

Progress (`make asic-depth` on IHP, its worst logic path; the differential ISA test passing at each step):

| Step | Worst | What it did |
|---|---|---|
| The copy | 2.92 ns | |
| `XCHG`'s swap from a register | 2.97 | The register file and shadow bank group gone (960 endpoints): the registers to swap are registered as `XCHG` leaves ID and swapped the cycle after; the instruction behind it waits that cycle |
| Fetch: F4, AL's ring, the skid buffer | 2.82 | The fetch queue group gone (about 560 endpoints). With two-cycle SRAM reads the word goes into a register (F4); a 16-halfword ring, each halfword predecoded as it is written (from that register); the head instruction to a 2-entry skid buffer when it has room as registered, so ID's stall doesn't reach the ring; the ring's PC, head and count made for each length and then picked |
| D1 and D2 | 2.90 | ID's decode (54 signals) registered into D2: D1 decodes the skid buffer's head, D2 reads the registers, forwards and checks hazards from the registers |
| EX's redirect target | 2.87 | The target doesn't wait for the decision: EX's target whenever EX holds something that may redirect (from registers), ID's FBRA/BBRA imm8 waiting a cycle then. A constant offset's target made in D2; a register offset's (BRANCH, RJUMP, JTBL, FBRA/BBRA.cc Rl) with a Kogge-Stone adder in EX, redirecting from MEM1 (a cycle more for those). Misalignment from the address's low two bits. A store into fetched code registers its refetch, which redirects the cycle after (from MEM2), killing what is then in EX and MEM1 |
| MEM1's hold from registers | 2.91 | Which memory an access goes to (the window, I/O) decided in EX from the address, registered: MEM1's hold went from 2.03 ns to 1.25 |
| D1's decode as tables | 2.98 | The destinations and the illegal-opcode check as tables on the opcode, built at elaboration from the same rules (Yosys makes them ROMs); the FBRA/BBRA imm8 target with a Kogge-Stone adder; D2's hazard check on one-hot source masks made in D1 |
| The divider | 2.74 | `ParticleDivider(fast: true)`: one Kogge-Stone subtract a step (its carry the compare), the sign applied in a cycle of its own (one cycle longer). The Kogge-Stone adder in `lib/ks_adder.dart` |
| The multiplier | 2.63 | It runs while MEM1 holds, in four cycles: Booth rows and a carry-save level (18 rows to 12), three levels (to 4), two (to 2), a 64-bit Kogge-Stone add; MEM1 then fires with the product as an ordinary result (no late mark in MEM2). A dependent instruction waits about as long as before; one that isn't now waits too |
| The ALU in two | (levels: 31) | EX: the one-cycle operations (`ParticleAlu(part: AluPart.early)`, with a Kogge-Stone adder), the rotator's left stage and its stages by 1, 2 and 4, and the shift, length and sign-fill masks. MEM1: the stages by 8 and 16, the masks applied, BGET, CLZ. Shifts, rotates, BEXTR, BGET and CLZ are late until MEM2 (a cycle more when used at once) |
| The load's word into a register (590a) | (levels: 31) | With two-cycle SRAM reads, a load's word goes from the SRAM (through its bank select only) into a register as the load leaves WB; a new stage, W2, picks the memory, aligns the word and writes the register, with a third write port into the register file for it. A load's value is late in WB too: an instruction using it waits a cycle more. The load path into EX's operands, 25 levels from the SRAM, now starts at W2's register (21 levels, a full cycle). Cycles: +58.2% against the GHz core (from +50.1%) |
| MEM1's result as one AND-OR | (levels: 31 → 29) | MEM1's value (the late ALU result, a FIFO's word, the status, the product, TRYW's flag, TAS's word, the quotient or remainder, R14 for a trap) picked by one AND-OR on its registered selects, which exclude each other, instead of a chain of eight multiplexers with the late result (CLZ, the rotator's last stages) at its far end: 31 levels into MEM2's register to 13 |
| D1's tables as gates | (levels: 29) | The opcode tables (illegal, d1's kind and lateness, d2's bits) as AND-OR logic on the opcode's decoded nibbles. As constant case statements Yosys made them ROMs and put D2's register, and its enable (D2's advance, from the stall), in front of the ROM's address: 31 levels into D2 to under 18 |
| The ALU's operation one-hot | (levels: 26) | D1 decodes the ALU operation to 32 one-hot bits, registered with D2 and EX, so the ALU (`ParticleAlu`'s new `aluOneHot`, the deep core's only) has no compare of the operation on its paths, and its flag (SLT, SLE, SEQ and the rest) is an AND-OR on them rather than a multiplexer after the adder's carry. The GHz core's SV is unchanged |
| A store's lanes in EX (586a) | (levels: 26) | A store's data in its lanes and its byte mask are made in EX and registered, so the memories' data and mask pins come straight from registers (the second ORFS run had the store data's select and lane placement after MEM1's registers, into the SRAM's pins: −1.15 ns). An absolute branch's target goes into `m1R2` by the decode rather than by `oddTarget`, which waits for the branch's compare |
| The staggered add (591b) | (levels: 24) | ADD, SUB and NEG (now SUB R0, Rr) make their low 16 bits in EX and their high 16 in MEM1, from the low half's carry, as the Pentium 4 did; the ALU in EX (`withAdder: false`) has no adder. SLT and the other less-than comparisons finish in MEM1 the same way and are late. An add or comparison can take the result of the add just ahead of it: its low half from MEM1's register in EX, its high half from MEM2's in MEM1. An operand whose high half wasn't final when D2 took it is pending, with its register, until MEM2 has it. Anything else that reads an add's result (an address, a branch's condition, a store) waits until the whole value is out of MEM1. A pointer's new value is six constant adds picked by the step, not a 32-bit adder. EX's adder path, 26 levels, is gone; EX's worst is now 23 (the bit operations' one-hot mask from B), level with the load into D2's operands (23), the redirect target (23), the window check on the address (24) and MEM1's high half into MEM2 (23). Cycles: +77.8% against the GHz core (from +58.2%), the waits after adds and comparisons |
| Flat selects | (levels: 23) | With the adder gone from EX, the next paths, made shallower without a cycle more: the logic unit as one AND-OR on the operations, with the bit operations' one-hot decoded straight from B's low 5 bits (EX into `m1R1`, 23 to 19); the register file's read and its bypasses as one AND-OR on selects from the register numbers (the load's value from W2 into D2's operands, 23 to 19); the address's window and I/O checks made on each pointer candidate beside its add (24 to 23); EX's redirect target and the redirect register's priorities as AND-ORs (25 to 21); a comparison's flag straight into MEM1's result (MEM1's high half into MEM2, 23 to 21). Cycles unchanged |
| Adds that synthesis can't merge | (levels: 23) | The third ORFS run on IHP (with the staggered add and the flat selects) gave **278.69 MHz**, down from 312.21: the worst path was the ring's PC again (−1.59 ns), the head's 16:1 read and the instruction's length in front of a 32-bit carry chain, 3.1 ns. `ringPc + 4` and `ringPc + 2` as two `$add` cells picked by the length are what Yosys's opt_share merges into one adder of a picked constant; the levels measure doesn't see it, ORFS's synthesis does. Now: the ring's +2 and +4 and the link's (+2, +4) as Kogge-Stone adds written out in gates; fetch's next word made from `fPc` and from the redirect target beside the pick; ID's FBRA/BBRA target by carry-select (the low 10 bits add, the high 22 are the PC's, one more or one less, made from the skid register); a register-offset branch's target staggered (low 16 bits in EX, high 15 in MEM1); and TAS's read registered from each memory, the window picking after |
| Adders mapped alone | (levels: 23) | The fourth ORFS run gave **305.28 MHz** (the ring's PC fixed; the staggered add's +12% cycles not yet paid back). Its worst paths were all EX's: the forwarding pick into the staggered add's low half (`m1CLo`, `m1R1[14]`), the address's window check, the store data: about 2.8 ns of logic. A trial synthesis shows why: ABC, mapping the whole core at once, keeps only its deepest path at its best and lets every other grow toward it to save area, and had made the 16-bit Kogge-Stone add a ripple carry chain (about 2.8 ns where it alone takes 0.7). Every Kogge-Stone add is now a module of its own (`ParticleKsAdd<n>`, and `ParticleKsAdd<n>c<k>` for a constant, which simplifies inside it), and `config.mk` keeps their hierarchy through synthesis for the deep core (`SYNTH_KEEP_MODULES`), so ABC maps each alone. In the trial: the ring's PC 3.27 to 1.62 ns, endpoints over 2 ns 935 to 247, cells 8% smaller |
| The MBOX registers' decode from EX | (levels: 23) | The fifth ORFS run, with the adders mapped alone: **330.69 MHz** (3.02 ns), the best yet, from 305.28. Its worst path was the I/O port's read enable, an output: MEM1's address register through the 32-bit compare for the MBOX registers (0xFFFF_FF04, 0xFFFF_FF08). That compare is now made in EX on each address candidate, as the window check is, and registered (`m1Ni`) |
| Branch prediction, step 1 (596a) | — | The GHz core's branch target buffer (16 entries) in the deep core: looked up with the fetch address in F1, fetch going on at a predicted transfer's target the next cycle. The halfword a prediction was made at is marked as the ring takes the word (a prediction at the low halfword drops the high one), and the predicted targets wait in a queue (6) until AL takes the marked instruction, the ring's PC jumping to its target. EX redirects only on a wrong direction (to the next PC when a predicted transfer isn't taken); only transfers with a constant target (relative branches, FBRA/BBRA imm8) are written, so a prediction's target is always right and MEM1 checks none. A mark on a transfer-less instruction (ID) or inside a 2-word one (AL) refetches and clears the buffer, as any store into the window does. No return stack yet. Cycles: **+33.0%** against the GHz core, from +77.6%. Left: results that come late (loads, the staggered add and comparisons, shifts: 24 to 37% of the cycles), returns and other register transfers (fib 37%, interp 32% of the cycles still taken transfers) |

**Measuring by gate levels** (588). The delays of a netlist ABC maps for speed put most paths near the worst one: ABC meets the worst path's delay everywhere and then recovers area on every other path up to it (ORFS's flow does too, up to the clock period). So the groups above 1.3 ns in this table were partly paths slowed by ABC, not deep logic. `make asic-depth` now also counts each endpoint's gate levels in a depth-balanced AIG (Yosys's adders mapped as Kogge-Stone, as ORFS maps them), which no area recovery changes. A 32-bit Kogge-Stone add is 13 levels (0.86 ns on IHP), so 1.3 ns of logic is about 20.

Cycles (`make bench-ghz`, the deep core as built so far, without a branch target buffer): **+46%** against the GHz core (taken transfers 27–52% of its cycles: a redirect now takes seven cycles to reach D2).

Still above 20 levels (237 endpoints; the worst 31, about 2.05 ns of logic, roughly 350 MHz by the fit, to be checked with ORFS):

| Levels | Endpoints | Where |
|---|---|---|
| 31 | 32 | MEM1's result into MEM2: the late result (CLZ's tree), and the FIFO, TAS and multiply choices |
| 30 | 3 | The stall: D2's registers from D2's advance |
| 29 | 32 | EX's result: the early ALU and the result's sources |
| 25–27 | 37 | A load's word (WB's align) into D2's forwarding |
| 21 | 120 | The same into the register file |
| 21–24 | 10 | EX's bypass into the redirect target and the window check; fetch's issue into the SRAM's enables |

Cycles (`make bench-ghz`, no branch target buffer yet): **+78%** (+50% before 590a's extra load cycle, +58% before 591b's staggered add) against the GHz core; taken transfers 25–57% of the deep core's cycles.

Then:
* **The data buffer** in front of the data SRAM, answering in one or two cycles.
* **The branch target buffer and return stacks,** the GHz core's, with the lookup split over F1 and F2.
* From the measurements, the 700 MHz work (the adder in two 16-bit halves, as the Pentium 4 did).

`make bench-ghz` runs it beside the GHz core's variants; `make asic-depth ASIC_CORE=deep` and the usual ORFS targets measure it.

**The floorplan on IHP.** The deep core's IHP runs failed global routing at 1.3 mm and again at 1.7 mm, both times with the routing layers only about 17% used overall. All of the overflow was in the die's bottom 300 µm: the macro placer had stacked the four SRAM macros there in two rows of two, and each macro has its 346 signal pins along one long edge, so one row's pins faced the die's edge and the other's a 30 µm channel. `asic/particle_core/macros_ihp_deep.tcl` now places them: the instruction memory's two banks along the bottom, mirrored so their pins face up, and the data memory's along the top, pins facing down, with the logic between. The I/O pins go on the left and right edges.

**The first ORFS result on IHP** (r3-s2, 2.0 ns asked): **286.85 MHz** (3.49 ns), against the GHz core's 253 MHz with the same options (row 37). The run is clean: 0 routing violations, 40% utilization, 1.08 mm² of cells. The worst path is a load: the data SRAM's output (3.20 ns from the clock) through the bank and word select and the align, into EX's forwarding (`exA`), 1.53 ns over its two cycles. ORFS's period (2.0 + 1.53 ns) treats that shortfall as one cycle's; spread over the path's two cycles it allows about 2.77 ns (361 MHz), so the real limit is that or the worst one-cycle path, whichever is slower (`make asic-paths` shows both). It showed the one-cycle paths are as slow: AL's ring PC (`ringHead` through the head's 16:1 read and the instruction's length into a 32-bit carry chain, 3.25 ns of logic, −1.49 ns) and EX's forwarding into the pointer adder and the odd-target check (`exFa` into `m1R2` and `m1D2`, −1.42 ns), so 286.85 MHz is the real figure. Both are well under 20 levels by `make asic-depth`: on IHP's real wires a cell with its buffers takes about 0.16 ns, and ABC lets paths with room grow toward the deepest one (31 levels), which the next steps cut. The SRAM alone takes most of the two cycles: with no logic after it, two cycles allow at most about 570 MHz, and 700 MHz (two cycles 2.86 ns) needs a third.

**The second ORFS result on IHP** (after cutting the 31-level groups): **312.21 MHz** (3.20 ns), from 286.85. The worst paths are now EX's: forwarding into the adder and the result into `m1R1` (−1.20 ns), and the pointer adder into `m1R2` (−1.18 ns); then the ring's PC (−1.14 ns), a store's data into the SRAM's pins (−1.15 ns, now from registers) and TAS's read over its two cycles (−0.56 ns). On IHP's wires a cell with its buffers takes about 0.15 ns, so 500 MHz (2.0 ns, about 1.55 ns of logic) allows about 10 cells a stage. EX's path is 20. A forwarding pick, a 32-bit Kogge-Stone add and a result select can't be under about 13 cells (about 390 MHz), so 500 MHz needs the add split across two stages, or forwarding out of EX (591).

## Where this stopped

Branch prediction step 1 (596a, BTB-16, commit `5ce8bf3`) was measured on IHP SG13G2 (`r3-s2-btb16`, 2026-12-30, 0 DRC violations, 1,213,127 µm², 45% utilization, 243 mW):

* **Overall fmax (incl. I/O):** **304.53 MHz** (3.28 ns, WNS −1.28 ns at `ioRe`, TNS −2,195.76 ns).
* **Register-to-register fmax (one cycle):** **324.8 MHz** (slack −1.079 ns at 2.0 ns target → 3.079 ns), vs 330.69 MHz without BTB-16 (−1.8% clock).
* **Work-done index (clock / cycles):** **244.2** (324.8 / 1.330), up **+31.2%** from 186.2 (330.69 / 1.776) without BTB-16; still 22% behind the GHz core's 313.2 (297.24 / 0.949).
* **Worst one-cycle reg-to-reg paths:**
  1. `exFa[0..2]` → `ks_add32c_8`/`ks_add32c_9` (pointer address +const add) → `m1Ni[0..1]` (−1.08 ns), `m1Io` (−1.03), `m1StData` (−1.02), `m1ShFill` (−1.02), `m1R2` (−1.02), `redirectTarget` (−0.99).
  2. `redirectValid` → `pq1[0..7]` / `pq2[0..7]` (−0.99 to −1.02 ns).
  3. `m1Fifo[0]` → `d2LateSel[6]` (−0.99 ns).
* **Two-cycle SRAM bank path (`3b`):** `imem_bank0/A_DOUT[2]` (3.148 ns) → `mux4_1` → `w2ImemWord[2]`, slack −0.204 ns at 4.0 ns (4.204 ns over 2 cycles → **475.7 MHz** ceiling). Breaking past ~476 MHz requires 3-cycle SRAM reads or decoupled `sramDiv` + coherent L0 buffer (road_to_ghz.md row 43).

* **Pre-adder EX bounds checks & `pq` redirect fix (`96eab50`, 2026-12-30, 0 DRC violations, 1,210,950 µm², 45% utilization, 242 mW):**
  * Overall fmax (incl. `ioRe`): **318.60 MHz** (3.14 ns, WNS −1.14 ns, TNS −1,956.13 ns; up **+4.6%** from 304.53 MHz).
  * Register-to-register fmax (one cycle): **334.3 MHz** (slack −0.991 ns at 2.0 ns → 2.991 ns; up **+2.9%** from 324.8 MHz — new best).
  * `make bench-ghz`: **+30.2%** cycles vs GHz core → work-done index **256.8** (+5.2% vs 244.2, +38% vs 186.2 without BTB-16).
  * Cleared from top 30: `m1Ni[0..1]`, `m1Io`, `m1ShFill`, and all 14 `redirectValid → pq1/pq2` endpoints.
  * `make asic-depth`: **2.402 ns** worst logic path (down from 2.478 ns), all 30 worst in D1 (`sk0Hw0[10] → d2Wm/d2Lm/d2Sm`).
  * New worst one-cycle reg-to-reg paths:
    1. `m1Fifo[0]` → `hold`/`exFire` → `m1MulA[5]` (−0.991 ns) and `btb*6` (−0.91 to −0.93 ns).
    2. `exFa[2..1]` → `redirectTarget[17..30]` (−0.94 to −0.97 ns), `m1StData` (−0.93 to −0.95), `m1R2` (−0.91 to −0.95), `m1Addr[19]` (−0.93).
  * Two-cycle SRAM bank path (`3b`): `imem_bank0/A_DOUT[52]` (3.186 ns) → `tasRawI[20]`, slack −0.255 ns at 4.0 ns (**469.9 MHz** ceiling).

* **Return stack (`d241abf`) + D1 `buildSlotRegMask` & `ParticleKeepReg` mirrors (`9ec62b9`, 2026-12-30, 0 DRC violations, 1,259,744 µm², 46% utilization, 260 mW):**
  * Overall fmax: **325.59 MHz** (3.07 ns, WNS −1.07 ns, TNS −2,297.31 ns; up **+2.2%** from 318.60 MHz — new best overall).
  * Register-to-register fmax (one cycle): **325.7 MHz** (slack −1.071 ns at 2.0 ns → 3.071 ns).
  * `make bench-ghz`: **+27.5%** cycles vs GHz core (`fib` 151,849 → **115,525**, −23.9%; taken bubbles 37% → 17%) → overall work-done index **255.4** (+4.4% vs 244.7).
  * Cleared from top 30 / `asic-depth`: all `m1Fifo[0]` → `hold`/`exFire`/`ioRe` paths, all D1 `sk0Hw0[10] → d2Wm/d2Lm/d2Sm` paths, and all `exFa → m1StData/m1R2/m1Addr` paths.
  * `make asic-depth`: **2.451 ns** worst logic path, now `ringHead[0] → pq3/pqCount/pq0`.
  * Remaining top 30 one-cycle reg-to-reg paths:
    1. **25/30:** `redirectValid → rasBase → ras[2..7]` (−1.04 to −1.07 ns).
    2. **5/30:** `exFa[2] → isZero/isEq → exRedirectTo → redirectTarget[4..22]` (−1.04 to −1.07 ns).
  * Two-cycle SRAM bank path (`3b`): `dmem_bank1/A_DOUT[54]` (3.155 ns) → `tasRaw[22]`, slack −0.470 ns at 4.0 ns (**447 MHz** ceiling).

Next: pull `redirectValid` out of `rasBase`'s 8:1 read (reload `ras` from `cRas` cleanly on `rValid`), mirror `exFa` for branch zero/eq → `redirectTarget`, and decouple `ringHead → pq`; then move to decoupled `sramDiv` + coherent L0 buffer (row 43) to break the 447 MHz SRAM cap.
