# ParticleMan Archive (Completed Phases 0-9, 10.1-10.3, 11)

Append-only log of completed phases and settled decisions. Do not read during normal coding turns unless explicitly requested.

## Completed Phases (December 2026)

- **Phase 0 - Agree:** Settled initial architecture decisions 595-610 (Core 0 OS, dedicated I/O core, `.mod` format, trap vectors, console ownership, ThinServer protocol).
- **Phase 1 - Contracts:** Locked binary contracts and single-source ABI (`firmware/particleman/abi/particleman_abi.json`); `make test-particleman-abi` PASS; PM-614 settled.
- **Phase 2 - Toolchain (Programs):** Added `--type program`, `pm_image.py`, psim `--load`, and standalone worker stub; `make test-particleman-stub` PASS.
- **Phase 3 - Toolchain (Modules & Libraries):** Added `--type module` (PIC + relocs), `--type library` (dispatcher + `.exports`), `import "path" dynamic;`, `host` allocator import (PM-619/620), `<pkg>.interface.act` (PM-621), `device` package + `--type driver` (PM-622/623); all toolchain checks PASS.
- **Phase 4 - psim Platform:** Added ParticleMan cluster config, UDP device, `--console-input`, and `NI_RESET` (PM-624); `make test-particleman-psim` PASS.
- **Phase 5 - I/O Core & StubOS:** Built `firmware/particleman/io/io_core.asm`, `--type os` (PM-626), StubOS prompt/env at `0x1E00` (PM-628), `mem` boot (PM-627), and `boot thinsrv` with 4 reads in flight (PM-629/630); `make test-particleman-boot` PASS.
- **Phase 6 - Kernel Core:** Implemented `NI_CONFIG` on `point_to_point_fifo`, OS trap handlers, worker stub contract, console ownership, ThinServer built-in driver + file calls, ThinServer console switching, streaming loader (32 KiB in 49,349 cycles; 256 KiB read at 19%/16%/9% core busy), `kill`/`kill --force`, fault PC reports, `lib/particleman/stop` (PM-643); ABI bumped to v2; all Phase 6 targets PASS.
- **Phase 7 - Modules in Core 0:** Added `lib/particleman/particleman` (`osCall` / `TRAP 1`), stackful cooperative tasks, `boot.cfg`, `shell.mod` (built-ins, raw-mode line editing, `fg --fgoutput`), `boot.do`, and boot tree (`make particleman-boot-tree`); `make test-particleman-shell` PASS.
- **Phase 8 - Drivers, Programs & Windows:** Added `/device` tree (`serial`, `thinsrv`, `ram.mod` driver module), shell file commands, `apps/particleman/prog` build rules, per-process ThinServer terminal windows (`run --window`, `PmCallWindow`), and `ui` widget package (`counter`); `make test-particleman-tree`, `test-particleman-programs`, `test-particleman-window` PASS.
- **Phase 9 - Worker Libraries & CSP `spawn`:** Added worker dynamic library loading (`/boot/lib`, `numbers`, `sum`), Action CSP layers 1/2/4 (`in/out chan<T>`, `select`, `process`, `network`), and CSP layer 5 `spawn` (`PmCallChannel`, `PmCallSpawn`, `farm`); `make test-csp` and `make test-particleman-shell` PASS.
- **Phase 10, Step 1-2 - Pano G2 Bring-Up & Ethernet:** Built `hdl/particleman` with `NiStatus.both` (PM-692), verified kernel test on block RAM in Verilator and on Pano G2 rev C, brought up 100 Mbit/s MII MAC + MDIO + ARP/IP/UDP + StubOS ThinServer LAN boot, and added SPI flash factory MAC read (`00:1c:02:64:ba:91` at `0x6c0000`, PM-697/698); `make test-particleman-hdl` and `make test-particleman-factory-mac` PASS.
- **Phase 10, Step 3a - DDR2 and caches, built and tested (December 2026):** MIG 3.92 in batch (`make particleman-mig`); DDR2 board test PASS (both chips); `memWait` in `CpuConfig` (PM-709, Parcore SV byte-identical); `ParticleManCaches` (4 KiB I/D), `ParticleManMcbArbiter`, `ParticleManBootCopy` (PM-618); `make test-particleman-hdl-unit` PASS.
- **Phase 10, Step 3b - Core count and workers on DDR2 (18 Dec 2026):** `make particleman-cache-synth`: core 3,543 LUTs, with caches 4,439, arbiter (8) 275 -> 10 cores (PM-710). 3 workers on DDR2 slices with `ParticleManMcbStage` at each port: kernel test PASS on the board (24,284 LUTs, 38%; timing met at 40 ns, the 32 ns margin open).
- **Phase 10, Step 3c - Full system on DDR2 (22 Dec 2026):** 10 cores (core 0, I/O core, 8 workers), every core but the I/O core in its 8 MB DDR2 slice; 48,278 LUTs (76%), 14,744 slices (93%); the 32 ns margin met (31.8 ns, `TS_sys_margin` FROM:TO). Boot copy clears from address 0 (stale DRAM had halted cores 2 and 3). Kernel test PASS on the board, twice in a row (`PM_PANO_DDR=1 PM_PANO_WORKERS=8`).
- **Phase 10, step 4 - The shell on the board (22 Dec 2026):** 10 cores boot to the shell over the LAN on the Pano G2; `mandel` and `heat` on 3 workers each, all 8 workers busy at once, `reboot` (PM-715: the kernel stops its caller first; no `NI_RESET` on the boards yet).
  Found on the way: the worker stub ran an old program left in DDR2 at reset (`PmStubNoStandalone`), and StubOS booted a kernel it hadn't read whole. `make particleman-pano-tree`; `make test-particleman-hdl-shell` (PM-716) runs the shell over the simulated Ethernet with answers lost.
- **Phase 11 - Standard Programs:** Built `term`, `text`, `roff`, `pager`, `random`, `fractal` packages; text tools (`wc`, `grep`, `tail`, `find`, `diff`, `more`, `roff`, `man` + `/boot/doc`); `xi` editor; games (`g2048`, `checkers`, `rogue`); ThinServer UI apps (`uimand`, `uimon`, `ui.close()` PM-707); multi-core `mandel` and `heat` (bidirectional worker channels PM-708); and `reboot` (`PmCallReboot` PM-704); `make test-particleman-prog-run` PASS.
- **Phase 12, step 1 - Monitors (22 Dec 2026):** `boot.cfg`'s `monitors` start before the shell and are started again when they end (PM-722, PM-723); `os/log.mod` writes the kernel's reports to `/boot/os/kernel.log` (PM-721); `PmCallSleep` and `PmCallLogRead` (PM-724); `pbuild --type monitor`. `make test-particleman-monitor` PASS, and tested on the Pano G2.
  Found on the way: `text.args` trapped on an argument that filled its string; thinsrv always sends a time zone of 0, so the log is in UTC (network.md 10.4, step 12).
- **Phase 12, step 2 - Pipelines (22 Dec 2026):** `a | b | c`, `>`, `>>` and `<` at the shell, all programs at once through buffers in the kernel (PM-725 to PM-727); `PmCallPipe`, jobs, a program's input and output given by `PmCallRun`; `tail`, `more` and `man` in pipelines. `make test-particleman-pipe` PASS, and tested on the Pano G2.
  Found on the way, by `test-particleman-hdl-shell`: the kernel stopped reading the keys when a message was read before its notify was counted (`HwGotMessage`, `HwStream`); older than this step, and only timing.
- **Phase 12, step 3 - Shell scripts (22 Dec 2026):** `.do` scripts with `if`, `while`, `exit` and arguments, run by the shell itself; `$name`, `$status`, quotes and `set n = $n + 1` at the prompt too (PM-728 to PM-731). `make test-particleman-script` PASS, and tested on the Pano G2.
  Found on the way, in the Action compiler: `destroyArray()` on a global array freed a wrong address (`test_heap_global_array_free.act`); a big module's data now goes in the middle of its code.
- **Phase 12, step 4 - The ThinServer console (22 Dec 2026):** the shell in ThinServer's window on the Pano G2, there and back (`console`); when thinsrv stops answering, the kernel looks for it every 5 s and opens its session again (PM-732); the log monitor keeps what it can't write meanwhile. `make test-particleman-lost` PASS, and tested on the Pano G2.
- **Compiler Optimization Track (PM-706):** Completed in `road_to_fast_action.md` (OPT-2: `sieve` 3.81x faster, `checkers` search 1.52x faster).

## Key Settled Decisions Index (A-K, 595-610, PM-611..PM-710)
- **Core layout:** Core 0 = OS (`StubOS` stays resident); dedicated I/O core = 8 KiB BRAM, Ethernet MAC/ARP/IPv4/UDP; workers = 1 process/core, PID = core #, no VM/preemption, `NI_RESET` at `0xFFFFFF10`.
- **Memory on Pano G2 rev C (PM-617, PM-618, PM-709, PM-710):** Private DRAM per core starting at `0x00000000` via I/D caches + additive `memWait` in `CpuConfig`; ROM boot copy at reset; 10 cores total (Core 0 + I/O + 8 workers).
- **Modules & Drivers:** `.mod` format, max 64 KiB, R12 dispatch index, `host` allocator import, 14-call `device` interface; ThinServer stays built-in until needed.
- **Build & Config:** `PM_BOARD` selects board (`panog2c`); local overrides in gitignored `local.mk` (from `local.mk.example`).
- **Phase 12, Step 5 - Discovery and DHCP (22 Dec 2026):** The I/O core gets the board's address by DHCP and renews it (PM-734), StubOS waits for it up to 10 s (PM-735) and `list` shows every thinsrv that answers (PM-733); StubOS takes only real answers (PM-718). The full system's bitstream now starts with `bootdev=thinsrv` (`PM_PANO_BOOT`; it was `mem`), and `thinsrv_lan.toml` serves every address.
  Key results: `test-particleman-dhcp` PASS (psim) and `test-particleman-hdl-shell` PASS (Verilator), and on the Pano G2 the board boots from power-on to the shell with nothing typed (192.168.0.128 by DHCP).
  Left: on the board `list` showed the one thinsrv twice (its hello most likely reached the Mac on two interfaces); to be fixed with the next board build.

- **Phase 12, Step 6 - The network proxy (23 Dec 2026):** A program opens `/device/thinsrv/net/tcp/HOST/PORT` or `udp` as a file, and thinsrv makes the connection (PM-736); a read waits, and Ctrl-C ends it (PM-737); `fetch` gets a file from a web server (PM-738).
  Key results: `test-particleman-net` PASS (psim, the real thinsrv), and on the Pano G2 `fetch http://example.com/` and lines typed in `nc` both arrive.

- **Phase 12, Step 7 - The number of cores from `CPUINFO` (23 Dec 2026):** `CPUINFO COUNTS` bits 23:16 give the system's cores (PM-739, PM-740), and the kernel finds its workers with them, or says it isn't said and uses 3 (PM-741); a stop reaches a worker before its waiting call is answered; StubOS's `list` shows a server once.
  Key results: tests PASS on the Mac (psim, ROHD, Verilator); on the Pano G2 the kernel says `10 cores, 8 of them workers`. The board build got stuck in the router with map's placement 1; with placement 2 `par` took 8 minutes and timing is met (31.8 ns; PM-742).

- **Phase 12, Step 8 - A proper executable format (23 Dec 2026):** A section table follows the image in a program's file (PM-743); its names section, never loaded, lets the kernel say which function a program faulted in (PM-744). Programs still load at `0x1000` (PM-745).
  Key results: the ParticleMan psim targets PASS in the container, nine damaged or changed files included; on the Pano G2, with the same bitstream, a fault says `in OddRead+0x4` and a trap `in LastTrap+0x2`, in a pipeline too.

- **Phase 12, Step 9 - A linking loader (23 Dec 2026):** Mini programs, monitors and drivers import libraries; core 0 has one copy of each, shared, variables included (PM-746), and freed when the last module that uses it ends (PM-747). A fault in a program's library names the library's function. The standard packages stay inside each program (PM-748). The software MMU is dropped: an MMU waits for the hardware.
  Key results: `test-particleman` PASS on the Mac, the new `test-particleman-shared` included; on the Pano G2, with the same bitstream, two mini programs share `tally`, it starts afresh once both have ended, and a fault says `in TallyOddRead+0x4`.

- **Phase 12, Step 10 - driver load and driver unload (24 Dec 2026):** The shell loads and unloads drivers while the system runs (`PmCallDriver`; PM-660, PM-749). A driver whose device is in use stays, and the shell says by what (PM-750). A 15th driver call, `unload`, gives back what the driver took (PM-751).
  Key results: `bench-action` and `test-particleman` PASS on the Mac, the new `test-particleman-driver-load` included (40 loads and unloads lose no memory); on the Pano G2, with the same bitstream, `ram` and `tally` load and unload as expected.

- **Phase 12, Step 11 - Reads with a time limit (24 Dec 2026):** A read of the keys, a window, a pipe or a connection waits at most the milliseconds it is given, or not at all with 0 (PM-753): `PmReadTimed`, `particleman.readWithin` and its two companions, `term.keyWithin`.
  Key results: `bench-action` and `test-particleman` PASS on the Mac, the new `test-particleman-timed` included; it works on the Pano G2 with the same bitstream. The test also showed a fault that was there before: the kernel's 50 ms tick is 75 ms on the board, as the I/O core's idle loop takes 15 cycles there, not psim's 10 (PM-754).

- **Fix - The kernel's tick (24 Dec 2026):** 50 ms on the board too, not 75 (PM-754): the hardware's I/O core firmware counts its idle loop as 15 cycles, not psim's 10.
  Key results: `test-particleman` PASS on the Mac; on the Pano G2, with a new bitstream (timing met at 31.7 ns), a wait of 500 ms takes 518, not 755 to 789, and `mandel`'s picture is complete.

- **Phase 12, Step 12 - Asynchronous calls for blocking drivers (24 Dec 2026):** While one call waits for ThinServer, core 0 serves every call that doesn't need it, and its tasks go on; ThinServer's own calls take turns (PM-752; kernel.md 6.3).
  Key results: `test-particleman` PASS on the Mac, the new `test-particleman-async` included (it holds each answer until another program has gone on). On the Pano G2, with the same bitstream, a program on ThinServer's files and one on the console run together, and the first finds every byte right after thinsrv was stopped for 2 seconds. After about 3 seconds without an answer a file call gives up, as before.

- **Phase 12, Step 13 - Action MBOX trap handlers (25 Dec 2026):** `mbox(N) name(u32 value, u32 source)` in Action (PM-756), and `trap(N)` and `mbox(N)` in programs on workers, which the workers' stub finds in the program's table (PM-758); `particleman.sendMbox` sends one.
  Key results: `compiler-tests`, `bench-action`, `test-particleman` and `test-particleman-hdl-shell` PASS on the Mac; on the Pano G2, with a new bitstream (timing met at 31.8 ns, 73% of the LUTs), `prog_mbox` ends with `mbox: all right`. On the way, a fault of step 12 was found and fixed: a timed read of a connection could lose data.

- **Phase 12, Step 14 - The ParticleMan cluster on psim's ring (25 Dec 2026):** psim's ring takes the UDP device, the frame device and `ni_reset`, and `two_way_channels` makes its channels work as on the boards (PM-631, PM-759): `make test-particleman-ring` runs the boot, the shell, pipes, `kill` and `mbox` there.
  Key results: `test-sim`, `test-sim-cluster`, `test-particle-isa` and `test-particleman` PASS on the Mac; no firmware changed. The ring showed that late credits of an earlier route are counted for the new one; the repair comes with the `NI_RESET` bitstream (PM-760).

- **Action Tools, Step AT 1.1 - `++` and `--` (26 Dec 2026):** `x++;` and `x--;` are statements, only for numbers, and give the code of `+= 1` and `-= 1` in both compilers (AT-710).
  Key results: `compiler-tests`, `llvm-tests`, `bench-action` and `test-particleman` PASS on the Mac. On the way, a fault of the Particle compiler was found and fixed: `m[i][j] += v` changed the wrong element. Two more were found, and are in ROADMAP.md (AT 1.1b, AT 1.1c).

- **Action Tools, Step AT 1.1b - Compound assignment only on numbers (26 Dec 2026):** `+=` and the others are errors on what isn't a number, on both sides; on a `bool`, only `&=`, `|=` and `^=` work (AT-724). A change to `.len` or `.capacity`, and `f() = 1;`, are errors too.
  Key results: `compiler-tests`, `llvm-tests`, `bench-action` and `test-particleman` PASS on the Mac.

- **Action Tools, Step AT 1.1c - Libraries with overloaded functions (26 Dec 2026):** The `.exports` file lists each version with its parameter types, as `total(u32, u32)`, and the compiler reads it back; when a listed function gets another version, it says what to write.
  Key results: `compiler-tests`, `bench-action` and `test-particleman` PASS on the Mac.

- **The documents (26 Dec 2026):** `README.md` now covers ParticleMan, the Pano G2 and ThinServer (PM-761). Corrected: the grammar in SPEC.md, status lines of the `road_to_...` documents, Getting Started, the language server's README, one broken link. New: a guide to writing UI programs, `ParticleMan/ui_programs.md`; `road_to_ui.md` is archived (PM-762).

- **Ctrl-C and a program with a window (26 Dec 2026):** Ctrl-C at the console stops a program with a window while the shell waits for it (PM-763). A proposal to the ThinServer team about a window's layout, with the four smaller ones not sent before: Proposals/InProgress/ThinServerWindowLayout.md (PM-764).
  Key results: `test-particleman` PASS on the Mac; on the Pano, Ctrl-C stopped `uimon` and left `& uimon`. The board showed that a stopped program's window stayed open, as PM-665 says; for a window with widgets, that changes (PM-765).

- **A stopped program's window (26 Dec 2026):** A window with widgets closes when Ctrl-C or `kill` stops its program; one with only text stays (PM-765).
  Key results: `test-particleman` PASS on the Mac; on the Pano, `uimon`'s window closed with both, and `run --window hello`'s stayed.

- **AT 1.6 - A lighter syntax for channels (26 Dec 2026):** `@T c` receives, `T@ c` sends; `x = @c;`, `c @= x;`, `chan.create()` (AT-725 to AT-728). `farm`, `mandel`, `heat` and the CSP tests are converted; `l4_forms` is new. The old syntax is an error that says what to write.
  Key results: `compiler-tests`, `test-csp`, `llvm-tests`, `bench-action` PASS on the Mac; the three programs right on the Pano; code the same or a little shorter.

- **A program's exit behind a busy mini program (26 Dec 2026):** `nextPending` served a tick before all else, so a mini program whose every ThinServer call took longer than a tick kept each program's exit from being seen (since 12.12). After a tick, a worker that waits now goes first.
  Key results: found by `test-particleman-async` on the Mac; a new case there fails on the old kernel. `test-particleman` PASS on the Mac; Ctrl-C in `sleep` at once on the Pano.

- **AT 1.2 - Enums that name a type (26 Dec 2026):** `enum Mode : u8` declares a type; `Mode.IDLE`, `Mode.name(v)`, and a warning for a `switch` that misses members (AT-714). Two enums may share a member's name (AT-729); any other constant declared twice is an error, where the last one used to win (AT-730). In both compilers and the language server.
  Key results: `compiler-tests`, `llvm-tests`, `bench-action`, `test-particleman` PASS on the Mac; programs without the new forms compile byte for byte as before.

- **AT 1.3 - Global strings with starting values; a library's start and end (27 Dec 2026):** `const string K = NAME;`, `string buf[16] = NAME;`, and heap strings `string g[] = "text";` and `ref string w[3] = {...};`, made before `main`. A dynamic library makes its own at its first call (AT-733) and destroys them when core 0's kernel is about to free it, with the dispatcher index `PmLibEnd` (AT-734). Text given to a heap string is copied (AT-731). Four faults in heap strings and arrays fixed, in both compilers.
  Key results: `compiler-tests`, `llvm-tests`, `bench-action`, `test-csp`, `test-particleman` PASS on the Mac; on the Pano the library is started, shared, freed and loaded again, by mini programs, a worker program and a driver (`tally:` 5, 5, 23, 6, 7, 101, 2).

- **AT 1.4 - A package's `init` and `teardown` (27 Dec 2026):** `void init()` runs once before `main`, after those of the packages it imports; in a dynamic library, at its first call (AT-735). `void teardown()` runs before core 0's kernel frees a library, and when a mini program's `ModuleMain` returns (AT-737). A library's may not call the OS: the compiler follows the calls (AT-736).
  Key results: `compiler-tests`, `llvm-tests`, `bench-action`, `test-csp`, `test-particleman` PASS on the Mac; on the Pano the library and the mini program build and free their tables (`tally:` 5, 5, 23, 6, 7, 101, 2). Nothing is left in the kernel's heap.

- **AT 1.5 - `defer` (27 Dec 2026):** `defer statement;` runs when its block is left, last one first, after a `return`'s values are worked out (AT-713). The parser copies the code to each way out, so both compilers and all checks see ordinary code. `onerror` is reserved for phase 2.
- **AT 1.5b - A type's own `destroy` (27 Dec 2026):** `void T.destroy()` runs before a `T`'s memory is freed, for each element of a heap array of values, and by itself for a value stored in place (AT-738). Older faults fixed: `x.ref.field += 1` changed the reference, destroying a value stored in place damaged the heap, and `destroy`, `resize` and an index into a field's heap array ran a call in the path twice.
  Key results, both: `compiler-tests`, `llvm-tests` (197 passed), `bench-action`, `test-csp` PASS on the Mac; programs without the new forms compile byte for byte as before.
- **Kernel fix - calls kept while ThinServer is busy (27 Dec 2026):** their words shared 4 KB, given back only when none was kept; with two programs and a mini program always writing files, every other program stood still (since 12.12). Each has memory of its own now. `net_test.py`'s server survives a reset connection, and the tests start ThinServer minimized.
  Key results: `test-particleman` PASS on the Mac; on the Pano, 471 beats beside three programs writing 2 KB blocks without a pause, `async: good` three times.
- **The documents' check after phase 1 (PM-761; 27 Dec 2026):** the 66 examples of the guide and the UI guide's programs compile; the status of the Action tools' and CSP roads, and the list of ParticleMan's weak areas, brought up to date.
- **AT 2.1 - The order of evaluation (28 Dec 2026):** a statement is worked out from left to right, in both compilers (AT-739; the guide's 3.5): a value that a later part could change is held first. Older faults fixed: an assignment as a right operand gave a wrong value on Particle, and a slice's start was worked out twice.
  Key results: all tests PASS on the Mac; of the 742 programs that compile here, 8 give other code (`edit` among them), the others byte for byte as before.
- **AT 2.2 - Tuples of any size (28 Dec 2026):** a function returns any number of values; the fifth and later come back on the caller's stack (AT-723). The number and the kinds of the targets are checked. Older faults fixed: records in a tuple, numbers kept as a `bool` through one, targets at a fixed address, and several values used as one.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code.
- **AT 2.3 - `Err` and the kinds of errors (28 Dec 2026):** `error K { ... }` declares a kind, and an `Err` holds an error of any kind, or none, without the heap (AT-711, AT-740); its fields are read-only (AT-745), and a call can't drop one by accident (AT-741). A small result keeps its low bits (AT-744). Older faults fixed: a string given to a `string out[]` parameter did not reach the caller, an inline function had its caller's result type, and a call through a function variable was always a `u32`.
  Key results: all tests PASS on the Mac, one of them with an error from a dynamic library whose kind the program doesn't know.
- **AT 2.4 - `onerror` (28 Dec 2026):** a `defer` that runs only when a `return` gives a failed `Err` (AT-713); a reference it destroys comes back empty. A value of another user-defined type is reported where one is expected, and so is returning a value stored in the function.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code.
- **AT 2.5 - References that come with an error (28 Dec 2026):** what a function returns beside an `Err` needs no `exists()` once the error is tested; the compiler checks it in the function called too (AT-746). Phase 2 is done.
  Key results: all tests PASS on the Mac. The ParticleMan tests now serve their files from the temporary folder: on the Sidcar drive, `ls` in a test showed macOS' `._` files.
- **AT 2b.1 - Debugging with LLDB (28 Dec 2026):** `llbuild --debug` opens a program in LLDB, which shows arrays, strings, enums and errors as Action has them, and stops where a run-time check failed; `make lldb-tests` checks it. Phase 2b is done.
  Key results: all tests PASS on the Mac; the same in LLDB 18, 20, 21 and 22. A `string` field without a size is now an error: it had one byte.
- **AT 3.1 - Template functions (29 Dec 2026):** `[T] T max(T left, T right) { ... }`, and a `type` line that makes a function, a method or a static function of it (AT-747, AT-748; the guide's 3.18), in packages, library interfaces, the language server and LLDB.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code. Now errors: a field that isn't there, `.len` of a number, and a number given for an array or a string.
- **AT 3.1b - Steps in for loops (29 Dec 2026):** `for (u32 i : 0..14: 2)` counts by 2 and `for (u32 i : n..0: -1)` counts down (AT-749, AT-750; the guide's 3.6); a loop never wraps.
  Key results: all tests PASS on the Mac. A loop over a small variable is now the same in both compilers (`0..256` on a `u8` never ended with LLVM).
- **AT 3.2 - Generic types (29 Dec 2026):** `[K, V] type Map { ... }` with its methods, and `type Symbols = [K = string, V = Symbol] Map;` (AT-751, AT-752, AT-753; the guide's 3.19). A method is checked and compiled only when something uses it; `equals()` and `hash()` work on numbers, bools, enums and strings.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code. Fixed on the way: `f().len` crashed, a returned global record was wrong on Particle, and `ref string[] f()` could return nothing.
- **AT 3.2b - Loops over containers (29 Dec 2026):** `for (T x : a)` and `for (K k, T x : a)` walk arrays, slices, strings, and types with `iterBegin`, `iterNext`, `iterValue` and `iterKey` (AT-754 to AT-757; the guide's 3.20). The loop keeps the place, so there is no iterator on the heap.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code. Fixed on the way: `.len` of a row of a fixed array, a fixed array given to an `inline` function on Particle, and returning an element of a local array is an error.
- **AT 3.3 - Interfaces (29 Dec 2026):** `interface Shape { u32 area(); }`: a value of any user-defined type with its methods and fields can be given to it (AT-758), an interface can be made of others (AT-759), and nothing in one is `pub` (AT-760); the guide's 3.21. A value is two words, the reference and the type's table; LLDB shows the real type.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code. It works across dynamic libraries, and module tables need no relocations. Fixed on the way: `A a = h[1].one;` for an array of the function itself.
- **AT 3.4 - The type switch (29 Dec 2026):** `switch (x.kind)` on the type behind an interface and on the kind of an `Err`, with a name that borrows the value (`case Binary b:`, AT-761), `x.kind == T`, and `x.as(T)`, which can take the value out (AT-762); the guide's 3.22. `default` is required.
  Key results: all tests PASS on the Mac; no program that compiled before gives other code. Fixed on the way: references were never followed inside a `switch`, a loop over an array of `Err` didn't work, and an inline function on Particle got the place of a stored reference, not the reference.
- **AT 3.4 - Labels that stand together (AT-763, 29 Dec 2026):** `case 3: case 4:` in a `switch` share the statements after them, as in C, Java and Dart; a case that does nothing is `case 3: break;`.
  Key results: all tests PASS on the Mac; only programs with such labels give other code.
- **AT 3.5 - `u64` and `s64` on Particle (29 Dec 2026):** a value is two registers, the low word first; dividing and shifting by a variable are routines in `lib/int64.asm`, in a program only when something uses them (AT-717); the guide's 3.3.
  Key results: all tests PASS on the Mac; about 900 random programs gave the same results with both compilers; no program that compiled before gives other code. Fixed on the way, with LLVM: the check of a 64-bit index, a 64-bit value given as a `bool`, and a `switch` on 64 bits.
- **AT 3.6 - Faults found on the way (29 Dec 2026):** methods, `.len` and `.capacity` of a string written in place; an `inline` method is put in place of its call on Particle; a global variable with the name of a function, a constant or another one is an error of the compiler.
  Key results: all tests PASS on the Mac; of the programs that compiled before, only `test_interface.act` gives other code. The documents' check at the end of phase 3 (PM-761) archived `road_to_generics.md` (PM-766).
- **AT 4.1 - One command (29 Dec 2026):** `action build` and `action run` compile, lint, assemble and run, for both targets and from any folder (AT-719, AT-764); `fetch`, `vendor`, `verify`, `asm`, `lint`, `sim`, `lsp`, `version`, `help`; the guide's 2.1.
- **AT 4.2 - Tests (29 Dec 2026):** `action test` runs the `_test.act` files of a package in psim and on this computer, with the package `testing` (lib/std/testing) and golden files (AT-720); the guide's 2.13. The documents' check at the end of phase 4 (PM-761).
- **AT 5.1 - `os` and `io` (29 Dec 2026):** the first packages of `lib/std`, for macOS, Linux and bare Particle, with tests that `make test-std` runs (AT-765, AT-766); a package can have a C file; the guide's 2.14.
  Found on the way: a string given as bytes, and slices of strings, had the wrong address or length in both compilers.
- **AT 5.2 - `strings` and `fmt` (29 Dec 2026):** a `Builder`, searching, changing and splitting texts, reading and writing numbers; the guide's 2.14.
  An overloaded function is chosen by the best fit when no version fits exactly, and `true`, `false` and comparisons are a `bool` there (3.7).
- **AT 5.3 - `collections` (30 Dec 2026):** `List`, `Map` and `Set` of any type, `sort` by the items' `compare` or by a function (AT-767); LLDB shows them; the guide's 2.14.
  Numbers have `compare()`, and a template can take a function whose type has `T` in it (3.18).
- **AT 5.4 - `path`, `flag` and `glob` (30 Dec 2026):** paths, the command line with its help, and `*` and `?`; the guide's 2.14.
  Found on the way: an element of a `ref string` array lost the string that a function gave it.
- **AT 5.5 - `scan` and `regex` (30 Dec 2026):** going through a text a character at a time, and regular expressions as a Pike machine, never slow on some text (AT-721); the guide's 2.14.
  Key results: all tests PASS on the Mac; the tools' 87 patterns give the same matches as Dart's RegExp.
- **AT 5.6 - `json` and `sha256` (30 Dec 2026):** a value that is asked step by step and written again, checked against Dart's JSON with 100,000 random texts; the guide's 2.14. The documents' check at the end of phase 5 (PM-761).
  Key results: all tests PASS on the Mac. Found on the way: `\xHH` in a string didn't work on Particle (`edit` and `xi` have such strings), and text that isn't ASCII was wrong on both targets.
- **AT 6.1 - `os` on ParticleMan (30 Dec 2026):** `os_particleman.act`, the build OS `particleman`, and `action test --exec` with `exec_program.py`, which runs a program on ParticleMan in psim (AT-769).
  Key results: all tests PASS on the Mac; the 72 library tests that a ParticleMan program can run pass there too.
- **AT 6.2 - The `particleman` package gives `Err` (30 Dec 2026):** every call that can fail gives an `Err` of the `os` package's kinds (AT-770), in the programs, the shell and `log`; the compiler leaves out the functions of imported packages that nothing uses.
  Key results: all tests PASS on the Mac; `edit` and `xi` no longer say "saved" when nothing was written.
- **AT 6.2b - `f32` from `main` (30 Dec 2026):** `main` merged; `--float soft|hard` for `action build`, `run` and `test`; `make test-f32`; exact `fmt.fixed` and `strings.toF32`.
  Key results: all tests PASS on the Mac; `f32` gives the same bits with the routines, with the FPU and on a computer. Found on the way: products and quotients below 2^-126 were wrong in `lib/float32.asm`.
- **AT 6.3 - The kernel's files and messages (30 Dec 2026):** the time a file was written, emptying and appending, a rename onto a file; `err>` and `all>` (AT-768, AT-771), and what a program runs prints where it prints (AT-772). The documents' check at the end of phase 6 (PM-761).
  Key results: all tests PASS on the Mac; `os` has no work-arounds on ParticleMan. Found on the way: the shell never got the console back from a program that outlived the one that ran it.
- **AT 6b.1 - Lines in p4db (30 Dec 2026):** `--debug` builds (AT-773), the debug section of a program (contracts.md), and p4db by line: `break`, `step`, `next`, `out`, `continue`, `list`, `calls` (AT-774).
  Key results: all tests PASS on the Mac; a debug build does the same as a normal one, and normal builds are unchanged. `make test-p4db` is new.
- **AT 6b.2 - Variables in p4db (30 Dec 2026):** `print` and `locals` show an Action program's variables with their types, as Action writes them, and `calls N` a caller's; the debug section has the types and where each variable is.
  Key results: all tests PASS on the Mac; normal builds are unchanged.
- **AT 6b.3 - Stopping a program in ParticleMan (30 Dec 2026):** a program on one worker stops, looks at, changes and steps through a program on another (`lib/particleman/debug`, `lib/particleman/step`, the kernel's `PmCallDebug`), with no change to the hardware or the stub.
  Key results: all tests PASS on the Mac; on the Pano, `test/debug.do` runs right with the bitstream of 25 Dec.
- **AT 6b.4 - `debug`, the debugger program (30 Dec 2026):** `debug wc poem.txt` stops a program at a line, steps through it and shows its variables, with p4db's commands; the program has its own window or shares the console; `PM_DEBUG_PROGRAMS` builds standard programs for it. The compiler zeroes what `resize` adds on Particle too.
  Key results: all tests PASS on the Mac; on the Pano, `wc` was stopped, stepped and shown, and Ctrl-C stopped it. The documents' check at the end of phase 6b (PM-761).
- **AT 7.1 - `pasm_lint` in Action (31 Dec 2026):** the first tool of the port: `apps/action_tools/pasm_lint`, on the packages `lib/tools/pasmlint` and `lib/tools/asmtext`. `make test-port-pasm-lint` compares it with the Dart one, also under ParticleMan.
  Key results: every message the same on 794 files here and 74 under ParticleMan; all tests PASS on the Mac; on the Pano it checks `lib/float32.asm` right (26 warnings).
- **AT 7.1b - What the first port showed (31 Dec 2026):** a function gives a `string` that isn't on the heap (AT-783), and `T.create(...)` takes values for heap string and heap array fields (AT-784). `pasm_lint` uses both.
  Key results: fixed a call's array passed on at once, and a variable that could change a string constant; all tests PASS on the Mac.
- **AT 7.2 - `pasm` in Action (31 Dec 2026):** `apps/action_tools/pasm`, on the packages `lib/tools/pasm` and `asmtext`; `make test-port-pasm` compares every file it makes with the Dart one's, also under ParticleMan. The Dart `pasm` got a real parser for expressions. `apps/act/test_*.act` moved to `apps/act/test`.
  Key results: all the same on 1,162 files here and 64 under ParticleMan, about 12 times as fast here; fixed in the compiler: slices given to overloaded functions, and `~` in strings on Particle; all tests PASS on the Mac.
- **AT 7.3 - Texts with values (31 Dec 2026):** `$"x={x:x8}"` and the chain `fmt.to(w).put(...)`, checked by the compiler, on both targets, in the language server and VS Code. Interfaces have methods with a body, and what a method gives back can't be kept when it is `this` (AT-785 to AT-788).
  Key results: 1,114 programs compile to the same code as before; all tests PASS on the Mac.
- **AT 8.1 - `psim` in Action, one core (31 Dec 2026):** `apps/action_tools/psim`, on the package `lib/tools/psim`: every instruction, the FPU, the profile. `make test-port-psim` compares it with the Dart one, also under ParticleMan.
  Key results: the same output, status and cycles on 1,996 programs here and 41 under ParticleMan; about 11 times as fast here; all tests PASS on the Mac.
- **AT 8.2 - `psim` in Action, clusters (31 Dec 2026):** `-C` and its file, channels, `MBOX`, the ring, `CONFIG`, `NI_RESET`, shared memory, the SPI flash, `--core-stats`, `--core-idle`. In the compiler: a heap string copied into a buffer isn't moved any more.
  Key results: the same as the Dart one on the 16 cluster files here and 500 made-up clusters, also under ParticleMan; about 6 times as fast with 5 cores; all tests PASS on the Mac.
- **AT 8.3 - `psim` in Action, the computer's side (31 Dec 2026):** the console's keys, the UDP and frame devices, so that ParticleMan runs in it, in about half the time; any test takes `PSIM=build/action_tools/psim`. `os.consoleMode` and `File.readWithin`. In the compiler: methods of the same name that change their parameter, and an embedded type's `destroy` in a package.
- **AT 8.4 - `psim` in Action, the debugger (1 Jan 2027):** p4db on the package `lib/tools/inspect`, compared with the Dart one in made-up sessions, at a terminal and under ParticleMan. ParticleMan's tests use the Action `psim` (AT-789). In the compilers: a fixed string in a record copied into another string, and arithmetic with a signed number given to an overloaded function.
  Key results: all tests PASS on the Mac, `test-particleman-hdl-shell` too. The faster `psim` showed a mistake in the kernel: with every answer from ThinServer later than 0.5 s, no file could be read; now a late answer to an earlier try counts.
- **AT 8.5 - ParticleMan's `debug` on `lib/tools/inspect` (1 Jan 2027):** added `Program.readSection`, `View.addSection`, `View.lineCountOf`, and an optional `SourceReader` interface to `lib/tools/inspect` (AT-790 A). Replaced `debug`'s duplicated `info`/`view`/`values` code with `target.act` (`WorkerTarget` + `DebugSources`) and a slim `info.act`.
  Key results: `test-port-psim`, `test-particleman-debug` and `test-particleman-debugger` PASS on the Mac.
- **Phase 8 documents' check (PM-761; 1 Jan 2027):** updated `road_to_action_tools.md` status line, `ParticleMan/programs.md` (`debug`), `particle_simulator_documentation.md` (Action `psim`), and moved `ACTIVE.md` to Phase 9.
- **AT 9.1 - `lib/tools/build` and Action `pbuild` (1 Jan 2027):** ported today's bash `pbuild` flags, checks, quiet/verbose runner, and CSP network builds to `lib/tools/build` and `apps/action_tools/pbuild`, preferring `build/action_tools/` over `build/tools/` (AT-791 to AT-793).
  Key results: `test-port-pbuild` PASS on the Mac; compiles cleanly for ParticleMan.
- **AT 9.2 - `action.json` builds in `lib/tools/build` (1 Jan 2027):** added `project.act` and `project_test.act` implementing `build`, `configs`, `tasks`, and `targets` (AT-777, AT-778) with validation, cycle detection, merge precedence, and shell task runners.
  Key results: 5/5 tests PASS on both `llvm` and `particle`; `test-port-pbuild` PASS.
- **AT 9.3 - Dynamic libraries in `action_llvm` (1 Jan 2027):** added `--type library` (macOS `.dylib` / Linux `.so`), `<pkg>.interface.act` output, and `import "path" dynamic;` support in `action_llvm` and `llbuild`, with start-on-first-call (`act.lib.start_once`, AT-733) and unload/exit teardown (`atexit` + `llvm.global_dtors`, AT-734).
  Key results: `compiler-tests`, `llvm-tests`, `lldb-tests`, `bench-action`, and an end-to-end `.dylib` test PASS on the Mac.
- **AT 10.1 - Action compiler lexer (1 Jan 2027):** ported `errors.dart` and `lexer.dart` to `lib/tools/action` (`errors.act`, `lexer.act`, `lexer_test.act`), hand-written scanner matching `lexer.dart` including `$"..."` interpolation (AT-785), `parseU64Auto`, and `decodeEscapes`.
  Key results: 4/4 tests PASS on both `llvm` and `particle`.
- **AT 10.2 - Action compiler AST and parser (1 Jan 2027):** added `ast.act`, `parser.act`, and `parser_test.act` in `lib/tools/action` using interfaces and the type switch (AT-716), matching `SPEC.md` §3.1 precedence, statements, and top-level declarations.
  Key results: 6/6 tests PASS on both `llvm` and `particle`.
- **AT 10.3 - Action compiler core checker (1 Jan 2027):** added `checker.act` and `checker_test.act` in `lib/tools/action` implementing scopes, symbols, declaration registration, and expression/statement type checking using the AT-716 type switch.
  Key results: 10/10 tests PASS on both `llvm` and `particle`.
- **AT 10.4 - Action compiler Particle codegen (1 Jan 2027):** added `codegen_particle.act`, `codegen_test.act`, and `apps/action_tools/action/action.act` emitting real Particle 32-bit RISC assembly (with `lib/common.inc`, `R10` frame, `LD`/`LOAD16`/`LOAD24`/`LOAD32`, `LD32`/`ST32`, `PUSH32`/`POP32`, `RJUMP`, `RRET`).
  Key results: 11/11 tests PASS on both targets; end-to-end pure Action toolchain (`action` -> `pasm` -> `psim`) PASS (`R1=0x2A`, 71 cycles); builds cleanly for ParticleMan.
- **AT 10.5 - Control flow and `test-port-action` (1 Jan 2027):** added `for` range loops (with steps), `break`/`continue`, `<=`/`>=`, `&&`/`||` short-circuiting, fixed `parseAdd` before `++`/`--`, and added `apps/action_tools/action/port_test.py` and `test-port-action` in `make/particleman.mk`.
  Key results: `./runtest test-port-action` PASS (21s; 11/11 unit tests on both targets, 7/7 end-to-end programs).
- **AT 10.6 - `switch`, compound assignment, and global initializers (1 Jan 2027):** added `switch`/`case`/`default` (implicit break, stacked labels), compound assignments (`+=`..`>>=`), and constant integer global initializers to `lib/tools/action/codegen_particle.act`.
  Key results: `./runtest test-port-action` PASS (23s; 11/11 end-to-end programs).
- **AT 10.7 - `defer` and character literals (1 Jan 2027):** added block-scoped LIFO `defer` (running on block exit and `return`, preserving `R1`) and `CharLitExpr` codegen using `decodeEscapes`.
  Key results: `./runtest test-port-action` PASS (10s; 15/15 end-to-end programs).
- **AT 10.8 - Fixed arrays, string literals, and structs (1 Jan 2027):** added fixed-size local arrays (`a[i]`, `a[i] = v`, `a.len`), `.asciz` string literals, and local struct field read/write to `lib/tools/action`.
  Key results: `./runtest test-port-action` PASS (23s; 11/11 unit tests on both targets, 19/19 end-to-end programs).
- **AT 10.9 - Enums, `const`, `sizeof`, and `asm("...")` (1 Jan 2027):** collected enum members and `const` integer globals in Pass 1 for immediate folding, added `sizeof(T)` for scalars and structs, and emitted decoded `asm("...")` statements.
  Key results: `./runtest test-port-action` PASS (24s; 23/23 end-to-end programs).
- **AT 10.10 - Multi-file compilation and recursion (1 Jan 2027):** updated `apps/action_tools/action/action.act` to merge multiple `.act` input files into one `Program` and added `recursive_fib`, `nested_calls`, and `multi_file` tests.
  Key results: `./runtest test-port-action` PASS (15s; 26/26 end-to-end programs).
- **AT 10.11 - `-D` defines, `-I` includes, and file imports (1 Jan 2027):** added `checkProgramWithDefines`, `generateParticleWithDefines`, `-D NAME[=VALUE]`, `-I DIR`, and recursive `import "file.act";` loading with dedup/cycle tracking.
  Key results: `./runtest test-port-action` PASS (25s; 28/28 end-to-end programs).
- **AT 10.12 - Heap allocator and bounds checks (1 Jan 2027):** emitted `__alloc_zero` / `__heap_ptr` on demand, added `T.create()`, `.exists()`, `.unset()`, `.destroy()`, and runtime `TRAP 15` bounds checks on fixed-size local array reads.
  Key results: `./runtest test-port-action` PASS (25s; 11/11 unit tests on both targets, 31/31 end-to-end programs).
- **AT 10.13 - Tuples and multi-value returns (1 Jan 2027):** added `(T1, T2) func()` return types and `(T1 a, _) = func()` unpacking in `R1`–`R4`. Fixed `TupleTarget.ty` to be `ref TypeRef`.
  Key results: `./runtest test-port-action` PASS (25s; 34/34 end-to-end programs).
- **AT 10.14 - Methods and `this` (1 Jan 2027):** added `T m(...)` declarations, made as `fn_T__m` with the value's address in `R1` as `this`; `this.f` and `x.f` reads and writes, `x.f += d`, and `x.m(args)` calls, on a value stored in place and on a value on the heap. The checker registers methods, gives a method call and a field their declared types, and reports a method that is not declared.
  Key results: `./runtest test-port-action` PASS (26s; 14/14 unit tests on both targets, 39/39 end-to-end programs). Not done: a method on a struct that is a parameter or a global, `this.n++`, and a method with more than three parameters.
- **AT 10.15 - 64-bit integers, `f32`, `init` and global strings (1 Jan 2027):** added `u64`/`s64` (two words, low first; add, subtract, multiply, compare and shifts in place; divide and a shift by a variable through `lib/int64.asm`), `f32` with `--float soft` (`lib/float32.asm`) and `--float hard` (the FPU), `void init()` run once before `main`, and global strings (constants, heap strings, fixed strings) to `lib/tools/action`.
  Key results: `./runtest test-port-action` PASS (29s; 16/16 unit tests on both targets, 57/57 end-to-end programs). Not done: a 64-bit value in a global, an array, a tuple or a `switch`; a package-based order for `init` (it runs in file order). `teardown` is checked but not run, as in the Dart compiler: an ordinary program ends without it.

## Deferred / Phase 12 Backlog (Moved to ROADMAP.md if desired)
- ULX3S SD-card controller and `sd.mod` (FAT32) once hardware is available (PM-689).
- Per-core timer (410), preemption, an MMU in each core.
- NoC folded mesh topology and ParticleMan cluster on psim's NoC model (PM-631).
- Async blocking driver calls (PM-638), Action `MBOX` trap handlers, duplicate-`MBOX` sequence bit (412).
