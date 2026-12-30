# Particle Processor Architecture & System Engineering Specification

## 1. Overview
Particle is a high-efficiency 32-bit load/store RISC processor architecture utilizing compact 16-bit instructions (plus 32-bit two-word immediate load instructions `LDI` and `LDIS`), inspired by the Hitachi SH-2, ARM Thumb, and MiniRISC4 architectures. It is implemented in pure Intel ROHD (Rapid Open Hardware Development in Dart) without legacy Verilog codebases, synthesizing directly to SystemVerilog for modern FPGA platforms (such as Lattice ECP5 on the ULX3S).

This revision of the specification is aligned with the reference simulator `psim`. Where the two disagree, the simulator's behaviour is normative.

---

## 2. Register & Execution Architecture
- **Registers**: 16 native 32-bit general-purpose registers:
  - `R0`: Hardwired Constant Zero. Reads return `0x00000000`; writes are safely discarded.
  - `R1`–`R4`: Function argument passing and return value registers (Caller-saved).
  - `R5`–`R10`: Preserved general-purpose registers (Callee-saved).
  - `R11`–`R13`: Scratchpad / temporary registers (Caller-saved).
  - `R14`: Subroutine link register (`JMP`/`RJUMP` link, `RCALL`/`RRET` aliases), immediate accumulator, trap link register, and FIFO try-status register.
  - `R15` (`SP`): Stack pointer by convention (full-descending, 4-byte aligned).
- **Hardware Shadow Register Bank**:
  - One 32-bit shadow register for each register (`S0`–`S15`; `S0`, like `R0`, is always zero).
  - Single-cycle exchange operations:
    - `XCHG Rr`: Swaps active `Rr` with `Sr` (`XCHG R0` is a no-op).
    - `XCHGALL`: Swaps `R1`–`R15` with `S1`–`S15`.
    - `XCHGMOST`: Swaps `R1`–`R14` with `S1`–`S14` while preserving `SP` (`R15`) for instantaneous zero-memory-spill interrupt/trap entry.
- **Reset**: All registers and shadow registers are zero after reset. (The hardware takes 16 cycles after reset to clear its register file before fetching from the reset vector.)
- **Optional features**: A core may be built without the pointer modes (load and store modes that change the pointer register), without byte and halfword loads and stores, or without the shadow bank. The instructions of a feature a core leaves out raise Vector 15, as an undefined opcode does. A core may also be built without the 2-word PC-relative instructions (§4.9: `BRA`, `BRA.Z`/`NZ`/`N`/`P`, `RJUMP disp16`, `BEQ`, `BNE`, and `LEA`), without the immediate `BEXTR` (§4.6, `0x8D`), without `WAIT` and `HALT` (§4.10), or not to take `MBOX` traps. (`CpuConfig` in the HDL; psim's `--no-pointer-modes`, `--no-subword`, `--no-shadow-bank`, `--no-long-branches`, `--no-imm-bextr`, `--no-wait-halt` and `--no-mbox-receive`; pasm's `--no-long-branches` assembles for a core without the 2-word instructions.)
- **Flagless Design**: No traditional ALU condition code flags. Branching evaluates registers directly (`FBRA.Z`, `FBRA.NZ`, `FBRA.P`, `BBRA.Z`, etc.), while relational evaluations yield integer boolean results (`0` or `1`) directly in destination registers.
- **Immediates**: `Imm4` and `Imm8` are zero-extended unless an instruction is marked **(signed imm)**, in which case `Imm4` is sign-extended to $-8 \ldots 7$ and `Imm8` to $-128 \ldots 127$. The `-Imm4` / `-Imm8` forms encode a magnitude ($0 \ldots 15$ / $0 \ldots 255$) and use its negation.
- **Alignment**: Instruction fetch requires an even PC. 16-bit memory accesses require 2-byte alignment and 32-bit accesses require 4-byte alignment; a misaligned access or fetch raises Vector 14. Byte accesses have no alignment requirement.
- **Endianness**: Little-endian (instructions and data).
- **Memory System**: Byte-addressed, unified code and data address space in on-chip true dual-port block RAM. Port A fetches instructions (driven by the PC); port B serves data loads and stores, memory-mapped I/O and atomic access (`TAS`).
- **Multi-Core & Streaming**: Cores exchange data through point-to-point hardware FIFO channels (`FIFO.R`, `FIFO.W`, `FIFO.STAT`, `FIFO.TRYR`, `FIFO.TRYW`) and signal each other with `MBOX`, which raises a trap on the target core.

---

## 3. Direct Stride Vector Table
Vectors are computed without indirect pointer memory fetches using a direct 16-byte (8-instruction) stride:
$$\text{Target} = \text{TRAP\_TABLE\_BASE} + (\text{Vector} \times 16)$$

- Base Address: `0x00000100`
- Stride: 16 bytes (`0x10`); the 16 vectors fill `0x00000100`–`0x000001FF`, and code starts at `0x00000200` or later
- Vector 0 (`0x00000100`): Cold Power-On Reset (reset PC)
- Vector 1 (`0x00000110`): Inbound MBOX / Inter-Core Hardware Strobe Notification
- Vectors 2–13 (`0x00000120`–`0x000001DF`): Software & User-defined Traps
- Vector 14 (`0x000001E0`): Memory Bus Misalignment Fault
- Vector 15 (`0x000001F0`): Undefined / Illegal Opcode Decoded

A slot holds 8 instructions, which is enough to jump anywhere: `lib/vectors.inc` fills every slot, sending the vectors a program doesn't handle to a common `_unexpected_trap` (see the assembler documentation).

**Trap entry**: $R14 \leftarrow \text{return PC}$; $PC \leftarrow \text{Target}$. For `TRAP` instructions the return PC is the following instruction ($PC + 2$). For a misalignment fault the return PC is the address of the faulting instruction.

**`MBOX` traps** (`Documentation/mbox_design.md`; implemented in psim and in the HDL):
- An `MBOX` from another core waits in the core's network interface (a queue of 4, and one slot for broadcasts) and is taken before the next instruction unless `MBOX` traps are masked.
- Taking it: the return PC goes to `EPC` (R14 and memory are left alone), `MBOX` traps are masked, and the PC goes to the vector. The handler reads the value and the sending core from the network interface's registers: `0xFFFF_FF04` (`NI_MBOX_VALUE` in `lib/common.inc`, loaded with `LDIS`) and `0xFFFF_FF08` (`NI_MBOX_SOURCE`).
- `RETI` returns to `EPC` and unmasks. `DI` masks and `EI` unmasks. They cover every asynchronous trap: today `MBOX`, later a timer (see [Road to GHz](road_to_ghz.md)); faults and `TRAP` are never masked. After reset the asynchronous traps are unmasked.
- Faults and `TRAP` don't change: their return PC goes to R14.

`0x000000F4` and `0x000000F8` are used by `lib/vectors.inc`'s `_unexpected_trap` (the return PC and the vector number).

**Interruptible stalls**: An `MBOX` trap is taken before the core's next instruction. If the core is stalled (on an empty FIFO, in a multi-cycle divide, or in a `FIFO.W` or `MBOX` that can't be sent yet), the stall is abandoned and `EPC` is the address of the stalled instruction, so `RETI` runs it again.

---

## 4. Complete Instruction Set Architecture (ISA) Map
Standard instructions are 16 bits wide: `[15:8] Opcode`, `[7:4] Rr`, `[3:0] Rl / Imm4`. Imm8 forms use `[7:0]` for the immediate and operate implicitly on `R14`. `LDI` (`0x07`), `LDIS` (`0x08`), `LEA` (`0x09`), the immediate `BEXTR` (`0x8D`) and the long branches (`0xBC`–`0xBF`, `0xCC`–`0xCF`) are 32 bits wide (2 little-endian 16-bit words): Word 0 encodes `[15:8] Opcode`, `[7:4] Rr` (`0000` for `LDI`, `LDIS`, `LEA`, `BRA` and `RJUMP disp16`), `[3:0] Rl` (`0000` where unused), and Word 1 (`PC + 2`) holds the 16-bit immediate `Imm16` or signed displacement `disp16`. In `pasm`, stores are assembled using load mnemonics with a memory destination (`LD32 (Rr), Rl`) or `ST*` mnemonics.

### 4.1 Loads & Immediates (0x00 - 0x09)
- `0x00`: `LD Rr, Rl` — $Rr \leftarrow Rl$ (`LD R0, R0` = `0x0000` is the canonical NOP)
- `0x01`: `LD Rr, Imm4` — $Rr \leftarrow \text{zero\_ext}(Imm4)$
- `0x02`: `LD R14, Imm8` — $R14 \leftarrow \text{zero\_ext}(Imm8)$
- `0x03`: `LD Rr, -Imm4` — $Rr \leftarrow -Imm4$
- `0x04`: `LD R14, -Imm8` — $R14 \leftarrow -Imm8$
- `0x05`: `PUSH4 Rr, Imm4` — $Rr \leftarrow (Rr \ll 4) \mid Imm4$
- `0x06`: `PUSH8 R14, Imm8` — $R14 \leftarrow (R14 \ll 8) \mid Imm8$
- `0x07`: `LDI Rl, Imm16` — 32-bit (2-word) unsigned immediate load: $Rl \leftarrow \text{zero\_ext}(\text{Mem16}[PC + 2]);\ PC \leftarrow PC + 4$
- `0x08`: `LDIS Rl, Imm16` — 32-bit (2-word) signed immediate load: $Rl \leftarrow \text{sign\_ext}(\text{Mem16}[PC + 2]);\ PC \leftarrow PC + 4$
- `0x09`: `LEA Rl, disp16` — 32-bit (2-word) PC-relative address: $Rl \leftarrow PC + \text{sign\_ext}(disp16);\ PC \leftarrow PC + 4$, with $PC$ the `LEA`'s own address and $disp16$ in bytes (±32 KiB), so code that finds its data with it runs wherever it is loaded

### 4.2 Memory Loads & Stores (0x10 - 0x39)
Register-indirect addressing only (no displacement modes). Each width uses the same ten-slot layout; increment/decrement steps equal the access size (1, 2, or 4 bytes). Loads write `Rr` from memory addressed by `Rl`; stores write `Rl` to memory addressed by `Rr`. Byte and halfword loads zero-extend.

| Offset | Form | Semantics |
|---|---|---|
| `+0` | `LDx Rr, (Rl)` | $Rr \leftarrow \text{Mem}[Rl]$ |
| `+1` | `LDx Rr, (++Rl)` | $Rl \leftarrow Rl + n;\ Rr \leftarrow \text{Mem}[Rl]$ |
| `+2` | `LDx Rr, (Rl++)` | $Rr \leftarrow \text{Mem}[Rl];\ Rl \leftarrow Rl + n$ |
| `+3` | `LDx Rr, (--Rl)` | $Rl \leftarrow Rl - n;\ Rr \leftarrow \text{Mem}[Rl]$ |
| `+4` | `LDx Rr, (Rl--)` | $Rr \leftarrow \text{Mem}[Rl];\ Rl \leftarrow Rl - n$ |
| `+5` | `STx (Rr), Rl` | $\text{Mem}[Rr] \leftarrow Rl$ |
| `+6` | `STx (++Rr), Rl` | $Rr \leftarrow Rr + n;\ \text{Mem}[Rr] \leftarrow Rl$ |
| `+7` | `STx (Rr++), Rl` | $\text{Mem}[Rr] \leftarrow Rl;\ Rr \leftarrow Rr + n$ |
| `+8` | `STx (--Rr), Rl` | $Rr \leftarrow Rr - n;\ \text{Mem}[Rr] \leftarrow Rl$ |
| `+9` | `STx (Rr--), Rl` | $\text{Mem}[Rr] \leftarrow Rl;\ Rr \leftarrow Rr - n$ |

Register-update ordering: the address register is updated before the data register is written (loads) or read (stores). With `Rr = Rl`, an indexed load leaves the loaded value in the register, and an indexed store writes the *updated* address. Software should not rely on either case.

#### 8-bit (n = 1)
- `0x10`: `LD8 Rr, (Rl)`
- `0x11`: `LD8 Rr, (++Rl)` — Pre-increment load byte
- `0x12`: `LD8 Rr, (Rl++)` — Post-increment load byte
- `0x13`: `LD8 Rr, (--Rl)` — Pre-decrement load byte
- `0x14`: `LD8 Rr, (Rl--)` — Post-decrement load byte
- `0x15`: `ST8 (Rr), Rl` / `LD8 (Rr), Rl` — $\text{Mem8}[Rr] \leftarrow Rl[7:0]$
- `0x16`: `ST8 (++Rr), Rl` — Pre-increment store byte
- `0x17`: `ST8 (Rr++), Rl` — Post-increment store byte
- `0x18`: `ST8 (--Rr), Rl` — Pre-decrement store byte
- `0x19`: `ST8 (Rr--), Rl` — Post-decrement store byte

#### 16-bit (n = 2)
- `0x20`: `LD16 Rr, (Rl)`
- `0x21`: `LD16 Rr, (++Rl)` — Pre-increment load halfword
- `0x22`: `LD16 Rr, (Rl++)` — Post-increment load halfword
- `0x23`: `LD16 Rr, (--Rl)` — Pre-decrement load halfword
- `0x24`: `LD16 Rr, (Rl--)` — Post-decrement load halfword
- `0x25`: `ST16 (Rr), Rl` / `LD16 (Rr), Rl` — $\text{Mem16}[Rr] \leftarrow Rl[15:0]$
- `0x26`: `ST16 (++Rr), Rl` — Pre-increment store halfword
- `0x27`: `ST16 (Rr++), Rl` — Post-increment store halfword
- `0x28`: `ST16 (--Rr), Rl` — Pre-decrement store halfword
- `0x29`: `ST16 (Rr--), Rl` — Post-decrement store halfword

#### 32-bit (n = 4)
- `0x30`: `LD32 Rr, (Rl)`
- `0x31`: `LD32 Rr, (++Rl)` — Pre-increment load word
- `0x32`: `LD32 Rr, (Rl++)` — Post-increment load word (stack pop: `LD32 Rr, (SP++)`)
- `0x33`: `LD32 Rr, (--Rl)` — Pre-decrement load word
- `0x34`: `LD32 Rr, (Rl--)` — Post-decrement load word
- `0x35`: `ST32 (Rr), Rl` / `LD32 (Rr), Rl` — $\text{Mem32}[Rr] \leftarrow Rl$
- `0x36`: `ST32 (++Rr), Rl` — Pre-increment store word
- `0x37`: `ST32 (Rr++), Rl` — Post-increment store word
- `0x38`: `ST32 (--Rr), Rl` — Pre-decrement store word (stack push: `ST32 (--SP), Rl`)
- `0x39`: `ST32 (Rr--), Rl` — Post-decrement store word

### 4.3 Unsigned & Signed Arithmetic (0x40 - 0x57)
- `0x40`: `ADD Rr, Rl` — $Rr \leftarrow Rr + Rl$
- `0x41`: `SUB Rr, Rl` — $Rr \leftarrow Rr - Rl$
- `0x42`: `DIV Rr, Rl` — $Rr \leftarrow Rr / Rl$ (Unsigned; $\div 0 \rightarrow$ `0xFFFFFFFF`)
- `0x43`: `MOD Rr, Rl` — $Rr \leftarrow Rr \bmod Rl$ (Unsigned; $\bmod 0 \rightarrow Rr$ unchanged)
- `0x44`: `ADD Rr, Imm4` — $Rr \leftarrow Rr + Imm4$
- `0x45`: `SUB Rr, Imm4` — $Rr \leftarrow Rr - Imm4$
- `0x46`: `DIV Rr, Imm4` — $Rr \leftarrow Rr / Imm4$ ($\div 0 \rightarrow$ `0xFFFFFFFF`)
- `0x47`: `MOD Rr, Imm4` — $Rr \leftarrow Rr \bmod Imm4$ ($\bmod 0 \rightarrow Rr$)
- `0x48`: `NEG Rr` — Unary arithmetic negate: $Rr \leftarrow 0 - Rr$
- `0x50`: `SADD Rr, Rl` — Signed addition (32-bit result identical to `ADD`; no overflow trap)
- `0x51`: `SSUB Rr, Rl` — Signed subtraction (32-bit result identical to `SUB`; no overflow trap)
- `0x52`: `SDIV Rr, Rl` — Signed division, truncating toward zero ($\div 0 \rightarrow -1$)
- `0x53`: `SMOD Rr, Rl` — Signed remainder, sign of dividend ($\bmod 0 \rightarrow Rr$)
- `0x54`: `SADD Rr, Imm4` — **(signed imm)** $Rr \leftarrow Rr + \text{sext}(Imm4)$
- `0x55`: `SSUB Rr, Imm4` — **(signed imm)** $Rr \leftarrow Rr - \text{sext}(Imm4)$
- `0x56`: `SDIV Rr, Imm4` — **(signed imm)** Signed division by $\text{sext}(Imm4)$ ($\div 0 \rightarrow -1$)
- `0x57`: `SMOD Rr, Imm4` — **(signed imm)** Signed remainder by $\text{sext}(Imm4)$ ($\bmod 0 \rightarrow Rr$)

### 4.4 Logic, Shifts, Sign-Extension & Inversions (0x60 - 0x73)
- `0x60`: `SHIFTL Rr, Rl` — Logical left shift: $Rr \leftarrow Rr \ll (Rl \ \& \ 0x1F)$
- `0x61`: `SEXT8 Rr` — Sign extend byte: $Rr \leftarrow \text{sign\_ext8}(Rr[7:0])$
- `0x62`: `SHIFTR Rr, Rl` — Logical right shift: $Rr \leftarrow Rr \gg (Rl \ \& \ 0x1F)$
- `0x63`: `ASHIFTR Rr, Rl` — Arithmetic right shift: $Rr \leftarrow Rr \ggg (Rl \ \& \ 0x1F)$
- `0x64`: `ROTL Rr, Rl` — Rotate left by $(Rl \ \& \ 0x1F)$
- `0x65`: `ROTR Rr, Rl` — Rotate right by $(Rl \ \& \ 0x1F)$
- `0x66`: `AND Rr, Rl` — $Rr \leftarrow Rr \ \& \ Rl$
- `0x67`: `OR Rr, Rl` — $Rr \leftarrow Rr \mid Rl$
- `0x68`: `XOR Rr, Rl` — $Rr \leftarrow Rr \oplus Rl$
- `0x69`: `SHIFTL Rr, Imm4` — Logical left shift by immediate: $Rr \leftarrow Rr \ll Imm4$
- `0x6A`: `SEXT16 Rr` — Sign extend halfword: $Rr \leftarrow \text{sign\_ext16}(Rr[15:0])$
- `0x6B`: `SHIFTR Rr, Imm4` — Logical right shift by immediate: $Rr \leftarrow Rr \gg Imm4$
- `0x6C`: `ASHIFTR Rr, Imm4` — Arithmetic right shift by immediate: $Rr \leftarrow Rr \ggg Imm4$
- `0x6D`: `ROTL Rr, Imm4` — Rotate left by immediate
- `0x6E`: `ROTR Rr, Imm4` — Rotate right by immediate
- `0x6F`: `AND Rr, Imm4` — $Rr \leftarrow Rr \ \& \ Imm4$
- `0x70`: `OR Rr, Imm4` — $Rr \leftarrow Rr \mid Imm4$
- `0x71`: `XOR Rr, Imm4` — $Rr \leftarrow Rr \oplus Imm4$
- `0x72`: `NOT Rr` — Bitwise NOT: $Rr \leftarrow \sim Rr$
- `0x73`: `NEZ Rr` — Set on Not Equal Zero: $Rr \leftarrow (Rr \ne 0) \ ? \ 1 : 0$

### 4.5 Multipliers (0x78 - 0x7F)
- `0x78`: `MULL Rr, Rl` — $32 \times 32 \to \text{Lower } 32$ bits
- `0x79`: `MULH Rr, Rl` — Unsigned $32 \times 32 \to \text{Upper } 32$ bits
- `0x7A`: `SMULH Rr, Rl` — Signed $32 \times 32 \to \text{Upper } 32$ bits
- `0x7B`: `MULHSU Rr, Rl` — Signed $Rr$ $\times$ Unsigned $Rl$ $\to \text{Upper } 32$ bits
- `0x7C`: `MULL Rr, Imm4` — Lower 32-bit multiply by immediate
- `0x7D`: `MULH Rr, Imm4` — Unsigned high multiply by immediate
- `0x7E`: `SMULH Rr, Imm4` — **(signed imm)** Signed high multiply by $\text{sext}(Imm4)$
- `0x7F`: `MULHSU Rr, Imm4` — Signed $Rr$ $\times$ unsigned $Imm4$ high multiply

### 4.6 Bit Manipulation, System Operations & Endian Swapping (0x80 - 0x8D)
- `0x80`: `BEXTR Rr, Rl` — Bit-field extract: $pos = Rl[4:0]$, $len = Rl[9:5]$; $Rr \leftarrow (Rr \gg pos) \ \& \ ((1 \ll len) - 1)$
- `0x81`: `JTBL Rr` — Jump table dispatch: $PC \leftarrow (PC + 2) + (Rr \times size)$, with the table's entries $size = 2 \ll Rl[1:0]$ bytes: 2 (a short branch each), 4 (a 2-word branch to anywhere), 8 or 16 (a handler inline). The `Rl` field is the size code, not a register; `Rl[3:2]` are 0 (pasm: `JTBL Rr` or `JTBL Rr, 4`/`8`/`16`)
- `0x82`: `CLZ Rr, Rl` — Count leading zeros: $Rr \leftarrow \text{clz}(Rl)$; $\text{clz}(0) = 32$
- `0x83`: `BSET Rr, Rl` — Bit set: $Rr \leftarrow Rr \mid (1 \ll (Rl \ \& \ 0x1F))$
- `0x84`: `BSET Rr, Imm4` — Bit set by immediate: $Rr \leftarrow Rr \mid (1 \ll Imm4)$
- `0x85`: `BCLR Rr, Rl` — Bit clear: $Rr \leftarrow Rr \ \& \ \sim(1 \ll (Rl \ \& \ 0x1F))$
- `0x86`: `BCLR Rr, Imm4` — Bit clear by immediate: $Rr \leftarrow Rr \ \& \ \sim(1 \ll Imm4)$
- `0x87`: `BINV Rr, Rl` — Bit invert: $Rr \leftarrow Rr \oplus (1 \ll (Rl \ \& \ 0x1F))$
- `0x88`: `BINV Rr, Imm4` — Bit invert by immediate: $Rr \leftarrow Rr \oplus (1 \ll Imm4)$
- `0x89`: `BGET Rr, Rl` — Bit get: $Rr \leftarrow (Rr \gg (Rl \ \& \ 0x1F)) \ \& \ 1$
- `0x8A`: `BGET Rr, Imm4` — Bit get by immediate: $Rr \leftarrow (Rr \gg Imm4) \ \& \ 1$
- `0x8B`: `TAS (Rr), Rl` — Atomic 32-bit swap: $tmp \leftarrow \text{Mem32}[Rr];\ \text{Mem32}[Rr] \leftarrow Rl;\ Rl \leftarrow tmp$ (word-aligned)
- `0x8C`: `REV32 Rr` — Endianness byte-swap: $Rr \leftarrow \{Rr[7:0], Rr[15:8], Rr[23:16], Rr[31:24]\}$
- `0x8D`: `BEXTR Rr, Rl, pos, len` / `SBEXTR Rr, Rl, pos, len` — 32-bit (2-word) bit-field extract with the field in the second word: $pos = Imm16[4:0]$, $len = Imm16[9:5]$; $Rr \leftarrow (Rl \gg pos) \ \& \ ((1 \ll len) - 1)$, and when $Imm16[15]$ is 1 (`SBEXTR`) sign-extended from bit $len - 1$ (a field of length 0 is 0). `Rl` is unchanged; $PC \leftarrow PC + 4$. A RISC-V I-type immediate is `SBEXTR Rr, Rl, 20, 12`

### 4.7 Relational Comparisons (0x90 - 0x9D)
- `0x90`: `SLT Rr, Rl` — Unsigned less than: $Rr \leftarrow (Rr_{\text{unsigned}} < Rl_{\text{unsigned}}) \ ? \ 1 : 0$
- `0x91`: `SLT Rr, Imm4` — Unsigned less than $Imm4$ ($0 \ldots 15$)
- `0x92`: `SLT Rr, -Imm4` — Unsigned less than $(2^{32} - Imm4)$
- `0x93`: `SLT R14, Imm8` — Unsigned less than $Imm8$ ($0 \ldots 255$)
- `0x94`: `SLT R14, -Imm8` — Unsigned less than $(2^{32} - Imm8)$
- `0x95`: `SSLT Rr, Rl` — Signed less than: $Rr \leftarrow (Rr_{\text{signed}} < Rl_{\text{signed}}) \ ? \ 1 : 0$
- `0x96`: `SSLT Rr, Imm4` — **(signed imm)** Signed less than $\text{sext}(Imm4)$ ($-8 \ldots 7$)
- `0x97`: `SSLT Rr, -Imm4` — Signed less than $-Imm4$ ($0 \ldots -15$)
- `0x98`: `SSLT R14, Imm8` — **(signed imm)** Signed less than $\text{sext}(Imm8)$ ($-128 \ldots 127$)
- `0x99`: `SSLT R14, -Imm8` — Signed less than $-Imm8$ ($0 \ldots -255$)
- `0x9A`: `SEQ Rr, Rl` — Set on Equal: $Rr \leftarrow (Rr == Rl) \ ? \ 1 : 0$
- `0x9B`: `SNE Rr, Rl` — Set on Not Equal: $Rr \leftarrow (Rr \ne Rl) \ ? \ 1 : 0$
- `0x9C`: `SLE Rr, Rl` — Set on Less/Equal (Unsigned): $Rr \leftarrow (Rr_{\text{unsigned}} \le Rl_{\text{unsigned}}) \ ? \ 1 : 0$
- `0x9D`: `SSLE Rr, Rl` — Set on Less/Equal (Signed): $Rr \leftarrow (Rr_{\text{signed}} \le Rl_{\text{signed}}) \ ? \ 1 : 0$

### 4.8 Control Flow (0xA0 - 0xA4)
All PC-relative targets below are relative to the address of the instruction itself (written $PC$).
- `0xA0`: `JMP Rr, Rl` — Indirect Jump and Link: $tmp \leftarrow Rr;\ Rl \leftarrow PC + 2;\ PC \leftarrow tmp$. `Rr` is read before `Rl` is written, so `JMP R14, R14` is valid.
  - Alias `RCALL Rr` = `JMP Rr, R14`; alias `RRET` = `JMP R14, R0`.
- `0xA1`: `RJUMP Rr, Rl` — Relative Jump and Link: $Rl \leftarrow PC + 2;\ PC \leftarrow PC + (\text{signed}(Rr) \times 2)$
- `0xA2`: `TRAP Rr` — Enter trap vector $Rr[3:0]$; $R14 \leftarrow PC + 2$
- `0xA3`: `TRAP Imm4` — Enter trap vector $Imm4$; $R14 \leftarrow PC + 2$
- `0xA4`: `BRANCH Rr` — Relative branch without linking: $PC \leftarrow PC + (\text{signed}(Rr) \times 2)$

### 4.9 Relative Branches (0xB0 - 0xCF)
Displacements are unsigned halfword counts added to (forward) or subtracted from (backward) the address of the branch instruction itself. A displacement of 0 branches to itself.

#### Forward Branches (0xB0 - 0xBB)
- `0xB0`: `FBRA Imm8` — Unconditional forward branch: $PC \leftarrow PC + (Imm8 \times 2)$
- `0xB1`: `FBRA.Z Rr, Rl` — If $Rr == 0$: $PC \leftarrow PC + (Rl \times 2)$
- `0xB2`: `FBRA.N Rr, Rl` — If $Rr < 0$: $PC \leftarrow PC + (Rl \times 2)$
- `0xB3`: `FBRA.P Rr, Rl` — If $Rr > 0$: $PC \leftarrow PC + (Rl \times 2)$
- `0xB4`: `FBRA.Z Rr, Imm4` — If $Rr == 0$: $PC \leftarrow PC + (Imm4 \times 2)$
- `0xB5`: `FBRA.N Rr, Imm4` — If $Rr < 0$ (Bit 31 is 1): $PC \leftarrow PC + (Imm4 \times 2)$
- `0xB6`: `FBRA.P Rr, Imm4` — If $Rr > 0$ (Signed positive): $PC \leftarrow PC + (Imm4 \times 2)$
- `0xB7`: `FBRA.Z R14, Imm8` — If $R14 == 0$: $PC \leftarrow PC + (Imm8 \times 2)$
- `0xB8`: `FBRA.N R14, Imm8` — If $R14 < 0$: $PC \leftarrow PC + (Imm8 \times 2)$
- `0xB9`: `FBRA.P R14, Imm8` — If $R14 > 0$: $PC \leftarrow PC + (Imm8 \times 2)$
- `0xBA`: `FBRA.NZ Rr, Imm4` — If $Rr \ne 0$: $PC \leftarrow PC + (Imm4 \times 2)$
- `0xBB`: `FBRA.NZ R14, Imm8` — If $R14 \ne 0$: $PC \leftarrow PC + (Imm8 \times 2)$

#### Backward Branches (0xC0 - 0xCB)
- `0xC0`: `BBRA Imm8` — Unconditional backward branch: $PC \leftarrow PC - (Imm8 \times 2)$
- `0xC1`: `BBRA.Z Rr, Rl` — If $Rr == 0$: $PC \leftarrow PC - (Rl \times 2)$
- `0xC2`: `BBRA.N Rr, Rl` — If $Rr < 0$: $PC \leftarrow PC - (Rl \times 2)$
- `0xC3`: `BBRA.P Rr, Rl` — If $Rr > 0$: $PC \leftarrow PC - (Rl \times 2)$
- `0xC4`: `BBRA.Z Rr, Imm4` — If $Rr == 0$: $PC \leftarrow PC - (Imm4 \times 2)$
- `0xC5`: `BBRA.N Rr, Imm4` — If $Rr < 0$: $PC \leftarrow PC - (Imm4 \times 2)$
- `0xC6`: `BBRA.P Rr, Imm4` — If $Rr > 0$: $PC \leftarrow PC - (Imm4 \times 2)$
- `0xC7`: `BBRA.Z R14, Imm8` — If $R14 == 0$: $PC \leftarrow PC - (Imm8 \times 2)$
- `0xC8`: `BBRA.N R14, Imm8` — If $R14 < 0$: $PC \leftarrow PC - (Imm8 \times 2)$
- `0xC9`: `BBRA.P R14, Imm8` — If $R14 > 0$: $PC \leftarrow PC - (Imm8 \times 2)$
- `0xCA`: `BBRA.NZ Rr, Imm4` — If $Rr \ne 0$: $PC \leftarrow PC - (Imm4 \times 2)$
- `0xCB`: `BBRA.NZ R14, Imm8` — If $R14 \ne 0$: $PC \leftarrow PC - (Imm8 \times 2)$

#### Long Branches (0xBC - 0xBF, 0xCC - 0xCF)
2-word instructions: the second word is a signed displacement $disp16$ in halfwords from the instruction's own address, so they reach ±32K halfwords (±64 KiB) either way. Not taken, execution goes on at $PC + 4$. `RJUMP disp16` links $PC + 4$. With these, code can be moved anywhere in memory and still run (with `LEA`, §4.1, for its data).
- `0xBC`: `BRA.Z Rr, disp16` — If $Rr == 0$: $PC \leftarrow PC + (disp16 \times 2)$
- `0xBD`: `BRA.NZ Rr, disp16` — If $Rr \ne 0$: $PC \leftarrow PC + (disp16 \times 2)$
- `0xBE`: `BRA.N Rr, disp16` — If $Rr < 0$: $PC \leftarrow PC + (disp16 \times 2)$
- `0xBF`: `BRA.P Rr, disp16` — If $Rr > 0$: $PC \leftarrow PC + (disp16 \times 2)$
- `0xCC`: `BRA disp16` — $PC \leftarrow PC + (disp16 \times 2)$
- `0xCD`: `RJUMP disp16, Rl` — Relative jump and link: $Rl \leftarrow PC + 4;\ PC \leftarrow PC + (disp16 \times 2)$ (pasm: `RJUMP label, Rl`; `RCALL label` is `RJUMP label, R14`)
- `0xCE`: `BEQ Rr, Rl, disp16` — If $Rr == Rl$: $PC \leftarrow PC + (disp16 \times 2)$
- `0xCF`: `BNE Rr, Rl, disp16` — If $Rr \ne Rl$: $PC \leftarrow PC + (disp16 \times 2)$

### 4.10 Context & Interconnect Operations (0xD0 - 0xE7)
- `0xD0`: `XCHG Rr` — Exchange active $Rr$ with shadow register $Sr$
- `0xD1`: `XCHGALL` — Swap $R1$–$R15$ with $S1$–$S15$
- `0xD2`: `XCHGMOST` — Fast interrupt context swap: swap $R1$–$R14$ with $S1$–$S14$ (preserving $SP$)
- `0xD3`, `0xD4`: Reserved for future instructions (formerly `RBASE`, the register window, now removed). Until they are assigned they are undefined opcodes and raise Vector 15.

FIFO channels are 256 entries deep. A channel number is taken modulo the number of implemented channels.
- `0xE0`: `FIFO.R Rr, Rl` — Blocking read from channel `Rl` into `Rr`; stalls until data is available
- `0xE1`: `FIFO.W Rr, Rl` — Write `Rr` to channel `Rl`; dropped if the channel is full. On a network on chip it waits while the network interface can't take it yet (its injection queue is full), and `FIFO.TRYW` returns 0 then
- `0xE4`: `FIFO.STAT Rr, Rl` — Status of channel `Rl` into `Rr`
  - Status word: `bit[0]` = empty, `bit[1]` = full, `bits[16:8]` = current entry count
- `0xE2`: `MBOX Rr, Rl` — Signal core `Rl[7:0]` with the value of `Rr`: it takes trap vector `Rl[11:8]` (see §3, `MBOX` traps). Core `0xFF` is every other core (a broadcast; a core whose broadcast slot is still full drops it). It waits while it can't be sent: the target's queue is full, or the core's last `MBOX` is still unanswered.
- `0xE3`: `RETI` — Return from an `MBOX` trap: $PC \leftarrow EPC$, and unmask `MBOX` traps
- `0xE5`: `MBOX Rr, Imm4` — As `MBOX Rr, Rl`, with vector `Imm4`, to the core's default target (set by the HDL or psim's `mbox_target`, and changed by `CONFIG`)
- `0xE8`: `EI` — Enable the asynchronous traps (today `MBOX`)
- `0xE9`: `DI` — Disable the asynchronous traps: an `MBOX` waits until `EI` or `RETI`
- `0xEA`: `WAIT` — Sleep until an asynchronous trap is pending (today an `MBOX`), whether or not it is masked. Unmasked, it is taken, with `EPC` past the `WAIT` (`RETI` returns after it); masked, execution goes on after the `WAIT` and the `MBOX` stays queued, so `DI` … check … `WAIT` … `EI` has no race. On a core that doesn't take `MBOX` traps a `WAIT` never ends
- `0xEB`: `HALT` — Sleep until the core is reset (the conductor restarts it through `RST_CTRL`). No `MBOX` is taken while halted
- `0xEC`: `CPUINFO Rr, Imm4` — $Rr \leftarrow$ item `Imm4` of what the core is. Every core has it (it is how software finds out which optional features a core has), and it takes one cycle. The items (`CPUINFO_*` in `lib/common.inc`):

  | Item | Name | Value |
  |---|---|---|
  | 0 | `ID` | `0x54524150`: "PART", with 'P' the low byte, so it reads "PART" once stored to memory |
  | 1 | `VERSION` | The ISA's major version in bits 31:16 and the implementation's minor version in bits 15:0: today `0x00010000` (1.0) |
  | 2 | `CORE_ID` | The core's number (in Parcore: 0–3 the stage cores, 7 the conductor) |
  | 3 | `TCM_BYTES` | The core's local memory, in bytes |
  | 4 | `CLOCK_KHZ` | The clock the core was built for, in kHz: also the number of cycles in 1 ms |
  | 5 | `COUNTS` | Bits 7:0 the number of FIFO channels; bits 15:8 log2 of the FIFO depth (8 for 256 entries); bits 23:16 the number of cores in the system, counted up to the highest core number (0: not said, as on every core built before December 2026); the rest 0 |
  | 6 | `CAPS0` | One bit per optional feature, 1 when the core has it: bit 0 the multiplier, 1 the divider, 2 the pointer modes, 3 byte and halfword loads and stores, 4 the shadow bank, 5 the 2-word PC-relative instructions, 6 the immediate `BEXTR`, 7 `WAIT`/`HALT`, 8 taking `MBOX` traps, 9 load overlap (a timing feature: the instruction after a load may run while the load's data is written), 10 wide fetch (a timing feature: the 2-word instructions take one cycle), 11 `XTRA` escape prefix (`0xF0`), 12 full IEEE 754 FPU32 (`fam=000`, `F0`-`F15`), 13 FPU32 FMA (`FMADD.S`/`FMSUB.S`). Bits 14-18 are reserved (14 `FTZ` reserved/0, 15 `FPU64`, 16 `VEC`, 17 `MAT`, 18 `INT64`). Bits 19-31 are 0, reserved |
  | 7 | `CAPS1` | 0, reserved for more features |
  | 8–15 | — | 0, reserved |

  An item that isn't defined gives 0, so software can ask for one a core may not have.
- `0xE6`: `FIFO.TRYR Rr, Rl` — Non-blocking read from channel `Rl`: if data, $Rr \leftarrow$ data and $R14 \leftarrow 1$; else $R14 \leftarrow 0$ ($Rr$ unchanged)
- `0xE7`: `FIFO.TRYW Rr, Rl` — Non-blocking write of `Rr` to channel `Rl`: $R14 \leftarrow 1$ if accepted, $0$ if full

### 4.11 Extended Instructions: `XTRA` (`0xF0`) & FPU32 (`fam = 000`)

Full roadmap and rationale: `Documentation/Archived/road_to_fpu.md` (decisions FPU-1 through FPU-5). Cores without `XTRA` (or without the requested family/sub-opcode) raise Vector 15.

`0xF0`: `XTRA` is a 32-bit (2-word, little-endian) escape instruction at an even PC (`PC + 4` when done):
- Word 0 (`PC + 0`): `[15:8]` `0xF0`, `[7:4]` `Rd`/`Fd`, `[3:0]` `Rs1`/`Fs1`.
- Word 1 (`PC + 2`): `[15:13]` `fam` (3 bits), `[12:8]` `sub` (5 bits), `[7:4]` `Rs2`/`Fs2`, `[3:0]` `rm`/`Rs3`/`Fs3`.

Families (`fam`): `000` = FPU32 (IEEE 754 binary32), `001` = FPU64 (reserved), `010` = Vector/SIMD (reserved), `011` = Matrix (reserved), `100` = 64-bit integer helpers (reserved), `101` = custom/vendor (reserved), `110`-`111` = reserved.

Rounding modes (`rm` field): `0000` = dynamic (`FPCSR.rm`), `0001` = `RNE`, `0010` = `RTZ`, `0011` = `RDN`, `0100` = `RUP`, `0101` = `RMM`, `0110`-`1111` = reserved (Vector 15). For `FMADD.S`/`FMSUB.S`, `[3:0]` encodes `Fs3` and the rounding mode comes from `FPCSR.rm`. For `FLW`/`FSW`, `[7:0]` is a signed 8-bit word offset (`sext(disp8) * 4`, `-512` to `+508` bytes).

- **FP registers**: Dedicated `F0`-`F15` (16 x 32-bit, all writable; `F0` is not hardwired to zero). Calling convention: `F1`-`F4` args/return (`F1`), `F5`-`F10` callee-saved, `F0` and `F11`-`F15` caller-saved scratch.
- **`FPCSR`** (32-bit, reset `0`): bits `2:0` rounding mode (`000` = `RNE`, `001` = `RTZ`, `010` = `RDN`, `011` = `RUP`, `100` = `RMM`); bits `7:3` sticky flags (`3`=`NX`, `4`=`UF`, `5`=`OF`, `6`=`DZ`, `7`=`NV`); bits `31:8` reserved (`0`). Full IEEE 754 subnormals are always active; no FP traps in v1. Canonical qNaN: `0x7FC00000`.

#### FPU32 Sub-Opcodes (`fam = 000`)

| `sub` | Mnemonic | Semantics |
|---|---|---|
| `0x00` | `FADD.S Fd, Fs1, Fs2` | `Fd = Fs1 + Fs2` (full IEEE 754 binary32) |
| `0x01` | `FSUB.S Fd, Fs1, Fs2` | `Fd = Fs1 - Fs2` |
| `0x02` | `FMUL.S Fd, Fs1, Fs2` | `Fd = Fs1 * Fs2` |
| `0x03` | `FDIV.S Fd, Fs1, Fs2` | `Fd = Fs1 / Fs2` |
| `0x04` | `FSQRT.S Fd, Fs1` | `Fd = sqrt(Fs1)` |
| `0x05` | `FMIN.S Fd, Fs1, Fs2` | `Fd = minNum(Fs1, Fs2)` |
| `0x06` | `FMAX.S Fd, Fs1, Fs2` | `Fd = maxNum(Fs1, Fs2)` |
| `0x07` | `FMADD.S Fd, Fs1, Fs2, Fs3` | `Fd = fma(Fs1, Fs2, Fs3)` (`HAS_FPU32_FMA`; `psim` now, hardware deferred) |
| `0x08` | `FMSUB.S Fd, Fs1, Fs2, Fs3` | `Fd = fma(Fs1, Fs2, -Fs3)` (`HAS_FPU32_FMA`; `psim` now, hardware deferred) |
| `0x09` | `FNEG.S Fd, Fs1` | `Fd = Fs1 ^ 0x80000000` |
| `0x0A` | `FABS.S Fd, Fs1` | `Fd = Fs1 & 0x7FFFFFFF` |
| `0x0B` | `FSGNJ.S Fd, Fs1, Fs2` | `Fd = (Fs1 & 0x7FFFFFFF) | (Fs2 & 0x80000000)` |
| `0x0C` | `FEQ.S Rd, Fs1, Fs2` | GPR `Rd = (Fs1 == Fs2) ? 1 : 0` (quiet; `-0.0 == +0.0`) |
| `0x0D` | `FLT.S Rd, Fs1, Fs2` | GPR `Rd = (Fs1 < Fs2) ? 1 : 0` (signaling) |
| `0x0E` | `FLE.S Rd, Fs1, Fs2` | GPR `Rd = (Fs1 <= Fs2) ? 1 : 0` (signaling) |
| `0x0F` | `FCLASS.S Rd, Fs1` | GPR `Rd = 10-bit class mask` (RISC-V layout) |
| `0x10` | `FCVT.S.W Fd, Rs1` | `f32` from signed `s32` |
| `0x11` | `FCVT.S.WU Fd, Rs1` | `f32` from unsigned `u32` |
| `0x12` | `FCVT.W.S Rd, Fs1` | signed `s32` from `f32` (saturating) |
| `0x13` | `FCVT.WU.S Rd, Fs1` | unsigned `u32` from `f32` (saturating) |
| `0x14` | `FRDCSR Rd` | GPR `Rd = FPCSR` |
| `0x15` | `FWRCSR Rd, Rs1` | GPR `Rd = old; FPCSR = Rs1` |
| `0x16` | `FMV.W.X Fd, Rs1` | `Fd = bits(Rs1)` |
| `0x17` | `FMV.X.W Rd, Fs1` | `Rd = bits(Fs1)` |
| `0x18` | `FLW Fd, disp8(Rs1)` | `Fd = Mem32[Rs1 + sext(disp8)*4]` (4-byte aligned, Vector 14 on misalign) |
| `0x19` | `FSW Fd, disp8(Rs1)` | `Mem32[Rs1 + sext(disp8)*4] = Fd` (4-byte aligned, Vector 14 on misalign) |
| `0x1A`-`0x1F` | Reserved | Vector 15 |

---

## 5. Reference Simulator Conventions (`psim`)
These behaviours are specific to the simulator and are not architectural:
- Channel 0 is the console: `FIFO.W` to channel 0 prints `Rr[7:0]` to stdout, and `FIFO.R` on an empty channel 0 polls stdin.
- A `TRAP 0` instruction ends the run (reporting `R1`), unless psim is given `--no-exit-on-reset`, in which case it jumps to the reset vector. A `TRAP 15` instruction ends the run as an out-of-bounds / sentinel trap. In the debugger (`--debug`) both stop at the debugger prompt instead.
- Every other trap, including a misaligned access (Vector 14), goes to its vector as on hardware.
- Execution stops if the PC leaves simulated memory (default 128 KiB, address-wrapped for data accesses), or after 10,000,000 cycles (change it with `--max-cycles`).
- Exit code: 0 after `TRAP 0`, 15 after `TRAP 15` (1–14 are reserved for traps that may end a run in future), 16 for a simulator error (file not found, bad arguments), 17 when the cycle limit is reached, 18 when the PC runs past the end of memory, 19 when a cluster deadlocks.
- Opcodes not listed in this document raise Vector 15, in the simulator as on hardware.
- `psim -C <file.json>` runs several cores in lock step, with FIFO channels routed between cores, a shared memory window, and `MBOX` between cores (see the simulator documentation). With one core, `MBOX` does nothing.
- A cluster run that can make no progress (every running core waiting on an empty FIFO) ends with exit code 19.

---

## Revision Notes
Added `LDI` (`0x07`) and `LDIS` (`0x08`) per Addendum 03:
- §4 / §4.1: Documented 32-bit (2-word) instruction layout and semantics for `LDI Rl, Imm16` and `LDIS Rl, Imm16`.

Aligned with `psim` (then `psim.py`):
- §4.2: Memory opcode layout replaced. Pre-increment and post-decrement forms were added. The base+offset and SP+offset forms were removed.
- §4.10: FIFO opcodes moved to `0xE4`–`0xE7`. Register-channel forms were added, and TRYR/TRYW now report status in R14.
- §4.9: Register-displacement branches `0xB1`–`0xB3` / `0xC1`–`0xC3` were added. Displacements are now defined relative to the branch address.
- §4.6: BEXTR is now a bit-field extract. CLZ and TAS are now fully specified. JTBL takes only `Rr`.
- §4.3 / §4.5 / §4.7: Signed-immediate forms were marked. Divide-by-zero results were defined.
- §3: Trap entry writes R14.

Merged from the retired `particle_processor_architecture_specification.md`, and aligned with the hardware:
- §2: Memory system and multi-core summary. §3: Interruptible stalls.
- §4.10: `0xE5` is `MBOX Rr, Imm4`, as in the hardware; the immediate-channel `FIFO.STAT Rr, Chan` form was removed. `FIFO.R` and `FIFO.W` take the channel in a register (`Rl`), as in the hardware, instead of an immediate.

Added the 2-word PC-relative instructions (item 13 of Road to GHz, 420–433):
- §4.1: `LEA` (`0x09`). §4.9: the long branches `0xBC`–`0xBF` and `0xCC`–`0xCF`. §2: they can be left out of a core.
- §4.6: the immediate `BEXTR`/`SBEXTR` (`0x8D`), which can be left out too; `JTBL` takes its entry size from `Rl[1:0]`.
- §4.10: `WAIT` (`0xEA`) and `HALT` (`0xEB`), which can be left out too.

Added `CPUINFO` (item 21 of Road to GHz, 511–518):
- §4.10: `CPUINFO Rr, Imm4` (`0xEC`), which every core has: the core's ID, version, number, local memory, clock and features.
- §4.10: `CAPS0` bit 10, wide fetch (row 26 of Road to GHz, 520–522).
- §4.10: `COUNTS` bits 23:16, the system's cores (ParticleMan's PM-739).

Added `XTRA` (`0xF0`) and FPU32 (`fam = 000`, `Documentation/Archived/road_to_fpu.md`, FPU-1 through FPU-5):
- §4.10: `CAPS0` bits 11-13 (`XTRA`, `FPU32`, `FPU32_FMA`) and reserved bits 14-18 (`FTZ`, `FPU64`, `VEC`, `MAT`, `INT64`).
- §4.11: 32-bit `XTRA` escape encoding, dedicated `F0`-`F15` register bank, `FPCSR`, and FPU32 sub-opcodes `0x00`-`0x19`.

Removed `RBASE` (register windowing):
- §2: 16 registers and 16 shadow registers; `XCHGALL` swaps `R1`–`R15`.
- §4.10: `0xD3` and `0xD4` are reserved for future instructions, and raise Vector 15 until then.
