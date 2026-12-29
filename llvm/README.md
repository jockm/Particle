# Particle LLVM Backend

Out-of-tree LLVM backend, runtime, and tools for the Particle 32-bit RISC ISA.
Target LLVM version: **23.1.5** (`/opt/homebrew/opt/llvm`).

See `Documentation/road_to_tablegen.md` for the full roadmap and decisions.

## Layout

| Path | Contents |
|---|---|
| `backend/` | Maps to `llvm/lib/Target/Particle/` in an LLVM tree |
| `backend/Particle.td` | Top level: target, asm parser/writer, `CAPS0` features, processors |
| `backend/ParticleRegisterInfo.td` | `R0`-`R15` (alt names `zero`, `lr`, `sp`), `GPR`, `R14C` |
| `backend/ParticleCallingConv.td` | Args/returns in `R1`-`R4` then stack; callee-saved `R5`-`R10` and `R14` |
| `backend/ParticleInstrFormats.td` | 16-bit formats (`FRR`, `FRI4`, `FR`, `FI4`, `FI8`, `FN`) and 32-bit formats (`FI16`, `FBR16`, `FRBR16`, `FRRBR16`, `FBEXTR16`) |
| `backend/ParticleInstrInfo.td` | Full opcode map from `Documentation/particle_spec.md` §4, operands, pseudos, ISel patterns |
| `backend/CMakeLists.txt` | The `tablegen()` calls |
| `tools/check_tablegen.sh` | Runs all 10 TableGen backends against `llvm-tblgen` |
| `tools/diff_opcodes.py` | Diffs opcodes in `ParticleInstrInfo.td` against `Documentation/particle_spec.md` |

## Source of truth

Encodings and semantics follow `Documentation/particle_spec.md` (and `psim`
where the two disagree):

- Standard instructions are 16 bits (little-endian): `[15:8]` opcode, `[7:4]`
  `Rr`, `[3:0]` `Rl`/`Imm4` (or `[7:0]` `Imm8` for implicit-`R14` and branch
  forms).
- 2-word instructions are 32 bits (two little-endian 16-bit words; Word 0 at
  `PC`, Word 1 at `PC + 2`): `LDI` (`0x07`), `LDIS` (`0x08`), `LEA` (`0x09`),
  immediate `BEXTR`/`SBEXTR` (`0x8D`), and long branches (`0xBC`-`0xBF`,
  `0xCC`-`0xCF`).
- `0xD3` and `0xD4` (formerly `RBASE`) are reserved and raise Vector 15.
- `LLVMTrapVector` is `15` (avoids colliding with ParticleMan's
  `PmVectorNotify = 2` and matches `psim` exit code 15).
- `CPUINFO CAPS0` bits are modeled as `SubtargetFeature` flags in `Particle.td`.

## Design choices

- **Two-address ALU:** `Rr <- Rr op Rl` uses a tied `$rr_in` operand. `>` / `>=`
  comparisons swap operands (e.g. `setugt a, b` -> `slt b, a`).
- **Implicit-`R14` forms:** (`ld r14, imm8`, `push8`, `slt r14, imm8`,
  `fbra.z r14, imm8`, ...) use the single-register class `R14C` so ISel can
  produce values in `R14` and the register allocator inserts copies.
- **`R14` is callee-saved:** like RISC-V's `ra`, a function saves/restores
  `R14` only when it overwrites it (calls, 8-bit constants, `TRAP`,
  `FIFO.TRY*`).
- **Constants:**
  - `0..15`, `-15..-1`: `ld rN, imm4` (1 word)
  - `16..255`, `-255..-16`: `ld r14, imm8` (1 word)
  - `256..65535`: `ldi rN, imm16` (2 words, does not clobber `R14`)
  - `-32768..-256`: `ldis rN, imm16` (2 words, does not clobber `R14`)
  - 24-bit: `ld/ldn r14` + `push8` + `push8` (3 words)
  - 32-bit: `ld r14` + 3x `push8` (4 words)
- **`select`:** branchless `f ^ ((t ^ f) & -c)` using `ZeroOrOneBooleanContent`.
- **Branches:** ISel emits direction-agnostic `PseudoBR`, `PseudoBRZ`,
  `PseudoBRNZ`, `PseudoBRN`, `PseudoBRP`. A pre-emit branch-relaxation pass
  selects `FBRA`/`BBRA` (4- or 8-bit) or long `BRA*` (`disp16` when
  `long-branches` is enabled).
- **Calls:**
  - Direct (with `long-branches`): `rjump label, r14` (`rcall label`, 4 bytes).
  - Direct (fallback): `ld r14, b3 ; push8 r14, b2 ; push8 r14, b1 ; push8 r14, b0 ; jmp r14, r14` (10 bytes).
  - Indirect: `jmp rX, r14`.
  - Return: `jmp r14, r0` (prints as `rret`).
- **NOP:** `ld r0, r0` (`0x0000`).
- **Stack access:** no base+offset addressing mode; stack slots go through
  `PseudoLD{8,16,32}FI` / `PseudoST{8,16,32}FI` and are lowered in
  `eliminateFrameIndex`. Indexed stores carry `@earlyclobber`.

## C++ hooks expected by the generated `.inc` files

- **MCCodeEmitter:** `getNegImmOpValue`, `getBranchTargetOpValue`,
  `getPCRelTargetOpValue`, `getLongBranchTargetOpValue`.
- **Disassembler:** `DecodeGPRRegisterClass`, `decodeUImmOperand<N>`,
  `decodeSImmOperand<N>`, `decodeNegImmOperand<N>`, `decodeJTBLSizeOperand`,
  `decodeImplicitR14Insn`.
- **InstPrinter:** `printBranchOperand`, `printPCRelOperand`,
  `printJTBLSizeOperand`.
- **AsmParser operand:** predicates `isUImm4`, `isUImm5`, `isUImm8`,
  `isUImm16`, `isSImm4`, `isSImm8`, `isSImm16`, `isNImm4`, `isNImm8`,
  `isJTBLSize`, `isBrTarget4`, `isBrTarget8`, `isBrTarget16`, `isPCRel16`;
  renderers `addImmOperands`, `addExprOperands`, `addRegOperands`;
  `Match_Invalid*` diagnostics.
- **ISelLowering:** `ParticleISD::{CALL, RET_GLUE, WRAPPER}`,
  `LowerCall`/`LowerReturn`/`LowerFormalArguments`,
  `setBooleanContents(ZeroOrOneBooleanContent)`, expand `BR_CC`/`SELECT_CC`,
  custom-lower `GlobalAddress` to `WRAPPER`, `setIndexedStoreAction`,
  `allowsMisalignedMemoryAccesses` returning `false`.
- **RegisterInfo / FrameLowering:** reserve `R0` and `R15`,
  `eliminateFrameIndex`, prologue/epilogue.
- **InstrInfo:** `copyPhysReg`, `PseudoST32FI`/`PseudoLD32FI` spills/reloads,
  `analyzeBranch`/`insertBranch`, `getInstSizeInBytes`.
- **MCInstLower:** expand `PseudoLA` and `PseudoCALL` (either `LEA`/`RJUMP16`
  or 4-byte-select fixups).

## Running TableGen checks

```sh
llvm/tools/check_tablegen.sh
python3 llvm/tools/diff_opcodes.py
```

By default `check_tablegen.sh` uses `/opt/homebrew/opt/llvm/include` and
`/opt/homebrew/opt/llvm/bin/llvm-tblgen`. Override with positional arguments:

```sh
llvm/tools/check_tablegen.sh /path/to/llvm/include /path/to/llvm-tblgen
```
