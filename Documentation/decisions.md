# ParticleMan: Decisions

Every decision of the ParticleMan line of work ([working_rules.md](working_rules.md), "Two lines of work"), with its number. **Record each new one here, at the end of the table.** The next free number is in [ACTIVE.md](ACTIVE.md).

* Questions 595–610 were numbered before the two lines of work split. From PM-611 on, this line's questions are numbered `PM-` and a number.
* Other work keeps its decisions in its own document: the Road to Action Tools (`AT-`) in [road_to_action_tools.md](road_to_action_tools.md), and the speed line's in [road_to_ghz.md](road_to_ghz.md).
* Section numbers such as 6.5 are those of [ParticleMan's design documents](ParticleMan/README.md).
* Until 29 December 2026 this table was section 2 of the [Road to ParticleMan](Archived/road_to_particleman.md) (PM-766).

**Open:** PM-713. Every other question is answered.

| # | Decision | From |
|---|---|---|
| A | Physical core 0 is the OS core. Every core's memory size is configured on its own. | Proposal, decision 1 |
| B | A worker's startup path sets a per-core marker; a later vector-0 entry (`TRAP 0`) is a process exit. The OS clears the marker before each launch and after a forced reset. | Proposal, decision 2 |
| C | `kill <pid>` asks for a cooperative stop; `kill --force <pid>` resets the worker and discards any request in flight. | Proposal, decision 7 |
| D | One process per worker core; PID is the core number. No virtual memory, no preemption on workers. | Proposal; Mr4OS |
| E | Core 0 is the only owner of the console. Worker programs reach devices through OS calls. | Proposal |
| F | Boot: StubOS loads `PARTICLE.OS`, checks the FOURCC `PART`, and jumps to `BOOTPOINT + 4`. | Notes |
| G | Modules (`.mod`) for mini programs, monitors, drivers and dynamic libraries. The shell is a module chosen by `boot.cfg`. | Notes |
| H | The driver entry points of section [8](ParticleMan/devices_and_files.md#8-drivers-and-the-device-tree). | Notes |
| I | psim first, then the Pano G2 and the ULX3S. | Answer, 4 December 2026 |
| J | Dynamic libraries are not only for the OS: workers can load them too. The OS has them first. | Answer, 4 December 2026 |
| K | A dedicated I/O core runs the Ethernet and UDP stack; core 0's ThinServer driver talks to it over channels. | Answer, 4 December 2026 |
| 595 | Action wherever it is practical; Particle assembly where it isn't, and for StubOS. | Answer |
| 596 | Programs are not position-independent: they load at a fixed base. A linking loader and a proper executable format (like ELF) come later. | Answer |
| 597 | The dispatch index goes in R12. A module is at most 64 KiB, with no base register for now: enough for the drivers and shell planned. | Answer |
| 598 | The ThinServer protocol runs in core 0 (`thinsrv.mod`); the I/O core is a plain datagram service. | Answer |
| 599 | Workers get their own network endpoints later; first everything goes through core 0. | Answer |
| 600 | StubOS stays in core 0's memory after boot, which makes resets cleaner. | Answer |
| 601 | `kill --force` uses a reset line from core 0 to each worker; cooperative `kill` is an `MBOX`. | Answer |
| 602 | The trap vectors of section [6.2](ParticleMan/kernel.md#62-traps-and-vectors). | Answer |
| 603 | Core 0's tasks are cooperative first; preemption after the per-core timer. | Answer |
| 604 | Every module is `.mod`; its kind is in its header. | Answer |
| 605 | OS modules in `/boot/os`; user modules and libraries in `/boot/prog/mod`; `PARTICLE.OS` at the root of the boot device. | Answer |
| 606 | StubOS's network variables as in section [4.2](ParticleMan/boot_and_memory.md#42-stubos). | Answer |
| 607 | The driver table changes of section [8.1](ParticleMan/devices_and_files.md#81-the-driver-table). | Answer |
| 608 | The ThinServer additions, in the proposal's order. | Answer |
| 609 | The console is the serial port. A ThinServer console comes later and also belongs to the kernel, so the kernel needs a way to switch its primary console (610). | Answer |
| 610 | Switching the primary console as in section [6.5](ParticleMan/kernel.md#65-the-console). | Answer |
| PM-611 | Two lines of work, speed and ParticleMan, with rules so they don't undo each other's work ([working_rules.md](working_rules.md)). | Answer |
| PM-612 | ThinServer serves datagrams on a network thread of its own, not once per window frame. | Answer |
| PM-613 | Start with phase 1: the contracts, with every number in one source generated for Action and pasm. | Answer |
| PM-614 | Workers take turns on core 0's channel: a worker asks with an `MBOX` and writes only when core 0 grants it the channel ([contracts.md, Talking to core 0](ParticleMan/contracts.md#talking-to-core-0)). | Answer |
| PM-615 | On the Pano G2, about 16 cores on rev C (14 workers, 8 MB of DRAM each), not 32; a synthesis run of one cached worker comes first, to pin the count down ([boot_and_memory.md, 5.4](ParticleMan/boot_and_memory.md#54-memory-on-the-pano-g2)). | Answer |
| PM-616 | The I/O core: 8 KiB of block RAM and no DRAM, passing frames through, only the features its firmware uses, a 100 Mbit/s link ([boot_and_memory.md, 5.3](ParticleMan/boot_and_memory.md#53-the-io-core)). | Answer |
| PM-617 | On the Pano G2, each core but the I/O core has a private DRAM region through I and D caches, with no coherence. Core 0 can't reach other cores' memory: with no MMU that would be a security risk. Programs are loaded over channels, as in Mr4OS: ParticleMan is a system of cores that talk through channels (CSP). | Answer |
| PM-618 | No block RAM in a core's addresses: its private DRAM region starts at `0x00000000`, so the memory map, `PmWorkerProgramBase` and the ABI stay as they are. At reset the hardware copies the boot image (the stub, or StubOS) from a small ROM into the bottom of the region ([boot_and_memory.md, 5.4](ParticleMan/boot_and_memory.md#54-memory-on-the-pano-g2)). | Answer |
| PM-619 | A module or library allocates with its host's allocator, which it imports as the library named `host` (allocate zeroed, free, resize). A program that imports libraries exports its allocator; core 0's kernel will export the same, so one library works in both ([modules.md, 7.5](ParticleMan/modules.md#75-imports-and-loading)). | Answer |
| PM-620 | The loader tells a program where its heap starts, past the libraries it loaded after the program: the stub's `HeapStart` word, which the program's startup code gives the allocator before `main` (0: the end of the image) ([boot_and_memory.md, 5.1](ParticleMan/boot_and_memory.md#51-worker-cores)). | Answer |
| PM-621 | A library's interface is an Action file of declarations only, `<package>.interface.act`, which building the library writes: its imports, its `pub` types, enums and constants, and a prototype for each `pub` function. A dynamic import reads it when it is there, so a library ships as its `.mod`, `.exports` and interface ([modules.md, 7.5](ParticleMan/modules.md#75-imports-and-loading)). | Answer |
| PM-622 | The device types live in a `device` package (`lib/particleman/device`), with a hand-written driver interface that `--type driver` checks a driver against: exactly the 14 calls, in index order, with the same signatures. | Answer |
| PM-623 | The driver calls in Action's terms: a handle is `device.DeviceHandle`, a type alias (`u32` now, so its width can change in one place); a record a call returns is passed in and filled; the second `meta` is `metaOf`; strings in records are 64 bytes; an `abi.DeviceErr` value travels in a `u32`, since an enum is not a type in Action ([devices_and_files.md, 8.1](ParticleMan/devices_and_files.md#81-the-driver-table)). | Answer |
| PM-624 | The worker reset is `NI_RESET` at `0xFFFFFF10`, after `NI_CONFIG`: a store from core 0 resets each core whose bit is set, which starts again from its boot image (its memory loaded again, its registers and channels cleared); a store from any other core does nothing, and core 0's own bit is ignored. In psim, a cluster file asks for it with `"ni_reset": true`. | Answer |
| PM-625 | StubOS's boot from ThinServer is tested by `make test-particleman-boot THINSRV=<path to thinsrv>`: it serves a temporary folder holding the test `PARTICLE.OS` and boots it in psim. Without `THINSRV` the target says it was skipped and passes, so `make test-particleman` runs where ThinServer isn't built. | Answer |
| PM-626 | PARTICLE.OS is made with `--type os`: the usual image, linked at `PmBootPoint` (kind `PmKindOs`), so it starts with `PART` and StubOS jumps to its branch at `+4`. Its startup code sets the stack to the top of memory and calls `main`; a return from `main` is `TRAP 0`, back to StubOS through vector 0. The OS owns the zero page (`fast` globals from `0x0004`). The test OS (`apps/particleman/os/test_os.act`) is over 1,024 bytes, so a load from ThinServer takes several reads, and checks its own image against the packer's checksum. | Answer |
| PM-627 | StubOS has a second boot device, `mem`: the image already in memory at `PmBootPoint`, put there by psim's `--load` or a debugger. It is how StubOS is tested before ThinServer, and a quick way to try a kernel on the board. | Answer |
| PM-628 | StubOS's variables are the OS's environment where they are: `key=value` strings at `PmStubOsEnvBase` (`0x1E00`, 512 bytes up to `PmBootPoint`), each ending in a NUL, then an empty one. They are StubOS's initialized data, so their starting values (`bootdev=thinsrv`, `port=9000`) are in its binary and a `set` lasts across a reset in hardware. The OS reads them there, or copies them before it reuses the space. | Answer |
| PM-629 | StubOS finds ThinServer at `ip` when it is set (it sends `SERVER_HELLO` there first, to check the server and its protocol version), and otherwise by a broadcast `SERVER_HELLO` to `port`, taking the first server that answers and setting `ip` to it, so the OS inherits it. In psim, the UDP device sends a broadcast to `127.0.0.1`: the host is the simulation's whole network. | Answer |
| PM-630 | The boot test writes thinsrv's configuration for each run: thinsrv on `127.0.0.1` at a free port, its one client `127.0.0.1`, reading only a folder holding the test `PARTICLE.OS`. `apps/particleman/thinsrv/thinsrv.toml` is the configuration for running StubOS by hand (port 9000, from the repository root). thinsrv opens its window, as it is meant to. | Answer |
| PM-631 | For now, psim's `point_to_point_fifo` topology (direct wiring, not the NoC model) takes `NI_CONFIG` stores at once, with the ring's entries: 0 a channel's route, 1 the sender of a channel's input (no effect: no credits), 2 the default `MBOX` target. The ParticleMan cluster needs that topology for the UDP device. To fix later, and tracked in [ROADMAP.md](ROADMAP.md): the NoC's topology (a folded mesh, as Mr4 moved to) and the ParticleMan cluster running on the NoC model. | Answer |
| PM-632 | In `--type os`, the startup code installs the `trap(n)` handlers (n from 1 to 15) by copying the slots for vectors 1–15 over StubOS's; a vector without a handler records the trap and halts. Vector 0 stays StubOS's. | Answer |
| PM-633 | The kernel's ThinServer client is a driver package in Action (`lib/particleman/thinsrv`), implementing the 14-call driver interface, compiled into the kernel for now and built with `--type driver` as `thinsrv.mod` in phase 7, unchanged: one of the things the kernel has built in until the device that replaces it is loaded. | Answer |
| PM-634 | Phase 6 in four steps: 1. plumbing (631, 632, the stub's side of the contract, a kernel skeleton running a compiled-in program); 2. the first OS calls and console ownership; 3. the ThinServer driver (633), files, loading programs from ThinServer, the throughput test; 4. `kill`, `kill --force` and fault reports. | Answer |
| PM-635 | Step 2 builds the console calls and ownership against the console role, the serial port filling it; step 3 adds `/device/thinsrv/console` with the ThinServer driver, and the switch (`console = "thinsrv"` at boot, and back to the serial port if the session is lost); the shell's `console <device>` comes with the shell (phase 7). | Answer |
| PM-636 | A call's buffer is in its number: bit 8 (`PmCallOut`) the stub sends bytes, bit 9 (`PmCallIn`) it copies the reply's bytes back, both for in-out. R3 is the buffer, R4 its bytes or room, R2 a plain argument (for in-out, the bytes to send); R1 the bytes moved, R2 the error. Transfers longer than a message are several, with `More`. | Answer |
| PM-637 | Until the per-core timer (410), the I/O core sends core 0 `PmNotifyKindTick` every N ms, N given in its Config (0: none); the kernel's housekeeping runs on it. ThinServer keeps each window (session) alive on its own: the kernel pings its own session, the console's; a program with a window keeps that one alive itself. Built in step 3, with the ThinServer driver. | Answer |
| PM-638 | The kernel calls a blocking driver (ThinServer's) synchronously: core 0 sleeps in `WAIT` until the answers come, or a tick says to send again, and other workers' requests wait until it is done; the driver table stays as agreed (622), with several reads in flight inside one call. kernel.md 6.3: core 0 waits for at most one driver call. *Since phase 12, step 12, the calls that don't need ThinServer are served meanwhile (PM-752).* | Answer |
| PM-639 | Every program's files go through the kernel's ThinServer session (1); the kernel closes a program's files when it ends. A program gets a session of its own, and its window, only when it shows a window (phase 8). | Answer |
| PM-640 | The console keys: in normal mode (the default) Ctrl-C asks the foreground program to stop, and a second while it is stopping resets its core; a program can ask for raw mode (`PmCallConsoleMode`), where Ctrl-C reaches it as a byte. Ctrl-\ does the same as Ctrl-C in both modes, so a raw program can still be stopped. With no program running, Ctrl-C is only shown. A program can take a stop itself (643). `PmCallKill` does the same for a program (the shell's `kill`). psim's `--console-keys` passes the keys to the console from a terminal, Ctrl-] ending psim. | Answer |
| PM-641 | A fault report gives the faulting instruction's PC: the exit report carries it after the status (`PmExitReport`), and the kernel prints `worker 2: fault 14 (misaligned access) at 0x…`. | Answer |
| PM-642 | A cooperative stop that isn't done after 2 s is reported (`still stopping`), nothing more: the caller, or Ctrl-C again, resets the core. | Answer |
| PM-643 | A program takes a stop at its own safe points: it says so once (`stop.checked()`), then a stop only sets `StopRequested` and the program carries on where it was; it looks at `stop.requested()` when it can, and saves and ends, or `stop.clear()`s it and carries on. A console read it waits in ends with `PmErrInterrupted`. A program that hasn't said so is stopped at once. (A handler run by the stub can't resume the program: no instruction reads `EPC`.) | Answer |
| PM-644 | Phase 7 in four steps: 1. the `particleman` package and the process calls (run, wait, the process list, foreground and background); 2. modules in core 0: the loader (relocation, the `host` import) and cooperative tasks; 3. `boot.cfg` and `shell.mod` with this phase's built-in commands (running programs, `&`, `help`, `ps`, `fg`, `bg`, `kill`, `echo`, `set`, `env`, `clear`; the file commands are phase 8's); 4. `boot.do`, and psim booting to the shell. | Answer |
| PM-645 | Core 0's cooperative tasks each have a stack of their own; a module's OS call that must wait gives way to the other tasks until it can go on, so the shell is plain code. | Answer |
| PM-646 | A module calls the OS with `TRAP 1`, as a program does (vector 1 on core 0, 602); the kernel serves it directly. One `particleman` package for both. | Answer |
| PM-647 | `osCall(call, a2, a3, a4)` is an Action built-in: `TRAP 1`, giving R1 and R2. | Answer |
| PM-648 | The environment is StubOS's variables, one for the whole system: the shell's `set` and `boot.cfg`'s `[env]` change them, and they are still there at StubOS's prompt after the kernel ends. | Answer |
| PM-649 | When the shell ends, the kernel starts it again; after a number of quick ends in a row (`shell_restarts` in `boot.cfg`, 3 by default, 0 for never) it gives up and goes back to StubOS. | Answer |
| PM-650 | StubOS's `run` variable stays as a hook for testing and debugging: when it is set, the kernel runs only that program and no shell; when it is empty, the shell from `boot.cfg`. | Answer |
| PM-651 | `fg --fgoutput` comes in phase 7: a process may print without the console, and `ps` shows `[OUT]`. | Answer |
| PM-652 | Every core but the I/O core gets an equal share of the board's memory (8 MB each on the Pano G2 rev C); psim's ParticleMan cluster files give each 8 MB. The OS stays small, but isn't held to an artificial limit. A small-memory test comes when a block-RAM board is targeted. | Answer |
| PM-653 | The shell runs `boot.do` once a boot, an OS-level initialization script: the kernel starts the shell again with `--restart`, and then it doesn't. A per-user script, like `.profile`, may come later. | Answer |
| PM-654 | A line of `boot.do` that fails is reported with its line number, and the next line runs. | Answer |
| PM-655 | Settings for one's own checkout and machine (`THINSRV`, tool paths, ports) go in `local.mk`, which the Makefile reads before its defaults; `local.mk.example` is checked in, `local.mk` is in `.gitignore`. | Answer |
| PM-656 | Phase 8 in four steps: 1. the device tree and the rest of the file calls (delete, rename, making a directory, setMeta, the current directory, the time); 2. the shell's file commands and `console`; 3. driver modules: libraries in core 0, `boot.cfg`'s drivers, a loaded driver replacing a built-in one (633); 4. each process's own window, with its own questions first. | Answer |
| PM-657 | The ThinServer driver is one device, `thinsrv`, whose top-level names are its jobs: `files`, `clock`, `console` (and later `net`); no proxy drivers until a job needs replacing. | Answer |
| PM-658 | Step 3 builds loading driver modules, with a test driver, `ram.mod` (a RAM disk in core 0, at `/device/ram`); ThinServer's driver stays built in until there is a reason to move it (it uses 26 calls, the table has 14, and it calls 12 of the kernel's routines). This changes 633's "replaced by `thinsrv.mod`, unchanged". | Answer |
| PM-659 | A loaded driver can call only the kernel's `host` allocator for now; a kernel library (ticks, sleeping, channels) comes with the first driver that needs it. Errors: a call's error goes back to the program that made it; a driver that can't be loaded is reported on the console with why; and the kernel prints a line (`device ram: write: failed`) whenever a loaded driver answers `DeviceErrFailed`, `HWError`, `IntError`, or a value that isn't a `DeviceErr`, so an internal failure is seen even when the program ignores it. A fault in a driver halts core 0, as one in a task does. | Answer |
| PM-660 | Drivers are loaded only from `boot.cfg`'s `drivers` for now; loading and unloading from the shell come later (built in phase 12, step 10). | Answer |
| PM-661 | The standard programs' sources: `apps/particleman/prog/<name>/` (programs, `/boot/prog/<name>.prg`) and `apps/particleman/prog/mod/<name>/` (mini programs, `/boot/prog/mod/<name>.mod`); one make rule builds every folder ([programs.md](ParticleMan/programs.md)). | Answer |
| PM-662 | The test programs go to `/boot/test/` in the sim's boot tree, so `/boot/prog` holds only the standard programs. | Answer |
| PM-663 | A process's window shows a terminal first (phase 8, step 4): its console writes and reads go there; widgets (ThinServer's display lists) next, with questions of their own. | Answer |
| PM-664 | A program gets a window when it asks (`PmCallWindow`, `particleman.window`) or when it is started with one (`run --window`, `PmRunWindow`). | Answer |
| PM-665 | A window stays open after its program ends, saying so, until the person closes it or the next program with a window on that process id reuses it. | Answer |
| PM-666 | Keys typed in a process's window are its own, Ctrl-C and Ctrl-\ too; a process with a window never takes the console's foreground. | Answer |
| PM-667 | Widgets are built with a `ui` package that follows ThinServer's model: `ui.tab`, an element at a time, `ui.show`, then `ui.setText`, `ui.setValue`, `ui.setFlags` and the like; ids are the program's. | Answer |
| PM-668 | Events come from `ui.next(e)`, which waits (Ctrl-C ends it), and `ui.poll(e)`, which doesn't; callbacks may be built on them in the package later. | Answer |
| PM-669 | Widgets and the terminal share the process's one window; the first `ui` call opens it if it has none. | Answer |
| PM-670 | The `ui` package encodes ThinServer's messages; the kernel passes each to the caller's window (`PmCallUi`), checking its type and size, and returns events as they came (`PmCallUiEvent`). | Answer |
| PM-671 | Phase 9, step 1 is libraries in workers; `spawn` waits for CSP layer 1 (the channel type) in Action, and whether the CSP work comes next is asked after step 1. | Answer |
| PM-672 | Libraries live in `/boot/lib/<name>.mod`, found by the import's name, the program's own folder searched first; the standard ones come from `apps/particleman/lib/<name>/`. | Answer |
| PM-673 | After phase 9, step 1: the CSP work in Action (layers 1 and 4, with psim tests), then `spawn` (layer 5) to finish phase 9; then phase 10, the boards. | Answer |
| PM-674 | Channels are typed, as the CSP proposal has them. (Written `chan<T>` until AT-725.) | Answer |
| PM-675 | Ends are spelled `in chan<T>` and `out chan<T>`. (Now `@T` and `T@`: AT-725, 26 December 2026.) | Answer |
| PM-676 | On Particle, in this order: channels (layer 1), `select` (layer 2), `process` and `network` (layer 4), then `spawn` in ParticleMan (layer 5), with psim tests each time; LLVM and channels in tasks later. | Answer |
| PM-677 | `spawn` starts a `process` of the same program, built as an image of its own beside it (`farm.worker.prg`), its ends checked against the process's parameters. | Answer |
| PM-678 | A `network` builds one image per core, plus a psim cluster file that joins them. | Answer |
| PM-679 | The compiler numbers each core's channel ends itself; the program only names the channels. | Answer |
| PM-680 | The cluster's size (cores, channels a core) is psim's by default, and `action.json` can change it; a network too big for it is a compile error. | Answer |
| PM-681 | `spawn` with no worker free returns false at once, and the ends given are closed. | Answer |
| PM-682 | A spawned process's ends are its worker's channels 2 and 3: two at most, on each side. (Each channel carries a link each way since PM-708.) | Answer |
| PM-683 | A parent's children are stopped when it ends, their cores freed. | Answer |
| PM-684 | A child writes to its parent's console or window. | Answer |
| PM-685 | `chan.create()` (`chan<T>.create()` until AT-727) gives a channel's two ends; an end given to `spawn` moves to the child. | Answer |
| PM-686 | `spawn` passes channel ends only for now; values go over a channel. | Answer |
| PM-687 | Withdrawn: asked by mistake. | - |
| PM-688 | Phase 10 is built in this line, in new places only (`hdl/particleman`, its make targets); what it needs in `hdl/particle` is a request to the speed line. | Answer |
| PM-689 | The Pano G2 first: there is no working ULX3S for now. | Answer |
| PM-690 | On the Pano G2, the smallest working system first, then a step at a time: block RAM, then Ethernet, then DDR2 and caches, then about 16 cores ([boards.md](ParticleMan/boards.md)). | Answer |
| PM-691 | DDR2 through the Spartan-6's hard memory controllers, from ISE's MIG, a black box to ROHD. | Answer |
| PM-692 | `NiStatus.both` (`FIFO.STAT` on a two-way channel) is made in `hdl/particle` by this line, additively: no design that doesn't use it changes. | Answer |
| PM-693 | Builds that hang on the board: ParticleMan gets its own constraints, the clock at 32 ns for 8 ns of margin at 25 MHz; then step 2 (Ethernet), which drives the PHY's reset (R11) and settles the clock question. | Answer (C) |
| PM-694 | Step 2's order: the clock on the board first (the PHY out of reset, a PLL, the kernel test again), then the MAC in Verilator with a loopback, then frames, ARP and IP in psim, then a ping on the board, then StubOS's ThinServer boot. | Answer |
| PM-695 | The MAC is ParticleMan's own small MII MAC in ROHD, with only what the firmware uses (616). | Answer |
| PM-696 | The I/O core's firmware sets the PHY up for 100 Mbit/s, through a small MDIO port. | Answer |
| PM-697 | The board's MAC address: the factory address from the SPI flash where the board has one (on the Pano G2, the factory data block, as pano_ldr reads it), otherwise a fixed locally administered default; StubOS's `mac` variable overrides it. What a board has is chosen at build time, in the HDL and the software, so another board (a Colorlight) is a set of options ([boards.md](ParticleMan/boards.md), 2). | Answer |
| PM-698 | Core 0 reads the SPI flash, through a small read-only SPI port: StubOS reads the factory MAC address there and passes it to the I/O core with its other network settings. | Answer |
| PM-699 | A build names its board once, `PM_BOARD` (`panog2c` first): a board file in `hdl/particleman` (pins, clock, PHY, flash) and the same board's constants for the firmware. | Answer |
| PM-700 | psim carries Ethernet frames by playing the network itself: a frame device that is one host, answering ARP and ping and carrying UDP to real sockets on 127.0.0.1, so `thinsrv` stays on 127.0.0.1 ([network.md, 11.2](ParticleMan/network.md#112-in-psim)). | Answer |
| PM-701 | Phase 11's programs are the list in [programs.md](ParticleMan/programs.md#programs-to-come-phase-11): the text tools, `xi`, `g2048`, `checkers`, `rogue`, `uimand`, `uimon`, `mandel`, `heat` and `reboot`. Not `fetch`, the on-board toolchain, `mul`, the FP4 and FP16 programs, or what `farm` and `counter` already show. | Answer |
| PM-702 | The terminal code the programs share (keys, escape sequences, colour, the cursor) is a package, `lib/particleman/term`, built into each program that imports it, as `ui` is. | Answer |
| PM-703 | `man`'s pages are `roff` sources, `apps/particleman/doc/<topic>.rof`, copied into `/boot/doc` and formatted by `roff`'s engine. | Answer |
| PM-704 | `reboot` is a new OS call: the kernel stops every program, resets the workers and starts StubOS again. If the programs or workers don't stop in time, the call fails with a status and `reboot` says why. | Answer |
| PM-705 | The factory MAC (PM-697, PM-698) first, then phase 11. DDR2 and caches, and about 16 cores, stay on the road, not scheduled. | Answer |
| PM-706 | An optimising pass in the Action compiler (locals in registers, no push and pop round simple operations, a peephole pass) is a road of its own, after phase 11: the working rules keep `--type bare`'s output byte for byte. ([Road to fast Action](Archived/road_to_fast_action.md); done, OPT-2: `sieve` 3.81 times as fast, `checkers`' search 1.52.) | Answer |
| PM-707 | A program may close its own window (`ui.close()`, `PmCallWindowClose`); `uimand`, `uimon` and `counter` do at their Quit. A program that ends without it keeps its window, as PM-665 says. | Answer |
| PM-708 | Each of a worker's channels for spawned processes carries one link each way: its output half and its input half are routed apart (the hardware's tables set them apart), so a worker has two outputs and two inputs to give. `chan<T>.create()` says which end the caller keeps (`PmCallChannel`'s R2, worked out by the compiler from the spawn the other end goes to), and ParticleMan gives that half. A parent can talk both ways with two children, and a child can spawn children of its own. | Answer |
| PM-709 | A core waits for its caches through an additive option in `hdl/particle`'s core, made by agreement (as PM-692 B): a `CpuConfig` setting, off by default, gives the core a `memWait` input that holds every register of the core while it is high, and holds off what its outputs do (loads and stores, FIFO pushes and pops, MBOX sends); an MBOX that arrives meanwhile is still remembered. With the setting off the core is unchanged: Parcore's generated SystemVerilog stays the same byte for byte ([boards.md, 3.6](ParticleMan/boards.md#36-ddr2-and-the-caches-step-3)). | A |
| PM-710 | On the Pano G2 rev C, 10 cores, not about 16 (replaces PM-615's count): core 0, the I/O core and 8 workers, each worker with the whole ISA. The full system is built with 8 workers, and with 7 if ISE can't place and route it or meet 25 MHz. Measured (18 December 2026, `make particleman-cache-synth`): a worker's core is 3,543 LUTs, 4,439 with its caches; a cached worker with its ring stop about 5,200, so 8 workers come to about 85% of the chip's LUTs. Using fewer LUTs, for more cores, can come later ([boards.md, 3.6](ParticleMan/boards.md#36-ddr2-and-the-caches-step-3)). | A |
| PM-711 | The agent workflow (as MicroRISC4's): `Documentation/ACTIVE.md` and `ROADMAP.md` come from this document (the current step: phase 10, step 3, the full system); `road_to_ghz.md` stays the speed line's. | A |
| PM-712 | The archive is named as `AGENTS.md` names it (`Archived/Road_to_ParticleMan_Log.md`), its stray chat line removed, and `SPEC.md` section 6 says the timing met (40 ns), the margin open. | A |
| PM-713 | **Open.** Whether to add a "no magic numbers" rule (named constants in place of bare numbers in code). The user leans toward not adopting it now. | Open |
| PM-714 | `SPEC.md` has an Action grammar (EBNF, section 3.1), written from the parser: an agent reads about 2,500 tokens instead of the 38,000 of the language guide. | A |
| PM-715 | `reboot` works on the boards without `NI_RESET`: the kernel stops its caller first. `NI_RESET` on the boards comes later, with the hardware tasks. | C |
| PM-716 | The shell is tested on the simulated hardware, with network answers lost: `make test-particleman-hdl-shell`. | A |
| PM-717 | ThinServer's source may be read (not changed) to see how it answers a repeated request. | A |
| PM-718 | StubOS ignores the messages thinsrv sends by itself; done with the next board build that was needed anyway. | A |
| PM-719 | `ROADMAP.md` points to `road_to_ghz.md` and doesn't copy its tasks. The software and OS tasks are finished before the hardware ones. | A |
| PM-720 | "Software before hardware" is for the whole project, the speed line included. | A |
| PM-721 | The first monitor is a log writer: it saves the kernel's reports to a file on ThinServer. | A |
| PM-722 | Monitors start from a list in `boot.cfg`, before the shell, so they run even if the shell fails. | A |
| PM-723 | The kernel reports a monitor that ends and starts it again, but gives up after 3 quick ends in a row. One the user kills stays ended. | A |
| PM-724 | An OS call to sleep for a number of milliseconds, for monitors and for programs on workers: without it core 0 never rests. | A |
| PM-725 | A pipeline's programs run all at once, each on its own worker; the kernel passes the data through a small buffer. Not worker to worker: that takes the channels `spawn` needs, and programs would have to change. | A |
| PM-726 | `>`, `>>` and `<` came in the same step as `\|`: they need the same kernel change. | A |
| PM-727 | The shell's own commands can be in a pipeline, as its first command only. | A |
| PM-728 | `if` and `while` test a command (true when it ends with 0), two values compared, or `exists`; `not` turns it around. | A |
| PM-729 | `$name`, `$1` to `$9`, `$status`, `"..."`, `'...'` and `set n = $n + 1`, at the prompt too. | A |
| PM-730 | A script runs in the shell itself, by its name, so its `cd` and `set` last. Not in a pipeline or in the background yet. | A |
| PM-731 | A command that fails in a script is reported with its line, and the script goes on; `exit` ends it. | A |
| PM-732 | When thinsrv stops answering, the kernel looks for it every 5 s and opens its session again. | A |
| PM-733 | StubOS's `list` shows every thinsrv that answers. Booting takes the first; `set ip=...` chooses another. | A |
| PM-734 | The I/O core does DHCP: it has the room, always runs, and can renew the address. | A |
| PM-735 | With no DHCP answer, StubOS says so after about 10 s and shows its prompt. If `myip` is set, DHCP isn't used. | A |
| PM-736 | A program opens a network connection as a file: `/device/thinsrv/net/tcp/HOST/PORT`, or `udp`. | A |
| PM-737 | A read from a connection waits until something comes or the other side closes; Ctrl-C ends the wait. | A |
| PM-738 | `fetch URL [FILE]` is the one network program for now. Only `http`: thinsrv's proxy has no encryption. | A |
| PM-739 | `CPUINFO COUNTS` bits 23:16 give the system's cores; 0 is "not said". | A |
| PM-740 | `hdl/particle` may change for PM-739. | A |
| PM-741 | When the hardware doesn't say how many cores it has, the kernel says so and uses 3 workers. | A |
| PM-742 | A setting picks another placement when the router gets stuck: `PM_PANO_PLACEMENT`. The full system uses 2. | A |
| PM-743 | The image format stays `PART` and gains a table of sections; a reader skips a kind it doesn't know. | A |
| PM-744 | The functions' names are a section of the program's file, not sent to the worker. | A |
| PM-745 | Programs still load at `0x1000`. | A |
| PM-746 | Modules in core 0 can import libraries, and a fault inside a library names the function. Programs that load at any address: not needed, as a worker runs one program. | A |
| PM-747 | A shared library stays in core 0 until the last module that uses it ends. | A |
| PM-748 | The standard packages stay inside each program: as libraries they would save no worker memory and be slower. | A |
| PM-749 | The order: `driver load` and `driver unload`, then asynchronous calls, then Action `MBOX` handlers. | A |
| PM-750 | `driver unload` refuses while the device is in use, and says why. | A |
| PM-751 | The driver interface gains a call, `unload`, in which a driver gives back what it took. | A |
| PM-752 | While a call waits for ThinServer, everything that doesn't need ThinServer goes on; ThinServer's own calls take turns. | A |
| PM-753 | A time limit for every read that can wait: keys, pipes and connections, not only keys. | B |
| PM-754 | The slow tick (75 ms on the board, not 50) is fixed now, with a board build of its own, so 12.12 can be timed on the board. | A |
| PM-755 | The [Road to Action Tools](road_to_action_tools.md) comes after the software tasks in `ROADMAP.md`, before the hardware ones. | A |
| PM-756 | An `MBOX` handler in Action is written `mbox(N) name(u32 value, u32 source) { ... }`; `trap(N)` stays as it is. | A |
| PM-757 | The kernel's own `MBOX` handler stays in assembly. | A |
| PM-758 | Programs on workers get `mbox` handlers now, with a change in the workers' stub and a new bitstream. | B |
| PM-759 | On psim's ring, a target of its own, `test-particleman-ring`, runs the boot, the shell, pipes, `kill` and the `mbox` program; the other tests keep the direct wires. | A |
| PM-760 | Credits that come after a route has changed are ignored by the network interface: an additive change in `hdl/particle`, made with the next bitstream that changes the interface, such as the one for `NI_RESET` ([boards.md](ParticleMan/boards.md), 4.5). | A |
| PM-761 | `README.md` is updated, and the other documents are checked, once before AT 1.2, and again in a small check at the end of each phase of the Road to Action Tools. | A |
| PM-762 | `road_to_ui.md` (windows over a serial link) moves to `Documentation/Archived`: ThinServer's windows do that job. Writing UI programs gets a guide of its own ([ui_programs.md](ParticleMan/ui_programs.md)). | B |
| PM-763 | Ctrl-C at the console stops a program that has a window while the shell waits for it; one started with `&` or `run --window` isn't stopped (this changes PM-666). | A |
| PM-764 | A proposal to the ThinServer team about a window's layout ([ThinServerWindowLayout.md](Proposals/Completed/ThinServerWindowLayout.md)); the user sends it. Done in ThinServer 0.2.0. | A |
| PM-765 | A window with widgets closes when its program is stopped by Ctrl-C or `kill`; a window with only text stays. A program that ends by itself still follows PM-665 and PM-707. | A |
| PM-766 | A finished road is archived: its live parts move out first, and every link to it is updated. ParticleMan's decisions, old and new, are in this document. `road_to_particleman.md` and `road_to_csp.md` are the first two. | A |
| PM-767 | Native UI (`fbui`) work lives in a new worktree `../Particle-NativeUI` on branch `native-ui`, branched from `particleman` (`225df11`). | B |
| PM-768 | A process's framebuffer shares its existing ThinServer session (`p + 1`, the same session as `PmCallWindow` and `PmCallUi`), reusing window close, exit, and kill cleanup. The new `PmCallFb*` OS calls stay separate from `PmCallUi`. | A |
| PM-769 | Native UI uses `320x240` RGB565 with one built-in bitmap font as the first acceptance profile, while supporting framebuffers larger than `640x480` (up to ThinServer's `1280x1024` limit, for spreadsheets, word processors, and similar apps). The API takes explicit `(width, height)`. | A |
| PM-770 | Native UI starts with Phase 1 design documents (the ParticleMan `PmCallFb*` ABI/transport spec and the ThinServer accessibility/text-input proposal) before Phase 2 code. | A |
| PM-771 | Native UI rendering defaults to a bounded local RGB565 strip/tile buffer (rasterizing text runs and widgets locally before streaming `FB_RECT` chunks, fitting `1280x1024` in bounded RAM), with an opt-in caller-owned shadow-buffer dirty-rect flush helper for smaller surfaces. | C |
| FPU-1 | Floating-point and future extensions use a 2-word (32-bit) `XTRA` escape prefix at primary opcode `0xF0`, leaving 89 primary opcodes free for future 64-bit integer instructions (`LD64`/`ST64`, 64-bit ALU) ([road_to_fpu.md](Archived/road_to_fpu.md)). | A |
| FPU-2 | FPU32 uses a dedicated FP register bank (`F*`), not unified GPRs (`R0`-`R15`), with `FLW`/`FSW`, `FMV.W.X`/`FMV.X.W`, and lazy context save/restore. | A |
| FPU-3 | FPU32 implements full IEEE 754 binary32 including subnormals everywhere (no `FTZ` shortcut; `CPUINFO_HAS_FPU32_FTZ` stays reserved/0). | A |
| FPU-4 | `FMADD.S` and `FMSUB.S` opcodes and `psim` support are defined now; hardware FMA is deferred until Pano G2 area/timing is measured (`CPUINFO_HAS_FPU32_FMA`). | A |
| FPU-5 | The dedicated FP register bank has 16 writable registers (`F0`-`F15`, matching the 4-bit register fields in 32-bit `XTRA`). | A |

Superseded from the proposal: the `list` command is now `ps`; `run` is replaced by naming the program (and `&` for the background); the SD card is no longer the only storage (ThinServer comes first on the Pano G2).
