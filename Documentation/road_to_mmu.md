# Road to MMU

> **Status:** Design agreed (MMU-1 through MMU-10). Implementation waits until
> the current software and OS work (`Documentation/ACTIVE.md`) is complete,
> because the trap and privilege changes affect the compilers, `pasm`, `psim`,
> the debugger, and ParticleMan OS.

This document specifies an optional **Memory Management Unit (MMU)**, a
**2-mode privilege model**, and a **clean trap-entry architecture** for the
Particle 32-bit RISC processor, including how it works across multiple cores.

---

## 1. Goals and Non-Goals

### Goals
- **Optional per core:** Enabled with `enableMmu` in `CpuConfig` (default
  `false`). Existing non-MMU cores, Parcore, and generated SystemVerilog stay
  **byte-identical** when `enableMmu` is `false`.
- **Virtual memory:** Per-process 32-bit virtual address spaces mapped to
  32-bit physical addresses, with 4 KiB base pages and optional 4 MiB superpages.
- **Protection and NX:** Separate `R`, `W`, `X` (no-execute / W^X), and `U`
  (user-accessible) permissions per page.
- **Clean trap entry:** Replace the 16-byte direct-stride table on MMU cores
  with a single supervisor entry register (`STVEC`) plus `SCAUSE`, `SEPC`, and
  `STVAL` so traps never perform a memory fetch on entry and `R14` is not
  clobbered by restartable faults.
- **Multi-core ready:** Per-core TLBs with ASIDs and software TLB shootdown
  over `MBOX`. Fits both Pano G2 (arbitered DDR2 with private caches) and
  Parcore (NoC).
- **Discoverable:** Software detects the MMU, physical memory size, and TLB
  geometry through `CPUINFO`.

### Non-Goals (for v1)
- Hardware cache coherence or broadcast hardware TLB invalidate (`TLBI`) across
  cores.
- 64-bit addressing or PAE (32-bit VA -> 32-bit PA covers up to 4 GiB).
- Hardware-managed nested virtualization (hypervisor mode).
- 16 KiB or 64 KiB base pages (4 KiB + 4 MiB superpages is the sweet spot for
  64 KiB to 8 MiB worker memories and matches the 4 KiB L1 caches).

---

## 2. Decisions

All decisions below were agreed on 29 December 2026:

| ID | Topic | Decision |
| :--- | :--- | :--- |
| MMU-1 | Privilege model & control | Option A: 2-mode (`S`/`U`), supervisor-only control registers (`CR`s) via privileged instructions. |
| MMU-2 | Page format & size | Option A: 32-bit VA/PA, 4 KiB pages, 2-level table (10/10/12), optional 4 MiB superpage at L1. |
| MMU-3 | PTE bits | Option A: `V`, `R`, `W`, `X`, `U`, `A` (accessed), `D` (dirty), `G` (global), `NC` (non-cacheable/device). |
| MMU-4 | TLB & walker | Option A: Hardware page-table walker, split I-TLB / D-TLB, 8-bit ASID. |
| MMU-5 | Fault restartability | Option A: Dedicated `SEPC` (leaves `R14` untouched), `SCAUSE`, and `STVAL`. |
| MMU-6 | Multi-core model | Option A: Per-core MMU, software TLB shootdown via `MBOX` (no hardware coherence in v1). |
| MMU-7 | Physical memory in `CPUINFO` | Option A: Keep item 3 (`TCM_BYTES`) local; add item 8 (`PHYS_BYTES`) and item 9 (`MMU_INFO`); `CAPS0` bit 11 (`CPUINFO_HAS_MMU`). |
| MMU-8 | Trap entry architecture | Option A: Single `STVEC` entry point + `SCAUSE` + `SEPC` + `STVAL`. No hardware vector table read on trap entry. |
| MMU-9 | Instruction encoding | Option A: Reserved `0xD3` for `CRRD`/`CRWR`; reserved `0xD4` for `SRET` and `TLBI` sub-ops. |
| MMU-10 | L1 cache indexing | Option A: VIPT (Virtually Indexed, Physically Tagged) for L1 caches up to 4 KiB per way. |

---

## 3. Discovery (`CPUINFO`)

`CPUINFO` (`0xEC`) reports features separately from memory sizes:

- **`CAPS0` (item 6):** Bit 11 = `CPUINFO_HAS_MMU` (`0x0800`). `1` when the core
  implements the MMU, `S`/`U` privilege modes, `CR`s, and `STVEC` trap entry.
  Bits 12-31 remain reserved `0`.
- **`TCM_BYTES` (item 3):** Unchanged. Reports the core's local/private memory
  size in bytes (BRAM, or the core's private DDR2 slice on Pano G2).
- **`PHYS_BYTES` (item 8, new):** Total physical memory addressable by this
  core, in bytes (0 if same as `TCM_BYTES`).
- **`MMU_INFO` (item 9, new):** MMU geometry word when `CPUINFO_HAS_MMU` is 1
  (0 otherwise):

| Bits | Field | Meaning |
| :--- | :--- | :--- |
| `7:0` | `ITLB_ENTRIES` | Number of I-TLB entries (e.g., 16 or 32) |
| `15:8` | `DTLB_ENTRIES` | Number of D-TLB entries (e.g., 16 or 32) |
| `23:16` | `ASID_BITS` | Implemented ASID width (e.g., 8) |
| `27:24` | `PAGE_SHIFT` | Log2 of base page size (`12` for 4 KiB) |
| `31:28` | `PA_BITS_MINUS_32` | `0` for 32-bit physical addresses |

---

## 4. Privilege Modes and Control Registers (`CR`s)

### Privilege Modes
- **Supervisor (`S`, bit = 1):** Entered on reset, traps, faults, and `MBOX`
  interrupts. Full access to `CR`s, `DI`/`EI`, `WAIT`, `HALT`, `TLBI`, `SRET`,
  FIFO instructions, `MBOX`, and supervisor-only pages.
- **User (`U`, bit = 0):** Entered via `SRET` when `SSTATUS.SPP == 0`.
  Executing `CRRD`/`CRWR`, `SRET`, `TLBI`, `DI`, `EI`, or `HALT` in User mode
  raises a **Privilege Violation** trap into Supervisor mode.
- **FIFO and `MBOX` in User mode:** Controlled by `SSTATUS` (exact policy
  decided during ParticleMan OS integration; default recommendation is to trap
  to Supervisor mode when `U` is disallowed by `SSTATUS`).

### Control Register Map

| CR Index | Name | Access | Purpose |
| :--- | :--- | :--- | :--- |
| `0` | `SSTATUS` | RW | `bit 0`: `PRIV` (1=S, 0=U); `bit 1`: `SIE` (async interrupt enable); `bit 2`: `SPIE` (saved `SIE` on trap); `bit 3`: `SPP` (saved `PRIV` on trap); `bit 4`: `SUM` (allow Supervisor read/write of User pages); `bit 5`: `MXR` (allow execute-only pages to be read, optional). |
| `1` | `STVEC` | RW | Supervisor trap entry virtual address (2-byte aligned). Reset value: `0x0000_0100` (or boot entry). |
| `2` | `SEPC` | RW | Saved PC of the faulting/trapped instruction (or `PC + 2`/`PC + 4` for `TRAP`). Leaves `R14` untouched. |
| `3` | `SCAUSE` | RW | Numeric trap/interrupt cause code (bit 31 = `1` for async interrupt, `0` for sync trap/fault). |
| `4` | `STVAL` | RW | Trap value: faulting virtual address for page/alignment faults, or faulting instruction word for illegal opcode. |
| `5` | `SATP` | RW | Address translation register: `bit 31` = `MODE` (`0` = bare/off, `1` = 2-level MMU on); `bits 27:20` = `ASID` (8 bits); `bits 19:0` = `PPN` of root (L1) page table (`table_pa >> 12`). |
| `6` | `SSCRATCH` | RW | Supervisor scratch register (holds kernel SP while in User mode for fast zero-memory context switch prologue). |
| `7` | `MMU_CTRL` | RW | Optional policy/feature bits (e.g., W^X enforcement enable, reserved bits = 0). |

On reset, `SSTATUS.PRIV = 1`, `SSTATUS.SIE = 1`, and `SATP.MODE = 0` (bare
physical addressing, so boot code and ROM/boot-copy run unchanged before
enabling virtual memory).

---

## 5. New Privileged Instructions (`0xD3`, `0xD4`)

Reserved opcodes `0xD3` and `0xD4` (previously unassigned, raising Vector 15)
are assigned when `enableMmu` is `true`. On cores with `enableMmu == false`,
both continue to raise Vector 15.

### `0xD3` - Control Register Access (`CRRD` / `CRWR`)
Encoding: `[15:8] = 0xD3`, `[7:4] = Rr` (GP register), `[3:0] = Imm4`:
- Currently `Imm4` = `0..7` selects the CR (`Rr` is destination for `CRRD` or
  source for `CRWR`). To encode direction cleanly in a 16-bit opcode, bit 3
  selects direction (`0` = `CRRD Rr, CR[Imm3]`, `1` = `CRWR CR[Imm3], Rr`),
  covering CRs `0..7` cleanly in one word.
  - Note: if more than 8 CRs are ever needed, `0xD4` can hold an extended form.

### `0xD4` - Supervisor Maintenance (`SRET`, `TLBI`)
Encoding: `[15:8] = 0xD4`, `[7:4] = Rr` (operand register, `R0` when unused),
`[3:0] = subop`:

| `subop` | Mnemonic | Semantics |
| :--- | :--- | :--- |
| `0` | `SRET` | Return from trap: `PC <- SEPC`, `PRIV <- SPP`, `SIE <- SPIE`, `SPP <- 0`, `SPIE <- 1`. |
| `1` | `TLBI.ALL` | Invalidate all TLB entries on this core (including `G` entries). |
| `2` | `TLBI.ASID Rr` | Invalidate all non-global (`G == 0`) TLB entries matching `ASID = Rr[7:0]`. |
| `3` | `TLBI.VA Rr` | Invalidate TLB entries matching virtual page `Rr[31:12]` (and current `ASID` or `G == 0`). |
| `4` | `TLBI.VA_ASID` | Optional future subop if needed (takes packed VA/ASID). |
| `5..15` | Reserved | Raises Illegal Instruction trap. |

---

## 6. Trap Entry Architecture (Replacing Direct-Stride)

### Why change from the 16-byte direct-stride table
The legacy table at `0x0000_0100` (16 slots x 16 bytes) has three limits once
an MMU exists:
1. Most handlers still jump out of the 8-instruction slot anyway, duplicating
   register-save prologues.
2. `0x0000_0100` sits inside low virtual memory, colliding with user processes.
3. With virtual memory and caches, an **indirect pointer table** would require
   a memory read *during* trap entry (creating cache-miss, `memWait`, and
   nested-fault edge cases in RTL).

### Single Entry (`STVEC`) + `SCAUSE`
On any trap, fault, or async interrupt on an MMU-enabled core:
1. Hardware performs **no memory read**.
2. `SEPC <- return_pc` (faulting instruction for faults/interrupts; `PC + 2` or
   `PC + 4` for `TRAP`). `R14` is **never modified** by hardware on trap entry.
3. `SCAUSE <- cause_code`.
4. `STVAL <- fault_addr_or_insn` (0 if unused).
5. `SSTATUS.SPP <- SSTATUS.PRIV`; `SSTATUS.SPIE <- SSTATUS.SIE`;
   `SSTATUS.PRIV <- 1`; `SSTATUS.SIE <- 0`.
6. `PC <- STVEC`.

Software saves context **once** at `STVEC` (using `CRRD` with `SSCRATCH` or
`XCHGMOST`) and dispatches with `JTBL` or a RAM table of handler pointers.

### Proposed `SCAUSE` Values

| Bit 31 | Code | Name | Description |
| :---: | :---: | :--- | :--- |
| `0` | `0` | `MISALIGN_FETCH` | Odd PC fetch |
| `0` | `1` | `MISALIGN_LOAD` | Unaligned 16/32-bit load |
| `0` | `2` | `MISALIGN_STORE` | Unaligned 16/32-bit store or `TAS` |
| `0` | `3` | `ILLEGAL_INSN` | Undefined opcode or disabled feature |
| `0` | `4` | `PRIV_VIOLATION` | Supervisor instruction executed in User mode |
| `0` | `5` | `PAGE_FAULT_FETCH` | I-fetch missing `V`, `X`, or `U` (or NX violation) |
| `0` | `6` | `PAGE_FAULT_LOAD` | Load missing `V`, `R`, or `U` |
| `0` | `7` | `PAGE_FAULT_STORE` | Store/`TAS` missing `V`, `W`, or `U` |
| `0` | `8` | `BOUNDS_OR_REF` | Action bounds/reference trap (if separated from `TRAP 15`) |
| `0` | `16..31` | `TRAP_0..TRAP_15` | `TRAP Imm4` (`0xA3`) or `TRAP Rr` (`0xA2`, `Rr[3:0]`) |
| `0` | `32+` | `TRAP_EXT` | Future wider `TRAP Rr` codes |
| `1` | `0..15` | `IRQ_MBOX_0..15` | Inbound `MBOX` interrupt vector `0..15` |
| `1` | `16` | `IRQ_TIMER` | Per-core timer interrupt (planned) |

Legacy non-MMU cores (`enableMmu == false`) keep the existing `0x0000_0100`
16-byte direct-stride table unchanged.

---

## 7. Address Translation and Page Table Format

### Virtual Address Split (32-bit VA -> 32-bit PA)

```text
 31          22 21          12 11           0
+--------------+--------------+--------------+
|   VPN[1]     |   VPN[0]     |    Offset    |
|  (10 bits)   |  (10 bits)   |  (12 bits)   |
+--------------+--------------+--------------+
```

- **Level 1 (root table):** 1024 entries x 4 bytes = 4 KiB, aligned to 4 KiB.
  Base PA is `SATP.PPN << 12`.
- **Level 2 (leaf table):** 1024 entries x 4 bytes = 4 KiB, aligned to 4 KiB.
- **4 MiB superpage:** An L1 entry with any of `R`, `W`, or `X` set is a leaf
  entry mapping a 4 MiB aligned region directly (`PA = {PTE.PPN[19:10], VA[21:0]}`).
  If `R == W == X == 0` and `V == 1`, the entry is a pointer to an L2 table.

### 32-bit Page Table Entry (PTE)

```text
 31                  12 11  10  9   8   7   6   5   4   3   2   1   0
+----------------------+---+---+---+---+---+---+---+---+---+---+---+---+
|     PPN (20 bits)    |  RSV  | NC| G | D | A | U | X | W | R | V |
+----------------------+---+---+---+---+---+---+---+---+---+---+---+---+
```

- Bits `31:12`: `PPN` (20 bits, physical page number `PA[31:12]`).
- Bits `11:9`: Reserved for OS / software (`SW`, 3 bits, ignored by hardware).
- Bit `8`: `NC` (Non-Cacheable / Device memory; bypasses L1 D-cache/I-cache).
- Bit `7`: `G` (Global mapping; retained in TLB across ASID changes).
- Bit `6`: `D` (Dirty; set by hardware or faulted for SW on store).
- Bit `5`: `A` (Accessed; set by hardware or faulted for SW on read/fetch/store).
- Bit `4`: `U` (User-accessible; `0` = Supervisor only).
- Bit `3`: `X` (Execute allowed; `0` = **No-Execute / NX**).
- Bit `2`: `W` (Write allowed).
- Bit `1`: `R` (Read allowed).
- Bit `0`: `V` (Valid; `0` = unmapped page, all other bits ignored).

### Permission Checks
- **Instruction fetch:** Requires `V=1`, `X=1`, and (`PRIV==0` -> `U=1`).
- **Load:** Requires `V=1`, `R=1`, and (`PRIV==0` -> `U=1`; `PRIV==1` and
  `U=1` -> `SSTATUS.SUM=1`).
- **Store / `TAS`:** Requires `V=1`, `W=1`, and (`PRIV==0` -> `U=1`; `PRIV==1`
  and `U=1` -> `SSTATUS.SUM=1`).
- **W^X support:** Software marks code pages `R=1, W=0, X=1` and data/stack/heap
  pages `R=1, W=1, X=0` (NX). Hardware traps any fetch from an `X=0` page with
  `PAGE_FAULT_FETCH`.

---

## 8. TLB, Page-Table Walker, and Cache Interaction

- **Split TLB:** Separate I-TLB and D-TLB (default 16 entries each on FPGA for
  low LUT cost; parameterized in `CpuConfig` so larger cores can use 32+).
  Each entry holds `{valid, global, asid[7:0], vpn[19:0], superpage, ppn[19:0],
  perms[R,W,X,U,NC,A,D]}`.
- **Hardware Page-Table Walker:** On a TLB miss, the core stalls via the
  existing `memWait` style pipeline hold, reads L1 PTE (and L2 PTE if non-leaf)
  from physical memory, checks `V`/`R`/`W`/`X`/`U`, and fills the TLB (or
  raises a page fault with `SEPC`/`SCAUSE`/`STVAL` if invalid or permission
  denied).
- **Restartable faults:** The faulting instruction commits no register or
  memory write before translation completes. After the OS maps the page and
  executes `SRET`, the faulting instruction re-executes cleanly.
- **L1 Cache Indexing (VIPT):** ParticleMan's current `ParticleManCaches` are
  4 KiB direct-mapped write-through I and D caches. With 4 KiB pages, a 4 KiB
  direct-mapped cache (or any N-way cache with `size / ways <= 4 KiB`) is
  **alias-free** under VIPT: the cache index comes from `VA[11:0]` (which never
  changes across translation), and the physical tag `PA[31:12]` comes from the
  TLB in parallel. No extra latency is added before the cache RAM lookup.
- **Non-cacheable (`NC`) accesses:** Bypass L1 cache and go straight to the
  memory/MMIO bus. Required for MMIO (`0xFFFF_FFxx`) and shared uncached DMA or
  inter-core buffers.

---

## 9. Multi-Core Behaviour

Each core in a multi-core system (Pano G2 or Parcore) has its own optional MMU
and TLB. There is **no hardware cache coherence** in v1.

- **Independent address spaces:** Each core sets its own `SATP` (`PPN` + `ASID`).
  Cores running different processes never interfere.
- **Shared read-only memory (code/libraries):** Multiple cores can map the same
  physical pages `R=1, W=0, X=1` safely with their private caches.
- **Shared writable memory:** Pages shared read/write across cores are either
  marked `NC=1` (uncached, straight to DDR2/shared RAM) or explicitly managed
  by software cache maintenance + locks (`TAS` / `MBOX`).
- **TLB shootdown via `MBOX`:** When Core A unmaps or reduces permissions on a
  page that may be cached in Core B's TLB:
  1. Core A updates the PTE in memory (and invalidates its own TLB with
     `TLBI.VA`).
  2. Core A posts the shootdown request (VA + ASID) in a shared queue and sends
     an `MBOX` interrupt to each affected core (or broadcast `0xFF`).
  3. Each target core runs `TLBI.VA` (or `TLBI.ASID`) and acknowledges via
     `MBOX` or a shared counter before Core A reuses the freed physical frame.
- **Kernel memory:** Mapped with `G=1` (global) in every address space so
  context switches never flush kernel TLB entries.

---

## 10. Tooling, Compiler, Debugger, and Binary Format Changes

All tool changes are **opt-in** so non-MMU builds stay byte-identical
(`working_rules.md`, rule 2).

### `pasm` (Assembler)
- **New mnemonics & symbols:** `CRRD`, `CRWR`, `SRET`, `TLBI.ALL`, `TLBI.ASID`,
  `TLBI.VA`, and symbolic CR names (`SSTATUS`, `STVEC`, `SEPC`, `SCAUSE`,
  `STVAL`, `SATP`, `SSCRATCH`, `MMU_CTRL`).
- **Gating:** Behind an opt-in flag/directive (e.g., `--mmu`) so legacy code
  and hand-written benchmarks are unchanged. Emit a lint warning or error if
  privileged instructions are assembled without it.
- **Section separation for W^X:** Emit distinct, page-aligned (`4096`-byte)
  regions for code (**RX**), read-only data (**R**, e.g., string literals,
  `const` tables), and writable data/BSS (**RW**, **NX**). Jump tables
  (`JTBL`) stay in **RX** or **R** so they are never writable at runtime.

### Action Compiler (`action`) and `action_llvm`
- **Target/feature flag:** Add an opt-in MMU/v2 trap target flag (e.g.,
  `--mmu`) so existing non-MMU code generation is unchanged.
- **Trap & `MBOX` handlers:** When targeting `STVEC`/`SCAUSE`/`SEPC`, emit
  supervisor prologues/epilogues using `CRRD`/`CRWR`, `SSCRATCH`, and `SRET`
  (leaving `R14` untouched) instead of the legacy `0x0000_0100` stride table
  and `RETI`.
- **Supervisor intrinsics:** Add `crRead(id)`, `crWrite(id, val)`, `sret()`,
  `tlbiAll()`, `tlbiAsid(asid)`, and `tlbiVa(va)` for OS kernel code written
  in Action (guarded for Particle / supervisor use so `action_llvm` host
  builds keep compiling cleanly).
- **W^X code layout:** Group generated code, read-only constants/strings, and
  mutable globals into separate sections so the OS loader can map them `RX`,
  `R`, and `RW` (NX).
- **User-mode hygiene:** Ensure standard user programs never emit privileged
  instructions (`DI`, `EI`, `HALT`, `CR*`, `SRET`, `TLBI`).

### Binary Format (`PmImageHeader` / `PART`) and `pbuild`
- **Today:** `PmImageHeader` is 68 bytes (`PmImageFormatVersion = 1`,
  `PmAbiVersion = 2`) describing one flat image loaded at
  `PmWorkerProgramBase` (`0x1000`).
- **What changes for W^X / NX:** The OS loader must know the page-aligned
  boundaries and permissions of each segment before setting up PTEs. Add a
  backward-compatible **`PmImageFormatVersion = 2`** (keeping v1 loadable for
  non-MMU builds) with:
  - A small **segment table** (each entry: file offset, virtual address,
    file size, memory size including BSS, and flags `R`/`W`/`X`/`U`).
  - Header **requirement flags** (e.g., `PM_IMG_FLAG_MMU`, `PM_IMG_FLAG_WX`,
    `PM_IMG_FLAG_SUPERVISOR` for OS/drivers).
- **`pbuild`:** Add `--mmu` / `--wx` flags to drive `action` and `pasm` with
  page-aligned sections and emit a v2 `PART` header.

### `psim` and Debugger (`psim --debug`)
- **`psim`:** Opt-in `--mmu` flag and cluster JSON fields (`enable_mmu`,
  `itlb_entries`, `dtlb_entries`, `asid_bits`, `phys_bytes`). Implement
  `S`/`U` privilege checks, CRs, `0xD3`/`0xD4`, `STVEC`/`SCAUSE`/`SEPC`/
  `STVAL`, 2-level hardware walker, split I/D-TLB, and `MBOX` shootdown.
- **`psim --debug`:**
  - Print and edit CRs (`SSTATUS`, `STVEC`, `SEPC`, `SCAUSE`, `STVAL`, `SATP`,
    `SSCRATCH`, `MMU_CTRL`) and current privilege mode (`S`/`U`).
  - Commands to dump the I-TLB / D-TLB and walk a virtual address (`va -> pa`
    with PTE flags `V/R/W/X/U/A/D/G/NC`).
  - Memory reads/writes by **virtual address** (default when `SATP.MODE=1`) or
    explicit **physical address**.
  - Breakpoints / stop conditions on `SCAUSE` codes (e.g., any page fault or
    NX violation).
- **Symbols & LLDB:** `pasm --symbols` stays valid as virtual addresses (or
  base-relative offsets for PIC modules/libraries). Host LLDB is unaffected;
  remote/Particle debugging needs only the active `SATP` and VA/PA view.

---

## 11. Phased Implementation Roadmap

Work begins **after** the current Road to Action Tools and ParticleMan tasks
in `Documentation/ACTIVE.md` are finished.

1. **Phase 0 - Finalize ISA & ABI details**
   - Update `Documentation/particle_spec.md` with `enableMmu` behaviour,
     `0xD3`/`0xD4`, CRs, `SCAUSE` table, and `CPUINFO` items 8 and 9.
   - Reserve `CAPS0` bit 11 in `lib/common.inc` and `particleman_abi.json`.
   - Define `PmImageFormatVersion = 2` segment table and flags in
     `particleman_abi.json`.
2. **Phase 1 - Reference Simulator (`psim`)**
   - Add opt-in `--mmu` (and cluster JSON field) to `psim`.
   - Implement `S`/`U` privilege, CRs, `0xD3`/`0xD4`, `STVEC` trap entry,
     2-level walker, split I/D-TLB, `MBOX` shootdown test harness.
   - Verify all existing tests pass unchanged when `--mmu` is off.
3. **Phase 2 - Assembler, Compiler, Binary Format & Debugger**
   - Add `CRRD`, `CRWR`, `SRET`, `TLBI.*` and page-aligned sections to `pasm`.
   - Add `--mmu` target flag, `STVEC`/`SCAUSE`/`SEPC` trap lowering, W^X
     section layout, and supervisor intrinsics to `action`.
   - Add `PmImageFormatVersion = 2` output and `--mmu`/`--wx` flags to
     `pbuild`.
   - Update `psim --debug` with CR, TLB, VA->PA walk, and `SCAUSE` break
     support.
4. **Phase 3 - Hardware RTL (`hdl/particle`, `hdl/particleman`)**
   - Add `enableMmu`, `itlbEntries`, `dtlbEntries`, `asidBits`, and
     `physMemBytes` to `CpuConfig` (default `enableMmu = false`).
   - Verify byte-identical SystemVerilog for Parcore and non-MMU cores.
   - Implement `ParticleMmu` (TLB + hardware walker + fault logic) and `CR`
     file behind `enableMmu`, integrated with `ParticleManCaches` (VIPT).
   - Add ROHD unit tests and Verilator full-system tests (including page
     faults, NX faults, W^X, superpages, privilege violations, and multi-core
     `MBOX` TLB shootdown).
5. **Phase 4 - ParticleMan OS Support**
   - Add physical frame allocator and 2-level page table builder.
   - Identity-map kernel + MMIO (`NC=1`, `G=1`, `U=0`) and enable `SATP`.
   - Load `PmImageFormatVersion = 2` programs in User mode (`U=1`) with W^X
     code/data separation and guard pages around stacks.
   - Add `MBOX`-based TLB shootdown helper for shared mappings.
6. **Phase 5 - Board Bring-Up (Pano G2)**
   - Measure LUT count and 25 MHz timing margin with `enableMmu = true` on
     core 0 and workers (I/O core keeps `enableMmu = false`).
   - Run the full kernel and shell tests on DDR2 in Verilator before any board
     build.

---

## 12. Open Questions

None at this time. Questions arising during Phase 0-5 will be numbered
`MMU-11` onward and recorded in Section 2.
