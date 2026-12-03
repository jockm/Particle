# Road to GHz

**The goal: a GHz-class Particle core at 45 nm** (535, December 2026). One Particle core with its local memory, measured with OpenROAD at Nangate45 with SRAM macros (FakeRAM45, reads taking 2 cycles), at **1 GHz or more**, with its area tracked alongside. That is the first milestone, not the last: after it come the other two nodes (below: 130 nm, where MR4 is pushing for 800–900 MHz, and 7 nm, several GHz) and many such cores on one die.

## Three nodes

Particle is measured at three process nodes (570), as MR4 is:

| Node | ORFS platforms | Stands for | MR4 today | MR4 is pushing for |
|---|---|---|---|---|
| 130 nm | `ihp-sg13g2` and `sky130hd` (573: both, as MR4) | what can be made fairly cheaply | over 500 MHz (`ihp-sg13g2`) | 800–900 MHz |
| 45 nm | `nangate45` | where a core crosses a GHz | about 1.5 GHz | |
| 7 nm | `asap7` | aspirational | near 3 GHz | |

Particle is to get there too.

**Each memory is one macro's worth** of the node's SRAM (572), 32 bits wide, so no bank multiplexer sits on the read path; a design that needs more can add macros or a cache later (row 18):

| Platform | The GHz core's memories (each) |
|---|---|
| `nangate45` | one `fakeram45_1024x32`: 4 KiB |
| `ihp-sg13g2` | two `RM_IHPSG13_1P_1024x16_c2_bm_bist` side by side (bits 15:0 and 31:16, each with its half of the bit mask): 4 KiB |
| `sky130hd` | one OpenRAM `sky130_sram_2kbyte_1rw1r_32x512_8`, writes on its read-write port with the byte mask and reads on its read-only port: 2 KiB (`make asic-sram-fetch` downloads it) |
| `asap7` | four `fakeram7_2048x39`, one per byte lane, 8 of each one's 39 bits used: 8 KiB. No FakeRAM7 macro has a write mask and the core writes bytes and halfwords (575a); a lane takes part only in a read or a write to its byte |

**The 130 nm SRAMs are slow.** IHP's macro takes about 4.25 ns from clock to data, and the OpenRAM one is similar in practice. A core that gives the macro one of its cycles, as the GHz core does (reads take two cycles: the macro's, then a register), is held near 200 MHz there whatever its logic can do. MR4 hit the same wall (200 MHz) and got past it by clocking the SRAM at a fraction of the core's clock (`sramDiv=4`, four core cycles a read) behind a 16-word flop buffer, at 21% more cycles; at 7 nm it uses `sramDiv=2` to keep its FakeRAM off the critical path. For Particle the baselines come first, measured as they are (574a), with `make asic-paths` showing the core's own worst paths; making the read latency a core parameter is a separate, measured step after them (row 36).

Run with `make asic-baseline ASIC_CORE=ghz ASIC_PLATFORM=ihp-sg13g2` (or `sky130hd`, `asap7`; `ASIC_CORE=ghzfull` for every option); the 130 nm target is 2.0 ns, the 7 nm one 400 ps.

**All four at once** (581): `make asic-sweep ASIC_CORE=ghzfull` runs each node in turn (clean, baseline, paths; `ASIC_SWEEP_PLATFORMS` to choose) and writes one summary, `build/asic/sweep-ghzfull-base.txt` (`-r3` with `ASIC_READ_CYCLES=3`): a table of fmax, register-to-register fmax, area, power and routing violations, then each run's report and worst register-to-register paths. A sweep takes one to two hours, so it is a check-in after a major change; work in between is measured on one node. `make asic-report` also shows the register-to-register fmax once `make asic-paths` has run, because the I/O ports' paths are timed against an ideal outside clock and can make the overall fmax look worse than the core is (as on `asap7`).

## Priorities

**Particle, then Parcore, then firmware** (535–539, restated at 569):

1. **Particle comes first: the core, and what many cores need.** Particle is much larger than Parcore. The same core is meant for a single Parcore of five or six cores and for a machine of millions of them (16 million Particles is not out of scope), for ParticleMan, I/O controllers and dedicated computation. So a change to the core is judged by what it does for Particle code in general: its clock and area at Nangate45, its cycles per instruction on core-level benchmarks (Particle programs, not Parcore's firmware), and, for many cores, its area, power and core-to-core communication.
2. **Parcore comes second.** It is one program among many that Particle runs, and its speed follows from the core's: its effective MHz (`make parcore-profile`) is the core's clock over the cycles per RISC-V instruction. Parcore's design isn't fixed either: the current one (each RISC-V pipeline stage a Particle core running firmware) came from an earlier discussion, and other plans for RISC-V speed (a JIT, among others) depend on Particle being as fast as it can be.
3. **Firmware comes last.** Tuning Parcore's firmware (scheduling for the core's latencies, and the like) waits until the core work at hand is done. It is never a reason to put off making the core faster.
4. **The FPGAs** (the Pano Logic G2, the ULX3S) are where we check that things work, not targets to tune for.

**Choosing the next step:** ask what makes Particle faster, smaller or better at scale for every program, not what helps one program (Parcore's profile included). Parcore's numbers can confirm a core change; they don't choose it.

**How we work:** measure everything in ASIC terms, as MicroRISC4 (MR4) did; take big swings, and revert what doesn't work (MR4 added pipeline stages more than once); keep each change checkable by the differential ISA test against psim.

## Where we are (December 2026)

| | |
|---|---|
| The GHz core (`ParticleGhzCore`, step B) | Seven stages (IF1, IF2, ID, EX, MEM1, MEM2, WB), separate single-port instruction and data memories (FakeRAM45, reads taking two cycles), the whole ISA. Lean options (Parcore core 1's): **998 MHz** at a 1.0 ns target, **1,032 MHz** at 0.95 ns; 57,289 µm² of which the two 4 KiB macros are 32,812; 39.4 mW. Every option: **946 MHz**, 75,943 µm², 51.3 mW. Costs in cycles: one instruction a cycle; a taken branch 3 bubbles (2 for `FBRA`/`BBRA` imm8); a load used at once 2; a multiply used at once 3 (row 29) |
| Today's core (`ParticleCpuCore`) | Kept for the FPGAs: four stages, a 1-cycle TCM. At Nangate45: 509 MHz (Parcore core 1's options), 436 MHz (every option) (row 28) |
| Parcore | `bench.S`: 57.5 cycles per RISC-V instruction on today's cores (1.74 effective MHz at 100 MHz); 70.2 on GHz cores, **14.2 effective MHz at 1 GHz** (`make parcore-profile-ghz-cores`) |
| Core-level benchmarks | `make bench-ghz` (570): twelve Particle programs on both cores. The GHz core takes 1.30 to 2.60 cycles per instruction (today's core 1.20 to 1.93) and is **1.87 times as fast** in time (geometric mean) at 946 MHz against 436. Its largest loss is taken transfers, up to 41% of its cycles (see [The benchmark set](#the-benchmark-set)) |
| Branch prediction | Step C (579, 582): a 16-entry branch target buffer and return stacks (`CpuConfig.btbEntries`). On `make bench-ghz` the GHz core takes **18.7% fewer cycles: 23% faster at the same clock** (geometric mean; up to 34% fewer on `memcpy` and `sum_array`). First Nangate45 run: **938 MHz** (946 without), 84,722 µm² (+11.6%), 62.3 mW, limited by a return-stack reload in the cycle a redirect was decided. That path is now gone; a rerun is next |
| Next | Branch prediction's Nangate45 rerun; then the next largest loss, results used soon after a load (now up to 31% of the cycles) |

## The benchmark set

`make bench-ghz` (570, row 34) runs the programs in `apps/bench` on today's core (`ParticleCpuCore`, with wide fetch) and on the GHz core (`ParticleGhzCore`, every option), in one Verilator model (`hdl/particle/bin/bench_cores.dart`; about 10 seconds for the set). Each program ends with `HALT` and leaves its results in registers: both cores' registers are checked against psim's, and psim gives the instructions run. It reports each core's cycles, cycles per instruction and time at its Nangate45 clock (today's core 436 MHz, the GHz core 946 MHz, both with every option; `--today-mhz` and `--ghz-mhz` change them), and where the GHz core's bubbles go. `BENCH_ONLY=name` runs one program. It also runs the GHz core's variants and reports their cycles against the GHz core's: reading in three cycles (row 36) and with branch prediction (row 30).

These are what a core change is judged by (see Priorities): Particle code in general, not Parcore's firmware.

| Program | What it exercises |
|---|---|
| `sum_array.asm` | a load used at once, a counted backward branch |
| `list_chase.asm` | pointer chasing: each load's result is the next address |
| `memcpy.asm` | memset and memcpy, as words through the pointer modes and as bytes |
| `crc32.asm` | CRC-32 bit by bit: shifts, a branch each way on each bit |
| `sort.asm` | insertion sort: data-dependent branches, loads and stores |
| `fib.asm` | recursive Fibonacci through `RCALL`/`RRET`: calls, returns, the stack |
| `interp.asm` | a bytecode interpreter dispatched with `JTBL`, as an emulator's inner loop |
| `matmul.asm` | 12 × 12 matrix multiply (`MULL` used soon after), then divides |
| `sieve.act` | Action: the sieve of Eratosthenes, primes below 600 |
| `hash.act` | Action: FNV-1a hashes of 24 strings: byte loads, multiplies, `MOD`, calls |
| `qsort.act` | Action: recursive quicksort of 120 words |
| `particles.act` | Action: 48 particles of a user-defined type moved by a method, 12 steps |

First results (December 2026):

| Program | Instructions | Today: CPI | GHz: CPI | Speedup (time) | GHz bubbles: taken | late | waits |
|---|---:|---:|---:|---:|---:|---:|---:|
| crc32 | 31,327 | 1.44 | 1.66 | 1.87× | 38% | 2% | |
| fib | 51,675 | 1.65 | 2.00 | 1.79× | 38% | 12% | |
| hash | 57,070 | 1.61 | 1.81 | 1.93× | 6% | 23% | 16% |
| interp | 21,145 | 1.93 | 2.60 | 1.61× | 41% | 21% | |
| list_chase | 25,358 | 1.68 | 1.87 | 1.95× | 28% | 19% | |
| matmul | 20,564 | 1.92 | 2.03 | 2.05× | 15% | 13% | 23% |
| memcpy | 57,417 | 1.71 | 2.18 | 1.71× | 34% | 20% | |
| particles | 76,754 | 1.48 | 1.74 | 1.84× | 14% | 24% | 5% |
| qsort | 92,766 | 1.40 | 1.51 | 2.02× | 14% | 17% | 2% |
| sieve | 93,519 | 1.39 | 1.52 | 1.98× | 15% | 19% | |
| sort | 73,934 | 1.20 | 1.30 | 2.00× | 16% | 8% | |
| sum_array | 18,484 | 1.72 | 2.19 | 1.70× | 34% | 20% | |

The geometric mean of the speedup is **1.87×**, against a clock ratio of 2.17: the GHz core takes about 16% more cycles per instruction. The bubbles are a share of the GHz core's cycles: **taken** is a control transfer's (3 cycles for a branch taken in EX, 2 for `FBRA`/`BBRA` imm8), **late** an instruction waiting in ID for a load's, a FIFO's, a multiply's or a divide's result, **waits** MEM1 holding (here the divides: `matmul`'s by 7, `hash`'s `MOD`). Register-relative branches waiting for their offset, an empty fetch queue and the rest came to under 1% everywhere.

What this says: taken transfers are the largest loss on most programs (up to 41% of the cycles), which is step C's target; results used soon after a load come next (up to 24%), then the divider where it's used.

## What MicroRISC4 shows

MR4 (github.com/jockm/MicroRISC4) is a 16-bit core with 4 registers, but its route to a GHz carries over:

| MR4 | Nangate45 |
|---|---|
| 4-stage core, memory mocked | 1.05 GHz |
| 4-stage core, 2 FakeRAM45 macros interleaved, 2-cycle reads (`memReadLatency = 2`) | 1.18 GHz |
| 5 stages (branch handling split from EX) and a 16-entry branch target buffer in fetch | 1.34 GHz, and 30% fewer cycles per instruction |

What to take from it (537: adapt MR4's work rather than start again):

* **Measure in ASIC terms from the start**, every change judged by OpenROAD (ORFS): with the memory mocked (the core's own limit), with FakeRAM macros at 1 and 2 cycles (a realistic system), and by the critical path in the max-path reports. Its ASIC tops, memory wrappers (`memory_factory.dart`, FakeRAM models and black boxes), ORFS configurations, constraints, preflight checks (`check_orfs_config.py`) and make targets are there to adapt.
* **Memory latency is part of the core's design:** a read-latency setting and a prefetch queue, with interleaved banks for fetch and data.
* **A fifth stage and branch prediction** raised the clock and cut the cycles per instruction together: the branch target buffer pays in the core's own pipeline, not only in Parcore.
* **Small structural tricks:** registered forwarding selects, pre-selected adder operands, one-hot hazard masks, replicated reset (with `keep_hierarchy`), hierarchical tiles for many cores. Its Engineering Playbook records the traps.
* Particle's 32-bit datapath and 16 registers cost more per stage than MR4's, but in-order 32-bit cores with 5–8 stages reach about 1 GHz at 40–45 nm: the width is not the obstacle, the work per stage is.

## The plan

| Step | What | How it's judged |
|---|---|---|
| A | **ASIC baseline.** MR4's ASIC setup adapted to Particle: an ASIC top for one core with its local memory, FakeRAM45 wrappers, the ORFS configuration and constraints, preflight checks and make targets. ORFS runs on the Windows machine in Docker (536). Measured three ways: memory mocked, FakeRAM45 at 1 cycle, at 2 cycles; the critical paths recorded | Every later step is measured against it |
| B | **The GHz core** (538b): a new core module with the same ISA and ports, beside today's core, which stays as it is for the FPGAs. Built in measured steps: a latency-tolerant memory interface and a fetch queue first; then stages split (two for fetch, decode, register read and forwarding, execute, memory, write-back), branches off the fetch-address path, a pipelined multiplier | Nangate45 Fmax and area at each step; the differential ISA test against psim at each step |
| C | **Branch prediction in the core:** a branch target buffer in fetch, as MR4's (rows 25 and 27's ideas belong here now) | Fmax and cycles per instruction |
| D | **The ISA's cost at a GHz, measured:** the pointer modes (`(++Rn)` writes two registers), R14 as the implicit destination, the shadow-bank exchanges, `MBOX` at any instruction boundary. Changed only where the numbers show it matters | Fmax with and without |
| E | **Many cores:** hardened tiles and the network on chip at 45 nm, as MR4's `mr4_tile` and mesh | Tile Fmax, area and inter-tile timing |
| F | **Beyond:** ASAP7 (7 nm) and several GHz | |

**Status:** A done (row 28). B done: B1 the lean core at a GHz, B2a the whole ISA, B2b Parcore on GHz cores (row 29). Before C: the core-level benchmarks (570, row 34, done) and the 130 nm and 7 nm baselines (571, row 35). Then C.

Parcore runs on whichever core is built, so its firmware work (rows 12, 22–24) waits behind the core work (see Priorities).

Background and the history of this road follow; the tracking table at the end holds every item.

---

## The larger goal

The ULX3S limits how many Particles a design can have, but the aim is systems of many Particles, from dozens and hundreds on one die to machines of millions (569), configured at boot for one job or another:

* Several Parcores side by side: a multi-core RISC-V system, or a RISC-V Parcore next to one emulating another architecture (a Pentium, say).
* "Spare" Particles as I/O controllers, or for dedicated computation.
* Inside a Parcore, techniques such as out-of-order and superscalar execution or an internal JIT; but the point is larger systems that are fast and flexible.
* **Small, lean Particles**, so that many fit: a lot of them on an FPGA, dozens to hundreds on an ASIC or a tiled design, with room left for a JIT and the other things we want to try. Speed must not be bought with size that stops this. With the register file in LUT RAM (364), one Particle core is about 6,800 LUTs on the ECP5 (8% of the 85F), and Parcore's five cores about 29,500 (35%), so the 85F holds about twelve cores: still too few. Each core's size, and what it can leave out, needs tracking alongside the cycle counts (item 19).
* **Each core's firmware stays in its own local memory**, for speed: the stage cores' hot loops must never wait on a shared memory. Large or shared data (a guest's memory) can live further away, behind caches (item 18).
* **A Parcore RISC-V somewhere near native RISC-V performance.** This is the hard target. A RISC-V instruction costs about 57 Particle cycles (down from 285 in November 2026), so closing that gap (dispatch, decode, hardware assists, perhaps translation) will take time, refinement and experiment. (Until December 2026 this came before the clock; now the core's speed comes first, 535.)

**ParticleMan.** Besides Parcore, Particle is to be the base of ParticleMan: both the name of a build of many Particle cores and of the OS it runs, like MicroRISC4's Mr4OS (clusters of 2–256 MR4 cores: core 0 runs the kernel and I/O, the others run applications, one of them with console input and output and others with output if wanted, each with a small resident program that loads programs and dispatches OS messages over the network), but more advanced. For the hardware that means small, lean cores (item 19), a network on chip with `MBOX` and broadcast for OS messages (item 15), and a small local memory per core for its resident program (item 18).

This shapes the items below: the network on chip and the `MBOX` redesign are what let many Particles be arranged at boot, and the firmware and ISA work is aimed at the per-instruction cost.

The conductor will have more jobs: a watchdog over the other cores, and a serial console on a second UART for loading new firmware and the like. Writing it in Action was tried (`conductor.act`) and wasn't practical yet: it needed more than 2 KiB and a multiplier. To revisit: Action with multi-line `asm` blocks, not just single `asm("...")` statements, and the conductor written in Action.

---

## Where we were (early December 2026, before step B)

| | |
|---|---|
| Particle core | 4-stage pipeline (F, D, E, W) with forwarding, wide fetch, a 1-cycle local memory (TCM); see `hdl_architecture.md` |
| FPGA clock | about 42 MHz on the ECP5-85F (nextpnr), 45.6 MHz on the Pano G2's Spartan-6 (ISE). It went from 17 to 40 MHz when the core was pipelined, and has barely moved since: the work since has cut cycles, not the clock period |
| At 45 nm | not measured. A rough projection from MR4's ratio (132 MHz on the ECP5, 1.05 GHz at Nangate45 with the memory mocked, about 8 times) puts Particle near 300–350 MHz: about 3 times short |
| Why | each stage does too much: D decodes, reads the registers and resolves branches into the fetch address; E forwards, runs the 32-bit ALU, decides branches and redirects fetch in one cycle; the multiplier writes back in one cycle; and every memory read is assumed to take one cycle, which an SRAM at 1 GHz can't do |
| Parcore | `bench.S`: 57.5 cycles per RISC-V instruction (285 in November 2026), 1.74 effective MHz with the cores at 100 MHz |

## Where we were (November 2026)

| | |
|---|---|
| Particle core | 4-stage pipeline (F, D, E, W) with forwarding; see `hdl_architecture.md` |
| Measured on the ECP5-85F | about 40 MHz Fmax (39.1–40.3 MHz across placements); the ULX3S runs it at 35 MHz |
| Before the pipeline | 16.9 MHz, single cycle |
| What limits it now | several paths at about 40 MHz each: D's decode and register read into the fetch address, E's ALU, forwarding and redirect, and the multiplier's output into write-back. Fixing any one alone doesn't help. |
| Parcore | four stage cores (IF, ID, EX, MEM) and a conductor, connected by FIFOs; every RISC-V instruction is many Particle instructions in each stage |
| Parcore on the ECP5-85F | 45% of the LUTs and about 34 MHz Fmax (run at 25 MHz on the ULX3S), with the FIFOs in block RAM; 65% and about 29 MHz before `RBASE` was removed |
| Biggest block in each core | the register file: 16 registers and 16 shadows in flip-flops since `RBASE` was removed, which took the single core from 12,427 to 9,137 LUTs and 2,763 to 1,734 flip-flops |

## What FPGA numbers tell us

The ECP5 is a slow, low-cost FPGA, and most of a critical path there is routing between LUTs. FPGA MHz don't translate reliably into ASIC GHz. What does carry over is how many gate delays fit in a pipeline stage. A common yardstick is the FO4 delay (one inverter driving four others):

* 1 GHz at 28 nm allows roughly 60–70 FO4 per cycle.
* 3 GHz allows roughly 20–25 FO4, including flip-flop overhead.

For scale, approximately: in-order cores with about 8 stages reach about 1.3–1.6 GHz at 28 nm; cores at 2.5 GHz or more there use 12–15 or more stages, branch prediction and carefully built SRAMs.

Our E stage (register read with forwarding, a full 32-bit ALU or shifter, the branch decision and the next fetch address, in one cycle) is probably 1 GHz-class work at 28 nm, not 3 GHz.

---

## What's stopping us

### 1. The Particle core does too much per stage

* **Fetch to decode:** the block RAM output goes straight into decode; there's no instruction register between them.
* **Decode:** D decodes, reads the register file and resolves the unconditional branches into the fetch address in one cycle.
* **Execute:** E holds the whole ALU, the forwarding muxes and the redirect logic.
* **Branches:** there's no prediction. A taken branch costs 1–2 cycles now, and would cost 4–8 in a deeper pipeline.
* **ISA features that are hard to pipeline:**
  * The shadow-bank exchanges (`XCHG`, `XCHGALL`, `XCHGMOST`) force a refetch. (`RBASE`, which also remapped every register read, has been removed.)
  * R14 is the implicit destination of every imm8 operation, which creates dependencies the program didn't ask for.
  * `MBOX` is taken at any instruction boundary.

  None of these is fatal, but each costs a pipeline stall or a mux on the critical path.

### 2. Parcore's throughput is set by software, not the clock

Each RISC-V instruction becomes many Particle instructions in each stage: core 2's dispatch is a chain of compare-and-branch, and FIFO traffic, epoch checks and scoreboarding come on top. Measured on the demo guest (`apps/riscv/hello.S`, in simulation): its main loop, 18 RISC-V instructions with two branches, takes about 3,800 Particle cycles a pass, and printing a character (7 instructions, including a call and a return) about 2,190: roughly 200–300 Particle cycles per RISC-V instruction. Even at 3 GHz that would be roughly 10–15 RISC-V MIPS, slower than a plain single-issue RISC-V core at a few hundred MHz. A faster clock makes the cost cheaper but doesn't change the ratio; the per-instruction software cost is what has to come down.

### 3. The memory and system design only works on an FPGA

* **Memory:** each core runs from a small private TCM with single-cycle synchronous access. There are no caches, no shared memory hierarchy and no DRAM path.
* **FENCE.I:** works by mirroring stores between two TCMs (core 3 to core 0), which doesn't scale beyond that pair.
* **Global signals:** the flush, the MBOX strobes and the conductor's reset lines are single-cycle signals that fan out across the chip.
* **Many cores:** need a real interconnect (a mesh or a ring) with flow control, coherence or explicit message passing, and a memory controller.
* **ASIC SRAM:** at multi-GHz, an SRAM access takes about a full cycle or more, so a one-cycle TCM becomes pipelined SRAM with 2–3 cycle loads.

### 4. Nothing measures the design in ASIC terms

Everything is tuned against an ECP5. Some structures would cost very differently in an ASIC: register files built from LUTs or flip-flops, memories initialised with `$readmemh`, read-first block RAM behaviour, and the reset style.

---

## What we might do (November 2026; replaced by [The plan](#the-plan))

### Step 1: measure for an ASIC

The open-source OpenROAD flow can synthesise, place and route the Particle core against real cell libraries: Nangate45, SkyWater 130 nm, or ASAP7 (a predictive 7 nm kit). That gives an ASIC Fmax and the critical path in gate delays, which is the number that matters for this goal. It's cheap to set up next to the existing Yosys flow. It should come first, because every change below should be judged by it.

### Step 2: deepen the Particle pipeline, in measured steps

* An instruction register after fetch.
* A separate register-read stage.
* Execute split from the forwarding and redirect logic.
* A memory stage, with 2-cycle loads.
* Write-back.
* Make the register file smaller still: it is in flip-flops, 16 registers and 16 shadows. LUT RAM, or fewer shadows, would help both area and the read path.
* Branch prediction alongside: backward-taken/forward-not-taken first, then a small branch target buffer. A CPU hint instruction may also help here.
* Remove `RBASE` (done): nothing uses it, and a 15-register window can't show three arbitrary guest registers at once, so it doesn't help emulate 32-register architectures. Guest registers live in memory (core 1's zero page), as emulators usually keep them. If more fast storage is ever needed, Thumb-style high registers reachable only through moves would avoid remapping every read.
* Use the block RAMs' output registers on the FPGA. This adds a cycle to fetch and loads, so it needs measuring.

### Step 3: cut Parcore's per-instruction cost (or change Parcore)

Roughly in order of effort:

* **Use the instructions Particle already has.** The stage firmware uses none of `JTBL` (jump-table dispatch), `BEXTR` (bit-field extract) or `DIV`/`MOD`. Core 2 picks each operation with chains of compare-and-branch (144 long jumps) and divides in software (`_udiv_calc`, about 32 loop iterations); core 1 extracts RISC-V fields with shift-and-mask sequences. Rewriting them with `JTBL`, `BEXTR` and `DIV` needs no ISA change and is probably the biggest gain available. Agreed (337): the first step after end-to-end Parcore, measured stage by stage.
* The new Particle instructions in [Particle ISA additions](#particle-isa-additions), especially the 2-word branches and the immediate `BEXTR`.
* FIFO-to-register paths that skip the explicit `FIFO.R`.
* More than one core per slow stage, such as two EX cores taking alternate instructions (proposal 04 points this way).
* Hardware decode for the common RISC-V formats, with firmware handling the rest. This is the biggest step and trades away some flexibility.
* Or a different Parcore design altogether, if one serves the goal better.

**Measure first.** Before choosing, instrument the Verilator runs to count, for each stage core, the cycles spent working versus waiting on a FIFO, and how long dependent instructions wait. That shows which stage limits Parcore and whether the dependency round trip matters.

**SARF (proposal 02).** A hardware register file holding the guest's `x0`–`x31`, shared by the stage cores through dedicated ports, with a busy bit per register. It would replace core 1's software register file, in-flight counts and writeback handling.

* It could help with core 1's per-instruction bookkeeping, and with the dependency round trip: today a result goes core 2 → core 3 → `memToWb` → core 1 before a dependent instruction can use it, ALU results included.
* It doesn't help the conductor: the guest registers are already in core 1's TCM (`0x00`–`0x7F`), which the conductor can reach through its window.
* It's shared state between cores, against the CSP/transputer model Particles are meant for (cores coordinate over channels, with no shared memory), and it ties cores 1, 2 and 3 together. A register file shared by cores spread across a die is also hard to time at GHz.
* Cheaper options in the same spirit: send ALU results from core 2 straight to core 1 on a FIFO of their own instead of through core 3; add Particle instructions that make core 1's bookkeeping cheaper.

### Particle ISA additions

Agreed (337, 338): one step after the firmware rewrite. Each touches the spec, the core, psim, pasm and its linter, and the Action compiler.

* **2-word branches**, with a signed 16-bit displacement in the second word, covering the whole TCM in either direction: `BRA disp16`, `BRA.Z/NZ/N/P Rr, disp16` (any register, not just R14), and `CALL Rl, disp16` (PC-relative, with link). Today a far jump is `LOAD16 R14, label` + `JMP R14, R0`: 3 halfwords and about 5 cycles, and a conditional one adds an inverted short branch around it. The stage firmware has 234 of them. The displacement arrives while the first halfword is in D, as for `LDI`, and E decides: about 3 cycles when taken. Free opcodes: `0xBC`–`0xBF`, `0xCC`–`0xCF`.
* **Compare-two-registers-and-branch**, `BEQ`/`BNE Rr, Rl, disp16`.
* **Immediate `BEXTR`**: a 2-word form with the position and length in the second word, from a source register that isn't overwritten, so a RISC-V field is one instruction.
* **`JTBL` strides**: the Rl field (ignored today, and written as 0 by pasm) gives the entry size: 0 two bytes (as now, a short branch), 1 four bytes (a 2-word branch to anywhere), 2 eight bytes and 3 sixteen bytes (a handler inline, like the trap table's slots). Only a shift of the index in the pipeline.
* **`WAIT` and `HALT`, and low power.** `WAIT` sleeps until an `MBOX` arrives from any core, keeping the core's state. `HALT` sleeps until reset: the conductor restarts the core through `RST_CTRL`, and may reload its TCM first, so a halted core could later be powered down completely. Asleep, the core's clock enable (and its block RAMs') is off on the FPGA, and its clock is gated on an ASIC, with only the `MBOX` and reset logic awake. A blocking `FIFO.R` can sleep the same way while it waits. The conductor gets a status bit per core (running, waiting, halted) and a way to send an `MBOX` to any core. In the pipeline both are a stall that only `MBOX` or reset ends.

  *Done (426–429): as above, with `WAIT` ending on a pending `MBOX` even when masked (like RISC-V's `WFI`), `CORE_STATE` at `0xF000_0028` (2 bits per core: running, waiting, halted, in reset) and the conductor's `MBOX`. Still to do: the clock enables and gating (with item 7), and a status for a core asleep in `FIFO.R`.*
* **The `MBOX` redesign**, all five parts:
  1. **R14:** trap entry writes the return PC into R14, destroying the interrupted code's R14 (a known issue in the spec; `lib/particle_runtime.asm`'s handler returns to interrupted code). An `MBOX` trap switches to the shadow bank in hardware, with the return PC in S14, and a new `RETI` swaps back and returns.
  2. **Masking:** `DI`/`EI`; an `MBOX` that arrives while masked waits until the core unmasks.
  3. **No lost messages:** today a newer `MBOX` replaces one not yet taken. A small queue of pending `MBOX`es, or a busy result the sender can check, as with `FIFO.TRYW`.
  4. **Any target:** `MBOX Rr, Rl`, with the target core in a register, instead of wiring fixed by configuration.
  5. **Scale:** carried through the interconnect as messages, a few cycles' latency, instead of a single-cycle strobe across the chip.

  Together: an `MBOX` is a message on a per-core interrupt channel, queued, maskable and addressed to any core. Its arrival traps, and the handler reads the value with `FIFO.R`, which also removes the memory write at trap entry (`MBOX_VALUE`).

  *Designed in [mbox_design.md](mbox_design.md) (398–409), which replaced parts of this: `EPC` and `RETI` instead of the shadow bank, and the value read from network-interface registers rather than with `FIFO.R`. psim implements all of it; the HDL implements it in steps 3a (the core, the queue, `ACK`/`NACK`, the registers, Parcore's redirect over the ring) and 3b (writable tables, `CONFIG`, broadcast). The masking instructions are `EI`/`DI` (409), covering every asynchronous trap.*
* **A per-core timer** (410), for multitasking in ParticleMan and for embedded programs: a free-running counter and a compare register in each core (or its network interface), raising an asynchronous trap on its own vector when the counter reaches the compare value. It is masked by `DI` like `MBOX`, returns with `RETI` through `EPC`, and is left out by a `CpuConfig` option. To be designed: where its registers live (beside the `NI_` registers at `0xFFFF_FF10` up is one choice), its vector, one-shot or periodic, and what happens when it and an `MBOX` are due together.
* Later, a static "likely taken" bit on the 2-word conditional branches could let D redirect early for loops.

Avoid, for the core's speed: instructions that write two registers, read three, or do a memory access and ALU work together.

### Step 4: design the multi-core system for scale

* Caches in front of the TCMs, or instead of them.
* **Memory (358, for later):** each core keeps its firmware in a small local memory, and the guest's memory moves to SDRAM.
  * Guest memory in SDRAM, behind an instruction cache in core 0 and a data cache in core 3, with one SDRAM controller shared through the network. FENCE.I becomes a cache invalidation, and the store mirror between cores 0 and 3 goes away. The particle package already has a cache subsystem and an SDRAM controller (`cache_subsystem_test.dart`, `sdram_controller_test.dart`), and MicroRISC4 has I/D caches with an SDRAM controller to compare with.
  * Firmware stays local, loaded at boot by the conductor (from flash, or from a reserved block of SDRAM): the stage cores' hot loops must not wait on a shared controller. A cache that is filled at boot and then locked is the same thing.
  * A Harvard split of each core's local memory (instruction memory on the fetch port, data memory on the data port, at different addresses) makes each memory smaller and single-ported. That matters most in an ASIC; the OpenROAD numbers (item 2) should decide it. It suits Parcore: core 0's guest image is already data to core 0, read with loads.
* **A network on chip (339)** instead of dedicated FIFOs, so any core can message any other. Dedicated FIFOs need on the order of N² for all-to-all, with wires that lengthen as the chip grows.
  * A router per core, linked to its neighbours: a ring first, a 2D mesh with more cores. Every hop is registered, so no wire crosses the chip.
  * Packets: a header (destination core, destination channel, type: data or `MBOX`) and the data word.
  * A network interface per core holds the receive buffers for its input channels (block RAM), so `FIFO.R`, `FIFO.STAT` and `FIFO.TRYR` still work locally.
  * Each core has a channel table, set up by the conductor, mapping its local channel numbers to (destination core, destination channel). Firmware still writes "my channel 2", so Parcore's stage firmware needn't change.
  * `MBOX` is a priority packet type on the same network: the `MBOX` redesign above.
  * Costs: 1–2 cycles per hop; credit-based flow control, so nothing is dropped ("full" becomes "no credit", and checks like "fewer than 128 words" change meaning); deadlock avoidance (fixed routing order, `MBOX` packets kept apart from data); routers of a few hundred LUTs each.
  * In order with fixed routes, which Parcore depends on.
  * Steps: (1) the channel table and network interface over today's direct links, with nothing behaving differently; (2) a ring of routers; (3) `MBOX` as packets; (4) a mesh when the core count calls for it. psim already routes channels from a JSON configuration, so it can model the latency first.
  * The design note: [noc_design.md](noc_design.md) (packet format, flow control, flush, the channel table, what `FIFO.STAT` reports), for agreement before any code.
* Message passing as the main model; Particle's FIFOs and `MBOX` already lean that way.
* One place where coherence is defined; FENCE.I becomes a cache operation.
* SARF and the conductor fit here.

### Step 5: keep the hardware description portable

* Synchronous resets.
* Memories behind wrappers that can become SRAM macros.
* No FPGA-only primitives in the core.
* Eventually, clock gating and test (DFT) hooks.

---

## Tracking

| # | Item | Status |
|---|---|---|
| 1 | End-to-end Parcore running on the ULX3S | Done; and on the Pano Logic G2 (493–510), the primary FPGA board for now |
| 2 | ASIC measurement with OpenROAD (Nangate45, SKY130 or ASAP7) | Now row 28 (step A of the plan) |
| 3 | Deeper Particle pipeline and branch prediction | Now rows 29 and 30 (steps B and C) |
| 4 | Remove `RBASE`: 16 registers plus 16 shadows, keeping `XCHG`/`XCHGALL`/`XCHGMOST`; `0xD3`/`0xD4` become illegal. Touches the spec, the core, psim, pasm and its linter, and the tests. Thumb-style high-register moves (`MOVHI`/`MOVLO`) only if a need is shown | Done: the single core went from 12,427 to 9,137 LUTs, Parcore from 53,758 to 37,678 LUTs and from 28.8 to 33.8 MHz. `0xD3`/`0xD4` are reserved for the coming ISA additions (346) |
| 5 | Parcore per-instruction cost, or a different Parcore design | Not started |
| 6 | Caches, interconnect and memory controller for many cores | Not started |
| 7 | Portable hardware description (resets, SRAM wrappers, no FPGA primitives) | Not started |
| 8 | ROHD 0.7 migration (after the conductor work) | Done (455–459): ROHD 0.7.5 (`dumpSystemVerilog` for `generateSynth`, `concat`/`rconcat` for `swizzle`/`rswizzle`, `mux<Logic>` where both inputs are constants), Dart SDK `^3.6.0` everywhere, `lints` dropped (unused), every `pubspec.lock` committed (`make deps-upgrade`, `make deps-outdated`), and the VS Code extensions on current tools (Node.js 22, VS Code 1.91) |
| 9 | Measure each Parcore stage's busy and waiting cycles, and dependency waits | Done: `make parcore-profile`. Baseline on `apps/riscv/bench.S`: 285 cycles per RISC-V instruction; core 1 (ID) is the bottleneck, running 77% of the time with 23% bubbles, while core 2 waits 64% and core 3 82% |
| 10 | SARF, or a cheaper alternative (such as an EX-to-ID result FIFO), decided from 9's numbers | Not needed for now (361): a fast path in core 3 for ALU results (firmware only) took `bench.S` from 83.5 to 75.5 cycles per RISC-V instruction, and core 1's waits for results from 16.6% of its time to 1.1%, so a direct core 2 → core 1 channel would now gain little. To look at again if the result latency grows |
| 11 | Smaller register file (shadow banks) | Part of 19 (364): the register file in LUT RAM |
| 12 | Stage firmware rewritten with `JTBL`, `BEXTR` and `DIV` | In progress (337), one package per core; the core 1 to core 2 packet may change (350). Core 1 done: `bench.S` went from 285 to 163 cycles per RISC-V instruction. Core 2 done (operation numbers in control-word bits 31:24, one `JTBL`, hardware divide): 121 cycles. Core 2 now runs 20% of the time and core 1 about 80% with 17% bubbles: core 1 is the limit again. Core 1 second pass (353a: hot paths fall through, a 128-entry `JTBL`, a shorter retire): 111.5 cycles. Decoding moved to core 0, with static branch prediction there (353 b + c; core 0's TCM 16 KiB, 358): 87.8 cycles, 3.2 times faster than the 285 at the start. Core 1 now waits about 15% of its time for results, so the result latency through cores 2 and 3 is the next limit (item 10); A return-address stack in core 0 (359b) predicts returns: the calls phase went from 98 to 84 cycles, and the whole benchmark to 83.5. Core 3's fast path for ALU results (361): 75.5. Core 1 is the limit again, running about 80% with 19% bubbles. Third round (460–464), a package per core. Core 1: its register file 8 bytes a register, the value and its writes in flight, reached with one pointer (core 1 built with the pointer modes, +360 LUT4s), core 0 naming registers by 8r and core 3 its writebacks the same way, the classes inline in a 16-byte `JTBL`, one writeback retired per loop: 66.9 cycles; core 1 now finds no packet waiting on about half its loops, so core 0 is the limit. Core 0 (with rows 25 and 26, 465–471): the queue's room checked once at the top of the loop, the store mirror drained only while the queue is full, each instruction's tail inline (advancing the PC itself instead of through R15), and core 2 checking core 3's room before forwarding (core 3 can now wait on the mirror): 63.5 cycles, and core 1 the limit again (its bubbles: loads 82k cycles, taken branches and jumps 114k, 2-word instructions 15k; rows 25–27) |
| 13 | Particle ISA additions: 2-word branches, compare-and-branch, immediate `BEXTR`, `JTBL` strides, `WAIT`/`HALT` | Agreed (337): after 12. Designed (420–433), in three packages. Package 1 done: `BRA`, `BRA.Z`/`NZ`/`N`/`P`, `RJUMP label, Rl`, `BEQ`, `BNE` and `LEA` (`CpuConfig.enableLongBranches`, pasm and psim `--no-long-branches`), with `JUMP`, `JUMP.cc` and `RCALL` using them; 3 cycles taken, 2 not, against 5 for `LDI R14` + `JMP`. Parcore: 75.7 cycles per RISC-V instruction (77.2 before; 76.0 from `JUMP` alone, then core 2's SYSTEM/CSR path rewritten with `BEQ`/`BNE` and core 0's calls with `RJUMP`); cores 0 and 2 have them (about 160 LUT4s each), cores 1 and 3 and the conductor don't. Package 2 done: `BEXTR`/`SBEXTR Rr, Rl, pos, len` (`0x8D`, `CpuConfig.enableImmBextr`, psim `--no-imm-bextr`) and `JTBL Rr, 4`/`8`/`16`; the stage firmware's field and immediate extraction rewritten with them: 70.6 cycles per RISC-V instruction (75.7 before), about 140 LUT4s per core, 39.6 MHz. Package 3 done: `WAIT` (`0xEA`) and `HALT` (`0xEB`) (`CpuConfig.enableWaitHalt`, psim `--no-wait-halt`), the conductor's `CORE_STATE` register (`0xF000_0028`) and its `MBOX` to any core; sleeping is a stall for now (clock enables and gating with item 7). Item 13 is done |
| 14 | `MBOX` redesign: R14 and `RETI`, masking, no lost messages, any target, through the interconnect | Done: designed in [mbox_design.md](mbox_design.md) (398–412, 418); in psim, and in the HDL as steps 3a and 3b. `MBOX.ON`/`MBOX.OFF` renamed `EI`/`DI` (409). Redirect over the ring: 77.2 cycles per RISC-V instruction (77.0 before) |
| 15 | Network on chip replacing the dedicated FIFOs | Agreed (339): design agreed (374–380), [noc_design.md](noc_design.md); step 1 done (385–389): a network interface per Parcore stage core over direct links, nothing behaving differently; step 2 done (392–397): the one-way ring in psim and the HDL, Parcore at 77.0 cycles per instruction on it; step 3 done (`MBOX`, `CONFIG` and broadcast as packets, with 14) |
| 16 | Conductor: watchdog over the cores; console on a second UART for loading firmware | Done in simulation (436–445, 448–453; not yet tried on a board): a 4 KiB conductor TCM (8 KiB since 453), a cycle counter (`CYCLES`), a stall detector, and a console (`pmon`: a text monitor and a framed binary loader on a second UART, row 0 of the ULX3S header) with a host tool of the same name. Two packages. Package 1 done: the 4 KiB TCM, `CYCLES`, `CORE_PC`, `ACTIVITY` and the watchdog (446), with core 0 asleep in a `WAIT` at the end of a program (447; not `HALT`, which would take no redirect `MBOX`). Package 2 done: `pmon` on `gp[0]`/`gp[1]` (the console UART with a 16-byte receive FIFO, reads of a held core's TCM, the text monitor, frames `H`, `G`, `W`, `R`, `S` and `B`, and `apps/tools/pmon` with `load`, `status` and `console`; see [pmon](pmon.md)). Then flash writing (448–453), off by default: `PARCORE_REAL_FLASH=1` boots from the board's flash through `USRMCLK`, and pmon's `E` and `P` erase and program it (`F` reads it in any build), tested against a writable `SpiFlashRom`; the conductor's TCM is now 8 KiB |
| 17 | Action: multi-line `asm` blocks; then the conductor in Action | Not started |
| 18 | Memory: guest memory in SDRAM with caches in cores 0 and 3; firmware in small local (perhaps Harvard) memories (358) | Not started; core 0's TCM grew to 16 KiB for now |
| 19 | Lean cores: a size budget per core, reported with every build; options to leave out what a core doesn't use (the shadow bank, the multiplier and divider, FIFO channels); the register file in LUT RAM instead of flip-flops | In progress (362a). Measured: a core is about 7,300 LUT4s and 1,300 flip-flops without the multiplier and divider: register file 2,605 LUT4s and 960 flip-flops (36%), ALU 1,776 (24%), the rest of the core 2,884 (40%); the five cores are 93% of Parcore's LUT4s. Agreed order: `make parcore-size` and `make ulx3s-size`, with device totals printed by every bitstream build (363, done); the register file in LUT RAM, with a bank bit per register for the shadows and R14 in flip-flops (364, done: the register file went from 2,605 LUT4s and 960 flip-flops to 381 LUT4s, 83 flip-flops and 32 LUT RAM cells; a stage core from 7,265 to 4,797 LUT4s, and Parcore from 39,544 to 27,665 (nextpnr: 38,560 to 29,480 LUT4s, 7,871 to 3,506 flip-flops, 32.5 to 36.4 MHz; the single core 9,137 to 6,815 LUT4s, about 40 to 42.4 MHz); no cycle cost, except 16 cycles to clear the registers after reset); one shared rotator and comparator in the ALU (365, done: the ALU went from 1,776 to 1,207 LUT4s in the core, a stage core from 4,797 to 4,228, Parcore 28,157 logic cells at 37.2 to 38.1 MHz over two seeds; no ISA or cycle change); sharing in the rest of the core: one adder for E's PC-relative branch targets (it had eight, feeding a 26-way mux), one for D's `FBRA`/`BBRA` target, one for the pointer modes' `± size` (366a, done: in Parcore a stage core's own logic went from 2,640 to 1,847 LUT4s and from 248 to 105 carry cells, a stage core from 4,228 to 3,435 LUT4s, Parcore from 28,157 to 21,941 logic cells and to 39.97 MHz; no ISA or cycle change); leave-out options (366b, done): `enablePointerModes`, `enableSubword`, `enableMboxReceive` and `enableShadowBank` in `CpuConfig` and psim, set per Parcore core to what its firmware uses; the stage cores went from 3,435 to about 2,920–3,120 LUT4s (the register file without its shadow bank from 381 to 153), core 2 from 4,180 to 3,410. Then the ALU's rotator as five `(* keep_hierarchy *)` stage modules (384): the ALU from 1,207 to 1,024 LUT4s, a stage core to about 2,740. Held as an option (369): Yosys's `-nowidelut`, which stops it building wide multiplexers from `PFUMX`/`L6MUX21`; on Parcore it gave 13% fewer logic cells for about 2 MHz less Fmax on average. 364 and 365 together should bring a core to about 4,500 LUT4s, about 17 cores on the 85F |
| 20 | CRC instructions in the ISA (a CRC-16 or CRC-32 step per byte or word), for loaders, network packets and storage | To discuss, later |
| 21 | `CPUINFO`: an instruction reporting the core's identity and features | Done (511–518): `CPUINFO Rr, Imm4` (`0xEC`), in every core: the ID ("PART"), version, core number, local memory, clock in kHz, FIFO counts and one bit per optional feature (particle_spec.md §4.10). The conductor's watchdog times its polls by `CLOCK_KHZ` |
| 22 | A decoded-instruction cache in core 0: packets kept by guest PC, so a loop's instructions are decoded once (core 0 has about 6 KB of its TCM free) | Later (463) |
| 23 | A Particle instruction that extracts the RISC-V immediates (I, S, B, U, J), with the CRC instructions and `CPUINFO` (20, 21): today a branch's or `JAL`'s takes core 0 12–13 instructions | Later (463) |
| 24 | Give some of core 1's work to cores 2 and 3, which are idle 65–72% of the time | Later (463) |
| 25 | Loads without a bubble: the instruction after a load may run while the load's data is written (`enableLoadOverlap`, a second register-file write port) | Built and tested (465, 466, 470), but off on every core for now (472). On cores 0 and 1, with core 1's loads reordered, `bench.S` went from 63.5 to 59.9 cycles per RISC-V instruction (core 1's bubbles from 211k to 176k cycles from the hardware alone), for about +580 LUT4s (nextpnr); but the critical path moved into core 1's E stage, and the clock averaged 37.7 MHz against 40.0 over three place-and-route seeds, so the time per instruction came out the same (1.59 µs). To try again after 26 and 27. Forwarding the data into that instruction too (466c) gave 60.0 cycles but 32.8 MHz |
| 26 | Wide fetch: two halfwords a cycle from the two TCM banks, so the 2-word instructions take one cycle (they cost core 0 about 105k cycles on `bench.S`) | Done (467, 471, 520–523): `enableWideFetch`, on in Parcore's four stage cores and the conductor and in `ParticleSingleCoreTop`; `CPUINFO CAPS0` bit 10. `bench.S` went from 63.5 to 59.8 cycles per RISC-V instruction (940,389 to 886,005 cycles; core 0's bubbles from 28.7% to 20.9% of its cycles). Bank 0's address comes from the core, chosen alongside the fetch address from adders on the fetch PC: with an incrementer in the memory instead, the carry chain came after the fetch-address mux, and the single core fell from 44.8 to 39.9 MHz (nextpnr, 3 seeds) and Parcore from 39.35 to 38.0 (5 seeds). As built: Parcore 39.8 MHz over 5 seeds (+963 LUT4s), so the time per RISC-V instruction went from 1.61 to 1.50 µs (7% faster); the single core 42.4 MHz (+150 LUT4s) |
| 27 | Cheaper taken branches and jumps (decided in E, 3 cycles; about 114k of core 1's cycles on `bench.S`) | In progress (525–528). Measured with `make parcore-profile-branches`: on `bench.S` core 1 had 193k bubbles, 97k after taken branches and jumps (`JTBL` 30k, conditional 47k, unconditional 35k) and 81k after loads. Step 1, firmware: the conditional branches taken most of the time turned round, the rare case out of line (core 1's write-back check, core 0's `_h_op` and `_apply_mirror`, core 3's cancel check): core 1's bubbles fell to 177k and core 3's from 49k to 42k, but `bench.S` only went from 59.8 to 59.5 cycles per RISC-V instruction. About half of core 1's packets wait for a register write in flight, so the round trip through cores 2 and 3 sets the pace rather than core 1's own cycles. `make parcore-profile` now measures that round trip (530): 61.8 cycles on average (median 49): waiting for core 2 3.2, core 2 21.9, waiting for core 3 11.3, core 3 12.2, waiting for core 1 13.2. Step 2, firmware (529): core 2's jump table holds the short operations inline (8-byte entries), core 3's every memory operation (16-byte entries), so neither branches on to a handler: core 2's part 21.9 to 19.9 cycles, `bench.S` 59.5 to 58.7 cycles per RISC-V instruction. Step 3, firmware (531, 532): core 2 checks exToMem's room at the top of its loop, while it waits for a packet, rather than before forwarding; core 3 sends an ALU result's writeback before reading the packet's last two words. Core 2's part 19.9 to 16.9 cycles, core 3's 12.0 to 10.0, the round trip 61.1 to 59.6; `bench.S` 58.7 to 57.5 cycles per RISC-V instruction, 1.74 effective MHz at 100 MHz. Tried and dropped (533): core 1 retiring every waiting writeback at once, in its stall loop (58.1 cycles: draining costs more than the checks it saves) or at the top of its main loop (57.6: no change). A writeback waiting for core 1 is one nothing needs yet; one an instruction waits for is taken as soon as it arrives. Parked (539): the branch target buffer moves into the GHz core (row 30); Parcore firmware work goes on second in priority |
| 28 | **Step A: the ASIC baseline.** MR4's ASIC setup adapted (537): an ASIC top for one Particle core and its local memory, FakeRAM45 wrappers, ORFS configuration and constraints, preflight checks, make targets; ORFS in Docker on the Windows machine (536). Measured with the memory mocked, and FakeRAM45 at 1 and 2 cycles | In progress (540–542). Today's core can't use single-port FakeRAM45 macros (it reads fetch and data every cycle), so its baseline is the core alone with its memory ports timed as `fakeram45_1024x32` answering in one cycle (0.309 ns clock-to-output, 0.050 ns setup): `make asic-preflight`, `make asic-baseline`, `make asic-report`, `make asic-clean` (`ASIC_CORE=single`, the full core, or `core1`, Parcore's lean stage core), adapted from MR4's `asic/mr4` and `asic/mr4_fakeram`. ORFS runs on the Windows machine. First results, at a 3.0 ns target (so ORFS stopped optimising once that was met): the full core (`single`) **362 MHz** (2.76 ns), 35,566 µm², 8.2 mW, its worst path from the multiplier's operand register into a register-file write (the single-cycle multiply); the lean stage core (`core1`, no multiplier or divider) **446 MHz** (2.24 ns), 16,181 µm², 3.9 mW, its worst path from E's instruction register to `fifoPopEn`, an output with 20% of the period allowed for the network interface. No violations in either. `make asic-paths` lists the worst paths, and `ASIC_VARIANT` keeps a run with a tighter target apart. A GHz needs 2.2 to 2.8 times this. The memory organisation for real macros (most likely separate instruction and data memories) is the GHz core's first question (row 29) |
| 29 | **Step B: the GHz core** (538b): a new core module, same ISA and ports, today's core kept for the FPGAs. A latency-tolerant memory interface and fetch queue, then the stages split, branches off the fetch-address path, a pipelined multiplier, each step measured on Nangate45 | In progress (543–551). **B1 built:** `ParticleGhzCore` (`hdl/particle/lib/ghz/`) with Parcore core 1's options (no multiplier, divider, shadow bank or MBOX receive). Separate instruction and data memories, each single-port and 32 bits wide (`ParticleSram1p`, a `fakeram45_1024x32` in the ASIC), reads taking two cycles. Seven stages: IF1 (the address from a register), IF2 (into an 8-halfword fetch queue), ID (decode into registered control: forwarding selects, two destinations, which results come late), EX, MEM1, MEM2, WB. Every redirect goes through one register; ID stalls only for a late result (a load, `TAS`, the FIFO reads and status) in EX or MEM1; only MEM1 holds the pipeline (a FIFO that's empty or full, `MBOX`, `TAS`, `WAIT`, `HALT`). The instruction window is `trapTableBase` to `imemBytes - 1`: a fetch outside it takes vector 14, and loads and stores in it use the instruction memory (fetch waits; a store refetches what follows it). Costs in cycles: one instruction a cycle, 2-word ones included; 2 bubbles after a load used at once; 2 for `FBRA`/`BBRA` imm8 (decided in ID), 3 for a branch taken in EX; 1 more for a register-relative branch whose offset the instruction just ahead writes (554d). Tests: `ghz_isa_diff_test.dart` (every program in `test/isa`, the new `20_pipeline.asm` among them, and the random programs, against psim with `--no-multiplier --no-divider --no-shadow-bank --no-mbox-receive`) and `ghz_core_test.dart` (the window's fetch faults, the cycle counts). ORFS: `make asic-baseline ASIC_CORE=ghz` (two macros, 1.0 ns target). First result: **769 MHz** (1.30 ns), 56,418 µm² (the macros 32,812; the core's logic about 23,600), 1,374 flip-flops, 37.5 mW, no router violations: 1.5 times `core1` and 1.8 times the full core. Its 30 worst paths all ran from the queue head's register field through the hazard compares, the stall and the count of halfwords taken to the queue's own entries (about 0.65 ns to the stall, 0.48 after). So (552): the queue's next state is made for each count (0, 1, 2) in parallel and the stall picks one; the stall comes from registered one-hot masks of what EX and MEM1 write and which writes are late; each halfword is predecoded as it enters the queue (the A register, whether A and B are read, 2-word); and EX's registers load whenever the pipeline isn't held, `exValid` saying whether they hold an instruction. Second result: **896 MHz** (1.12 ns), 59,065 µm², 39.2 mW, slack −0.12 ns: the ID path gone, the worst paths now EX's, from the forwarding selects through the forwarding mux (its "no forwarding" term a NOR of the six selects) into the branch offset's chain of muxes and the branch adder (to the redirect register and `m1R2`), the ALU and the result select (`m1R1`), and the window compare (`m1InWin`). So (553): a seventh forwarding select, the register file's value, made in ID; one-hot AND-OR selects for the branch offset and the result, the offset's constant part (imm8, imm4, disp16, LEA) made in ID and already inverted for backward branches; and the window check as bit tests (the bits above `imemBytes` zero, one between it and `trapTableBase` set). Third result: **901 MHz** (1.11 ns), 58,852 µm², 39.0 mW, slack −0.11 ns: the same three kinds of EX path, now limited by the forwarding (about 0.25 ns) in front of the ALU, the branch adder and the address adder. So (554): ID forwards everything but the instruction just ahead's results into the operand registers, and EX only from MEM1 (three ways, not seven); the ALU's immediate goes into B in ID, and CLZ and BEXTR imm read Rl as A, so the ALU takes the operands straight; `ParticleAlu` rotates left as right by ~s and then by 1 (no negation; today's core gets it too); register-relative branches (`BRANCH`, `RJUMP`, `JTBL`, `FBRA`/`BBRA`.cc Rl) take their offset unforwarded, waiting a cycle when the instruction just ahead writes it; the window check is made in MEM1 from the registered address; a store through Rr == Rl takes the new pointer in MEM1; and loads read Rl as A, so the pointer is always A and its step a constant from ID. Fourth result: **969 MHz** (1.03 ns), 57,208 µm², 39.0 mW, slack −0.03 ns (total −0.43): the ALU, address and window paths within 0.01 ns; the worst the register-relative branch offset (`JTBL`'s shift decoded from `exRl` and buffered to 20 loads, the A/B select, the backward inversion) into the branch adder, to the redirect register and, through the odd-target mux, `m1R2`. So (555): ID registers a one-hot select of the register offset (Rr shifted 0 to 3, Rl, ~Rl), so EX makes the offset in one AND-OR with the constant part; and only absolute targets (`JMP`, `RETI`) can be odd, so `m1R2` takes theirs, not the adder's sum. Fifth result: **969 MHz** again (slack −0.03 ns, total −0.27), 56,820 µm², 38.4 mW: the branch paths gone, the worst all the ALU's shifter into `m1R1` (forwarding, the amount's XOR for left shifts, six rotate stages, the result) and `SBEXTR`'s sign fill (the s + len − 1 adder, a 32-way select of A). So (556): the left rotate's extra 1-bit stage goes first, on A, its select the operation; ID makes the rotator's amount already inverted for a left shift, and EX forwards it from MEM1's values inverted in parallel; ID makes `SBEXTR`'s top field index and len ≠ 0 (`ParticleAlu` takes all three as optional inputs); and EX writes its result to `m1R1` whatever happens, a trap's or fault's R14 chosen in MEM1. Sixth result: **890 MHz** (1.12 ns), 57,347 µm², 39.3 mW: the shifter's paths fixed (the worst EX path now −0.01 ns), but `SBEXTR`'s top index had been made from ID's B, which can be a load's value forwarded from the memory, and its adder on that path cost 0.12 ns; it's now made from the immediate itself. Seventh result: **998 MHz** (1.00 ns, slack −0.002 ns), 57,289 µm² (the macros 32,812; the core's logic about 24,500), 1,534 flip-flops, 39.4 mW, no router violations; about 30 endpoints within 0.02 ns (forwarding into the ALU, the branch adder and `m1R1`/`redirectTarget`, and the instruction memory into the predecode). At a 0.95 ns target (`ASIC_VARIANT=t95 ASIC_CLOCK_PERIOD=0.95`): **1,032 MHz** (0.97 ns), 57,729 µm², 41.6 mW. **B1 is done: a GHz-class lean Particle core at 45 nm**, 2.0 times `core1` on today's core (509 MHz) and 2.3 times the full core (436 MHz). The margin pass (splitting the forwarding selects, 557c) is left for later. **Parcore on it, estimated** (559, `make parcore-profile-ghz`: B1's costs applied to the counts of a run on today's core): on `bench.S`, core 1 stays the busiest, its own cycles 812k today and 1,033k on the GHz core (635k instructions; 139k bubbles after taken transfers, 244k after late results used at once, 15k before register branches): 70 to 73 cycles per RISC-V instruction (57.5 today), **14 effective MHz at 1 GHz** (1.74 today at 100 MHz). Core 0: 852k to 1,024k (244k after taken transfers, its `JTBL` dispatch and loops); core 2: 370k to 425k; core 3: 283k to 327k. The bubbles worth most: core 1's FIFO results and loads used at once (`FIFO.TRYR`, `FIFO.STAT`, `FIFO.R`, its `LD32`s), all firmware scheduling; then taken transfers on cores 0 and 1 (step C). **B2a built** (561–565): the whole ISA. The multiplier is pipelined over EX (operands), MEM1 (radix-4 Booth rows, four levels of carry-save adders) and MEM2 (two more levels and the adder), its result going to WB: 3 bubbles when used at once, 2 with one instruction between, 1 with two. The divider (`ParticleDivider`, one bit a cycle) works in MEM1, holding the pipeline. `XCHG`, `XCHGALL` and `XCHGMOST` wait in ID until nothing is in flight and swap there. An `MBOX` trap is taken in ID once EX is empty (`EPC` the instruction in ID), or abandons an instruction stalled in MEM1 (an empty `FIFO.R`, a `FIFO.W` or `MBOX` that can't be sent, a divide; `EPC` its PC, past it for a `WAIT`); a `WAIT` ends when an `MBOX` waits, masked or not. Loads from `NI_MBOX_VALUE` and `NI_MBOX_SOURCE` are answered in the core; other addresses from 0xF000_0000 go out on an I/O port. A store into the window now refetches only when it hits code already fetched (the instruction in EX, or the stream from the queue's head to the fetch address), so data in the window costs only the fetch's lost cycle (566). Tests: the differential test runs every program and random program twice, with B1's options and with every option; `ghz_core_test.dart` adds the multiply's bubbles, a store away from the code, `MBOX` traps (taken in a loop, abandoning a `FIFO.R`, ending a `WAIT` masked and unmasked), the `MBOX` registers and the I/O port; `ghz_multiplier_test.dart` checks the multiplier's rows against products. ORFS: `make asic-baseline ASIC_CORE=ghzfull`. **B2b built** (567): `ParcoreTop(ghzCores: true)` puts `ParticleGhzCore` in cores 0 to 3 (the conductor stays today's core), each with its instruction and data memories, the image in both (`ParticleSram2p`, for Verilator); `make parcore-profile-ghz-cores` measures it. **On `bench.S`: 70.2 cycles per RISC-V instruction, 14.2 effective MHz at 1 GHz** (a0 matching the reference model), within the estimate's 69.8 to 73.2 (559), against 57.5 cycles and 1.74 effective MHz at 100 MHz on today's cores: 8.2 times the speed at 10 times the clock. The writeback round trip is 70.9 cycles (59.6 today). Core 1's bubbles: 261k after non-branch instructions (its `LD32`s 90k, `FIFO.TRYR` 63k: results used at once), 135k after taken transfers; core 0's: 260k after taken transfers (`JUMP` 64k, `JTBL` 48k, `FBRA.NZ` 47k), 78k after `FIFO.STAT`. Next: the core-level benchmarks (row 34, done), the 130 nm and 7 nm baselines (row 35), then step C (row 30); firmware scheduling for the GHz core's late results (560b) waits behind the core work (569) |
| 30 | **Step C: branch prediction in the core:** a branch target buffer in fetch, as MR4's | Built (582): `CpuConfig.btbEntries` 16. A direct-mapped buffer looked up with the fetch address (tag, the halfword the transfer ends in, target, return and call bits, a 2-bit counter) sends fetch to a predicted target the next cycle, no bubbles. The fetch queue marks the halfword a prediction was made at, and a 4-deep queue holds the targets for ID, which takes the target as the next PC. EX checks the direction (a wrong one costs 3, as a taken branch did); MEM1 checks the target from registers (a wrong one costs 4). Two 8-entry return stacks: fetch pushes and pops the speculative one, the committed one follows calls and returns leaving EX and reloads the speculative one on every redirect. Any store into the window clears the buffer; ID refetches past a mark on an instruction that is no transfer. Without it the SystemVerilog is as before. Tests: the differential ISA test with it, `ghz_core_test.dart` (a loop's cost, calls and returns, a changing jump target, a store that replaces a branch). `make bench-ghz`: **18.7% fewer cycles, 23% faster** (geometric mean): `crc32` −23%, `fib` −30%, `hash` −5%, `interp` −8%, `list_chase` −28%, `matmul` −13%, `memcpy` −34%, `particles` −6%, `qsort` −6%, `sieve` −13%, `sort` −15%, `sum_array` −34%. What taken transfers still cost: `interp` 25% of its cycles (`JTBL`), `crc32` 19% (data-dependent branches), `fib` 11%. Nangate45 (variant `btb16`), first run: **938 MHz** (946 without: −0.8%), 84,722 µm² (+11.6%), 62.3 mW (+21%); net about 22% faster. Its worst path (slack −0.07 ns) ran from the fetch queue through ID's target adder, a compare of that target with the predicted one, the redirect, and the speculative return stack's reload. Two changes remove it: the speculative return stack reloads a cycle later, when the redirect takes effect (a registered `redirectValid`; a prediction in that cycle reads the committed stack directly), and ID no longer compares a predicted `FBRA`/`BBRA` imm8 target (a buffer hit for that address can only come from that instruction, since a store into the window clears the buffer); MEM1's register-to-register target check covers it instead. Cycles unchanged. Next: the rerun |
| 31 | **Step D: the ISA's cost at a GHz**, measured: pointer modes, R14 as implicit destination, shadow-bank exchanges, `MBOX` at any boundary | After 29 |
| 32 | **Step E: many cores at 45 nm:** hardened tiles and the network on chip | Later |
| 33 | **Step F: beyond 45 nm:** ASAP7, several GHz | Later; the first ASAP7 measurement is row 35 |
| 34 | **Core-level benchmarks** (570): Particle programs (asm kernels and compiled Action) run on both cores, checked against psim, with cycles per instruction, time at each core's clock and the GHz core's bubbles by cause | Done: `make bench-ghz`, twelve programs in `apps/bench`, run in Verilator (`bin/bench_cores.dart`). The GHz core is 1.87 times as fast as today's core in time (geometric mean), at 1.30 to 2.60 cycles per instruction; taken transfers cost up to 41% of its cycles, late results up to 24% (see [The benchmark set](#the-benchmark-set)) |
| 35 | **The other two nodes' baselines** (570, 571): the GHz core at 130 nm (`ihp-sg13g2` and `sky130hd`, 573c, adapting MR4's `asic/mr4_sram`) and at 7 nm (`asap7`, FakeRAM7, adapting `asic/mr4_fakeram`) | In progress (571a: before step C). 130 nm built: `make asic-baseline ASIC_CORE=ghz ASIC_PLATFORM=ihp-sg13g2` (or `sky130hd`), each memory one macro's worth (572a; see [Three nodes](#three-nodes)), at a 2.0 ns target. 7 nm built: `ASIC_PLATFORM=asap7`, each memory four `fakeram7_2048x39` byte lanes (575a), at 400 ps. First results with every option (`ghzfull`): **`asap7` 1,651 MHz** (605.68 ps), 31,258 µm² (the macros 27,096), 81.9 mW, its worst register-to-register paths from the instruction memory's read data (FakeRAM7's 218 ps clock-to-output, over half the period) into the fetch queue's predecode and `exB` (the worst endpoints overall, the I/O port's outputs, are inflated by the constraint: an ideal external clock against about 170 ps of clock tree); **`sky130hd` 210 MHz** (4.75 ns), 879,626 µm² (the macros 569,000), 199 mW, its worst path EX's ALU (`exFa` through the five rotate stages to `m1R1`). `sky130hd`'s 30 worst paths are all in EX and MEM1 (the ALU's rotator: 6 levels of `mux2`, about 0.28 ns each; the multiplier's first part); the OpenRAM model's read (0.38 ns after the falling edge) is optimistic. **`ihp-sg13g2` 154 MHz** (6.48 ns), 871,622 µm² (the macros 318,695), 140 mW, its worst paths the instruction memory's read data (4.33 ns from the clock) into the fetch queue's predecode: the macro alone nearly fills a 4.5 ns cycle. Its first run failed global routing: all 51 overflows were where the pin placer had packed the I/O pins on one edge, against the power ring's via stacks (one per row, each 7.56 µm), which leave the routing cells between them no room; the pins are now at least 10 µm apart (`PLACE_PINS_ARGS`) |
| 36 | **The SRAM read latency as a core parameter** (574a): reads taking more than two cycles, as MR4's `sramDiv`, so the slow 130 nm SRAMs (about 4.25 ns) stop setting the clock | In progress (576, 577a). Built: `CpuConfig.memReadCycles` 3 registers both memories' read data before anything uses it: fetch gains IF3 (the queue's predecode reads the registered word; the queue grows from 8 to 10 halfwords so 2-word instructions still run one a cycle), a load's word is registered in MEM2 and aligned in WB (ID takes it from WB's bypass), TAS takes a third cycle in MEM1. With 2 the generated SystemVerilog is as before. Costs: a branch taken in EX 4 bubbles (3), `FBRA`/`BBRA` imm8 3 (2), a load used at once 3 (2). Tests: the differential ISA test runs every option with 3-cycle reads too; `ghz_core_test.dart` checks the new costs. `make bench-ghz` reports it beside the GHz core: **16.8% more cycles** (geometric mean; 5.2% `matmul` to 27.7% `interp`), so its clock must be at least that much higher to pay. ORFS (`ASIC_READ_CYCLES=3`, its own variant `r3`), every option: **`ihp-sg13g2` 154 → 200 MHz** (+30%: 11% faster after the cycles; its worst paths now only the macro, 4.3 ns, into a register), `nangate45` 946 → 989 MHz (+4.5%: 10% slower; EX's ALU), `sky130hd` 210 → 212 MHz (14% slower; EX's ALU), `asap7` register to register 1.71 → 1.91 GHz (+12%: 4% slower; its overall fmax, 1,651 → 1,551 MHz, is set by the I/O ports' constraint; its new worst paths `redirectValid` into the 10-halfword queue and ID's register updates). So 3-cycle reads are for `ihp-sg13g2` only; 2 stays the default. Going further on IHP needs the SRAM on a slower clock (MR4's `sramDiv`) |

Done so far on this road: the 4-stage Particle pipeline (17 to 40 MHz on the ECP5), the single-product multiplier, conditional branches moved to E, the FIFOs moved into block RAM, Parcore running end to end on the ULX3S, and `RBASE` removed.
