# Road to FPU

Roadmap for adding IEEE 754 floating-point support to **Particle**, starting
with 32-bit floats (`f32`) while preserving ample opcode and capability space
for future 64-bit integers, 64-bit floats (`f64`), vector/SIMD, and matrix
extensions.

Phases 0 through 4 are **complete and verified** (30 December 2026). Decisions
FPU-1 through FPU-5 are agreed and recorded in section 11. Remaining follow-ups
are measuring Pano G2 area/timing before enabling `enableFpu32` or
`enableFpu32Fma` on board builds, and the reserved Phase 5 extensions.

---

## 1. Summary & Agreed Architecture

| Area | Decision |
|---|---|
| **Encoding** | Single 2-word (32-bit) primary escape opcode: **`XTRA` (`0xF0`)** (FPU-1) |
| **Register file (v1)** | **Dedicated `F0`-`F15`** (16 x 32-bit, all writable; FPU-2, FPU-5) |
| **FP32 compliance** | **Full IEEE 754 binary32** including subnormals (FPU-3) |
| **FMA (`FMADD.S`/`FMSUB.S`)** | Opcodes & `psim` support now; **hardware deferred** until Pano G2 area/timing is measured (FPU-4) |
| **Rounding & exceptions** | Dynamic rounding mode + sticky flags in one 32-bit `FPCSR`; no FP traps |
| **Capability bits** | `CPUINFO CAPS0` bits 11-18 (`HAS_XTRA`, `HAS_FPU32`, `HAS_FPU32_FMA`, reserved `HAS_FPU32_FTZ`, `HAS_FPU64`, `HAS_VEC`, `HAS_MAT`, `HAS_INT64`) |
| **Core config** | New `CpuConfig` flags, all **`false` by default** (Parcore Verilog stays byte-identical) |
| **Software fallback** | `lib/float32.asm` soft-float library so existing cores can run `f32` Action code immediately |
| **Future 64-bit headroom** | **89 primary opcodes stay free** (including `0xF1`-`0xFF` and `0x3A`-`0x3F`), plus `XTRA` families `001`-`111` |

---

## 2. Why `XTRA` Instead of Primary Opcodes?

Today the 256-entry primary opcode map (`Documentation/particle_spec.md`, §4)
has **90 free slots**:

| Range | Free Opcodes | Count |
|---|---|---|
| `0x0A`-`0x0F` | Loads & immediates | 6 |
| `0x1A`-`0x1F` | 8-bit loads/stores | 6 |
| `0x2A`-`0x2F` | 16-bit loads/stores | 6 |
| `0x3A`-`0x3F` | 32-bit loads/stores | 6 |
| `0x49`-`0x4F` | Unsigned arithmetic | 7 |
| `0x58`-`0x5F` | Signed arithmetic | 8 |
| `0x74`-`0x77` | Logic / shifts | 4 |
| `0x8E`-`0x8F` | Bit manipulation | 2 |
| `0x9E`-`0x9F` | Comparisons | 2 |
| `0xA5`-`0xAF` | Control flow | 11 |
| `0xD3`-`0xDF` | Reserved (`0xD3`-`0xD4` formerly `RBASE`) | 13 |
| `0xED`-`0xEF` | System / interconnect | 3 |
| `0xF0`-`0xFF` | Completely unused | 16 |
| **Total** | | **90** |

Putting FP32 directly in the primary table would consume 25-30 slots right away
and force destructive 2-operand forms (`Fd = Fd op Fs`) with no room for
rounding modes or future FP64 / vector / matrix ops.

Using **`XTRA` (`0xF0`)** as a 2-word (32-bit) escape prefix solves all of
those problems:

1. **Cost is 1 primary opcode.** 89 slots remain free, including `0xF1`-`0xFF`
   and `0x3A`-`0x3F` for future 64-bit integer instructions (`LD64`, `ST64`,
   64-bit ALU) or a second escape prefix.
2. **Matches existing 2-word machinery.** Particle already decodes 32-bit
   instructions (`LDI`, `LDIS`, `LEA`, `BEXTR`/`SBEXTR`, long branches), and
   `enableWideFetch` fetches both halfwords in one cycle with no bubble.
3. **3-operand non-destructive encoding.** `Fd = Fs1 op Fs2` reduces register
   copies and spills in floating-point codegen.
4. **Clean extension path.** 3 family bits (`fam`) give 8 independent extension
   domains: FPU32, FPU64, Vector/SIMD, Matrix, and more.
5. **Clean gating & trapping.** Cores without `XTRA` or a specific family trap
   to Vector 15 (`TRAP_ILLEGAL`), matching every other optional feature. The
   integer critical path in `hdl/particle` stays untouched when `enableXtra` is
   `false`.

---

## 3. `XTRA` Encoding (32-bit, Little-Endian)

`XTRA` consists of two consecutive 16-bit halfwords at an even PC (`PC + 4`
when done):

**Word 0 (`PC + 0`, 16 bits)**
```
15            8 7     4 3     0
+--------------+-------+-------+
|     0xF0     |  Rd   |  Rs1  |
+--------------+-------+-------+
```

**Word 1 (`PC + 2`, 16 bits)**
```
15    13 12         8 7     4 3       0
+-------+------------+-------+---------+
|  fam  |    sub     |  Rs2  | rm/Rs3  |
+-------+------------+-------+---------+
```

- `0xF0`: primary opcode `XTRA`.
- `Rd` / `Fd`: destination register (`R0`-`R15` or `F0`-`F15`, per instruction;
  for `FSW`, holds source `Fs2`).
- `Rs1` / `Fs1`: source register 1 (`R0` reads `0`; `F0` is a normal writable
  FP register).
- `fam` (3 bits, 8 families):
  - `000` (`0`): **FPU32** — IEEE 754 binary32 (this roadmap)
  - `001` (`1`): **FPU64** — IEEE 754 binary64 (reserved, future)
  - `010` (`2`): **Vector / SIMD** (reserved, future)
  - `011` (`3`): **Matrix** (reserved, future)
  - `100` (`4`): **64-bit integer helpers** (reserved, if not in primary map)
  - `101` (`5`): Custom / vendor (reserved)
  - `110`-`111` (`6`-`7`): Reserved
- `sub` (5 bits): 32 sub-opcodes per family.
- `Rs2` / `Fs2`: source register 2 (`0000` for unary / CSR / move ops).
- `rm/Rs3` (4 bits):
  - For normal FP ops: rounding mode override:
    - `0000`: dynamic (use `FPCSR.rm`)
    - `0001`: `RNE` (round to nearest, ties to even)
    - `0010`: `RTZ` (round toward zero)
    - `0011`: `RDN` (round down, toward -Inf)
    - `0100`: `RUP` (round up, toward +Inf)
    - `0101`: `RMM` (round to nearest, ties away from zero)
    - `0110`-`1111`: reserved (Vector 15)
  - For fused multiply-add ops (`FMADD.S`, `FMSUB.S`): encodes `Fs3`, and the
    rounding mode comes from `FPCSR.rm`.
  - For `FLW` / `FSW`: `[7:0]` (combined `Rs2:rm`) is a signed 8-bit word
    offset (`disp8 * 4`, range `-512` to `+508` bytes from `Rs1`).

---

## 4. Dedicated Register Bank: `F0`-`F15` (and Why 16 vs. 32)

### Why 16 FP Registers (`F0`-`F15`) Instead of 32 (`F0`-`F31`)

A 32-bit `XTRA` instruction has **24 payload bits** (`[7:0]` in Word 0 plus
`[15:0]` in Word 1):

- **With 16 registers (`F0`-`F15`, 4 bits per field):**
  - 4-register FMA (`Fd, Fs1, Fs2, Fs3`): `4 * 4 = 16` bits, leaving **`8` bits**
    for `fam` (3) + `sub` (5). Exact fit.
  - 3-register ops (`Fd, Fs1, Fs2`) + `rm` (4): `12 + 4 = 16` bits, leaving
    **`8` bits** for `fam` (3) + `sub` (5). Exact fit.
  - All 16 FP registers are **fully usable** (unlike `R0`-`R15`, where `R0`,
    `R14`, and `R15` are reserved, leaving only 13). You can load `0.0` with
    `FMV.W.X F1, R0`.
  - Smaller FPGA footprint (half the LUT RAM of 32 regs) and 64 bytes of
    context-switch state (vs. 128 bytes).
- **With 32 registers (`F0`-`F31`, 5 bits per field):**
  - 4-register FMA (`Fd, Fs1, Fs2, Fs3`): `4 * 5 = 20` bits, leaving only
    **`4` bits** for `fam` + `sub` — **does not fit** in `XTRA`.
  - 3-register ops (`Fd, Fs1, Fs2`) + `rm` (3): `15 + 3 = 18` bits, leaving only
    **`6` bits** for `fam` + `sub` — **does not fit** in `XTRA`.
  - Supporting 32 FP registers would require either dropping `XTRA` for a
    dedicated block of primary opcodes, adding 48-bit (3-word) instructions, or
    reverting to destructive 2-operand forms.

**Recommendation:** Use **`F0`-`F15`** (all 16 writable) inside `XTRA`. That
gives 16 dedicated FP registers on top of the 13 usable integer registers
with a clean, orthogonal 32-bit encoding (confirmed in FPU-5).

### Proposed `F0`-`F15` Calling Convention

Matches the integer register convention (`R1`-`R4` args, `R5`-`R10`
callee-saved, `R11`-`R13` scratch):

| Registers | Role |
|---|---|
| `F0` | Caller-saved scratch / FP zero-load temp (writable, NOT hardwired to 0) |
| `F1`-`F4` | Caller-saved; FP argument slots 1-4 and FP return value (`F1`) |
| `F5`-`F10` | Callee-saved (preserved across calls) |
| `F11`-`F15` | Caller-saved scratch |

### Context Switching & OS Impact (ParticleMan)

- With dedicated `F0`-`F15`, a full FP context is **68 bytes** (`F0`-`F15` =
  64 bytes + `FPCSR` = 4 bytes).
- **Lazy save/restore** (recommended): track an `FPDIRTY` flag (or save only
  for processes that execute an FPU instruction), so integer-only processes and
  kernel handlers pay zero context-switch overhead.
- Worker traps (`MBOX` notify/stop) that do not touch `F*` registers do not
  need to save them.

---

## 5. Proposed FPU32 Instruction Set (`fam = 000`)

| `sub` | Mnemonic | Semantics | Notes |
|---|---|---|---|
| `0x00` | `FADD.S Fd, Fs1, Fs2` | `Fd = Fs1 + Fs2` | Full IEEE 754 binary32 |
| `0x01` | `FSUB.S Fd, Fs1, Fs2` | `Fd = Fs1 - Fs2` | Full IEEE 754 binary32 |
| `0x02` | `FMUL.S Fd, Fs1, Fs2` | `Fd = Fs1 * Fs2` | Full IEEE 754 binary32 |
| `0x03` | `FDIV.S Fd, Fs1, Fs2` | `Fd = Fs1 / Fs2` | Full IEEE 754 binary32 |
| `0x04` | `FSQRT.S Fd, Fs1` | `Fd = sqrt(Fs1)` | Full IEEE 754 binary32 (`Fs2 = 0`) |
| `0x05` | `FMIN.S Fd, Fs1, Fs2` | `Fd = minNum(Fs1, Fs2)` | IEEE 754-2008 minNum |
| `0x06` | `FMAX.S Fd, Fs1, Fs2` | `Fd = maxNum(Fs1, Fs2)` | IEEE 754-2008 maxNum |
| `0x07` | `FMADD.S Fd, Fs1, Fs2, Fs3` | `Fd = fma(Fs1, Fs2, Fs3)` | Opcode + `psim` now; hardware deferred (`HAS_FPU32_FMA`) |
| `0x08` | `FMSUB.S Fd, Fs1, Fs2, Fs3` | `Fd = fma(Fs1, Fs2, -Fs3)` | Opcode + `psim` now; hardware deferred (`HAS_FPU32_FMA`) |
| `0x09` | `FNEG.S Fd, Fs1` | `Fd = Fs1 ^ 0x80000000` | Bitwise sign flip (preserves NaN payload) |
| `0x0A` | `FABS.S Fd, Fs1` | `Fd = Fs1 & 0x7FFFFFFF` | Clears sign bit |
| `0x0B` | `FSGNJ.S Fd, Fs1, Fs2` | `Fd = (Fs1 & 0x7FFFFFFF) \| (Fs2 & 0x80000000)` | Copy sign (`copysign`) |
| `0x0C` | `FEQ.S Rd, Fs1, Fs2` | `Rd = (Fs1 == Fs2) ? 1 : 0` | Writes GPR `Rd`; quiet; `-0.0 == +0.0` -> `1` |
| `0x0D` | `FLT.S Rd, Fs1, Fs2` | `Rd = (Fs1 < Fs2) ? 1 : 0` | Writes GPR `Rd`; signaling; NaN -> `0`, sets `NV` |
| `0x0E` | `FLE.S Rd, Fs1, Fs2` | `Rd = (Fs1 <= Fs2) ? 1 : 0` | Writes GPR `Rd`; signaling; NaN -> `0`, sets `NV` |
| `0x0F` | `FCLASS.S Rd, Fs1` | `Rd = classify(Fs1)` | Writes GPR `Rd`; 10-bit mask (below) |
| `0x10` | `FCVT.S.W Fd, Rs1` | `f32` from signed `s32` | GPR -> FPR; uses `rm` |
| `0x11` | `FCVT.S.WU Fd, Rs1` | `f32` from unsigned `u32` | GPR -> FPR; uses `rm` |
| `0x12` | `FCVT.W.S Rd, Fs1` | signed `s32` from `f32` | FPR -> GPR; saturates on overflow/NaN; uses `rm` |
| `0x13` | `FCVT.WU.S Rd, Fs1` | unsigned `u32` from `f32` | FPR -> GPR; saturates on overflow/NaN; uses `rm` |
| `0x14` | `FRDCSR Rd` | `Rd = FPCSR` | Read FP control/status register into GPR |
| `0x15` | `FWRCSR Rd, Rs1` | `Rd = old; FPCSR = Rs1` | Swap `FPCSR` (`R0` discards old) |
| `0x16` | `FMV.W.X Fd, Rs1` | `Fd = bits(Rs1)` | Move raw 32-bit pattern GPR -> FPR |
| `0x17` | `FMV.X.W Rd, Fs1` | `Rd = bits(Fs1)` | Move raw 32-bit pattern FPR -> GPR |
| `0x18` | `FLW Fd, disp8(Rs1)` | `Fd = Mem32[Rs1 + sext(disp8)*4]` | 4-byte aligned (Vector 14 on misalign); `disp8` in Word 1 `[7:0]` |
| `0x19` | `FSW Fd, disp8(Rs1)` | `Mem32[Rs1 + sext(disp8)*4] = Fd` | 4-byte aligned (Vector 14 on misalign); `disp8` in Word 1 `[7:0]` |
| `0x1A`-`0x1F` | Reserved | Vector 15 | 6 free slots (`FNMADD.S`, `FRCP.S`, `f16` convert, etc.) |

### `FCLASS.S` 10-bit Result Mask

Matches the RISC-V `fclass` layout:
- Bit 0: `-Inf`
- Bit 1: negative normal
- Bit 2: negative subnormal
- Bit 3: `-0.0`
- Bit 4: `+0.0`
- Bit 5: positive subnormal
- Bit 6: positive normal
- Bit 7: `+Inf`
- Bit 8: signaling NaN (`sNaN`)
- Bit 9: quiet NaN (`qNaN`)

### Canonical NaN and Floating-Point Control/Status (`FPCSR`)

- Canonical quiet NaN produced by arithmetic ops: **`0x7FC00000`**.
- One 32-bit `FPCSR` register per core (reset value: `0x00000000`):
  - Bits `2:0`: rounding mode (`000` = `RNE`, `001` = `RTZ`, `010` = `RDN`, `011` = `RUP`, `100` = `RMM`)
  - Bits `7:3`: sticky exception flags:
    - Bit 3: `NX` (inexact)
    - Bit 4: `UF` (underflow)
    - Bit 5: `OF` (overflow)
    - Bit 6: `DZ` (divide by zero)
    - Bit 7: `NV` (invalid operation)
  - Bits `31:8`: reserved (read 0, ignore writes; full IEEE 754 subnormals are always active)
- No FP trap interrupts in v1: exceptions only set sticky flags.

---

## 6. Capability Bits (`CPUINFO`) and `CpuConfig`

`CPUINFO CAPS0` (`item 6`) currently uses bits `0`-`10` (`0x0001`-`0x0400`).
Bits `11`-`31` are free.

### Proposed `CAPS0` Additions (`lib/common.inc` & `hdl/particle/lib/cpu_config.dart`)

| Bit | Mask | Constant | Meaning |
|---|---|---|---|
| 11 | `0x00000800` | `CPUINFO_HAS_XTRA` | Core recognizes the `0xF0` `XTRA` escape prefix |
| 12 | `0x00001000` | `CPUINFO_HAS_FPU32` | Core implements full IEEE 754 `fam=000` FPU32 + `F0`-`F15` |
| 13 | `0x00002000` | `CPUINFO_HAS_FPU32_FMA` | Core implements `FMADD.S` / `FMSUB.S` |
| 14 | `0x00004000` | `CPUINFO_HAS_FPU32_FTZ` | Reserved (0 for full IEEE 754 cores) |
| 15 | `0x00008000` | `CPUINFO_HAS_FPU64` | Reserved for future `fam=001` FPU64 |
| 16 | `0x00010000` | `CPUINFO_HAS_VEC` | Reserved for future `fam=010` Vector/SIMD |
| 17 | `0x00020000` | `CPUINFO_HAS_MAT` | Reserved for future `fam=011` Matrix |
| 18 | `0x00040000` | `CPUINFO_HAS_INT64` | Reserved for future native 64-bit integer ops |
| 19-31 | — | — | Reserved (0) |

`CPUINFO CAPS1` (`item 7`) stays `0`, reserved for future details (for
example, vector lane width `VLEN` or matrix tile size).

### Proposed `CpuConfig` Fields (`hdl/particle/lib/cpu_config.dart`)

All default to `false` so existing cores and Parcore's generated SystemVerilog
remain **byte-identical**:

- `final bool enableXtra;` (default: `false`)
- `final bool enableFpu32;` (default: `false`, requires `enableXtra`)
- `final bool enableFpu32Fma;` (default: `false`, requires `enableFpu32`, deferred in hardware until Pano G2 area/timing is measured)

Update the `cpuinfoCaps0` getter in `CpuConfig` to emit bits 11-13 from these
flags.

---

## 7. Assembler (`pasm`), Linter (`pasm_lint`), & Simulator (`psim`)

### `pasm` (`apps/tools/pasm`)

- Keep existing assembly output byte-identical (per `working_rules.md`, rule 2).
- Add `--no-fpu32` flag (matching `--no-long-branches`): predefines `__NO_FPU32`
  and rejects `XTRA` FPU32 mnemonics and `F0`-`F15` register names when
  targeting cores without an FPU.
- Recognize `F0`-`F15` as register names (cannot be redefined as labels or
  symbols).
- Parse FPU32 mnemonics (`FADD.S`, `FSUB.S`, `FMUL.S`, `FDIV.S`, `FSQRT.S`,
  `FMIN.S`, `FMAX.S`, `FMADD.S`, `FMSUB.S`, `FNEG.S`, `FABS.S`, `FSGNJ.S`,
  `FEQ.S`, `FLT.S`, `FLE.S`, `FCLASS.S`, `FCVT.S.W`, `FCVT.S.WU`, `FCVT.W.S`,
  `FCVT.WU.S`, `FRDCSR`, `FWRCSR`, `FMV.W.X`, `FMV.X.W`, `FLW`, `FSW`).
- Support an optional rounding-mode keyword as the final operand (e.g.
  `FADD.S F1, F2, F3, RTZ` or `FCVT.W.S R1, F2, RNE`). Default is dynamic
  (`0000`).
- Support `FLW F1, offset(R2)` / `FSW F1, offset(R2)` where `offset` is a
  4-byte-aligned byte offset in `[-512, +508]`.
- Add `.float <v1>, <v2>, ...` directive to emit little-endian IEEE 754
  binary32 words (reserve `.double` for future FP64).
- Update `pasm_lint` / `lib/source_text.dart` register, mnemonic, and directive
  tables.

### `psim`

- Additive flags, off by default until enabled:
  - `--fpu32` (adds `F0`-`F15` + `FPCSR`, sets `HAS_XTRA | HAS_FPU32` in `CAPS0`)
  - `--fpu32-fma` (enables `FMADD.S`/`FMSUB.S`, sets `HAS_FPU32_FMA`; implies `--fpu32`)
  - Matching cluster JSON keys (`"fpu32": true`, `"fpu32_fma": true`)
- Implement exact **full IEEE 754 binary32** semantics in Dart (handle
  double-rounding, subnormals, signed zero, `sNaN`/`qNaN`, canonical NaN
  `0x7FC00000`, all 5 rounding modes, and sticky flags bit-accurately).
- Debugger (`--debug`): display `F0`-`F15` (as float and hex bits) and `FPCSR`
  flags/rounding mode.
- Differential ISA test suite (`make test-particle-isa`) covering normal ops,
  subnormals, `+0`/`-0`, `+Inf`/`-Inf`, `sNaN`/`qNaN`, rounding modes,
  `FMADD.S`/`FMSUB.S`, `FLW`/`FSW` alignment traps, and `FCVT` saturation.

---

## 8. Action Language & Compiler Changes

The Action grammar (`apps/tools/action/lib/src/parser.dart`) **already**
parses `f32`, `f64`, and `FLOAT` literals (currently LLVM-only).

### Type Checker & Language Rules

- Enable `f32` on `--target particle`. Keep `f64` LLVM-only with a clear
  compile error until FP64 (or soft-`f64`) is implemented.
- Arithmetic: `+`, `-`, `*`, `/`, unary `-`, compound `+= -= *= /=`.
- Disallow `%`, bitwise `& | ^ ~ << >>`, `++`, `--` on `f32`.
- Comparisons: `==`, `!=`, `<`, `<=`, `>`, `>=` (returning `bool`).
- Conversions: explicit `f32(x)`, `s32(x)`, `u32(x)` (float-to-int uses `RTZ`,
  matching C/LLVM `fptosi`/`fptoui`).
- Support `f32` everywhere a 32-bit scalar works: locals, globals, `fast`
  zero-page globals, `type` fields, arrays, slices, parameters, return values,
  tuples, and CSP channels.
- `a.equals(b)` and `a.hash()` built in for `f32` (`-0.0` and `+0.0` must
  produce the same hash since `-0.0 == +0.0`).

### Compiler Backend (`apps/tools/action`)

- Add `--float=soft|hard` (default: `soft` for compatibility with existing
  FPGA/Pano cores; `hard` targets `F0`-`F15` + `XTRA` FPU32 instructions).
- **Hard-float codegen**: allocate `f32` values in `F0`-`F15`, pass args in
  `F1`-`F4`, return in `F1`, save/restore callee-saved `F5`-`F10` via
  `FLW`/`FSW` on the stack frame, and emit `FADD.S`, `FSUB.S`, `FMUL.S`,
  `FDIV.S`, `FNEG.S`, `FEQ.S`, `FLT.S`, `FLE.S`, `FCVT.*`, `FMV.*` directly.
- **Soft-float codegen**: keep `f32` in GPRs and emit calls to
  `lib/float32.asm` helpers using the standard `R1`/`R2` -> `R1` calling
  convention.
- **Constants**: emit `.float` (or `.word 0x...` for compatibility) and load
  via `FLW` from a `LEA` constant pool (hard-float) or `LOAD32` (soft-float).
- Integer codegen must remain unchanged (`make bench-action` passes with the
  same results and no more cycles).

### Standard Library

- `lib/float32.asm`: pure Particle assembly full IEEE 754 binary32 library
  (`__fadd32`, `__fsub32`, `__fmul32`, `__fdiv32`, `__fsqrt32`, `__feq32`,
  `__flt32`, `__fle32`, `__fcvt_s_w`, `__fcvt_s_wu`, `__fcvt_w_s`,
  `__fcvt_wu_s`) for cores without `CPUINFO_HAS_FPU32`.
- `lib/std/math`: `sqrt`, `abs`, `min`, `max`, `floor`, `ceil`, `round`,
  `trunc`, `isNaN`, `isInf`, `isFinite`, `toBits`, `fromBits`, constants
  (`PI`, `E`, `INF`, `NAN`), followed later by `sin`, `cos`, `tan`, `atan2`,
  `exp`, `log`, `pow`. Works on both `particle` and `llvm` targets.
- `lib/std/fmt` / `string`: `f32` formatting and parsing (`parseF32`).

---

## 9. Phased Implementation Plan

1. **Phase 0 — Agree on Spec (done)**
   - FPU-1 through FPU-5 agreed and recorded in `Documentation/decisions.md` (30 December 2026).
   - `Documentation/particle_spec.md` §4.10/§4.11 updated (`XTRA`, `F0`-`F15`, `FPCSR`, `CAPS0`).
2. **Phase 1 — Tooling & Soft-Float Foundation (no HDL risk)**
   - Add `CPUINFO_HAS_*` defines to `lib/common.inc`.
   - Implement `XTRA` FPU32 + `F0`-`F15` + `FPCSR` + `FMADD.S`/`FMSUB.S` in
     `psim` (`--fpu32`, `--fpu32-fma`).
   - Add `F0`-`F15`, FPU32 mnemonics, `FLW`/`FSW`, and `.float` directive to
     `pasm` and `pasm_lint`.
   - Write full IEEE 754 `lib/float32.asm` and validate against edge-case
     vectors.
3. **Phase 2 — Action `f32` on Particle**
   - Enable `f32` on `--target particle` with `--float=soft` and `--float=hard`.
   - Add `F0`-`F15` register allocation for `--float=hard`.
   - Add `.act` tests running under both modes in `psim`, plus parity tests
     against `action_llvm`.
   - Verify `make bench-action` is unchanged.
4. **Phase 3 — Hardware FPU32 (`hdl/particle`)**
   - Add `enableXtra`, `enableFpu32`, `enableFpu32Fma` to `CpuConfig` (all
     `false` by default).
   - Build `hdl/particle/lib/fpu32.dart` (ROHD) with dedicated `F0`-`F15`
     register bank and **full IEEE 754** subnormal support:
     - Fast single-cycle path: `FMV.W.X`, `FMV.X.W`, `FNEG.S`, `FABS.S`,
       `FSGNJ.S`, `FCLASS.S`, `FEQ.S`/`FLT.S`/`FLE.S`, `FRDCSR`/`FWRCSR`.
     - Load/store path: `FLW` / `FSW` reusing the core's data port & alignment
       check (Vector 14).
     - Multi-cycle arithmetic: `FADD.S`/`FSUB.S`, `FMUL.S` (DSP-friendly),
       iterative `FDIV.S`/`FSQRT.S` (similar to the existing integer divider
       to keep FPGA LUT usage small).
   - Run ROHD unit tests, Verilator tests, and differential tests against `psim`.
   - Measure LUT/DSP/timing impact on Pano G2 (`XC6SLX100-3`) before deciding
     whether to enable FMA (`HAS_FPU32_FMA`) or ship FPU32 in board builds.
5. **Phase 4 — `lib/std/math` & Formatting**
   - Shared math API across `particle` and `llvm`.
   - Decimal formatting and parsing for `f32`.
6. **Phase 5 — Future Extensions (Reserved Today)**
   - **FP64 (`fam = 001`)**: `F0`-`F15` widened to 64-bit (like RISC-V D) or
     paired; `CPUINFO_HAS_FPU64` (bit 15).
   - **64-bit integer (`LD64`/`ST64`, 64-bit ALU)**: 89 primary opcodes remain
     free (`0xF1`-`0xFF`, `0x3A`-`0x3F`, etc.); `CPUINFO_HAS_INT64` (bit 18).
   - **Vector/SIMD (`fam = 010`)** and **Matrix (`fam = 011`)**: already
     reserved in `XTRA` `fam` and `CAPS0` bits 16-17.
   - **Half-precision (`f16` / `bf16`)** conversions in `fam = 000` free slots
     (`0x1A`-`0x1F`).

---

## 10. Verification Checklist

- Existing tools and tests unaffected when FPU flags are off:
  - `make test-sim`
  - `make test-sim-cluster`
  - `make test-particle-isa`
  - `make bench-action`
  - Parcore generated SystemVerilog stays byte-identical.
- Full IEEE 754 corner-case matrix tested on `lib/float32.asm`, `psim`, and HDL:
  - `+0.0` / `-0.0`
  - `+Inf` / `-Inf`
  - `sNaN` / `qNaN` (quiet/signaling propagation, canonical `0x7FC00000`)
  - Full subnormal arithmetic and gradual underflow
  - All 5 rounding modes (`RNE`, `RTZ`, `RDN`, `RUP`, `RMM`)
  - `FCVT.W.S` / `FCVT.WU.S` saturation and NaN results
  - `FLW` / `FSW` misaligned access raises Vector 14
  - All 5 sticky exception flags (`NX`, `UF`, `OF`, `DZ`, `NV`)

---

## 11. Decisions & Open Questions

### Decided (30 December 2026)

- **FPU-1 (Encoding):** Use `XTRA` (`0xF0`, 32-bit 2-word prefix).
- **FPU-2 (Registers):** Dedicated FP register bank (`F*`), not unified GPRs.
- **FPU-3 (Subnormals):** Full IEEE 754 subnormals everywhere (no `FTZ` shortcut).
- **FPU-4 (FMA):** Define `FMADD.S`/`FMSUB.S` opcodes and `psim` support now;
  defer hardware FMA until Pano G2 area/timing is measured.

- **FPU-5 (Register count):** Confirmed **`F0`-`F15`** (16 writable 32-bit
  registers, matching the 32-bit `XTRA` encoding).

### Open

None.
