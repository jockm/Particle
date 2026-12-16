# Road to ParticleMan

ParticleMan is two things: a build of many Particle cores (a "molecule", like MicroRISC4's node, cluster and mega cluster), and the operating system that runs on Particle cores that are not part of a Parcore. These documents are about the OS, the changes to Action it needs, and the order to build it in.

It merges three sources:

* `Documentation/Notes/ParticleManOSThoughts.md`: the current thinking (boot, StubOS, modules, drivers, the device tree, the shell). Where the sources disagree, the notes win, unless these documents say otherwise and why.
* `Documentation/Proposals/Completed/ParticleMan.md`: the earlier proposal (core 0 as the OS core, process states, `trap 0` and `trap 1`, `kill`, the HDL and build layout). Its agreed decisions are kept (section [2](#2-decisions-so-far)).
* [ThinServer](https://github.com/jockm/ThinServer) (`docs/ARCHITECTURE_AND_PROTOCOL.md`): file and UI serving over UDP, to be extended with time and a network proxy. ThinServer is another team's work. What ParticleMan needed from it was written as a proposal for that team, [ThinServer Additions for ParticleMan](Proposals/Other/ThinServerForParticleMan.md); at their request, the Particle side has since made some ThinServer changes too (section [10.4](ParticleMan/network.md#104-what-particleman-asked-thinserver-for)).

MicroRISC4's Mr4OS (`Documentation/mr4os_guide.md` in that repository) is the precedent for the worker stub, the streaming loader, console ownership and the shell commands.

**Priority.** This is the ParticleMan line of work ([working_rules.md](working_rules.md), "Two lines of work"): its priority is the software, not the hardware or its speed goal, and it goes ahead alongside the speed line under the rules there. 
Questions 595–610 were numbered before the two lines split, and are all answered (section [2](#2-decisions-so-far)). From PM-611 on, this line's questions are numbered `PM-` and a number; PM-611 and PM-612 are answered too.

## The documents

This is the overview: what ParticleMan is, what has been decided, what it needs, and the plan. The design is in these documents; sections are numbered across all of them, so a number such as 6.5 names one place.

| Document | Sections | Covers |
|---|---|---|
| [Hardware, Boot and Memory](ParticleMan/boot_and_memory.md) | 3, 4, 5 | What ParticleMan assumes of the hardware, how a board boots, and where everything sits in each core's memory. |
| [The Kernel](ParticleMan/kernel.md) | 6 | Processes, traps and vectors, OS calls, loading programs, the console, and moving data quickly. |
| [Modules and Dynamic Libraries](ParticleMan/modules.md) | 7 | The kinds of module, the image format, position independence, and how library calls are dispatched and linked. |
| [Drivers, Devices and Files](ParticleMan/devices_and_files.md) | 8, 9 | The driver table, its data structures, the device tree, the file namespace, and the boot configuration. |
| [ThinServer and the I/O Core](ParticleMan/network.md) | 10, 11 | What ThinServer provides, how ParticleMan uses it, and the I/O core that carries its datagrams. |
| [The Shell](ParticleMan/shell.md) | 12 | The shell module and its built-in commands. |
| [Standard Programs](ParticleMan/programs.md) | — | The programs that come with ParticleMan, where their sources go, how to add one, and how to add files to the boot tree. |
| [Changes to Action and the Tools](ParticleMan/toolchain.md) | 13 | Naming, the new compiler outputs and modes, the image packer, and how the changes are checked. |
| [Contracts](ParticleMan/contracts.md) | — | The binary contracts (phase 1): memory, vectors, how a worker talks to core 0, loading, the image format, the I/O core's messages, throughput targets. |
| [ABI Constants](ParticleMan/abi_constants.md) | — | Every number of the contracts, generated from `firmware/particleman/abi/particleman_abi.json`. |

---

## 1. Summary

* **Core 0** runs the OS. At reset it runs **StubOS**, a small boot loader with a prompt, which loads `PARTICLE.OS` from a boot device and jumps to it.
* **The I/O core** owns the Ethernet MAC and runs ARP, IPv4 and UDP. Core 0 talks to ThinServer through it over channels. (Agreed: a dedicated I/O core, not a driver in core 0 and not a hardware offload.)
* **Worker cores** each run one program at a time. Each holds a small resident **worker stub** that loads programs and libraries into its own memory and forwards OS calls to core 0.
* **Modules** are self-relocating code blocks that core 0 loads without rebuilding the OS: mini programs (the shell is one), monitors (daemons), drivers, and dynamic libraries. Dynamic libraries can also be loaded into a worker's memory for its program; the OS has them first.
* **Drivers** answer a fixed table of entry points and appear in a device tree (`/device/...`). ThinServer's driver gives files, UI, time and (later) a network proxy.
* **Action** gains a position-independent module mode, exported and imported library functions called through a dispatch stub, an image format, and an OS API package.
* **psim first** (agreed): the whole system runs in a psim cluster talking to a real `thinsrv` on the host. Then both boards: the Pano G2 (ThinServer over Ethernet) and the ULX3S (SD card).

```text
              host: thinsrv (files, UI, time, net proxy)  +  serial terminal
                        ^ UDP                                   ^ UART
                        |                                       |
  +---------------------+--+          channels         +--------+-----------------+
  | I/O core                | <======================> | Core 0                   |
  | Ethernet MAC, ARP,      |                          | StubOS, then ParticleMan |
  | IPv4, UDP               |                          | kernel, shell.mod,       |
  +-------------------------+                          | drivers, monitors        |
                                                       +----+------------+--------+
                                                            | channels + MBOX     |
                                                     +------v------+      +-----v-------+
                                                     | Worker 1    | ...  | Worker N    |
                                                     | worker stub |      | worker stub |
                                                     | program,    |      | program,    |
                                                     | libraries   |      | libraries   |
                                                     +-------------+      +-------------+
```

---

## 2. Decisions so far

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
| PM-631 | For now, psim's `point_to_point_fifo` topology (direct wiring, not the NoC model) takes `NI_CONFIG` stores at once, with the ring's entries: 0 a channel's route, 1 the sender of a channel's input (no effect: no credits), 2 the default `MBOX` target. The ParticleMan cluster needs that topology for the UDP device. To fix later, and tracked in section 14: the NoC's topology (a folded mesh, as Mr4 moved to) and the ParticleMan cluster running on the NoC model. | Answer |
| PM-632 | In `--type os`, the startup code installs the `trap(n)` handlers (n from 1 to 15) by copying the slots for vectors 1–15 over StubOS's; a vector without a handler records the trap and halts. Vector 0 stays StubOS's. | Answer |
| PM-633 | The kernel's ThinServer client is a driver package in Action (`lib/particleman/thinsrv`), implementing the 14-call driver interface, compiled into the kernel for now and built with `--type driver` as `thinsrv.mod` in phase 7, unchanged: one of the things the kernel has built in until the device that replaces it is loaded. | Answer |
| PM-634 | Phase 6 in four steps: 1. plumbing (631, 632, the stub's side of the contract, a kernel skeleton running a compiled-in program); 2. the first OS calls and console ownership; 3. the ThinServer driver (633), files, loading programs from ThinServer, the throughput test; 4. `kill`, `kill --force` and fault reports. | Answer |
| PM-635 | Step 2 builds the console calls and ownership against the console role, the serial port filling it; step 3 adds `/device/thinsrv/console` with the ThinServer driver, and the switch (`console = "thinsrv"` at boot, and back to the serial port if the session is lost); the shell's `console <device>` comes with the shell (phase 7). | Answer |
| PM-636 | A call's buffer is in its number: bit 8 (`PmCallOut`) the stub sends bytes, bit 9 (`PmCallIn`) it copies the reply's bytes back, both for in-out. R3 is the buffer, R4 its bytes or room, R2 a plain argument (for in-out, the bytes to send); R1 the bytes moved, R2 the error. Transfers longer than a message are several, with `More`. | Answer |
| PM-637 | Until the per-core timer (410), the I/O core sends core 0 `PmNotifyKindTick` every N ms, N given in its Config (0: none); the kernel's housekeeping runs on it. ThinServer keeps each window (session) alive on its own: the kernel pings its own session, the console's; a program with a window keeps that one alive itself. Built in step 3, with the ThinServer driver. | Answer |
| PM-638 | The kernel calls a blocking driver (ThinServer's) synchronously: core 0 sleeps in `WAIT` until the answers come, or a tick says to send again, and other workers' requests wait until it is done; the driver table stays as agreed (622), with several reads in flight inside one call. kernel.md 6.3: core 0 waits for at most one driver call. Asynchronous calls for blocking drivers come before too long (tracked in section 14). | Answer |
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
| PM-660 | Drivers are loaded only from `boot.cfg`'s `drivers` for now; loading and unloading from the shell come later (wanted: section 14). | Answer |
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
| PM-674 | Channels are typed: `chan<T>`, as the CSP proposal has them. | Answer |
| PM-675 | Ends are spelled `in chan<T>` and `out chan<T>`. | Answer |
| PM-676 | On Particle, in this order: channels (layer 1), `select` (layer 2), `process` and `network` (layer 4), then `spawn` in ParticleMan (layer 5), with psim tests each time; LLVM and channels in tasks later. | Answer |
| PM-677 | `spawn` starts a `process` of the same program, built as an image of its own beside it (`farm.worker.prg`), its ends checked against the process's parameters. | Answer |
| PM-678 | A `network` builds one image per core, plus a psim cluster file that joins them. | Answer |
| PM-679 | The compiler numbers each core's channel ends itself; the program only names the channels. | Answer |
| PM-680 | The cluster's size (cores, channels a core) is psim's by default, and `action.json` can change it; a network too big for it is a compile error. | Answer |
| PM-681 | `spawn` with no worker free returns false at once, and the ends given are closed. | Answer |
| PM-682 | A spawned process's ends are its worker's channels 2 and 3: two at most, on each side. | Answer |
| PM-683 | A parent's children are stopped when it ends, their cores freed. | Answer |
| PM-684 | A child writes to its parent's console or window. | Answer |
| PM-685 | `chan<T>.create()` gives a channel's two ends; an end given to `spawn` moves to the child. | Answer |
| PM-686 | `spawn` passes channel ends only for now; values go over a channel. | Answer |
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

Superseded from the proposal: the `list` command is now `ps`; `run` is replaced by naming the program (and `&` for the background); the SD card is no longer the only storage (ThinServer comes first on the Pano G2).

---

## 14. Hardware and psim work this needs

| Need | Where | Status |
|---|---|---|
| Core 0 as `CONFIG` sender (`configSender`) | HDL, psim | The option exists (mbox_design.md, 411) |
| A sequence bit against duplicate `MBOX` | HDL, psim | Planned "when ParticleMan needs it" (412) |
| A per-core timer | HDL, psim | Proposed (410). Needed for preemption and for ThinServer retries; until then a readable cycle counter is enough for retries |
| Reset of a worker by core 0 | HDL, psim | `NI_RESET` (601, 624). psim: phase 4, step 3 (`"ni_reset": true` in a cluster file). HDL: to plan with the speed line |
| Console input in psim (the terminal's keys into channel 0) | psim | Phase 4, step 2: `--console-input`, or `console_input` in a cluster file. (Before it, `FIFO.R` on an empty channel 0 had only a comment where it would read stdin.) |
| `TRAP 0` reaching vector 0 (the stub's exit) | psim | Exists: `--no-exit-on-reset` |
| More than one binary on a core (the stub and a program) | psim | Phase 2: `--load FILE@ADDR` on a single core; a cluster entry's list of binaries comes when a cluster needs it (phase 4) |
| A UDP datagram device in psim, then raw frames | psim | Section [11.2](ParticleMan/network.md#112-in-psim). Phase 4, step 1: the UDP device (`udp_device` in a cluster file); raw frames later |
| An Ethernet MAC for the Pano G2's PHY, at 100 Mbit/s (616) | HDL | Not started (phase 10, step 2). The PHY's reset is pin R11, its interface GMII ([boards.md](ParticleMan/boards.md), 2) |
| I and D caches, and a private DRAM region for each core on the Pano G2's two memory controllers, from `0x00000000`, with the boot image copied in from a small ROM at reset (617, 618) | HDL | Not started; to plan with the speed line (working rules, rule 6). First: a synthesis run of one cached worker, to pin down the core count (615). The memory is DDR2, two 16-bit controllers ([boards.md](ParticleMan/boards.md), 2); through the hard controllers (691) |
| An SD-card controller for the ULX3S | HDL | Not started (the old proposal's [section 9](Proposals/Completed/ParticleMan.md#9-source-layout-configuration-and-build-plan)) |
| The NoC's topology: a folded mesh, as Mr4 moved to (the one-way ring first, noc_design.md 374) | HDL, psim | To plan with the speed line (631) |
| The ParticleMan cluster on psim's NoC model (the UDP device on the ring, then the mesh), instead of the direct `point_to_point_fifo` wiring | psim | Later (631). Until then `NI_CONFIG` works on `point_to_point_fifo` too: phase 6, step 1 |
| Loading and unloading drivers from the shell (`driver load <path>`, `driver unload <name>`), with what happens to open files and current directories on a device that goes | Kernel, shell | Later (660): wanted |
| Asynchronous calls for blocking drivers (ThinServer's first), so core 0 serves other workers during a round trip | Kernel, driver table | Soon after phase 6 (638) |
| Handlers for `MBOX` traps in Action (they return with `RETI`, keeping every register) | Compiler | Later. Phase 6, step 1: the kernel's vector 2 is assembly (`kernel_hw.asm`) |
| A ParticleMan top: core 0, the I/O core, workers, lean cores | HDL | `hdl/particleman` (phase 10, step 1): core 0 and the workers on the ring, on block RAM; the I/O core with step 2 ([boards.md](ParticleMan/boards.md), 3) |
| `FIFO.STAT` on a two-way channel: the receive buffer's empty bit and count, the output's full bit (`NiStatus.both`) | HDL | Done (PM-692): made here, additively ([boards.md](ParticleMan/boards.md), 4.1); Parcore's SystemVerilog unchanged |

---

## 15. Open questions

None: everything to PM-705 is answered (section [2](#2-decisions-so-far)).

Still to find out, not to decide: which of `0x6b0000` and `0x6c0000` holds a rev C Pano G2's factory data block (StubOS's message on the board will say: [boards.md, 3.5](ParticleMan/boards.md#35-the-factory-mac-address-step-2-fifth-part-pm-697-pm-698)), and whether StubOS keeps its variables in SPI flash (phase 10). New questions start at **PM-706**.

---

## 16. Plan of action

Each phase ends with something that runs and is tested. Phases 1–8 are in psim; 9 and 10 are the boards; 11, the last on this road, is the standard programs.

| Phase | Work | Done when |
|---|---|---|
| 0 | **Agree.** Done: 595–610 answered (December 2026) | No open question blocks phase 1 |
| 1 | **Contracts on paper.** The image format, the OS-call wire format and call numbers, the memory maps, the vectors, the driver table and its structures, the console role, the I/O core's channel messages; constants generated for Action and assembly from one source ([contracts.md](ParticleMan/contracts.md)) | **Done** (December 2026): `make test-particleman-abi` passes, and PM-614 is settled |
| 2 | **Toolchain, programs.** `--type program`, the packer (`pm_image.py`), psim's `--load`, and the worker stub, standalone for now. A program runs at `0x1000` on one psim core under the stub | **Done** (December 2026): `make test-particleman-stub` passes: programs that return a status, end with an unhandled trap, and use `fast` globals each exit with the right status |
| 3 | **Toolchain, modules and libraries.** Position-independent mode, relocations, exports, imports, the dispatcher, interfaces, driver conformance ([13.2](ParticleMan/toolchain.md#132-what-to-build), 3–9). *Step 1, done: `--type module` (mini programs, position-independent) and relocations; `make test-particleman-modules` runs a module at two addresses. Step 2, done: `--type library`, the dispatcher, the export table and `.exports`; `make test-particleman-libraries` calls a library's exports at two addresses. Step 3, done: `import "path" dynamic;`, import tables, libraries made of packages; `make test-particleman-imports` runs a program that calls a library. Step 4, done: the `host` allocator import (619) and the heap start (620): the test's library allocates on the program's heap. Step 5, done: interfaces (621); the import test builds against `calc.interface.act`. Step 6, done: the `device` package, the driver interface and `--type driver` (622, 623); `make test-particleman-drivers` builds and checks a driver.* | **Done** (December 2026): the checks of [13.3](ParticleMan/toolchain.md#133-how-its-checked) pass in psim |
| 4 | **psim platform.** The ParticleMan cluster file (core 0, the I/O core, three workers), console input, the UDP device, worker reset. *Step 1: the UDP device. Step 2: console input (`--console-input`, `console_input`). Step 3: `NI_RESET` (624) and the ParticleMan layout in `reset.json`.* | **Done** (December 2026): `make test-particleman-psim` passes: a datagram from the host comes back through the I/O core and core 0, a line piped in is echoed, and core 0 resets a worker, which boots again |
| 5 | **The I/O core and StubOS.** The datagram service; StubOS's prompt, variables, `list` and `boot`; reading `PARTICLE.OS` from `thinsrv`, with several reads in flight ([6.6](ParticleMan/kernel.md#66-throughput-not-repeating-mr4oss-slow-loads)). *Step 1: the datagram service (`firmware/particleman/io/io_core.asm`). Step 2: `--type os` (626) and the test `PARTICLE.OS`. Step 3: StubOS's prompt, variables, `list` and `boot`, with `mem` (627) and its variables at `PmStubOsEnvBase` (628). Step 4: `boot thinsrv` (629, 630): the ThinServer client, through the I/O core, with 4 reads in flight.* | **Done** (December 2026): `make test-particleman-boot THINSRV=<path to thinsrv>` passes: psim boots the test OS from a real `thinsrv` on the host, with `ip` set and with `ip` found by a broadcast |
| 6 | **The kernel's core.** Process table, the worker stub, loading and running a program, `TRAP 0` and `TRAP 1`, the first OS calls, console ownership, `kill` and `kill --force`, fault reports; the throughput test ([6.6](ParticleMan/kernel.md#66-throughput-not-repeating-mr4oss-slow-loads)). *Step 1, done: `NI_CONFIG` on psim's point-to-point topology (631), an OS's trap handlers (632), the worker stub's side of the contract (load, exit report, the OS-call cycle), and the kernel's skeleton (`firmware/particleman/kernel`): it loads a compiled-in program onto worker 2, answers its OS call and reports its exit; `make test-particleman-kernel`. Step 2, done: console write and read with console ownership, get arguments and get environment (635, 636); the same target runs a foreground and a muted background program, and types a line for the first. Step 3, under way: the zeroed globals of a program or an OS are its BSS, after the image (the kernel's image goes from 22,288 to 14,352 bytes); the I/O core's tick (637), tested in `make test-particleman-psim`; the ThinServer driver built into the kernel (633, 638, 639) and the file calls: `make test-particleman-files THINSRV=<path to thinsrv>` boots the kernel from thinsrv and runs a program that reads, writes and lists files there, and `make particleman-sim THINSRV=...` runs it by hand. Step 3b, done: ThinServer's console (635): `console=thinsrv` moves the console to thinsrv's window, and back to the serial port if the session is lost; `make test-particleman-console THINSRV=...`; psim passes keys straight through from a terminal. Step 3c, done: StubOS's `run` variable loads `/boot/prog/<name>.prg` from ThinServer, streamed to the worker by an assembly loop with 4 reads in flight; the throughput test, `make test-particleman-load THINSRV=...`, measures it with psim's new `--core-stats`: 49,349 cycles to load 32 KiB (the target is 50,000), and every hop within its target. Step 3d, done: the OS `read` call streams the whole buffer in one reply, and the same target reads a 256 KiB file through it: core 0 is busy 19% of the time, the I/O core 16%, the worker 9% (the target is at most half). Step 4, done: `kill` and `kill --force` (`PmCallKill`), the console keys (Ctrl-C, Ctrl-\\, raw mode; 640), stops a program takes itself (`lib/particleman/stop`, 643), "still stopping" after 2 s (642), fault reports with the PC (641); `make test-particleman-kill THINSRV=...` runs seven cases. The stub's zero page grew by two words, so `PmAbiVersion` is 2.* | A program prints, reads a file through ThinServer, and exits; a faulting one is reported and its core freed; loading and reading meet the targets of [6.6](ParticleMan/kernel.md#66-throughput-not-repeating-mr4oss-slow-loads) |
| 7 | **Modules in core 0.** The module loader, `boot.cfg`, cooperative tasks, `shell.mod` with the built-in commands, `boot.do`, the `particleman` package. *Four steps (644). Step 1, done: the `particleman` package (`lib/particleman/particleman`) through the built-in `osCall` (646, 647), and the process calls: run, wait, the process list, foreground and background; `make test-particleman-run THINSRV=...`. Step 2, done: mini programs (`.mod`) loaded from ThinServer into core 0 and run as stackful tasks (645): checked, relocated, their `host` import linked to the kernel's heap; their OS calls are `TRAP 1` on core 0, served directly by the kernel (646); `PmCallYield`; `make test-particleman-tasks THINSRV=...`. Step 3, done: the kernel reads `boot.cfg` and starts the shell from it, starting it again when it ends (649); `shell.mod` with the built-in commands, editing its own line in raw mode; the environment's set and list calls (648); `fg --fgoutput` (651); StubOS's `run` kept as a test hook (650); an equal share of memory for every core (652); far calls in pasm, as the kernel is now over 64 KiB; `make test-particleman-shell THINSRV=...`. Step 4, done: the shell runs `/boot/os/boot.do` once a boot (653), a failing line reported and skipped (654); the boot tree (`make particleman-boot-tree`: `PARTICLE.OS`, `os/boot.cfg`, `os/boot.do`, `os/shell.mod`, programs in `prog/`); `make particleman-sim THINSRV=...` boots psim to the shell, your terminal as its console.* | **Done** (December 2026): psim boots to the shell from `boot.cfg` (`make particleman-sim`), and `make test-particleman-shell` checks it; the shell is `os/shell.mod`, named in `boot.cfg`, so it can be swapped without rebuilding the OS |
| 8 | **Drivers and ThinServer.** The driver framework and `/device`; `/device/serial` as the console; `thinsrv.mod` (files, then UI, then clock), using ThinServer's additions ([10.4](ParticleMan/network.md#104-what-particleman-asked-thinserver-for), steps 1–8 done). *Four steps (656). Step 1, done: the device tree (`/`, `/boot`, `/device`, `/device/serial`, `/device/thinsrv` with `files`, `clock`, `console`; 657), the current directory, and delete, rename, making a directory, setMeta and the time through ThinServer; `make test-particleman-tree THINSRV=...`. Step 2, done: the shell's file commands, `pwd`, `cd`, `ls`, `stat`, `mkdir`, `rmdir`, `rm`, `cat`, `write`, `append`, `cp` and `mv`, and `console` (`PmCallConsole`); `make test-particleman-shell` types them. Step 3, done: driver modules (658, 659, 660): `boot.cfg`'s drivers are loaded into core 0 and appear as `/device/<name>`, called through their dispatchers; the first is `ram.mod`, a RAM disk; the kernel reports a driver's internal failures; `DeviceErrFull`; asm routines may return tuples (Action); `make test-particleman-shell` uses the RAM disk from the shell and from a worker. Also: the standard programs (661, 662): `apps/particleman/prog`, `make test-particleman-programs`, `hello` and `greet`; files in the boot tree from `firmware/particleman/boot/files` and a folder of one's own (`PM_BOOT_FILES` in `local.mk`). Step 4, done (663 to 666): each process's window, a terminal on ThinServer: `run --window` and `PmCallWindow`, its own keys and Ctrl-C, kept after it ends, closed by the person; `make test-particleman-window THINSRV=...`. Step 5, done (667 to 670): widgets in a window, the `ui` package (`PmCallUi`, `PmCallUiEvent`), and `counter`; the window test plays the person at its widgets. Phase 8 is done.* | **Done** (December 2026): `ls`, `cat`, `cp`, `rm`, `mv` and `mkdir` work on ThinServer and on the RAM disk; each process can have its own window, a terminal and widgets |
| 9 | **Libraries in workers; `spawn`.** The stub loads imported libraries; `spawn` (CSP layer 5) with channels routed by `CONFIG` | A program using a library runs on a worker; a `spawn`ed farm runs across cores. *Step 1, done (671, 672): libraries in workers: the kernel finds, checks, relocates and links them in core 0, and sends them after the program (`PmLoadMore`); `/boot/lib`, the standard libraries in `apps/particleman/lib` (`numbers`), and `sum`, which uses it; `make test-particleman-shell` runs it, from `/boot/lib`, from its own folder, and without it. `spawn` waits for CSP layer 1 (671). Also: `ps` shows the cores (`PmCallSystem`), and the kernel opens its ThinServer session again when the server has forgotten it (the `error 7` seen in the sim). Step 2, done (674 to 677): CSP layer 1 in Action, channels: `in chan<T>`, `out chan<T>`, their operations, `make test-csp` (road_to_csp.md). Step 3, done: CSP layer 2 in Action, `select`, with guards, `default` and round robin; `make test-csp` runs a boss and two workers on three cores. Step 4, done (678 to 680): CSP layer 4 in Action, `process` and `network`: an image for each core and the psim cluster file, built by `pbuild`; `make test-csp` runs a farm of three cores. Step 5, done (681 to 686): CSP layer 5, `spawn`: `chan<T>.create()` and `spawn` in Action, `PmCallChannel` and `PmCallSpawn` in the kernel, which routes the ends with `CONFIG`, stops children with their parent and sends their output where the parent's goes; each process its own image; `farm` and `test/prog_spawn.prg`, run by `make test-particleman-shell`. Phase 9 is done. Next: phase 10, the boards.* |
| 10 | **The boards.** The Pano G2: the caches and private DRAM regions (617), about 16 cores (615), the Ethernet MAC, the I/O core, ThinServer boot. The ULX3S: the SD controller and `sd.mod` with FAT32. The `hdl/particleman` package, configuration and make targets (the old proposal's [section 9](Proposals/Completed/ParticleMan.md#9-source-layout-configuration-and-build-plan)) | Both boards boot to the shell *Step 1 (688 to 691): `hdl/particleman`, core 0 and three workers on the ring, on block RAM, its console; `make particleman-pano`, `make test-particleman-hdl` (Verilator). The whole kernel test passes on it in Verilator, with `NiStatus.both` (692) ([boards.md](ParticleMan/boards.md)). On the board (16 December 2026): the kernel test runs on block RAM (step 1); the PHY out of reset and a PLL, the I/O core with the MAC and MDIO, ARP, IP, UDP and ping, and StubOS boots from thinsrv over the LAN (step 2; [boards.md](ParticleMan/boards.md)). The factory MAC from the SPI flash: core 0's SPI flash port, StubOS reads the factory block and sets `mac`, `make test-particleman-factory-mac` (PM-697, PM-698): on the board the Pano answers as `00:1c:02:64:ba:91`, its factory address. Step 2 is done. Next: phase 11 (PM-705); DDR2 and caches (step 3) and about 16 cores (step 4) stay on the road, not scheduled.* |
| 11 | **Standard programs.** The programs that make Mr OS (MicroRISC4) feel complete, with the same names and jobs, written as idiomatic Action for ParticleMan: the text tools (`wc`, `grep`, `find`, `more`, `tail`, `diff`, `roff`, `man`), the editor `xi`, games (`g2048`, `checkers`, `rogue`), windows on ThinServer (`uimand`, `uimon`), programs on several cores (`mandel`, `heat`) and `reboot` ([programs.md](ParticleMan/programs.md#programs-to-come-phase-11)). Decided by PM-701 to PM-705; after the factory MAC (705) | Each runs from the shell in psim, with a test of what it prints; the shell's tests run the text tools on files they make |
| 12 | **Later.** Preemption (with the timer), monitors, pipelines (sequential, then parallel), shell scripting, the ThinServer console and switching to it, discovery, DHCP, the network proxy, a proper executable format, a software MMU and linking loader | One at a time, by need |

Phases 2–4 can overlap: the toolchain and psim are independent. Nothing in phases 1–8 waits on ThinServer: what it still lacks (the network proxy and the console, 10.4) is needed only in phase 12.

---

## 17. What this replaces

`Documentation/Proposals/Completed/ParticleMan.md` stays as the record of its decisions; these documents supersede its plan. `Documentation/Notes/ParticleManOSThoughts.md` is unchanged.
