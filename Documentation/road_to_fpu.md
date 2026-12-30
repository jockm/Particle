# Road to FPU

Roadmap for adding IEEE 754 floating-point support to **Particle**, starting
with 32-bit floats (`f32`) while preserving ample opcode and capability space
for future 64-bit integers, 64-bit floats (`f64`), vector/SIMD, and matrix
extensions.

This is a design and planning document. Per repository rules, no code or HDL
changes should be made until the open questions at the end are agreed upon.

---

## 1. Summary & Recommended Architecture

| Area | Recommendation |
|---|---|
| **Encoding** | Use a single 2-word (32-bit) primary escape opcode: **`XTRA` (`0xF0`)** |
| **Register file (v1)** | **Unified GPRs (`R0`-`R15`)**; no separate FP register bank yet |
| **FP32 instruction set** | IEEE 754 binary32 arithmetic, sqrt, min/max, cmp, class, int/float convert, `FPCSR` |
| **Rounding & exceptions** | Dynamic rounding mode + sticky flags in one 32-bit `FPCSR`; no FP traps |
| **Capability bits** | `CPUINFO CAPS0` bits 11-18 (`HAS_XTRA`, `HAS_FPU32`, `HAS_FPU32_FMA`, `HAS_FPU32_FTZ`, plus reserved bits for `FPU64`, `VEC`, `MAT`, `INT64`) |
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

Putting FP32 directly in the primary table would consume 20-25 slots right away
and force destructive 2-operand forms (`Rr = Rr op Rl`) with no room for
rounding modes or future FP64 / vector / matrix ops.

Using **`XTRA` (`0xF0`)** as a 2-word (32-bit) escape prefix solves all of
those problems at once:

1. **Cost is 1 primary opcode.** 89 slots remain free, including `0xF1`-`0xFF`
   and `0x3A`-`0x3F` for future 64-bit integer instructions (`LD64`, `ST64`,
   64-bit ALU) or a second escape prefix.
2. **Matches existing 2-word machinery.** Particle already decodes 32-bit
   instructions (`LDI`, `LDIS`, `LEA`, `BEXTR`/`SBEXTR`, long branches), and
   `enableWideFetch` fetches both halfwords in one cycle with no bubble.
3. **3-operand non-destructive encoding.** `Rd = Rs1 op Rs2` reduces register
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
- `Rd`: destination register (`R0`-`R15`; writes to `R0` are discarded).
- `Rs1`: source register 1 (`R0` reads `0.0`).
- `fam` (3 bits, 8 families):
  - `000` (`0`): **FPU32** — IEEE 754 binary32 (this roadmap)
  - `001` (`1`): **FPU64** — IEEE 754 binary64 (reserved, future)
  - `010` (`2`): **Vector / SIMD** (reserved, future)
  - `011` (`3`): **Matrix** (reserved, future)
  - `100` (`4`): **64-bit integer helpers** (reserved, if not in primary map)
  - `101` (`5`): Custom / vendor (reserved)
  - `110`-`111` (`6`-`7`): Reserved
- `sub` (5 bits): 32 sub-opcodes per family.
- `Rs2`: source register 2 (`0000` for unary / CSR instructions).
- `rm/Rs3` (4 bits):
  - For normal FP ops: rounding mode override:
    - `0000`: dynamic (use `FPCSR.rm`)
    - `0001`: `RNE` (round to nearest, ties to even)
    - `0010`: `RTZ` (round toward zero)
    - `0011`: `RDN` (round down, toward -Inf)
    - `0100`: `RUP` (round up, toward +Inf)
    - `0101`: `RMM` (round to nearest, ties away from zero)
    - `0110`-`1111`: reserved (Vector 15)
  - For fused multiply-add ops (`FMADD.S`, `FMSUB.S`): encodes `Rs3`, and the
    rounding mode comes from `FPCSR.rm`.

---

## 4. Register Model: Unified GPRs vs. Dedicated FPRs

### Recommended for v1 (FPU32): Unified GPRs (`R0`-`R15`)

- **Zero ABI / OS change:** `LD32`, `ST32`, `PUSH32`, `POP32`, `LDI`, `LD`,
  and the calling convention (`R1`-`R4` args/return, `R5`-`R10` callee-saved)
  all work for `f32` without new load/store instructions.
- **Zero context-switch cost:** `XCHGMOST` and ParticleMan trap handlers stay
  unchanged (only `FPCSR` needs saving if a process modifies rounding mode).
- **Free bit-casts:** `f32` <-> `u32` bit reinterpretation is a no-op.
- **Smaller FPGA footprint:** Avoids an extra 16x32-bit register file on
  Spartan-6 (Pano G2) and ECP5 (ULX3S).
- **Fits future `f64` convention:** Action already passes 64-bit integers in
  register pairs (`R1`-`R2`, low word first).

### Alternative (Deferred): Dedicated `F0`-`F15` Bank

A separate FP register file reduces register pressure in math-heavy loops and
simplifies wide FP64/vector pipelines, but requires new `FLD`/`FST`/`FMV`
instructions and changes to traps, context switching, and the ParticleMan ABI.
If a future high-end core wants dedicated `F0`-`F15` or `V0`-`V15` registers,
it can allocate them inside `fam = 001` / `010` / `011`.

---

## 5. Proposed FPU32 Instruction Set (`fam = 000`)

| `sub` | Mnemonic | Semantics | Notes |
|---|---|---|---|
| `0x00` | `FADD.S Rd, Rs1, Rs2` | `Rd = Rs1 + Rs2` | IEEE 754 binary32 |
| `0x01` | `FSUB.S Rd, Rs1, Rs2` | `Rd = Rs1 - Rs2` | IEEE 754 binary32 |
| `0x02` | `FMUL.S Rd, Rs1, Rs2` | `Rd = Rs1 * Rs2` | IEEE 754 binary32 |
| `0x03` | `FDIV.S Rd, Rs1, Rs2` | `Rd = Rs1 / Rs2` | IEEE 754 binary32 |
| `0x04` | `FSQRT.S Rd, Rs1` | `Rd = sqrt(Rs1)` | IEEE 754 binary32 (`Rs2 = 0`) |
| `0x05` | `FMIN.S Rd, Rs1, Rs2` | `Rd = minNum(Rs1, Rs2)` | IEEE 754-2008 minNum |
| `0x06` | `FMAX.S Rd, Rs1, Rs2` | `Rd = maxNum(Rs1, Rs2)` | IEEE 754-2008 maxNum |
| `0x07` | `FMADD.S Rd, Rs1, Rs2, Rs3` | `Rd = fma(Rs1, Rs2, Rs3)` | Optional (`HAS_FPU32_FMA`); uses `FPCSR.rm` |
| `0x08` | `FMSUB.S Rd, Rs1, Rs2, Rs3` | `Rd = fma(Rs1, Rs2, -Rs3)` | Optional (`HAS_FPU32_FMA`); uses `FPCSR.rm` |
| `0x09` | `FNEG.S Rd, Rs1` | `Rd = Rs1 ^ 0x80000000` | Bitwise sign flip (preserves NaN payload) |
| `0x0A` | `FABS.S Rd, Rs1` | `Rd = Rs1 & 0x7FFFFFFF` | Clears sign bit |
| `0x0B` | `FSGNJ.S Rd, Rs1, Rs2` | `Rd = (Rs1 & 0x7FFFFFFF) \| (Rs2 & 0x80000000)` | Copy sign (`copysign`) |
| `0x0C` | `FEQ.S Rd, Rs1, Rs2` | `Rd = (Rs1 == Rs2) ? 1 : 0` | Quiet; NaN -> `0`; `-0.0 == +0.0` -> `1` |
| `0x0D` | `FLT.S Rd, Rs1, Rs2` | `Rd = (Rs1 < Rs2) ? 1 : 0` | Signaling; NaN -> `0`, sets `NV` |
| `0x0E` | `FLE.S Rd, Rs1, Rs2` | `Rd = (Rs1 <= Rs2) ? 1 : 0` | Signaling; NaN -> `0`, sets `NV` |
| `0x0F` | `FCLASS.S Rd, Rs1` | `Rd = classify(Rs1)` | 10-bit mask (see below) |
| `0x10` | `FCVT.S.W Rd, Rs1` | `f32` from signed `s32` | Uses `rm` |
| `0x11` | `FCVT.S.WU Rd, Rs1` | `f32` from unsigned `u32` | Uses `rm` |
| `0x12` | `FCVT.W.S Rd, Rs1` | signed `s32` from `f32` | Saturates on overflow/NaN; uses `rm` |
| `0x13` | `FCVT.WU.S Rd, Rs1` | unsigned `u32` from `f32` | Saturates on overflow/NaN; uses `rm` |
| `0x14` | `FRDCSR Rd` | `Rd = FPCSR` | Read FP control/status register |
| `0x15` | `FWRCSR Rd, Rs1` | `Rd = old; FPCSR = Rs1` | Swap `FPCSR` (`R0` discards old) |
| `0x16`-`0x1F` | Reserved | Vector 15 | 10 free slots (`FNMADD.S`, `FRCP.S`, `f16` convert, etc.) |

### `FCLASS.S` 10-bit Result Mask

Matches the RISC-V `fclass` layout so software stays familiar:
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
  - Bit 8: `FTZ` (flush subnormals to zero; read-only `1` if core has `HAS_FPU32_FTZ`)
  - Bits `31:9`: reserved (read 0, ignore writes)
- No FP trap interrupts in v1: exceptions only set sticky flags.

---

## 6. Capability Bits (`CPUINFO`) and `CpuConfig`

`CPUINFO CAPS0` (`item 6`) currently uses bits `0`-`10` (`0x0001`-`0x0400`).
Bits `11`-`31` are free.

### Proposed `CAPS0` Additions (`lib/common.inc` & `hdl/particle/lib/cpu_config.dart`)

| Bit | Mask | Constant | Meaning |
|---|---|---|---|
| 11 | `0x00000800` | `CPUINFO_HAS_XTRA` | Core recognizes the `0xF0` `XTRA` escape prefix |
| 12 | `0x00001000` | `CPUINFO_HAS_FPU32` | Core implements base `fam=000` FPU32 ops |
| 13 | `0x00002000` | `CPUINFO_HAS_FPU32_FMA` | Core implements `FMADD.S` / `FMSUB.S` |
| 14 | `0x00004000` | `CPUINFO_HAS_FPU32_FTZ` | Core flushes subnormals to zero (0 = full IEEE 754 subnormals) |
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
- `final bool enableFpu32Fma;` (default: `false`, requires `enableFpu32`)
- `final bool fpu32FlushSubnormals;` (default: `false`)

Update the `cpuinfoCaps0` getter in `CpuConfig` to emit bits 11-14 from these
flags.

---

## 7. Assembler (`pasm`), Linter (`pasm_lint`), & Simulator (`psim`)

### `pasm` (`apps/tools/pasm`)

- Keep existing assembly output byte-identical (per `working_rules.md`, rule 2).
- Add `--no-fpu32` flag (matching `--no-long-branches`): predefines `__NO_FPU32`
  and rejects `XTRA` FPU32 mnemonics with a clear error when targeting cores
  without an FPU.
- Parse FPU32 mnemonics (`FADD.S`, `FSUB.S`, `FMUL.S`, `FDIV.S`, `FSQRT.S`,
  `FMIN.S`, `FMAX.S`, `FMADD.S`, `FMSUB.S`, `FNEG.S`, `FABS.S`, `FSGNJ.S`,
  `FEQ.S`, `FLT.S`, `FLE.S`, `FCLASS.S`, `FCVT.S.W`, `FCVT.S.WU`, `FCVT.W.S`,
  `FCVT.WU.S`, `FRDCSR`, `FWRCSR`).
- Support an optional rounding-mode keyword as the final operand (e.g.
  `FADD.S R1, R2, R3, RTZ` or `FCVT.W.S R1, R2, RNE`). Default is dynamic
  (`0000`).
- Add `.float <v1>, <v2>, ...` directive to emit little-endian IEEE 754
  binary32 words (reserve `.double` for future FP64).
- Update `pasm_lint` / `lib/source_text.dart` mnemonic and directive tables so
  linting and the language server recognize the new instructions.

### `psim`

- Additive flags, off by default until enabled:
  - `--fpu32` (sets `HAS_XTRA | HAS_FPU32` in `CAPS0`)
  - `--fpu32-fma` (sets `HAS_FPU32_FMA`; implies `--fpu32`)
  - `--fpu32-ftz` (sets `HAS_FPU32_FTZ`)
  - Matching cluster JSON keys (`"fpu32": true`, etc.)
- Implement exact IEEE 754 binary32 semantics in Dart (do not rely casually on
  Dart's 64-bit `double`: handle double-rounding, subnormals, signed zero,
  `sNaN`/`qNaN`, canonical NaN `0x7FC00000`, all 5 rounding modes, and sticky
  flags bit-accurately).
- Debugger (`--debug`): add a float display view for registers and print
  `FPCSR` flags/rounding mode.
- Differential ISA test suite (`make test-particle-isa`) covering normal ops,
  subnormals, `+0`/`-0`, `+Inf`/`-Inf`, `sNaN`/`qNaN`, rounding modes, and
  `FCVT` saturation.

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
- `a.equals(b)` and `a.hash()` built in for `f32` (decide `-0.0` vs `+0.0`
  hashing so equal values share a hash).

### Compiler Backend (`apps/tools/action`)

- Add `--float=soft|hard` (default: `soft` for maximum compatibility with
  existing FPGA/Pano cores; `hard` emits `XTRA` FPU32 instructions).
- **Hard-float codegen**: emit `FADD.S`, `FSUB.S`, `FMUL.S`, `FDIV.S`, `FNEG.S`,
  `FEQ.S`, `FLT.S`, `FLE.S`, `FCVT.*` directly.
- **Soft-float codegen**: emit calls to `lib/float32.asm` helpers using the
  standard `R1`/`R2` -> `R1` calling convention.
- **Constants**: emit `.float` (or `.word 0x...` for compatibility) and load
  via `LOAD32` or a `LEA`/`LD32` constant pool for position-independent modules
  and libraries.
- Integer codegen must remain unchanged (`make bench-action` passes with the
  same results and no more cycles).

### Standard Library

- `lib/float32.asm`: pure Particle assembly IEEE 754 binary32 library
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

1. **Phase 0 — Agree on Spec**
   - Resolve open questions FPU-1 through FPU-4 below.
   - Update `Documentation/particle_spec.md` §4 (`XTRA`, `FPCSR`, `CAPS0`).
   - Record decisions in `Documentation/decisions.md`.
2. **Phase 1 — Tooling & Soft-Float Foundation (no HDL risk)**
   - Add `CPUINFO_HAS_*` defines to `lib/common.inc`.
   - Implement `XTRA` FPU32 in `psim` (`--fpu32`, `--fpu32-fma`, `--fpu32-ftz`).
   - Add FPU32 mnemonics and `.float` directive to `pasm` and `pasm_lint`.
   - Write `lib/float32.asm` and validate it against IEEE 754 edge-case vectors.
3. **Phase 2 — Action `f32` on Particle**
   - Enable `f32` on `--target particle` with `--float=soft` and `--float=hard`.
   - Add `.act` tests running under both modes in `psim`, plus parity tests
     against `action_llvm`.
   - Verify `make bench-action` is unchanged.
4. **Phase 3 — Hardware FPU32 (`hdl/particle`)**
   - Add `enableXtra`, `enableFpu32`, `enableFpu32Fma`, `fpu32FlushSubnormals`
     to `CpuConfig` (all `false` by default).
   - Build `hdl/particle/lib/fpu32.dart` (ROHD):
     - Fast single-cycle path: `FNEG.S`, `FABS.S`, `FSGNJ.S`, `FCLASS.S`,
       `FEQ.S`/`FLT.S`/`FLE.S`, `FRDCSR`/`FWRCSR`.
     - Multi-cycle arithmetic: `FADD.S`/`FSUB.S`, `FMUL.S` (DSP-friendly),
       iterative `FDIV.S`/`FSQRT.S` (similar to the existing integer divider
       to keep FPGA LUT usage small).
   - Run ROHD unit tests, Verilator tests, and differential tests against `psim`.
   - Measure LUT/DSP/timing impact on Pano G2 (`XC6SLX100-3`) before enabling
     on any board build.
5. **Phase 4 — `lib/std/math` & Formatting**
   - Shared math API across `particle` and `llvm`.
   - Decimal formatting and parsing for `f32`.
6. **Phase 5 — Future Extensions (Reserved Today)**
   - **FP64 (`fam = 001`)**: `R(2n):R(2n+1)` pairs (low word first) or a
     dedicated 64-bit register bank; `CPUINFO_HAS_FPU64` (bit 15).
   - **64-bit integer (`LD64`/`ST64`, 64-bit ALU)**: 89 primary opcodes remain
     free (`0xF1`-`0xFF`, `0x3A`-`0x3F`, etc.); `CPUINFO_HAS_INT64` (bit 18).
   - **Vector/SIMD (`fam = 010`)** and **Matrix (`fam = 011`)**: already
     reserved in `XTRA` `fam` and `CAPS0` bits 16-17.
   - **Half-precision (`f16` / `bf16`)** conversions in `fam = 000` free slots
     (`0x16`-`0x1F`).

---

## 10. Verification Checklist

- Existing tools and tests unaffected when FPU flags are off:
  - `make test-sim`
  - `make test-sim-cluster`
  - `make test-particle-isa`
  - `make bench-action`
  - Parcore generated SystemVerilog stays byte-identical.
- IEEE 754 corner-case matrix tested on `lib/float32.asm`, `psim`, and HDL:
  - `+0.0` / `-0.0`
  - `+Inf` / `-Inf`
  - `sNaN` / `qNaN` (quiet/signaling propagation, canonical `0x7FC00000`)
  - Subnormals (full IEEE vs. `FTZ`)
  - All 5 rounding modes (`RNE`, `RTZ`, `RDN`, `RUP`, `RMM`)
  - `FCVT.W.S` / `FCVT.WU.S` saturation and NaN results
  - All 5 sticky exception flags (`NX`, `UF`, `OF`, `DZ`, `NV`)

---

## 11. Open Questions

- **FPU-1 (Encoding):** Use `XTRA` (`0xF0`, 32-bit 2-word prefix) as proposed
  above, or allocate primary 16-bit opcodes?
  *Recommendation:* `XTRA` (`0xF0`).
- **FPU-2 (Registers):** Use unified GPRs (`R0`-`R15`) for FPU32 v1, or add a
  dedicated `F0`-`F15` register file now?
  *Recommendation:* Unified GPRs for v1; revisit for FP64/Vector.
- **FPU-3 (Subnormals in hardware):** Full IEEE 754 subnormals on hardware, or
  allow `FTZ` (flush-to-zero) as a small-FPGA option (`HAS_FPU32_FTZ`)?
  *Recommendation:* Full IEEE 754 in `psim` and `lib/float32.asm`; support
  `fpu32FlushSubnormals` as a `CpuConfig` option for constrained FPGAs.
- **FPU-4 (FMA in v1):** Include `FMADD.S` / `FMSUB.S` in Phase 1 hardware, or
  defer behind `HAS_FPU32_FMA`?
  *Recommendation:* Define the opcodes and `psim` support now; defer hardware
  FMA until area/timing on Pano G2 is measured.
