# Road to TableGen (Particle LLVM Backend)

A roadmap for turning the prototype in `tablegen/` into a working LLVM backend
for the Particle ISA, with wrapper commands, bare-metal program support, and
ParticleMan program support (both native API and a POSIX wrapper layer).

Status: planning document. No code changes in `tablegen/` or LLVM yet.

Rules that apply while doing this work (from `Documentation/working_rules.md`
and `Documentation/SPEC.md`):

- Strictly additive: do not change `pasm`, `psim`, `action`, `hdl/particle`, or
  `hdl/parcore` without agreement.
- Do not edit `Documentation/road_to_ghz.md` or `Documentation/Notes/`.
- Pure ASCII in code, comments, scripts, and docs.
- New Particle-side identifiers use `CamelCase`.
- Run tests through `./runtest` and never claim board readiness before unit
  and simulator tests pass.

---

## 1. Where Things Stand Today

The existing `tablegen/` directory holds a TableGen-only prototype verified
against `llvm-tblgen` 18.1.3 (all 10 TableGen backends ran cleanly):

- `tablegen/README.md` (older copy; still references removed `SP+Imm4` forms)
- `tablegen/Particle/README.md` (reconciled against an older `psim.py`: 149
  opcodes, 132 selection patterns)
- `tablegen/Particle/CMakeLists.txt` (TableGen invocations only; no C++ target
  sources)
- `tablegen/Particle/Particle.td`
- `tablegen/Particle/ParticleRegisterInfo.td`
- `tablegen/Particle/ParticleCallingConv.td`
- `tablegen/Particle/ParticleInstrFormats.td`
- `tablegen/Particle/ParticleInstrInfo.td`
- `tablegen/Particle/check.sh`
- `tablegen/Particle/gen/` (output folder for `check.sh`)

What is missing:

1. The TableGen files predate the 2-word (32-bit) PC-relative instructions,
   immediate `BEXTR`/`SBEXTR`, `MBOX`/`RETI`/`EI`/`DI`/`WAIT`/`HALT`,
   `CPUINFO`, and the updated `JTBL` operand encoding.
2. There is no C++ backend (`TargetMachine`, `ISelLowering`, `MCCodeEmitter`,
   `AsmParser`, `Disassembler`, `ELFObjectWriter`, `FrameLowering`, etc.).
3. There is no `clang` or `lld` target integration, linker script, startup
   code (`crt0`), or `compiler-rt` support library.
4. There is no converter from ELF to ParticleMan's `"PART"` image format
   (`PmImageHeader`, checksums, BSS, optional `PmSectionKindNames` table).
5. There are no wrapper commands alongside `./pbuild` and `./llbuild`.
6. There is no ParticleMan C/LLVM runtime library or POSIX wrapper layer.

---

## 2. Target Directory and File Layout

Keep Particle's out-of-tree backend files under one clean directory in this
repository, structured so they can be symlinked or copied straight into an
LLVM source tree (`llvm/lib/Target/Particle/`).

```text
llvm/                                  # New top-level area (replaces tablegen/)
  README.md                            # Build, test, and LLVM version notes
  CMakeLists.txt                       # Optional standalone helpers
  patches/                             # Minimal patches against pinned LLVM
    0001-triple-particle.patch         # Triple::particle in TargetParser
    0002-elf-em-particle.patch         # EM_PARTICLE + R_PARTICLE_* relocs
    0003-clang-particle-target.patch   # clang Driver + Basic/Targets/Particle
    0004-lld-particle-target.patch     # lld ELF target & relocation handling
  backend/                             # Maps to llvm/lib/Target/Particle/
    CMakeLists.txt
    Particle.td
    ParticleRegisterInfo.td
    ParticleCallingConv.td
    ParticleInstrFormats.td
    ParticleInstrInfo.td
    ParticleSchedule.td                # Optional later (in-order pipeline)
    Particle.h
    ParticleTargetMachine.{h,cpp}
    ParticleSubtarget.{h,cpp}
    ParticleRegisterInfo.{h,cpp}
    ParticleFrameLowering.{h,cpp}
    ParticleInstrInfo.{h,cpp}
    ParticleISelLowering.{h,cpp}
    ParticleISelDAGToDAG.{h,cpp}
    ParticleMCInstLower.{h,cpp}
    ParticleAsmPrinter.{h,cpp}
    ParticleBranchRelaxation.cpp       # PseudoBR* -> FBRA/BBRA/BRA pass
    TargetInfo/
      CMakeLists.txt
      ParticleTargetInfo.{h,cpp}
    MCTargetDesc/
      CMakeLists.txt
      ParticleMCTargetDesc.{h,cpp}
      ParticleMCAsmInfo.{h,cpp}
      ParticleMCCodeEmitter.cpp
      ParticleAsmBackend.cpp
      ParticleELFObjectWriter.cpp
      ParticleFixupKinds.h
      ParticleInstPrinter.{h,cpp}
    AsmParser/
      CMakeLists.txt
      ParticleAsmParser.cpp
    Disassembler/
      CMakeLists.txt
      ParticleDisassembler.cpp
  runtime/
    crt/
      crt0_bare.S                      # Bare-metal vector table + entry
      crt0_pm_program.S                # ParticleMan header + worker startup
      crt0_pm_module.S                 # PIC module/library startup (later)
    ld/
      particle_bare.ld                 # 0x0000 ZP, 0x0100 vectors, 0x0200 code
      particle_pm_program.ld           # 0x1000 PmWorkerProgramBase + header
      particle_pm_module.ld            # PIC .mod layout (later)
    compiler-rt/                       # i64 math, soft mul/div, soft-float,
                                       # memcpy/memset/memmove
    particleman/                       # C ABI headers + TRAP 1 shim
      include/
        particleman_abi.h              # Generated from particleman_abi.json
        particleman.h                  # Native ParticleMan C API
      src/
        particleman_calls.S            # TRAP 1 osCall stub
        particleman.c                  # Convenience wrappers
    posix/                             # Minimal POSIX wrapper layer
      include/                         # unistd.h, fcntl.h, errno.h, time.h,
                                       # sys/stat.h, stdio.h, stdlib.h, ...
      src/                             # open/read/write/close/lseek/stat/
                                       # getcwd/chdir/unlink/rename/sleep/_exit
  tools/
    check_tablegen.sh                  # Runs all TableGen backends
    diff_opcodes.py                    # Checks .td opcodes vs particle_spec.md
    elf2pm.py                          # Converts ELF32 -> PART image (uses
                                       # firmware/particleman/image/pm_image.py)
  test/
    mc/                                # llvm-lit asm/disasm round-trip tests
    codegen/                           # llvm-lit DAG ISel FileCheck tests
    bare/                              # End-to-end bare-metal psim tests
    particleman/                       # End-to-end ParticleMan API tests
    posix/                             # End-to-end POSIX wrapper tests
```

Top-level wrapper script at repo root (matching `./pbuild` and `./llbuild`):

- `./plbuild`

Migration note:

- Move `tablegen/Particle/*.td` into `llvm/backend/`.
- Merge any unique notes from `tablegen/README.md` into `llvm/README.md`.
- Remove `tablegen/` immediately when `llvm/backend/` is created (git history
  preserves the original prototype).
- Add `llvm/backend/gen/` and build outputs to `.gitignore`.

---

## 3. Updating TableGen to Match the Current ISA

Reference: `Documentation/particle_spec.md` (and `psim` where normative).

### 3.1 Clean up existing files

- [ ] Reconcile `tablegen/README.md` and `tablegen/Particle/README.md` into one
  `llvm/README.md`.
- [ ] Pin and update for **LLVM 23.1.5** (`/opt/homebrew/opt/llvm/bin/llvm-tblgen`;
  the prototype in `tablegen/` was verified against 18.1.3).
- [ ] Add `llvm/tools/diff_opcodes.py` to mechanically compare every opcode in
  `ParticleInstrInfo.td` against `Documentation/particle_spec.md` and `psim`.

### 3.2 Add 32-bit (2-word) instruction formats

`ParticleInstrFormats.td` currently assumes every instruction is 16 bits
(`field bits<16> Inst; let Size = 2;`). Add 32-bit (`Size = 4`) formats for
two little-endian 16-bit words (Word 0 at `PC`, Word 1 at `PC + 2`):

- [ ] `LDI` (`0x07`): `LDI Rl, Imm16` (unsigned zero-extended 16-bit load)
- [ ] `LDIS` (`0x08`): `LDIS Rl, Imm16` (signed sign-extended 16-bit load)
- [ ] `LEA` (`0x09`): `LEA Rl, disp16` (PC-relative byte offset, +-32 KiB)
- [ ] `BEXTR` / `SBEXTR` (`0x8D`): 2-word immediate bit-field extract
  (`pos = Imm16[4:0]`, `len = Imm16[9:5]`, `Imm16[15] = 1` for `SBEXTR`)
- [ ] Long branches (`0xBC`-`0xBF`, `0xCC`-`0xCF`, signed `disp16` in
  halfwords, +-64 KiB):
  - `0xBC`: `BRA.Z Rr, disp16`
  - `0xBD`: `BRA.NZ Rr, disp16`
  - `0xBE`: `BRA.N Rr, disp16`
  - `0xBF`: `BRA.P Rr, disp16`
  - `0xCC`: `BRA disp16`
  - `0xCD`: `RJUMP disp16, Rl` (with alias `RCALL label` = `RJUMP label, R14`)
  - `0xCE`: `BEQ Rr, Rl, disp16`
  - `0xCF`: `BNE Rr, Rl, disp16`

Update constant and symbol materialization patterns to prefer:

- `LDI` / `LDIS` for 16-bit constants (1 4-byte instruction, does not clobber
  `R14`, unlike `LDI8` + `PUSH8`).
- `LEA` / `RJUMP disp16` when the `long-branches` feature is enabled.
- Existing 4-instruction `LDI8` + `PUSH8` sequence as fallback when
  `long-branches` is disabled or absolute 32-bit addresses are required.

### 3.3 Add missing context and system instructions

- [ ] `0xE2`: `MBOX Rr, Rl` (send to core `Rl[7:0]`, vector `Rl[11:8]`)
- [ ] `0xE3`: `RETI` (return from `MBOX` trap via `EPC`, unmask async traps)
- [ ] `0xE8`: `EI` (enable async traps)
- [ ] `0xE9`: `DI` (disable async traps)
- [ ] `0xEA`: `WAIT` (sleep until async trap pending)
- [ ] `0xEB`: `HALT` (sleep until reset)
- [ ] `0xEC`: `CPUINFO Rr, Imm4` (items 0-7: `ID`, `VERSION`, `CORE_ID`,
  `TCM_BYTES`, `CLOCK_KHZ`, `COUNTS`, `CAPS0`, `CAPS1`)

### 3.4 Fix existing instruction definitions and defaults

- [ ] Update `JTBL` (`0x81`): `Rl` is an entry-size code
  (`size = 2 << Rl[1:0]`: 2, 4, 8, or 16 bytes; `Rl[3:2] = 0`), not a register.
- [ ] Audit `JMP` / `RCALL` / `RRET` aliases in `ParticleInstrInfo.td` against
  `pasm` (`JMP Rr, Rl`: `Rl <- PC + 2; PC <- Rr`).
- [ ] Fix `LLVMTrapVector`: currently `2`, which collides with ParticleMan's
  `PmVectorNotify` (`MBOX`). Switch default to `15` (matches `psim` exit code
  15 and Action's bounds/ref trap) or make it target-dependent.
- [ ] Confirm `0xD3` and `0xD4` stay reserved (removed `RBASE`).
- [ ] Re-verify indexed load/store `earlyclobber` constraints and `TAS`
  semantics against `psim`.

### 3.5 Model `CPUINFO CAPS0` subtarget features and processors

Add `SubtargetFeature` definitions in `Particle.td` matching `CAPS0` bits:

- [ ] `mul` (bit 0)
- [ ] `div` (bit 1)
- [ ] `pointer-modes` (bit 2)
- [ ] `subword` (bit 3)
- [ ] `shadow-bank` (bit 4)
- [ ] `long-branches` (bit 5)
- [ ] `imm-bextr` (bit 6)
- [ ] `wait-halt` (bit 7)
- [ ] `mbox-receive` (bit 8)
- [ ] `load-overlap` (bit 9, timing)
- [ ] `wide-fetch` (bit 10, timing)

Processor definitions:

- [ ] `generic` (conservative baseline)
- [ ] `particleman-worker` (full ISA)
- [ ] `particleman-io` (8 KiB BRAM, minimal feature set)
- [ ] `panog2c`
- [ ] `parcore-stage`
- [ ] `parcore-conductor`
- [ ] `ulx3s`

### 3.6 Verify calling convention and ABI alignment

- [ ] `R0` zero, `R1`-`R4` args/returns (matches Action tuple returns for 1-4
  words; 5th+ on stack).
- [ ] `R5`-`R10` callee-saved.
- [ ] `R11`-`R13` caller-saved scratch (`R12` reserved during ParticleMan
  dynamic library dispatch).
- [ ] `R14` link / immediate / trap register (document save/restore interaction
  with `LDI8`/`PUSH8` and `TRAP`).
- [ ] `R15` (`SP`) full-descending, 4-byte aligned.
- [ ] Specify `i64` splitting, `sret` (hidden first pointer for >16-byte struct
  returns), `byval`, and variadic argument layout.
- [ ] Enforce natural alignment (`allowsMisalignedMemoryAccesses` returns
  `false`, since misaligned 16/32-bit accesses raise Vector 14).

---

## 4. C++ Backend, ELF, Clang, and LLD Integration

TableGen only emits `.inc` tables. To compile, assemble, disassemble, and link
Particle binaries, implement:

- [ ] Target registration: `Triple::particle` (`particle-none-elf` for bare
  metal, `particle-particleman-elf` for ParticleMan), `ELF::EM_PARTICLE`,
  `LLVM_EXPERIMENTAL_TARGETS_TO_BUILD=Particle`.
- [ ] Core backend classes (`ParticleTargetMachine`, `ParticleSubtarget`,
  `ParticleRegisterInfo`, `ParticleFrameLowering`, `ParticleInstrInfo`,
  `ParticleISelLowering`, `ParticleISelDAGToDAG`, `ParticleMCInstLower`,
  `ParticleAsmPrinter`, `ParticleBranchRelaxation`).
- [ ] MC layer (`ParticleMCAsmInfo`, `ParticleMCCodeEmitter`,
  `ParticleAsmBackend`, `ParticleELFObjectWriter`, `ParticleFixupKinds`,
  `ParticleInstPrinter`, `ParticleAsmParser`, `ParticleDisassembler`).
- [ ] ELF32 little-endian relocations covering:
  - 4-bit and 8-bit forward/backward short branches
  - 16-bit signed halfword displacement (`BRA*`, `RJUMP disp16`, `BEQ`, `BNE`)
  - 16-bit signed byte displacement (`LEA`)
  - 4-byte-select relocations for `LDI8` + `PUSH8` absolute 32-bit addresses
  - 32-bit data pointer relocations (`R_PARTICLE_32`)
- [ ] Clang frontend target (`Basic/Targets/Particle`, `clang/lib/Driver`)
  setting data layout (`e-m:e-p:32:32-i32:32-n32-S32`), predefined macros
  (`__particle__`, `__particleman__`), and default linker flags.
- [ ] LLD ELF support for linking `particle-*-elf` objects with linker scripts.
- [ ] `compiler-rt` builtins: 64-bit integer math, soft mul/div when features
  are disabled, soft-float `f32`/`f64`, and `memcpy`/`memset`/`memmove`.
- [ ] `DWARF` register mapping and CFI emission so `lldb` and
  `PmSectionKindNames` symbolization work cleanly.

---

## 5. Command Wrappers

Follow the precedent of `./pbuild` (Action/pasm/psim) and `./llbuild` (host
`action_llvm`/clang) by adding a single wrapper script at the repo root that
hides target triples, linker scripts, `crt0`, `elf2pm`, and `psim` invocations.

Recommended interface:

```text
./plbuild [options] <source-files...>
```

Flags (mirroring `./pbuild` and `./llbuild` where they overlap):

| Flag | Meaning |
|---|---|
| `-o, --output <file>` | Output file (`.bin`, `.prg`, `.mod`, or `.elf`) |
| `--type <kind>` | `bare` (default), `program` (ParticleMan `.prg`), `module` / `library` / `driver` (later) |
| `--libc <mode>` | `none` (default for `bare`), `particleman` (native API), `posix` (POSIX wrapper) |
| `-I, --include <dir>` | Extra include directory (repeatable) |
| `-D, --define <sym>` | Preprocessor define (repeatable) |
| `-O0..-O3`, `-Os`, `-Oz` | Optimization level |
| `-g`, `-g0` | Debug info |
| `--mcpu <cpu>` | Target CPU (`generic`, `particleman-worker`, `panog2c`, etc.) |
| `--emit-llvm` | Stop after emitting `.ll` IR |
| `--emit-asm` | Stop after emitting `.s` assembly |
| `--emit-elf` | Keep linked `.elf` instead of stripping to `.bin`/`.prg` |
| `--symbols <file>` | Write symbol map / emit `PmSectionKindNames` into `.prg` |
| `--stack-top <addr>` | Override initial `SP` (bare metal) |
| `--sim` | Run `psim` after building (`--debug`, `--base <addr>`, `--no-exit-on-reset`) |
| `--toolchain <dir>` | Override path to LLVM/clang/lld install |

Also add companion helpers / Make targets (in a new `make/llvm_backend.mk`
included by one line in `Makefile`):

- `make tablegen-check`: runs `llvm/tools/check_tablegen.sh` and
  `llvm/tools/diff_opcodes.py`.
- `make llvm-particle-tests`: runs `llvm-lit` MC + codegen tests.
- `make test-llvm-bare`: builds and runs bare-metal C/ASM samples in `psim`.
- `make test-llvm-particleman`: builds and runs ParticleMan C samples in
  `psim` cluster.
- `make test-llvm-posix`: builds and runs POSIX wrapper samples in `psim`
  cluster.

---

## 6. Writing Bare-Metal Programs

Target triple: `particle-none-elf`.

- [ ] Linker script `llvm/runtime/ld/particle_bare.ld`:
  - `0x0000`-`0x00FF`: zero page
  - `0x0100`-`0x01FF`: 16-vector table (16-byte stride)
  - `0x0200`+: `.text`, `.rodata`, `.data`, `.bss`, then heap
- [ ] Startup `llvm/runtime/crt/crt0_bare.S`:
  - Populate vector 0 reset trampoline and default unexpected-trap handler
    (recording trap PC/vector at `0xF4`/`0xF8`, matching `lib/vectors.inc`).
  - Set `SP` (`R15`) from linker symbol or `CPUINFO TCM_BYTES`.
  - Zero `.bss`.
  - Run `.init_array` constructors if present.
  - Call `main(0, NULL)`.
  - Exit with `TRAP 0` (exit code in `R1`).
- [ ] Minimal bare-metal helpers header (`particle_bare.h`):
  - `cpuinfo(item)`, `trap(n)`, `fifo_read`/`fifo_write`/`fifo_tryr`/`fifo_tryw`,
    `mbox_send`, `ei`/`di`/`wait`/`halt`, MMIO helpers (`NI_*`, `CONSOLE_*`).
- [ ] Example programs under `llvm/test/bare/`:
  - `hello_bare.c` (prints to channel 0 console via `FIFO.W`, exits `TRAP 0`)
  - `fib_bare.c` (validates calling convention, recursion, stack frames)
  - `irq_bare.c` (validates `TRAP`, `MBOX`, `XCHGMOST`/`RETI`, misalignment
    vector 14)

---

## 7. Writing ParticleMan Programs

Target triple: `particle-particleman-elf`.

### 7.1 Image packing (`llvm/tools/elf2pm.py`)

Reuse `firmware/particleman/image/pm_image.py` to turn a linked `.elf` into a
valid `"PART"` image (`PmImageHeader`, 68 bytes, ABI version 2):

- [ ] Magic `0x54524150` (`"PART"`), entry branch at `+4`.
- [ ] `PmImageFormatVersion = 1`, `PmAbiVersion = 2`, `PmKindProgram = 2`.
- [ ] `CapsRequired` computed from subtarget features used.
- [ ] `Size`, `BssBytes`, `StackBytes`, `LoadAddress = 0x1000`, `Entry`.
- [ ] Header and file `Sum32` checksums.
- [ ] Optional `PmSectionKindNames` section populated from ELF symbols for
  human-readable fault reports (`worker N: fault 14 at 0x...`).
- [ ] Later: PIC `.mod` support (`PmKindMiniProgram`, `PmKindLibrary`,
  `PmKindDriver`) with export, import, and relocation tables.

### 7.2 Startup and linker script

- [ ] Linker script `llvm/runtime/ld/particle_pm_program.ld`:
  - Base at `PmWorkerProgramBase` (`0x1000`).
  - Place 68-byte `.pm_header` first.
  - Keep worker stub zero page (`0x0000`-`0x0027`) untouched; allow `fast`
    globals only from `PmProgramZeroPageBase` (`0x0028`) to `0x00F3`.
  - Track `__bss_start`/`__bss_end` (stub zeroes BSS using `BssBytes`).
- [ ] Startup `llvm/runtime/crt/crt0_pm_program.S`:
  - Read heap start from `PmStubZpHeapStartOffset` (offset `20`; 0 means after
    image + BSS).
  - Fetch arguments via `PmCallGetArgs` to build `argc`/`argv` (optional when
    using native API, required when using POSIX wrapper).
  - Register trap/mbox handler table at `PmStubZpHandlerTableOffset` if used.
  - Call `main`.
  - On return from `main`, execute `TRAP 0` with return code in `R1`.

### 7.3 Native ParticleMan API (`--libc particleman`)

- [ ] Generate `llvm/runtime/particleman/include/particleman_abi.h` from
  `firmware/particleman/abi/particleman_abi.json` (single source of truth,
  extending `gen_abi.py` so Action, `pasm`, and C never drift).
- [ ] Implement `osCall(call, a2, a3, a4)` assembly trampoline in
  `particleman_calls.S` issuing `TRAP 1` and returning `{result, err}`
  (`R1`, `R2`).
- [ ] Mirror the API surface of `lib/particleman/particleman/particleman.act`:
  - Console: `pmPrint`, `pmWrite`, `pmRead`, `pmReadKeys`, `pmReadWithin`,
    `pmReadKeysWithin`, `pmInputGiven`, `pmOutputGiven`, `pmStopTyped`,
    `pmConsoleMode`.
  - Args and env: `pmArgs`, `pmGetEnv`, `pmSetEnv`, `pmEnvList`.
  - Files & dirs: `pmOpen`, `pmClose`, `pmReadFile`, `pmReadFileWithin`,
    `pmWriteFile`, `pmPosition`, `pmRelocate`, `pmReadEntry`, `pmMeta`,
    `pmSetMeta`, `pmDelete`, `pmRename`, `pmMakeDir`, `pmChangeDir`,
    `pmGetDir`.
  - Processes & control: `pmRun`, `pmWait`, `pmKill`, `pmProcesses`,
    `pmForeground`, `pmStopChecked`/`pmStopRequested`/`pmStopClear`, `pmYield`,
    `pmSleep`, `pmPipe`, `pmReboot`.
  - Time, UI, drivers, system: `pmGetTime`, `pmWindow`, `pmWindowClose`,
    `pmUi`, `pmUiEvent`, `pmConsole`, `pmSystem`, `pmLogRead`, `pmLoadDriver`,
    `pmUnloadDriver`.
- [ ] Example programs under `llvm/test/particleman/`:
  - `hello_pm.c` (prints args via `pmPrint`, returns count)
  - `file_pm.c` (creates, writes, reads, deletes a file)
  - `sleep_pm.c` (calls `pmSleep` and `pmGetTime`)

### 7.4 POSIX Wrapper (`--libc posix`)

Build a thin POSIX layer on top of the native ParticleMan API (`TRAP 1` OS
calls), aligned with the POSIX wrapper work in the `Particle-ParticleMan`
worktree.

Note: `Particle-ParticleMan` was not readable from the session where this
roadmap was written. Before coding this section, inspect the worktree (or
merge its docs/design into `main`) and align every signature, `errno` mapping,
and fd table detail with what that worktree already defines.

Core mapping between POSIX and ParticleMan ABI v2:

| POSIX | ParticleMan ABI v2 call | Notes |
|---|---|---|
| `_exit(status)` | `TRAP 0` with `R1 = status` | Via worker stub exit report |
| `read(fd, buf, n)` | `PmCallConsoleRead` (fd 0) / `PmCallRead` (fd >= 3) | Map `PmErrTimedOut`, `PmErrInterrupted` |
| `write(fd, buf, n)` | `PmCallConsoleWrite` (fd 1, 2) / `PmCallWrite` (fd >= 3) | No separate stderr unless wrapped |
| `open(path, flags, mode)` | `PmCallOpen` | Map `O_CREAT`/`O_DIRECTORY` to `PmOpen*`; note read/write/append semantics |
| `close(fd)` | `PmCallClose` | Ignore or handle std fds 0/1/2 cleanly |
| `lseek(fd, off, whence)` | `PmCallPosition` / `PmCallRelocate` / `PmCallMeta` | `SEEK_SET`, `SEEK_CUR`, `SEEK_END` |
| `stat` / `fstat` | `PmCallMeta` | Populate `struct stat` from `PmMetaInfo` |
| `unlink` / `rmdir` | `PmCallDelete` | ParticleMan deletes files or empty dirs |
| `rename` | `PmCallRename` | Check `to` existence behavior |
| `mkdir` | `PmCallOpen` (`PmOpenCreate \| PmOpenContainer`) + `PmCallClose` | `pmMakeDir` pattern |
| `opendir` / `readdir` / `closedir` | `PmCallOpen` / `PmCallReadEntry` / `PmCallClose` | Parse `PmEntry` + NUL name |
| `getcwd` / `chdir` | `PmCallGetDir` / `PmCallChangeDir` | Absolute paths |
| `getenv` / `setenv` | `PmCallGetEnv` / `PmCallSetEnv` | Note global system env (PM-648) |
| `pipe(fds[2])` | `PmCallPipe` | Unpack bits 7:0 and 15:8 |
| `sleep` / `usleep` / `nanosleep` | `PmCallSleep` | 50 ms kernel tick granularity |
| `gettimeofday` / `clock_gettime` | `PmCallGetTime` | From `PmTime` (UTC seconds + ms) |
| `kill(pid, sig)` | `PmCallKill` | Cooperative stop or `PmKillForce` |
| `waitpid(pid, ...)` | `PmCallWait` | PID is worker core number |
| `sbrk` / `malloc` / `free` | Local heap allocator | Starts at `PmStubZpHeapStartOffset` |
| `isatty(fd)` | `PmCallConsoleMode(PmConsoleAsk)` | Check `PmConsoleGivenIn`/`Out` |

Important POSIX gaps to document honestly in the wrapper:

- No `fork()` (no MMU, one process per worker core); use `posix_spawn` /
  `pmRun` instead.
- No signals beyond cooperative stop (`SIGINT`/`SIGTERM` mapping via
  `PmStubZpStopRequestedOffset`) and `PmKillForce` (`SIGKILL`).
- No per-user permissions / `uid` / `gid` yet (see `road_to_multiuser.md`).
- No `mmap` (no MMU; flat per-core physical slice).
- Limited file handle count (8 handles per process in current kernel).

---

## 8. Additional Items That Are Easy to Miss

1. **Action (`action_llvm`) targeting Particle.** This repo already has
   `action_llvm` targeting the host through `./llbuild`. Once the LLVM
   Particle backend exists, `action_llvm` can compile Action straight to
   Particle via LLVM instead of only `action` + `pasm` (optional future phase,
   not required for C/ASM).
2. **Dynamic libraries & PIC (`--type module` / `library` / `driver`).**
   Requires `-fPIC` lowering using `LEA` + `RJUMP disp16`, a 64 KiB cap, no
   `fast` globals, `R12` dispatch stub, `host` allocator import, and
   relocation table generation in `elf2pm.py`.
3. **Cooperative stop & raw console safety.** Programs using POSIX `read` or
   `sleep` should honor `PmErrInterrupted` and optionally call `stop.checked`
   semantics cleanly.
4. **Testing strategy before touching hardware:**
   - TableGen + opcode diff checks (no LLVM build needed).
   - `llvm-lit` MC round-trip and ISel FileCheck tests.
   - Differential tests running the same program compiled with `action`+`pasm`
     and with `clang`/`lld` in `psim`.
   - ParticleMan cluster tests (both direct-wire and `test-particleman-ring`).
5. **Licensing and upstream hygiene.** Keep LLVM patches minimal and
   version-stamped in `llvm/patches/` so rebasing from LLVM 23.1.5 to newer
   LLVM releases is straightforward.
6. **Hardware/board builds.** Only test on Pano G2 once `psim` and Verilator
   tests pass; board builds take 15-40 minutes.
7. **Inline assembly syntax parity.** Decide whether inline asm follows `pasm`
   mnemonics (`ld32`, `st32`, `fbra.z`, `rret`, `rcall`, `lea`) so existing
   Particle idioms transfer directly.

---

## 9. Phased Execution Checklist

- [x] Phase 1: Layout & TableGen sync (done 29 Dec 2026: 166/166 opcodes match, all 10 LLVM 23.1.5 TableGen backends pass)
  - [x] Move `tablegen/` to `llvm/backend/`, remove `tablegen/`, and consolidate
    READMEs.
  - [x] Update `.td` files and `check_tablegen.sh` for LLVM 23.1.5 (`atomic_swap_i32`, `defm : RemapAllTargetPseudoPointerOperands<GPR>`).
  - [x] Add 2-word formats (`LDI`, `LDIS`, `LEA`, `BEXTR`/`SBEXTR`, long branches).
  - [x] Add `MBOX`, `RETI`, `EI`, `DI`, `WAIT`, `HALT`, `CPUINFO`.
  - [x] Fix `JTBL`, `LLVMTrapVector`, and `CAPS0` subtarget features.
  - [x] Add `diff_opcodes.py` and pass `check_tablegen.sh`.
- [~] Phase 2: Minimal C++ backend + MC layer (sources written 29 Dec 2026; needs LLVM 23.1.5 source checkout to compile and run `llvm-mc` tests)
  - Target registration notes and relocation list in `llvm/patches/README.md`.
  - `TargetInfo`, `MCTargetDesc`, `AsmParser`, `Disassembler`, `ELFObjectWriter`, `InstPrinter`, `MCCodeEmitter`, `AsmBackend`, and `llvm/test/mc/` tests.
- [~] Phase 3: CodeGen + `lld` + `clang` (sources written 29 Dec 2026; needs LLVM 23.1.5 source checkout to compile and run `llc` tests; `i64` pair convention to be aligned after AT 3.5)
  - `TargetMachine`, `Subtarget`, `RegisterInfo`, `FrameLowering`, `InstrInfo`, `ISelLowering`, `ISelDAGToDAG`, `MCInstLower`, `AsmPrinter`, `BranchRelaxation`.
  - `clang` and `lld` integration notes in `llvm/patches/README.md`.
  - Freestanding `compiler-rt` `memops.c` (`memcpy`, `memset`, `memmove`) and `llvm/test/codegen/` tests.
- [x] Phase 4: Wrapper commands & bare-metal programs (written 29 Dec 2026; `--dry-run` testable now, full link/run needs Particle LLVM toolchain)
  - [x] `./plbuild` and `make/llvm_backend.mk`.
  - [x] `particle_bare.ld`, `crt0_bare.S`, `particle_bare.h`.
  - [x] Bare-metal examples (`hello_bare.c`, `fib_bare.c`, `irq_bare.c`).
- [x] Phase 5: ParticleMan native API (written 29 Dec 2026; `gen_abi.py` generates `particleman_abi.h`, full build/run needs Particle LLVM toolchain)
  - [x] Extend `gen_abi.py` to emit `particleman_abi.h`.
  - [x] `elf2pm.py` wrapping `pm_image.py`.
  - [x] `particle_pm_program.ld`, `crt0_pm_program.S`, `particleman.h`, `particleman_calls.S`, `particleman.c`.
  - [x] ParticleMan API examples (`hello_pm.c`, `file_pm.c`, `sleep_pm.c`).
- [ ] Phase 6: POSIX wrapper
  - Reconcile design with `Particle-ParticleMan` worktree.
  - Implement minimal POSIX headers and `TRAP 1` glue (or port `picolibc`
    syscall stubs).
  - Run POSIX example/test suite in `psim` cluster.
- [ ] Phase 7 (optional): PIC modules/libraries/drivers, `action_llvm` Particle
  target, scheduling model for `wide-fetch`/`load-overlap`, DWARF/`lldb`.

---

## 10. Decisions

1. **Wrapper script name:** `./plbuild` beside `./pbuild` and `./llbuild`.
2. **Pinned LLVM version:** LLVM **23.1.5** (`/opt/homebrew/opt/llvm`).
3. **POSIX wrapper base:** custom thin `libc` in `llvm/runtime/posix/` (no
   external `picolibc` dependency).
4. **`R14` ABI rule:** keep `R14` callee-saved in `CSR_Particle` (RISC-V `ra`
   style: saved/restored only when a function overwrites `R14`).
5. **Removing `tablegen/`:** delete `tablegen/` as soon as `llvm/backend/` is
   created (git history keeps the old prototype).
