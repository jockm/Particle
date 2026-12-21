# Particle Project Specification (Agent Reference)

Dense reference for Particle ISA, Action, pasm/psim, ParticleMan, and Parcore.
Read only the section relevant to your task; full details live in the linked docs.

---

## 1. Core Invariants & Naming Rules

- **Architecture:** 32-bit load/store RISC, little-endian, byte-addressed, flagless.
  Compact 16-bit instructions plus 32-bit (2-word) `LDI`, `LDIS`, `LEA`, `BEXTR`/`SBEXTR`, and long branches.
- **Alignment:** Even PC required; 16-bit accesses 2-byte aligned; 32-bit accesses 4-byte aligned.
  Misaligned fetch/access raises Vector 14 before any state change.
- **Naming (`Documentation/ParticleMan/toolchain.md`):**
  - New Particle/ParticleMan identifiers use `CamelCase` (functions, types, constants, labels), never `snake_case`.
  - External protocol names (e.g., ThinServer `session_id`, `THINS_MSG_*`) keep their original spelling.
  - StubOS variables (`bootdev`, `ip`, `port`, `myip`, `netmask`, `gateway`, `mac`) are single lowercase words.
- **Pure ASCII:** No Unicode characters in code, comments, strings, or scripts.
- **Additive HDL Rule:** ParticleMan changes live in `hdl/particleman`. Any change to `hdl/particle` must be strictly additive (off by default) so Parcore's generated SystemVerilog stays byte-identical.

---

## 2. Particle ISA, Registers, Vectors & MMIO

Full reference: `Documentation/particle_spec.md`

### Registers & Calling Convention
| Register | Role |
| :--- | :--- |
| `R0` | Hardwired zero (writes discarded). |
| `R1`-`R4` | Caller-saved. Arg slots 1-4; return value (`R1`) or tuple return (`R1`-`R4`). |
| `R5`-`R10` | Callee-saved (Action keeps locals and open-array ptr/len here). |
| `R11`-`R13` | Caller-saved scratch (`R12` = library dispatch index; `R13` = compiler scratch). |
| `R14` | Link register (`RCALL`/`RRET`), immediate accumulator, trap link, `FIFO.TRYR/TRYW` status. Clobbered by `LOAD16/24/32` and far `JUMP`. |
| `R15` (`SP`) | Full-descending 4-byte aligned stack pointer. Extra arg slots (5+) go on stack. |
| `S0`-`S15` | Shadow bank (`XCHG Rr`, `XCHGALL`, `XCHGMOST` swaps `R1`-`R14` keeping `SP`). |

### Direct Stride Vector Table (`0x00000100`, 16-byte stride)
| Vector | Address | Use |
| :--- | :--- | :--- |
| 0 | `0x0100` | Reset (on worker with `PmStartupMarker` set: program exit). |
| 1 | `0x0110` | `TRAP 1` OS call (ParticleMan) / Inbound MBOX (bare). |
| 2 | `0x0120` | `MBOX` notify (ParticleMan `PmVectorNotify`). |
| 3 | `0x0130` | `MBOX` cooperative stop (ParticleMan `PmVectorStop`). |
| 4 | `0x0140` | Per-core timer (planned). |
| 5-13 | `0x0150`-`0x01DF` | User/software traps (`TRAP n`). |
| 14 | `0x01E0` | Misaligned memory access / odd PC fault. |
| 15 | `0x01F0` | Undefined/illegal opcode or failed Action bounds/ref check (`TRAP 15`). |

- **Trap vs MBOX:** `TRAP` and faults save return PC in `R14`. `MBOX` saves return PC in `EPC`, masks async traps, and returns via `RETI` (`DI`/`EI` mask/unmask async traps).
- **Optional Core Features (`CPUINFO CAPS0`):** Multiplier, divider, pointer modes, subword loads/stores, shadow bank, 2-word PC-relative (`LEA`/long branches), immediate `BEXTR`, `WAIT`/`HALT`, `MBOX` receive, load overlap, wide fetch.

### Network Interface & Conductor MMIO
| Address | Name | Use |
| :--- | :--- | :--- |
| `0xFFFF_FF00` | `NI_FLUSH` | Store channel # to flush receiver buffer. |
| `0xFFFF_FF04` | `NI_MBOX_VALUE` | Value of last received `MBOX` (load address with `LDIS 0xFF04`). |
| `0xFFFF_FF08` | `NI_MBOX_SOURCE` | Sending core ID of last `MBOX`. |
| `0xFFFF_FF0C` | `NI_CONFIG` | Route/MBOX table config (`core[31:24]`, `entry[23:20]`, `ch[19:16]`, `val`). |
| `0xFFFF_FF10` | `NI_RESET` | Core 0 store resets worker cores whose bits are set (bit 0 ignored). |
| `0xF000_0050` | `CONSOLE_DATA` | Parcore conductor `pmon` UART RX/TX byte. |
| `0xF000_0054` | `CONSOLE_STATUS` | Parcore conductor `pmon` UART status (bit 0 RX ready, bit 1 TX busy). |

---

## 3. Action Language Quick Reference

Full reference: `Documentation/action-language-guide.md`

- **No Pointers, No Null:** No `*`, `&`, `->`, or `0` for references. User types (`type Name { ... }`) and arrays pass by reference automatically. Empty references use `ref T x;` / `T a[];`, tested with `.exists()`, cleared with `.unset()`, compared with `.sameAs()`.
- **Ownership:** Heap values (`T.create()`, `T.createArray(n)`, `string.create(n)`) have single ownership; assignment moves them. Parameters are borrowed and cannot be destroyed.
- **Types:** `u8/s8/u16/s16/u32/s32/bool/string/void` (Particle); plus `u64/s64/f32/f64` and `extern` C calls (LLVM only). No `struct` keyword (use `type`).
- **Precedence Gotcha:** Bitwise `& | ^` bind tighter than `== != < <= > >=` (opposite of C).
- **Control Flow:**
  - `for (T i : start..end)` counts up by 1, exclusive upper bound evaluated once.
  - `switch` cases have **implicit break**; use `continue;` for explicit fallthrough.
- **Zero Page:** `fast` globals (scalars/refs only) live in zero page (`0x0004`-`0x00FF` bare; `0x0028`-`0x00F3` ParticleMan workers).
- **Packages & Targets:** `package main;` + `action.json` module name enables package imports (`pub` visibility). `//act:build particle|llvm|macos|linux|windows` filters whole files; `COMPILER_TARGET_*` / `COMPILER_OS_*` constants filter branches.
- **Tasks (`protokernel`):** `task f(State t)` where `State`'s first field is `u16 lc;`. Locals do not survive `yield`/`waitUntil`.
- **CSP (Particle only):** `in chan<T>`, `out chan<T>` (value types <= 64 words), `select`, `process`, `network`, and ParticleMan `spawn` (`chan<T>.create()`, max 2 channel ends on worker channels 2-3).
- **Intrinsics:** `trap(N)`, `readFifo`/`writeFifo`/`tryReadFifo`, `peek8/16/32`, `poke8/16/32`, `callAddr`, `asm("...")`, `osCall(call, a2, a3, a4)`.

---

## 4. Assembler (`pasm`) & Simulator (`psim`)

Full references: `Documentation/pasm_assembler.md`, `Documentation/particle_simulator_documentation.md`

- **`pasm` Key Features:**
  - Directives: `.org`, `.align`, `.define`, `.byte`/`.half`/`.word`/`.asciz`, `.reserve` (BSS after `__image_end`), `.include`, `.ifdef`/`.ifndef`/`.if`, `.macro`.
  - Auto-sizing pseudo-ops: `JUMP`, `JUMP.Z/NZ/N/P`, and `RJUMP label, R14` (`RCALL`).
  - Lint suppression: `; pasm-disable-line [code]`, `; pasm-disable-next-line`, `; pasm-disable` / `; pasm-enable`.
  - Includes: `lib/common.inc` (macros/MMIO), `lib/vectors.inc` (vector slots), `lib/alloc.asm` (heap).
- **`psim` Exit Codes:** `0` (`TRAP 0` / `HALT`), `15` (`TRAP 15` / bounds or ref trap), `16` (sim/arg error), `17` (cycle limit, default 10M), `18` (PC past memory), `19` (cluster deadlock).
- **`psim` Cluster Devices:** `topology` (`point_to_point_fifo` or `ring`), `udp_device`, `frame_device`, `spi_flash`, `console_input`, `ni_reset`.

---

## 5. ParticleMan OS, Memory Maps & ABI v2

Full references: `Documentation/ParticleMan/{abi_constants,boot_and_memory,devices_and_files,toolchain}.md`
Single source of truth: `firmware/particleman/abi/particleman_abi.json` (regenerate via `make particleman-abi`).

### Memory Maps (Byte-Addressed, Stack at `CPUINFO TCM_BYTES`)
- **Core 0:** `0x0000`-`0x01FF` ZP & vectors (vector 0 stays StubOS); `0x0200`-`0x1DFF` StubOS; `0x1E00`-`0x1FFF` StubOS env (`PmStubOsEnvBase`, 512B); `0x2000` (`PmBootPoint`) `PARTICLE.OS` (entry at `+4`), then kernel heap.
- **Worker:** `0x0000`-`0x0027` stub ZP (`PmStubZp`, 40B); `0x0028`-`0x00F3` program `fast` globals; `0x00F4`-`0x00FF` trap words; `0x0100`-`0x01FF` stub vectors; `0x0200`-`0x0FFF` worker stub; `0x1000` (`PmWorkerProgramBase`) program image -> BSS -> dynamic libs -> heap.
- **I/O Core:** 8 KiB BRAM, no DRAM, streams frames word-by-word (`io_net.asm`).

### Channels & ABI Conventions
- **Channels:** Core 0 (`0`=console, `1`=I/O core, `2`=workers, `3`=SPI flash). Worker (`1`=core 0, `2`-`3`=spawned CSP ends). I/O core (`0`=MAC/udp_device, `1`=core 0, `2`=MDIO).
- **OS Calls (`TRAP 1`):** `R1`=call (`0x100`=`PmCallOut`, `0x200`=`PmCallIn`), `R2`=arg, `R3`=buf, `R4`=len; returns `R1`=result/bytes, `R2`=error (`0`-`31` `DeviceErr`, `32`-`41` `PmErr*`).
- **Image Format (`PmImageHeader`, 68B):** Magic `0x54524150` (`"PART"`), `+4` entry branch, `PmImageFormatVersion=1`, `PmAbiVersion=2`, kinds `1`=OS, `2`=Program, `3`=MiniProgram, `4`=Monitor, `5`=Driver, `6`=Library.
- **Modules/Drivers:** Max 64 KiB, PIC (`LEA`/`RCALL`), dispatch index in `R12`, import `host` allocator (`0`=allocZero, `1`=free, `2`=realloc). Drivers export 14 calls (`describe`..`special`) checked against `lib/particleman/device/driver/driver.interface.act`.
- **Namespace:** `/boot/{PARTICLE.OS,os,prog,prog/mod,lib,work,temp}`, `/device/{serial,thinsrv/{files,clock,console},ram,...}`. Configured via `/boot/os/boot.cfg` (TOML) and `/boot/os/boot.do`.

---

## 6. Hardware & Board Targets

Full references: `Documentation/ParticleMan/boards.md`, `Documentation/pmon.md`

- **Pano Logic G2 rev C (`PM_BOARD=panog2c`, XC6SLX100):**
  - 10 cores target: Core 0 + I/O core + 8 workers (fallback: 7 workers if 25 MHz P&R fails).
  - Clock: 125 MHz from PHY (pin `R11` reset high) -> PLL 25 MHz system clock; 32 ns constraint target (8 ns margin).
  - Memory: 2x 64 MB DDR2 (MIG 3.92, uncalibrated termination); private 8 MB slice per core starting at `0x00000000`, 4 KiB I/D caches + `memWait` + ROM boot copy at reset.
  - Ethernet: 100 Mbit/s MII MAC + MDIO on I/O core; factory MAC in SPI flash at `0x6c0000` (read-only channel 3 on Core 0).
- **Parcore (`pmon`):** Conductor TCM is 8 KiB (`0x100` code, `0x1C00` section table, `0x2000` stack). Console on ULX3S `gp[0]`/`gp[1]` at 115200 8N1 (text monitor + `SOH 0x01` framed binary protocol with CRC-16/CCITT-FALSE). Flash writes (`>= 0x400000`) require `PARCORE_REAL_FLASH=1`.

---

## 7. Build & Test Workflows

Always run from repo root. Put machine-specific overrides (`THINSRV`, `PMON_PORT`, etc.) in git-ignored `local.mk` (copied from `local.mk.example`).

- **Build Tools:** `make tools` (Particle toolchain), `make llvm-tools` (`action_llvm`), `make pmon`.
- **Unified Build Drivers (use instead of invoking compilers/assemblers directly):**
  - **Particle (`.act`/`.asm`):** `./pbuild [opts] <files...> [--type bare|program|module|library|driver|os] [--sim] [--debug] [-O0] [--symbols <file>]`
  - **Host LLVM (`.act`/`.c`):** `./llbuild [opts] <files...> [-O0..-O3] [--emit-llvm] [--run [-- args]]`
- **Quiet Test Runner:** `./runtest <make-target...> [VAR=value]` (prints 1 line per passing target; dumps full output and stops on first failure).
  - Example: `./runtest compiler-tests llvm-tests bench-action test-particleman THINSRV=/path/to/thinsrv`
- **Key Make Targets:**
  - `make test-particleman` / `make test-particleman-shell` / `make test-particleman-prog-run` / `make test-csp`
  - `make test-particleman-hdl` / `make test-particleman-hdl-unit` / `make test-particleman-hdl-ddr`
  - `make particleman-pano` (`PM_BOARD=panog2c`, `PM_PANO_DDR=1`, `PM_PANO_TRACE=1`) / `make particleman-abi`
  - `make parcore-console` / `make parcore-status` / `make parcore-load` (require `PMON_PORT=...`)
