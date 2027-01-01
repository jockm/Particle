# Cross-Compiling C for Particle and ParticleMan

This guide covers building and using the Particle C cross-compiler toolchain:

```
file.c -> clang -emit-llvm -S -> (optional combine / llvm-link) -> ll2pasm -> pasm -> (pm_image.py)
```

The toolchain pairs stock, unmodified `clang` (targeting `riscv32-unknown-none-elf`, LLVM 15+ opaque `ptr` IR) with two Action tools compiled by `action_llvm`:

* **`ll2pasm`** (`apps/tools/ll2pasm/`) — LLVM IR (`.ll`) to `pasm` assembly backend.
* **`llpbuild`** (`apps/tools/llpbuild/`) — Native build driver that runs `clang`, `ll2pasm`, `pasm`, `pm_image.py`, and `psim` directly without bash.

For design history, ABI notes, and roadmap phases, see [road_to_cross_compiling.md](Archived/road_to_cross_compiling.md).

## 1. Prerequisites

* **Host compiler:** `clang` (LLVM 15+); tested on macOS (Apple Clang 21) and Windows LLVM-MinGW (Clang 23.1.4).
* **Python 3:** Needed by `firmware/particleman/image/pm_image.py` for ParticleMan `.prg` / `.mod` images.
* **Submodules (for ported app tests):** `third_party/my_basic` and `third_party/awk` (`git submodule update --init --recursive`).
* **Bison (for `test-cross-awk` only):** `bison` must be in `PATH` (included with macOS; on MSYS2 Windows install with `pacman -S bison`).

## 2. Building the Tools

From the repository root:

```
make llvm-tools pasm psim llpbuild ll2pasm
```

Or to build just the cross-compiler binaries:

```
make cross-tools
```

Check that `llpbuild` can find `clang` and `pasm`:

```
build/tools/llpbuild --check -v
```

To see all targets in `make/cross.mk`:

```
make cross-help
```

## 3. Using `llpbuild` (Quick Start)

`llpbuild` supports all 5 target types (`bare`, `program`, `module`, `library`, `driver`) and floating-point flags (`--float soft|hard`, `--f64`):

```
Usage: llpbuild [options] <file.c> [file2.c ...] -o <output>

Options:
  -o <file>            Output file (.bin, .prg, or .ll with --emit-llvm)
  --type bare          Build bare-metal Particle binary (default)
  --type program       Build ParticleMan worker program (.prg)
  --type module        Build ParticleMan PIC module (.mod piece)
  --type library       Build ParticleMan PIC library (.mod piece)
  --type driver        Build ParticleMan PIC driver (.mod piece)
  --float soft|hard    f32 mode: soft (default) or hard (FPU32)
  --f64                Enable IEEE-754 f64 (double) lowering
  -O0|-O1|-O2|-O3|-Os  Optimization level (default -O2)
  -I <dir>             Add include directory (repeatable)
  -D <sym>             Define preprocessor symbol (repeatable)
  --emit-llvm          Stop after generating LLVM IR (.ll)
  --sim                Run bare-metal output in psim after building
  --check              Verify clang and pasm host tools and exit
  -v, --verbose        Show commands before running them
  --version            Print version and exit
  -h, --help           Show this help message and exit
```

### Bare-metal program

```
build/tools/llpbuild -I lib/c -O2 tests/cross/ret42.c -o build/cross/ret42.bin --sim
```

### ParticleMan worker program (`.prg`)

```
build/tools/llpbuild --type program -I lib/c -I lib/c/include tests/cross/pm_hello.c -o build/cross/pm_hello.prg
```

Run a sealed `.prg` in `psim` with `worker_stub.bin`:

```
build/tools/psim --no-exit-on-reset --mem-size 8388608 --load build/cross/pm_hello.prg@0x1000 build/particleman/worker_stub.bin --max-cycles 20000000
```

## 4. Using `ll2pasm` Directly

Use `ll2pasm` directly when you need PIC targets (`module`, `library`, `driver`), floating-point options (`--float soft|hard`, `--f64`), or custom multi-file `.ll` combining:

```
Usage: ll2pasm [options] <input.ll> -o <output.asm>

Options:
  --type bare          Target bare-metal Particle (default)
  --type program       Target ParticleMan worker program
  --type module        Target ParticleMan PIC module (.mod)
  --type library       Target ParticleMan PIC library (.mod)
  --type driver        Target ParticleMan PIC driver (.mod)
  --float soft|hard    f32 mode: soft (lib/float32.asm) or hard (FPU32)
  --f64                Enable IEEE-754 f64 (double) lowering via lib/c/f64_soft.c
  -h, --help           Show this help message and exit
```

Example pipeline for a single C file with `f64` support:

```
clang --target=riscv32-unknown-none-elf -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm app.c -o build/cross/app.ll
clang --target=riscv32-unknown-none-elf -ffreestanding -fno-builtin -O1 -I lib/c -I lib/c/include -S -emit-llvm lib/c/f64_soft.c -o build/cross/f64_soft.ll
cat build/cross/app.ll build/cross/f64_soft.ll > build/cross/combined.ll
build/tools/ll2pasm build/cross/combined.ll -o build/cross/app.asm --type program --f64
build/tools/pasm build/cross/app.asm -I . -I lib -o build/cross/app.raw.bin
python3 firmware/particleman/image/pm_image.py extract build/cross/app.raw.bin --base 0x1000 -o build/cross/app.prg
python3 firmware/particleman/image/pm_image.py seal build/cross/app.prg
python3 firmware/particleman/image/pm_image.py check build/cross/app.prg
```

When concatenating multiple `.ll` files manually, rename file-local constant prefixes (`@.str` and `@__const.`) to unique per-file prefixes so they do not collide (see `test-cross-basic` and `test-cross-awk` in `make/cross.mk`).

### Target types and startup files

| `--type` | Startup file | Notes |
| :--- | :--- | :--- |
| `bare` | `lib/c/crt0_bare.asm` | Bare-metal binary; `main()` return value in `R1`, exits with `TRAP 0`. |
| `program` | `lib/c/crt0_pm.asm` | 68-byte `PmImageHeader` at `0x1000`, `pm_os_call`, `pm_heap_start`, `pm_tcm_bytes`, `pm_exit`, `setjmp`/`longjmp`. |
| `module` | `lib/c/crt0_mod.asm` | Position-independent `.mod` (`LEA` + `RCALL`); link and relocate with `pm_image.py link` / `place`. |
| `library` | `lib/c/crt0_lib.asm` | PIC library (`PM_LIB_KIND 6`) with export/import dispatch table for non-internal functions. |
| `driver` | `lib/c/crt0_lib.asm` | PIC driver (`PM_LIB_KIND 5`) with export/import dispatch table for non-internal functions. |

## 5. Runtime Library and Headers (`lib/c/`)

Pass `-I lib/c -I lib/c/include` when compiling C files that use the repo-owned freestanding headers.

### Runtime sources

| File | Purpose |
| :--- | :--- |
| `lib/c/libc.c` | `memcpy`, `memmove`, `memset`, `memcmp`, string ops, `strtol`, full-`double` `strtod`, doubly-linked coalescing `malloc`/`free`/`calloc`/`realloc`, `exit`/`abort`. Compile with `-DPARTICLE_PM_HEAP` for ParticleMan programs (uses `pm_heap_start()`..`pm_tcm_bytes() - 65536` and `pm_exit()`). |
| `lib/c/libc_awk.c` | Additional C99/POSIX shims (`environ`, `errno`, `strerror`, `strncasecmp`, `strdup`, `strtoul`, `bsearch`, `qsort`, `setlocale`, `signal`, `getenv`, `system`, `mbtowc`/`wctomb`, `random`/`srandom`, `time`, `modf`, `atan2`, `frexp`, `ldexp`). |
| `lib/c/stdio_pm.c` | `vsnprintf`/`snprintf`/`sprintf`, `printf`/`vprintf`/`fprintf`/`vfprintf`, console I/O (`PM_CALL_CONSOLE_WRITE`/`READ`), and real ParticleMan file I/O (`fopen`/`fclose`/`fread`/`fwrite`/`fgetc`/`fputc`/`fputs`/`fseek`/`ftell`/`rewind`/`freopen`) via `PmCallOpen`/`Close`/`Read`/`Write`/`Position`/`Relocate`. |
| `lib/c/f64_soft.c` | Pure-C IEEE-754 binary64 soft-float (`__f64_add/sub/mul/div/cmp/from_s32/from_u32/to_s32/to_u32/from_f32/to_f32`). |
| `lib/c/libm_f32.c` | Basic math helpers. |
| `lib/c/rt_i64.asm` | Automatically included by `ll2pasm` for 64-bit integer multiply/divide/modulo/shift helpers. |
| `lib/c/particleman_os.h` | `pm_os_call`, `pm_os_call_err`, `pm_write`, `pm_puts`, `PM_CALL_*`, and `PM_OPEN_*` constants. |

### Headers (`lib/c/include/`)

`assert.h`, `ctype.h`, `errno.h`, `fcntl.h`, `fenv.h`, `float.h`, `limits.h`, `locale.h`, `math.h`, `memory.h`, `setjmp.h`, `signal.h`, `stdarg.h`, `stddef.h`, `stdint.h`, `stdio.h`, `stdlib.h`, `stdnoreturn.h`, `string.h`, `strings.h`, `time.h`, `wctype.h`, `sys/stat.h`, `sys/types.h`, `sys/wait.h`.

## 6. Running the Test Suites

Run tests with `./runtest`:

```
./runtest test-cross test-cross-pm test-cross-libc test-cross-i64 test-cross-f32 test-cross-f64 test-cross-printf test-cross-pic test-cross-lib test-cross-heap test-cross-basic test-cross-awk
```

| Target | What it verifies |
| :--- | :--- |
| `test-cross` | Bare-metal `ret42`, `arith`, `control`, `mem`, `structs` at `-O0` and `-O2` |
| `test-cross-pm` | ParticleMan `--type program` built via `llpbuild` and run in `worker_stub.bin` |
| `test-cross-libc` | `libc.c` string/stdlib/CRC32 tests |
| `test-cross-i64` | 64-bit integer arithmetic, comparisons, shifts, div/mod |
| `test-cross-f32` | 32-bit float in both `--float soft` and `--float hard` modes |
| `test-cross-f64` | IEEE-754 64-bit `double` soft-float (`16777216.0 + 1.0 == 16777217`, ops, casts) |
| `test-cross-printf` | Variadic `vsnprintf`/`snprintf`/`sprintf` formatting on ParticleMan |
| `test-cross-pic` | PIC `--type module` linked and executed at `0x2000` and `0x7A40` |
| `test-cross-lib` | PIC `--type library` / `--type driver` export/import dispatch tables |
| `test-cross-heap` | Coalescing free-list heap, `ctype.h`, and global pointer tables |
| `test-cross-basic` | `third_party/my_basic` (`basic.prg`) running `SUM=55` and exiting `0` |
| `test-cross-awk` | `third_party/awk` (`awk.prg`) compiled with `--f64`, running `SUM=55` and exiting `55` |

## 7. Notes for Windows (LLVM-MinGW / MSYS2)

* All 11 non-`bison` suites pass under Windows LLVM-MinGW Clang 23.1.4.
* `test-cross-awk` requires `bison` in `PATH` (`pacman -S bison` in MSYS2 MINGW64).
* When calling `python3` in `make` recipes on Windows, quote `"$(PYTHON)"` so GNU Make invokes `sh.exe` instead of passing an MSYS2 POSIX path directly to `CreateProcess`.
* On Windows, Clang 23 emits `f0x...` hex float literals and `@llvm.ctpop.i32` / `@llvm.cttz.i32` intrinsics; `ll2pasm` supports both LLVM 21 and LLVM 23 forms.
