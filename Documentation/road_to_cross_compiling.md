# Road to Cross Compiling

This road adds a C cross-compiler toolchain targeting both **bare-metal Particle** programs and **ParticleMan OS** programs (and later position-independent modules and libraries).

The design pairs **stock, unmodified `clang -emit-llvm`** (for standards-compliant C11/C17/C23 preprocessing, parsing, diagnostics, and LLVM mid-end optimizations) with a new **LLVM IR to `pasm` backend (`ll2pasm`)** and a new build driver (**`llpbuild`**), both written in **Action** and compiled with `action_llvm`.

This road also supports [Road to Action Tools](road_to_action_tools.md) in two direct ways:

1. **Dogfooding `action_llvm` and growing `lib/std`.** Reusable pieces built for `ll2pasm` and `llpbuild` (containers, scanners, path/process/filesystem helpers) are broken out into Action libraries, improving both the compiler and the standard library.
2. **Reducing bash/MSYS dependence on Windows.** `pbuild` and `llbuild` are currently bash scripts. Writing `llpbuild` in Action from the start moves toward native host drivers that run cleanly on macOS, Linux, and Windows without Git Bash or MSYS.

**Status.** Complete (Phases 0–6 implemented and verified). All 7 `test-cross*` suites pass on macOS (bare-metal `-O0`/`-O2`, ParticleMan `--type program` + `worker_stub`, minimal `libc` + CRC32, `i64` full ops, `f32` soft+hard float, ParticleMan `printf` formatting, Phase 5 size/cycle optimizations, and Phase 6 PIC `--type module` linked and executed at `0x2000` and `0x7A40`). Windows `llpbuild.exe -v --check` passed under LLVM-MinGW clang 23.1.4. Decisions CC-1 through CC-5 are agreed (section [11](#11-decisions)). Work happens in the `Particle-Cross` worktree on branch `cross-compile` (branched from `main` at AT 7.1).

---

## 1. Summary

* **Pipeline:** `clang -emit-llvm -S` (stock LLVM) -> optional `llvm-link` / `opt` -> **`ll2pasm`** (Action, compiled with `action_llvm`) -> **`pasm`** -> **`pm_image.py`** (for ParticleMan targets).
* **Driver:** **`llpbuild`** (Action, compiled with `action_llvm`), running the pipeline directly via native process spawning with no shell wrapper.
* **Targets:**
  * Bare-metal Particle (`--type bare`): vector table at `0x0100`, code at `0x0200+`, zero-page `fast` area `0x0004`-`0x00FF`, stack at `--stack-top`.
  * ParticleMan worker program (`--type program`): 68-byte `PmImageHeader` at `0x1000`, no vector table, BSS via `.reserve` (zeroed by the worker stub), `TRAP 1` exit when `main` returns.
  * Later: ParticleMan PIC modules, libraries, and drivers (`LEA` + `RCALL` only, no `LDI`-built absolute addresses, allocator via `host` import).
* **Worktree:** Developed in a dedicated git worktree with its own `make/cross.mk` include to avoid conflicts with ongoing `particleman` work.
* **Phased scope:** Integer-only (`i8`/`i16`/`i32` + `i64` helpers) first on both `--type bare` and `--type program`, then minimal `libc` + ParticleMan `TRAP 1` shim, then soft-float (`f32`/`f64`), then PIC modules/libraries.

---

## 2. Why This Design

Options considered before choosing `clang -emit-llvm` + `ll2pasm`:

* **Custom LLVM backend:** Best long-term ceiling (C++, Rust, Zig), but requires maintaining a forked LLVM build and thousands of lines of TableGen/C++.
* **TCC (Tiny C Compiler):** Small and potentially self-hostable on ParticleMan itself, but single-pass with minimal register allocation. On Particle (which has no `base + offset` addressing and 4 KiB I/D caches on Pano G2), bouncing locals through the stack bloats code size and speed badly. TCC also assumes ELF object linking.
* **Stock `clang -emit-llvm` -> Action backend (`ll2pasm`):** No LLVM fork to maintain; full C standard compliance and LLVM mid-end optimizations (`mem2reg`, SROA, LICM, GVN, inlining, DCE) run before codegen; backend stays in this repository in Action; emits plain `pasm` assembly directly, reusing `pasm`, `psim`, and `pm_image.py`.

---

## 3. Architecture & Pipeline

```text
  foo.c  bar.c
       |
       v  clang --target=<triple> -ffreestanding -O2 -S -emit-llvm
  foo.ll bar.ll
       |
       v  llvm-link (when multiple files) + opt (optional)
    app.ll
       |
       v  ll2pasm --type bare|program [--stack-top ...]
    app.asm   (+ crt0 and runtime helper includes)
       |
       v  pasm (+ pasm_lint)
    app.bin
       |
       v  pm_image.py (ParticleMan targets only)
   app.pmimg
```

### 3.1 `ll2pasm` Design Notes for Action
Because Action has single ownership and no pointers:

* **Arena-based IR:** Represent modules, functions, basic blocks, instructions, values, and virtual registers as `u32` IDs into flat growable arrays, not pointer/reference graphs.
* **Reuse `lib/std`:** Break out generic/reusable host libraries as needed (`collections`, `strings`/`strbuf`, scanner helpers) instead of burying them inside `ll2pasm`.
* **Host types available:** Since `ll2pasm` is compiled with `action_llvm`, `u64`, `s64`, `f32`, `f64`, and `extern` C calls are available where needed (and `llbuild --debug` works for debugging the backend itself).

### 3.2 `llpbuild` Design Notes for Windows & POSIX
To reduce reliance on bash and MSYS on Windows:

* **No `system()` or shell invocation:** Spawn `clang`, `llvm-link`, `opt`, `ll2pasm`, `pasm`, and `pm_image.py` directly using a thin cross-platform process shim (`posix_spawn`/`waitpid` on POSIX, `CreateProcess` on Windows), avoiding shell quoting issues and `sh.exe` dependencies.
* **Path & executable handling:** Support both `/` and `\`, and `.exe` suffixes on Windows.
* **Temp directories:** Use `TMPDIR`/`/tmp` on POSIX and `TEMP`/`TMP` on Windows.
* **macOS `._` cleanup:** Guard `dot_clean` so it is a no-op outside macOS.
* **Shared foundation:** Keep process, path, filesystem, env, and CLI flag parsing in `lib/std` so future Action ports of `pbuild` and `llbuild` can reuse them directly.

---

## 4. Particle ISA & ABI Constraints

Every codegen pass in `ll2pasm` must respect Particle's rules ([SPEC.md](SPEC.md) §2, [particle_spec.md](particle_spec.md)):

| Constraint | Impact on `ll2pasm` |
| :--- | :--- |
| **No `base + offset` addressing** | Loads/stores are register-indirect only (`(Rl)`, `(++Rl)`, `(Rl++)`, `(--Rl)`, `(Rl--)`). Frame slots, globals, and struct fields require explicit address calculation (or pre/post inc/dec when walking sequences). |
| **16 GPRs, `R0` zero, `R15` `SP`** | Caller-saved args/returns `R1`-`R4`; callee-saved `R5`-`R10`; scratch `R11`-`R13`; args 5+ on stack. |
| **`R14` is busy** | Link register, immediate accumulator, trap link, and clobbered by `LOAD16/24/32` and far `JUMP`. Save `R14` in prologues for non-leaf functions and never allocate `R14` across clobbering ops. |
| **Strict alignment (Vector 14)** | 16-bit accesses must be 2-byte aligned, 32-bit accesses 4-byte aligned, PC even. Misalignment traps to Vector 14. |
| **Flagless branches** | Comparisons produce `0`/`1` (`SLT`, `SSLT`, `SEQ`, `SNE`, `SLE`, `SSLE`); branches test registers (`FBRA.Z/NZ/N/P`, `BBRA.*`, or 2-word long branches). |
| **No hardware `i64` or float** | Legalize `i64` to register pairs + helper calls (especially div/mod/shifts), and `f32`/`f64` to soft-float helper calls. |
| **Clang target triple** | Pick a stock 32-bit little-endian target (candidate: `riscv32-unknown-none-elf`) and match its `DataLayout`, type sizes, struct padding, alignment, and `va_list` conventions. |

---

## 5. Target Runtime & Libraries

### 5.1 Bare Metal (`--type bare`)
* Startup (`crt0_bare.asm`): direct-stride vector table at `0x0100`, code at `0x0200+`, set `SP` to `--stack-top`, clear BSS, call `main`, trap/halt on return (`TRAP 0` / `HALT`; test failures stop with `TRAP 15`).
* MMIO helpers header (`particle_mmio.h`) for FIFO, `MBOX`, and `NI_*` addresses.

### 5.2 ParticleMan Worker Program (`--type program`)
* Startup (`crt0_pm.asm`): 68-byte `PmImageHeader` at `0x1000` (`PmWorkerProgramBase`), no vector table, BSS emitted with `.reserve` (zeroed by the worker stub), call `main`, exit via `TRAP 1` on return.
* OS call shim (`particleman_os.h` + tiny wrapper): `TRAP 1` with `R1` = call, `R2`-`R4` = args, returning `R1` = result, `R2` = error.

### 5.3 Minimal `libc` & Runtime Helpers
* **Freestanding headers:** `stdint.h`, `stddef.h`, `stdbool.h`, `stdarg.h`, `limits.h` (provided by Clang or repo headers).
* **Runtime helpers (`librt`):** `i64` add/sub/mul/div/mod/shifts; later soft-float `f32`/`f64`.
* **Minimal `libc`:** `memcpy`, `memmove`, `memset`, `memcmp`, basic `string.h`, `stdlib.h` (`malloc`/`free` over heap bump/free-list), and minimal `stdio.h` over ParticleMan `TRAP 1` (or `picolibc` once `ll2pasm` handles full C).

### 5.4 Later: PIC Modules, Libraries & Drivers
* Restrict `ll2pasm` to `LEA` + `RCALL` only (no `LDI`-built absolute addresses).
* Emit export/import dispatch tables compatible with `pm_image.py` (`link`, `place`, `bind`).
* Route allocation through the `host` import table.

---

## 6. Worktree & Repository Layout

Create a separate worktree beside `Particle` and `Particle-ParticleMan` (branch e.g. `cross-compile`):

* Copy `local.mk` (git-ignored) into the new worktree.
* Keep new make targets in `make/cross.mk`, included from `Makefile` with one line (minimizing merge conflicts with `particleman`).
* Never commit `._` files created on `/Volumes/Sidcar`.

Suggested layout:

* `apps/tools/ll2pasm/` - LLVM IR (`.ll`) parser, arena IR, legalizer, register allocator, `pasm` emitter (Action).
* `apps/tools/llpbuild/` - Native build driver (Action).
* `lib/std/` - Shared host OS/process/path/collections additions (coordinated with `road_to_action_tools.md`).
* `lib/c/` - `crt0_bare.asm`, `crt0_pm.asm`, `librt`, minimal headers and `libc` / ParticleMan `TRAP 1` shim.
* `make/cross.mk` - Build and test targets for `ll2pasm`, `llpbuild`, and C test suites.

---

## 7. Phases & Milestones

### Phase 0: Decisions, Worktree & Host Shims
* Agree on open questions (section [11](#11-decisions)). *(Done: CC-1 through CC-5 agreed.)*
* Create worktree, `make/cross.mk`, and minimal cross-platform `process`/`path`/`fs` helpers needed by `llpbuild` (Windows + POSIX). *(Done on macOS/POSIX; `os_windows.{act,c}` and Windows `path.act` still pending.)*
* Verify a stub `llpbuild` builds with `action_llvm` (`llbuild`) and can invoke `clang` and `pasm` directly without bash. *(Done on macOS with Apple clang 21.0.0.)*

### Phase 1: LLVM IR Subset & Bare-Metal Hello / Compute (`i32`)
* Parse the core LLVM IR text produced by `clang --target=riscv32-unknown-none-elf -ffreestanding -O2 -S -emit-llvm`:
  * Types: `i1`, `i8`, `i16`, `i32`, pointers (`ptr` opaque pointers in modern LLVM), arrays, structs, functions.
  * Globals, string constants, local `alloca`, `load`, `store`, `getelementptr`.
  * Integer ALU/shifts/comparisons (`icmp`), `zext`, `sext`, `trunc`, `bitcast`, `select`.
  * Control flow: `br`, `cond br`, `switch`, `phi`, `call`, `ret`, `unreachable`.
* Simple linear-scan (or spilling) register allocator for Particle's 16 GPRs respecting `R14` clobbers and callee-saved `R5`-`R10`.
* Emit `pasm` assembly with `crt0_bare.asm`.
* **Exit check:** Compile and run a small suite of C programs (arithmetic, loops, recursion, arrays, structs, pointers, function pointers, >4 args on stack) in `psim`, matching native host results.

### Phase 2: `llpbuild` Driver & ParticleMan `--type program`
* Add `crt0_pm.asm` (`PmImageHeader` at `0x1000`, BSS `.reserve`, `TRAP 1` exit) and `particleman_os.h`.
* Wire `llpbuild` to handle:
  * Multiple `.c` files via `llvm-link`.
  * `--type bare` and `--type program` (calling `pm_image.py` for the latter).
  * `-O0`..`-O2`, `-I`, `-D`, `-o`, `--emit-llvm`, `--sim`, `-v`.
* **Exit check:** Compile a C program that reads/writes via ParticleMan OS calls (`TRAP 1`) and runs cleanly in `make test-particleman-prog-run` / `psim`.

### Phase 3: Full Integer C, `i64` Helpers & Minimal `libc`
* Add `i64` lowering (register pairs + helper calls for mul/div/mod/shifts).
* Handle `va_arg` / variadics, `memcpy`/`memset`/`memmove` intrinsics, `llvm.smax`/`umin`/ctz/clz/bswap intrinsics (many map directly to Particle's `CLZ`/`REV32`/etc.).
* Build minimal `libc` (`string.h`, `stdlib.h` allocator, basic `stdio.h` on ParticleMan).
* **Exit check:** Compile and run a real small C program (e.g., CRC, printf, string parsing, sorting, or a small benchmark) on both bare metal and ParticleMan.

### Phase 4: Soft-Float (`f32` / `f64`)
* Lower LLVM float ops and conversions to soft-float helper calls (IEEE-754 compliant).
* **Exit check:** Compile and run a small C floating-point test suite in `psim` matching host results.

### Phase 5: Optimization & Code Density
* Use `base + offset` peepholes (exploit pre/post inc/dec `LDx`/`STx` for struct walks, loops, and stack spills).
* Prefer 16-bit short branches and `Imm4`/`Imm8` forms where legal.
* Measure code size and cycle counts against Action (`make bench-action` equivalents) on `psim` and Pano G2.

### Phase 6: ParticleMan PIC (`--type module`, `--type library`, `--type driver`)
* Add position-independent emission (`LEA` + `RCALL`, no `LDI` absolute addresses).
* Integrate with `pm_image.py` relocation/export/import tables and `host` allocator.
* **Exit check:** Load a C-compiled ParticleMan module at two different addresses and verify identical results.

---

## 8. Testing Strategy

* **Golden execution tests:** Every C test compiles and runs **both** natively on the host (via `clang`) and on Particle (via `llpbuild` + `psim`), comparing exit status and output bytes.
* **Unit tests for `ll2pasm`:** Parse/lower/regalloc tests on small `.ll` snippets.
* **Bare-metal & ParticleMan tests:** Both `--type bare` and `--type program` covered in `make/cross.mk`.
* **Windows smoke test:** Build and run `llpbuild` on Windows without bash/MSYS (using `cmd.exe` / PowerShell) once Phase 0/2 land.
* **No regressions to existing work:** Existing `make test-sim`, `make test-particle-isa`, `make bench-action`, and `make test-particleman` remain untouched unless a shared library or `action_llvm` fix is merged (in which case those checks run before merging).

---

## 9. Risks & Mitigations

| Risk | Mitigation |
| :--- | :--- |
| **LLVM IR text format changes across LLVM versions** | Target opaque pointers (`ptr`, LLVM 15+, matching `llbuild`'s `MIN_LLVM=15`) and document/test against supported Clang versions. |
| **Target triple ABI mismatch** | Lock to one well-defined 32-bit LE triple (`riscv32-unknown-none-elf`) and write layout/struct/varargs conformance tests early. |
| **Hitting `action_llvm` bugs while writing `ll2pasm`** | Keep IR/regalloc code simple and modular; fix compiler bugs with small regression tests (which also improves `action_llvm`). |
| **Register pressure / `R14` clobbers** | Reserve `R14` explicitly for link/loads/far jumps in the first working allocator; keep `R11`-`R13` as scratch for address math and spill reloads. Optimize later. |
| **Merge conflicts with `particleman` worktree** | Isolate new targets in `make/cross.mk` and new tools in `apps/tools/ll2pasm` and `apps/tools/llpbuild`; coordinate any `lib/std` or `action_llvm` changes. |

---

## 10. Non-Goals (For This Road)

* Modifying or forking LLVM/Clang.
* Building an ELF linker (`lld`/`ld` replacement) for Particle in v1.
* Running `clang` or `ll2pasm` on ParticleMan itself (that would be a separate self-hosting road).
* Full C++ / Rust / Zig support (though the LLVM IR backend leaves that door open later).

---

## 11. Decisions

All Phase 0 questions are agreed:

* **CC-1. Base branch for the new worktree:** Decided — branched from `main` (at AT 7.1, branch `cross-compile` in the `Particle-Cross` worktree).
* **CC-2. Target triple for `clang -emit-llvm`:** Decided — `riscv32-unknown-none-elf`.
* **CC-3. Host `libc` choice for ParticleMan C programs:** Decided — tiny repo-owned `libc` shim first (`string.h`, `stdlib.h`, basic `stdio.h` over `TRAP 1`); evaluate `picolibc` later once full C works.
* **CC-4. `ll2pasm` and `llpbuild` minimum LLVM version:** Decided — `MIN_LLVM=15` (opaque `ptr` pointers, matching `llbuild`).
* **CC-5. Windows process shim location:** Decided — cross-platform `process`/`path`/`fs` host code in `lib/std/` under `//act:build` directives so `pbuild`/`llbuild` ports can reuse it directly.
