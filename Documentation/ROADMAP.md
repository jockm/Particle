# Roadmap: ParticleMan, Phase 10 (Pano G2 rev C) and after

Exit for phase 10 (met 22 Dec 2026): 10 cores (core 0, the I/O core, 8 workers) boot to the shell
on the Pano G2 rev C, each core but the I/O core in its own DDR2 slice behind
its caches, with Ethernet and the ThinServer LAN boot working.

## Phase 10
- [x] 10.3c Full system on DDR2: 10 cores pass the kernel test on the board (22 Dec 2026).
- [x] 10.3d Margin: the system's paths meet 32 ns (PM-693): 31.8 ns in the 10-core build.
- [x] 10.4 Shell on the board: 10 cores boot to the shell; `reboot` (PmCallReboot) tested on the board (22 Dec 2026).

## Open with the speed line
- [ ] `ghz_core_test` "two-cycle SRAM reads (585) branch prediction" fails on the Mac (boards.md 4.4).

## Order after phase 10 (PM-719)
The software and OS tasks are finished before the hardware ones. The speed
line's tasks (Particle, Parcore, 700 MHz at 130 nm) are in
Documentation/road_to_ghz.md, and are not copied here.

## Phase 12 backlog: software and OS, first
- [x] 12.1 Monitors: started from `boot.cfg`; the log monitor; the sleep call; tested on the board (22 Dec 2026).
- [x] 12.2 Pipelines in the shell, and `>`, `>>`, `<`; tested on the board (22 Dec 2026).
- [x] 12.3 Shell scripting, variables and quotes; tested on the board (22 Dec 2026).
- [x] 12.4 The ThinServer console, switching to it, and a thinsrv that goes away and comes back; tested on the board (22 Dec 2026).
- [x] 12.5 Discovery and DHCP: power-on to the shell with nothing typed; tested on the board (22 Dec 2026).
- [x] 12.6 The network proxy: connections as files, and `fetch`; tested on the board (23 Dec 2026).
- [x] 12.7 The number of cores from `CPUINFO`: one kernel for every board; tested on the board (23 Dec 2026).
- [x] 12.8 A proper executable format (596): sections in program files, and the function in a fault report; tested on the board (23 Dec 2026).
- [x] 12.9 A linking loader (596): libraries shared in core 0, and faults named in libraries; tested on the board (23 Dec 2026).
- [x] 12.10 `driver load` and `driver unload` in the shell (PM-660); tested on the board (24 Dec 2026).
- [x] 12.11 Reads with a time limit: keys, windows, pipes and connections (PM-753); tested on the board (24 Dec 2026).
- [x] The kernel's tick was 75 ms on the board, not 50 (PM-754; boards.md): fixed; tested on the board with a new bitstream (24 Dec 2026).
- [x] 12.12 Asynchronous calls for blocking drivers, so core 0 serves other workers while ThinServer answers (PM-638): everything that doesn't need ThinServer goes on, and its own calls take turns (PM-752); tested on the board (24 Dec 2026).
- [x] 12.13 Action `MBOX` trap handlers, `mbox(N)`, also in programs on workers (PM-756 to PM-758); tested on the board (25 Dec 2026).
- [x] 12.14 The ParticleMan cluster on psim's NoC model, its ring (PM-631, PM-759); tested on the Mac (25 Dec 2026).
- [ ] The Road to Action Tools: the Particle tools written in Action (PM-755; Documentation/road_to_action_tools.md). After the tasks above, before the hardware ones. Its phase 1, the small language changes, in both compilers:
  - [x] AT 1.1 `++` and `--`; tested on the Mac (26 Dec 2026).
  - [x] AT 1.1b Compound assignment (`+=` and the others) only on numbers, on both sides; on a `bool`, only `&=`, `|=` and `^=` (AT-724); tested on the Mac (26 Dec 2026).
  - [x] AT 1.1c A library may export an overloaded function, listed with its parameter types; tested on the Mac (26 Dec 2026).
  - [x] `README.md`, and a check of the other documents (PM-761; 26 Dec 2026), and a guide to writing UI programs (PM-762; ParticleMan/ui_programs.md). Again, a small check, at the end of each phase.
  - [x] Ctrl-C at the console stops a program with a window that the shell waits for (PM-763); tested on the Mac and the board (26 Dec 2026).
  - [x] A window with widgets closes when Ctrl-C or `kill` stops its program (PM-765); tested on the Mac and the board (26 Dec 2026).
  - [x] AT 1.6 A lighter syntax for channels: `@T c`, `T@ c`, `x = @c;`, `c @= x;` (AT-725 to AT-728), before AT 1.2. Tested on the Mac and the board (26 Dec 2026).
  - [x] Kernel fix: a program's exit is seen while a mini program asks a slow ThinServer all the time (since 12.12); tested on the Mac and the board (26 Dec 2026).
  - [x] AT 1.2 Enums that name a type; a constant declared twice is an error (AT-714, AT-729, AT-730); tested on the Mac (26 Dec 2026).
  - [x] AT 1.3 Global strings with starting values; a library's start and end (AT-731 to AT-734); tested on the Mac and the Pano (27 Dec 2026).
  - [x] AT 1.4 Package `init` and `teardown` (AT-735 to AT-737); tested on the Mac and the Pano (27 Dec 2026).
  - [x] AT 1.5 `defer` (AT-713); tested on the Mac (27 Dec 2026). `onerror` moves to phase 2: it needs `Err`.
  - [x] AT 1.5b A type's own `destroy` (AT-738), and faults found on the way: destroying a value stored in place, `+=` through a stored reference, a call in an index run twice; tested on the Mac (27 Dec 2026).
  - [x] Kernel fix: calls kept while ThinServer is busy no longer fill their memory and stop the other programs (since 12.12); and the tests start ThinServer minimized; tested on the Mac and the board (27 Dec 2026).
  - [x] The documents' check at the end of phase 1 (PM-761; 27 Dec 2026).
  The phases after it (road_to_action_tools.md, section 9):
  - [x] Phase 2: `Err`, `onerror`, and tuples of any size.
    - [x] AT 2.1 Statements are worked out from left to right, in both compilers (AT-739); tested on the Mac (28 Dec 2026).
    - [x] AT 2.2 Tuples of any size (AT-723); tested on the Mac (28 Dec 2026).
    - [x] AT 2.3 `Err` and the kinds of errors (AT-711, AT-740, AT-741, AT-745), and small results keep their low bits (AT-744); tested on the Mac (28 Dec 2026).
    - [x] AT 2.4 `onerror` (AT-713); tested on the Mac (28 Dec 2026).
    - [x] AT 2.5 References that come with an error (AT-746); tested on the Mac (28 Dec 2026).
    - [x] The documents' check at the end of phase 2 (PM-761; 28 Dec 2026).
  - [x] Phase 2b: debugging, part 1: everything LLDB needs from `action_llvm`, with a test (section 8.3; AT-742); tested on the Mac (28 Dec 2026).
  - [x] Phase 3: generics (Archived/road_to_generics.md; road_to_action_tools.md, 4.4 and 4.7).
    - [x] AT 3.1 Template functions (AT-747, AT-748); tested on the Mac (29 Dec 2026).
    - [x] AT 3.1b Steps in `for` loops, and counting down (AT-749, AT-750); tested on the Mac (29 Dec 2026).
    - [x] AT 3.2 Generic types (AT-751, AT-752, AT-753); tested on the Mac (29 Dec 2026).
    - [x] AT 3.2b Iterators: `for` over arrays, strings and types (AT-754 to AT-757); tested on the Mac (29 Dec 2026).
    - [x] AT 3.3 Interfaces (AT-758, AT-759, AT-760); tested on the Mac (29 Dec 2026).
    - [x] AT 3.4 The type switch, on an interface's type and an `Err`'s kind (AT-716, AT-761, AT-762), and labels that stand together (AT-763); tested on the Mac (29 Dec 2026).
    - [x] AT 3.5 `u64` and `s64` on Particle (AT-717); tested on the Mac (29 Dec 2026).
    - [x] AT 3.6 Faults found on the way: methods on a string written in place, inline methods on Particle, and a global variable with the name of a function; tested on the Mac (29 Dec 2026).
    - [x] The documents' check at the end of phase 3 (PM-761; 29 Dec 2026).
  - [x] Phase 4: one command and its tests (road_to_action_tools.md, 8.1 and 8.2).
    - [x] AT 4.1 `action`'s subcommands (AT-719, AT-764); tested on the Mac (29 Dec 2026).
    - [x] AT 4.2 The `testing` package and `action test` (AT-720); tested on the Mac (29 Dec 2026).
    - [x] The documents' check at the end of phase 4 (PM-761; 29 Dec 2026).
  - [x] Phase 5: the libraries, on POSIX, each with its tests (road_to_action_tools.md, 5).
    - [x] AT 5.1 `os` and `io`, with `os_posix.c` (AT-709, AT-718, AT-765, AT-766); tested on the Mac (29 Dec 2026).
    - [x] AT 5.2 `strings` and `fmt`; tested on the Mac (29 Dec 2026).
    - [x] AT 5.3 `collections`: `List`, `Map`, `Set`, sorting (AT-767); tested on the Mac (30 Dec 2026).
    - [x] AT 5.4 `path`, `flag` and `glob`; tested on the Mac (30 Dec 2026).
    - [x] AT 5.5 `scan` and `regex` (AT-721); tested on the Mac (30 Dec 2026).
    - [x] AT 5.6 `json` and `sha256`; tested on the Mac (30 Dec 2026).
    - [x] The documents' check at the end of phase 5 (PM-761; 30 Dec 2026).
  - [x] Phase 6: the libraries, on ParticleMan.
    - [x] AT 6.1 `os` on ParticleMan, and the libraries' tests there (AT-769); tested on the Mac (30 Dec 2026).
    - [x] AT 6.2 The `particleman` package gives an `Err` (AT-770), in every program that calls it; tested on the Mac (30 Dec 2026).
    - [x] AT 6.2b `particleman` up to date with `main`, and its `f32` in the tools and the libraries; tested on the Mac (30 Dec 2026).
    - [x] AT 6.3 The kernel: the time a file was written, emptying a file and writing at its end, and a program's messages apart from its output, with `err>` in the shell (AT-768); tested on the Mac (30 Dec 2026).
    - [x] The documents' check at the end of phase 6 (PM-761; 30 Dec 2026).
  - [x] Phase 6b: debugging, parts 2 and 3: Action lines and variables in psim's p4db, then `debug`, a debugger program that runs in ParticleMan, for resident development (section 8.3; AT-742, AT-743).
    - [x] AT 6b.1 Lines: the compiler writes which address belongs to which line, `pasm` and the image packer put it in the program's debug section, and p4db stops at a line, steps by line, and shows the source and the calls; tested on the Mac (30 Dec 2026).
    - [x] AT 6b.2 Variables: where each is, with its type, and p4db shows them; tested on the Mac (30 Dec 2026).
    - [x] AT 6b.3 The worker and the kernel: a program stopped, looked at, stepped and let go on (kernel.md, 6.7); tested on the Mac and the Pano (30 Dec 2026).
    - [x] AT 6b.4 `debug`, the debugger program in ParticleMan; tested on the Mac and the Pano (30 Dec 2026).
    - [x] The documents' check at the end of phase 6b (PM-761; 30 Dec 2026).
  - [x] Phase 7: `pasm_lint`, then `pasm`.
    - [x] AT 7.1 `pasm_lint` in Action, checked against the Dart one; tested on the Mac and the Pano (31 Dec 2026).
    - [x] AT 7.1b What that port showed that Action didn't have: `string` results, heap values in `create()` (AT-783, AT-784); tested on the Mac (31 Dec 2026).
    - [x] AT 7.2 `pasm` in Action, checked against the Dart one; the test programs of `apps/act` in `apps/act/test`; tested on the Mac (31 Dec 2026).
    - [x] The documents' check at the end of phase 7 (PM-761; 31 Dec 2026).
  - [x] Phase 7b, AT 7.3: texts with values, `$"x={x:8}"`, and the chain `fmt.to(w).put(...)` (AT-785 to AT-788); tested on the Mac (31 Dec 2026).
  - [x] Phase 8: `psim`, in five steps, each checked against the Dart one.
    - [x] AT 8.1 One core: every instruction, the FPU, and the command's options for one program; tested on the Mac (31 Dec 2026).
    - [x] AT 8.2 Clusters: `-C` and its file, channels between cores, `MBOX`, the ring, `NI_RESET`, the shared memory, the SPI flash, `--core-stats` and `--core-idle`; tested on the Mac (31 Dec 2026).
    - [x] AT 8.3 The computer's side: raw keys (`os.consoleMode`), the UDP and frame devices. Then the ParticleMan tests run in it too; tested on the Mac (31 Dec 2026).
    - [x] AT 8.4 The debugger, p4db, on the package `lib/tools/inspect`; ParticleMan's tests use the Action `psim` (AT-789); tested on the Mac (1 Jan 2027).
    - [x] AT 8.5 ParticleMan's `debug` on `lib/tools/inspect` too; tested on the Mac (1 Jan 2027).
    - [x] The documents' check at the end of phase 8 (PM-761; 1 Jan 2027).
  - [x] Phase 9: `pbuild` and `action build` in Action (`lib/tools/build`, `apps/action_tools/pbuild`, `action.json` builds), and dynamic libraries in `action_llvm` (macOS and Linux); tested on the Mac (1 Jan 2027).
  - [ ] (ACTIVE.md) Phase 10: the `action` compiler in Action (front end, Particle back end, modules; bootstrap). `pasm_lint`, `pasm`, `psim` and the compiler include the FPU: `F0`-`F15`, `--fpu32`, `--float` (AT 6.2b).
    - [x] AT 10.1 to AT 10.7: the diagnostics and the lexer, the AST and the parser, the checker, the Particle code generator, `for`, `break` and `continue`, `switch` and compound assignment, `defer` and character literals; each tested on the Mac.
    - [x] AT 10.8 to AT 10.11: arrays, string literals and structs; enums, `const`, `sizeof` and inline `asm`; several files and recursion; `-D`, `-I` and file imports; each tested on the Mac.
    - [x] AT 10.12 to AT 10.15: the heap, `create`, `exists`, `unset`, `destroy` and bounds checks; tuples; methods and `this`; `u64`, `s64`, `f32`, `init` and global strings; each tested on the Mac.
    - [x] AT 10.16, the first part: packages; modules (`action.json`, the cache, `vendor`); `--type bare`, `program`, `module`, `library`, `driver` and `os`; trap handlers; CSP layer 1 (channels) and layer 2 (`select`); tested on the Mac (2 Jan 2027).
    - [ ] AT 10.16, the rest: CSP layers 3 to 5, which are `chan.create()`, `process`, `network` and `spawn`. The port refuses them, and it has no `writeFifo`, `readFifo` or `osCall`, so `apps/act/csp/l1_boss.act` cannot be built end to end there yet.
    - [ ] AT 10.17: the debug information, the command's subcommands, and optimisation passes.
    - [ ] AT 10.18: the whole corpus checked, then the compiler building itself on the host and under ParticleMan (psim, with large workers). That is what ends phase 10 (road_to_action_tools.md, 9).
  - [ ] Phase 11, later: the LLVM back end, `action fmt` and `action doc`, then the language servers, `action_lsp` and `pasm_lsp`, ported from their Dart versions in `apps/tools` (3,408 and 1,584 lines; road_to_action_tools.md, 7.6). They come last and are optional, but the Dart `action` cannot be removed until `action_lsp` exists in Action (section 7.5). `pasm_lsp` is built on `pasm_lint` and `pasm`, so it waits on those ports or takes its own copy.
  - [ ] **Last, before this road is archived: remind the user** (asked for on 29 December 2026) that `os.run` needs flags, and that the libraries' API probably has to grow in other places. Go through them together then. Also the shortest text of an `f32`, for `{f}`, and `f32` in `json`. And make a roadmap for what ParticleMan lacks, from [the list](ParticleMan/missing.md) (asked for on 30 December 2026).

## Phase 12 backlog: hardware, after the software
- [ ] `NI_RESET` on the boards: a worker's reset, for `kill --force` and `reboot -f` (PM-715). In the same bitstream: credits from a core that is no longer the route are ignored (PM-760; boards.md 4.5).
- [ ] Per-core timer (410), then preemption, which needs it.
- [ ] The FPU on a board (Archived/road_to_fpu.md): measure the LUTs, DSPs and timing on the Pano G2 before `enableFpu32` or `enableFpu32Fma` is on in a build. Reserved for later: `f64`, vectors, matrices, and `f16`/`bf16`.
- [ ] An MMU in each core, as an option (boot_and_memory.md 5.4). It replaces the software MMU, dropped 23 Dec 2026.
- [ ] SD card controller and `sd.mod` (FAT32) on the ULX3S, and ParticleMan booting to the shell there, once hardware is there (PM-689).
- [ ] NoC folded mesh, in the HDL and in psim (PM-631); a duplicate-MBOX sequence bit (412).
- [ ] To find out: whether StubOS keeps its variables in the SPI flash.

## Channels and processes, later (one at a time, by need)
From the Road to CSP, which is archived (PM-766). The row numbers are those of its table (Archived/road_to_csp.md, Tracking).
- [ ] Row 7: a channel operation inside a `task` pauses the task, not the core. Then row 10: several processes on one core, as tasks.
- [ ] Row 8: channels, processes and networks in `action_llvm`, so these programs run and are tested on a computer.
- [ ] Row 9: a time limit in `select` (`case after(ticks):`). It waits for the per-core timer (410).
- [ ] Rows 11 and 17: a core's image, or a spawned process's, holds only its own process and what it calls.
- [ ] Row 12: more channels a core than 0 to 3, in the HDL and psim, with the speed line.
- [ ] Row 13: a `WAIT` that wakes on a channel, if measurements show that polling costs too much.
- [ ] Row 14: a doorbell channel for `MBOX`.
- [ ] Row 15: `spawn` passing values as well as ends, and more than two ends a child (with row 12).
- [ ] Row 16: sending an end over a channel, and a child that spawns with ends it was given.
