# Road to ParticleMan

ParticleMan is two things: a build of many Particle cores (a "molecule", like MicroRISC4's node, cluster and mega cluster), and the operating system that runs on Particle cores that are not part of a Parcore. This document is about the OS, the changes to Action it needs, and the order to build it in.

It merges three sources:

* `Notes/ParticleManOSThoughts.md`: the current thinking (boot, StubOS, modules, drivers, the device tree, the shell). Where the sources disagree, the notes win, unless this document says otherwise and why.
* `Documentation/Proposals/Other/ParticleMan.md`: the earlier proposal (core 0 as the OS core, process states, `trap 0` and `trap 1`, `kill`, the HDL and build layout). Its agreed decisions are kept (section 2).
* [ThinServer](https://github.com/jockm/ThinServer) (`docs/ARCHITECTURE_AND_PROTOCOL.md`): file and UI serving over UDP, to be extended with time and a network proxy. ThinServer is another team's work: what ParticleMan needs from it is a proposal for that team, [ThinServer Additions for ParticleMan](Proposals/Other/ThinServerForParticleMan.md), not changes made from here.

MicroRISC4's Mr4OS (`Documentation/mr4os_guide.md` in that repository) is the precedent for the worker stub, the streaming loader, console ownership and the shell commands.

**Priority.** This is the ParticleMan line of work ([working_rules.md](working_rules.md), "Two lines of work"): its priority is the software, not the hardware or its speed goal, and it goes ahead alongside the speed line under the rules there. The ThinServer team can take up its proposal whenever it suits them.

Questions 595–610 were numbered before the two lines split, and are all answered (section 2). From PM-611 on, this line's questions are numbered `PM-` and a number.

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
| H | The driver entry points of section 8. | Notes |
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
| 603 | Core 0's tasks are cooperative first; preemption after the per-core timer. | Answer |
| 604 | Every module is `.mod`; its kind is in its header. | Answer |
| 605 | OS modules in `/boot/os`; user modules and libraries in `/boot/prog/mod`; `PARTICLE.OS` at the root of the boot device. | Answer |
| 606 | StubOS's network variables as in section 4.2. | Answer |
| 607 | The driver table changes of section 8.1. | Answer |
| 608 | The ThinServer additions, in the proposal's order. | Answer |
| 609 | The console is the serial port. A ThinServer console comes later and also belongs to the kernel, so the kernel needs a way to switch its primary console (610). | Answer |
| 602 | The trap vectors of section 6.2. | Answer |
| 610 | Switching the primary console as in section 6.5. | Answer |

Superseded from the proposal: the `list` command is now `ps`; `run` is replaced by naming the program (and `&` for the background); the SD card is no longer the only storage (ThinServer comes first on the Pano G2).

---

## 3. Hardware the OS assumes

Most of it exists already ([mbox_design.md](mbox_design.md), [noc_design.md](noc_design.md)):

* **Channels** routed over the network on chip; `FIFO.R`, `FIFO.W`, `FIFO.TRYR`.
* **`MBOX`** to any core with `MBOX Rr, Rl`, with `EPC`, `RETI`, `DI`/`EI`, a receive queue, and the sender's core in `NI_MBOX_SOURCE`.
* **`CONFIG`**: in ParticleMan, core 0 is the conductor. Its network interface is built with `configSender`, so it can route channels between workers at run time (needed for `spawn` and pipelines).
* **`LEA disp16`** and the other 2-word PC-relative instructions (`RJUMP`, `BRA`): position-independent code. Every ParticleMan core is built with them (`enableLongBranches`).

Still needed (section 14 lists them all): a per-core timer (item 410), a sequence bit against duplicate `MBOX` (412), a reset line from core 0 to each worker, the Ethernet MAC on the Pano G2, and the SD-card controller on the ULX3S.

---

## 4. Boot

### 4.1 What runs at reset

Every core starts from its memory's initial contents (the bitstream's block RAM on an FPGA, the cluster file's `binary` in psim):

| Core | Starts in | Then |
|---|---|---|
| Core 0 | StubOS | Loads `PARTICLE.OS` and jumps to it |
| I/O core | Its network firmware | Serves datagrams for its whole life; never reloaded |
| Workers | The worker stub | Waits for a load command from core 0 |

So nothing has to be loaded over the network before ThinServer can be reached: StubOS and the I/O core's firmware are both resident.

### 4.2 StubOS

StubOS holds the least it takes to boot. It is built with support for the boot devices wanted (ThinServer, SD card, or both). It prints a prompt and waits 1–2 seconds; pressing Enter stops the countdown and waits for `boot`. Commands:

| Command | What it does |
|---|---|
| `help`, `?` | A short help message and the commands |
| `set key=value` | Sets a variable |
| `env [key]` | Shows a variable, or all of them |
| `list` | Lists the boot devices StubOS knows (discovered, if it can discover; built in otherwise) |
| `boot [device]` | Boots from the device, or from `bootdev` |

Variables. The notes have `bootdev` and `ip`. ThinServer also needs the board's own address, so StubOS has more (606):

| Variable | Meaning |
|---|---|
| `bootdev` | The default boot device (`thinsrv` or `sd`) |
| `ip` | ThinServer's IPv4 address |
| `port` | ThinServer's UDP port (default 9000) |
| `myip`, `netmask`, `gateway` | The board's own address, until there is DHCP |
| `mac` | The board's MAC address, if not built in |

Variables are passed on to the OS (they become the start of its environment). Where the Pano G2's MAC address comes from, and whether StubOS keeps its variables across a power cycle (in SPI flash), are settled when the Pano G2's Ethernet is brought up (phase 10); psim needs neither.

### 4.3 Loading the OS

StubOS reads `PARTICLE.OS` from the boot device into memory at `BOOTPOINT`. If the file is missing, it prints an error and returns to the prompt. If the first four bytes are `PART`, it jumps to `BOOTPOINT + 4`; otherwise it prints an error. From here it could be any OS (ParticleMan, Minix, ...).

To let `PARTICLE.OS` use the same image format as everything else (section 7.2), the word at offset 4 of every image is a 2-word branch over the header. StubOS stays as simple as the notes have it, and loaders that understand the header can read it.

On ThinServer, StubOS opens a session, reads the file with `FILE_OPEN` and `FILE_READ` (up to 1,024 bytes a datagram), and closes the session. ThinServer's sandbox rejects absolute paths, so the file is `PARTICLE.OS` at the sandbox root (605; section 9.1 places the rest).

---

## 5. Memory maps (proposed)

Particle is byte-addressed; the vector table is at `0x0100` and the zero page below it ([memory_map_and_conventions.md](memory_map_and_conventions.md)). Sizes below assume the HDL default of 64 KiB for a worker and 128 KiB for core 0 (psim's default for every core).

### 5.1 Worker cores

| Address | Contents |
|---|---|
| `0x0000`–`0x001F` | The stub's zero page: its state, the startup marker (decision B), the request sequence number |
| `0x0020`–`0x00F3` | The program's zero page (`fast` globals) |
| `0x00F4`–`0x00FF` | Trap words, as today |
| `0x0100`–`0x01FF` | Vectors: owned by the stub |
| `0x0200`–`0x0FFF` | The worker stub: loader, relocator, `trap 1` bridge, fault reporter, the program's trap-handler table |
| `0x1000` up | The program image, then its BSS, then the libraries it imports, then the heap |
| top of memory, down | The stack |

A program doesn't bring a vector table: the stub owns the vectors, and a program that wants a trap handler registers it with the stub, which jumps to it from its vector. Libraries are loaded before the program starts, so the heap begins after the last one and the existing allocator works unchanged (`__image_end` becomes "the end of everything loaded").

### 5.2 Core 0

| Address | Contents |
|---|---|
| `0x0000`–`0x01FF` | Zero page and vectors: StubOS's, then the kernel's. The kernel rewrites every vector except vector 0, which stays StubOS's, so a reset always comes back through StubOS (which can boot again at once, or stop at its prompt) |
| `0x0200`–`0x1FFF` | StubOS (8 KiB). It stays after boot (600), so a reset or a fatal error returns to its prompt cleanly, and the kernel can reuse its network-boot code |
| `0x2000` (`BOOTPOINT`) up | `PARTICLE.OS`: kernel code and data |
| above the kernel | The kernel heap, from which modules are given memory |
| top of memory, down | The kernel stack; each mini program and monitor gets its own stack from the heap |

Core 0 needs more memory than a worker: it holds the kernel, the shell, every driver and monitor, and file and packet buffers. 128 KiB is a reasonable start.

### 5.3 The I/O core

Its firmware, a few receive and send buffers (1,536 bytes each), and the ARP table. 32 KiB should do.

---

## 6. The kernel

The kernel, its modules and the `particleman` package are written in Action wherever that is practical, and in Particle assembly where it isn't (trap entry, say). StubOS is assembly, as are the worker stub and the I/O core's firmware, which are small and must fit their reserved space (595).

### 6.1 Processes

As in the proposal and Mr4OS: one process per worker core; PID = core number; core 0 is PID 0 (the kernel). Each worker has a record:

| Field | Purpose |
|---|---|
| State | `free`, `loading`, `running`, `waiting for OS`, `stopping` |
| Program name, arguments | As launched |
| Current directory | Inherited from the parent; changed by the process only for itself |
| Console bits | Foreground input owner; output allowed (`[FG]`, `[OUT]` in `ps`) |
| Open handles | Closed when the process ends, however it ends |
| Pending request | The OS call in progress, with its sequence number |
| Exit status | `0xFF00 | vector` for an unhandled trap, as Mr4OS |

```text
free -> loading -> running <-> waiting for OS -> stopping -> free
```

### 6.2 Traps and vectors

Particle's vectors are not Mr4OS's: vector 14 is a misaligned access and 15 an undefined opcode, so Mr4OS's "kill with trap 14" can't carry over. Agreed (602):

| Vector | On a worker | On core 0 |
|---|---|---|
| 0 | Reset, and `TRAP 0` = exit (decision B) | Reset |
| 1 | `TRAP 1`: an OS call | `TRAP 1`: an OS call from a module running in core 0 (the same API) |
| 2 | `MBOX` from core 0: a reply is ready, or a load command | `MBOX` from a worker or the I/O core: a request is ready |
| 3 | `MBOX` from core 0: stop cooperatively (`kill`) | — |
| 4 | — | The per-core timer, once it exists (410) |
| 5–13 | Free for programs (`TRAP n`), registered with the stub | Free |
| 14, 15 | Faults: reported to core 0 as an exit | Faults: the kernel prints and carries on, or halts |

`kill --force` doesn't use a vector: core 0 asserts the worker's reset (601).

Why this layout:

* **`TRAP 1` must be vector 1:** `TRAP n` always raises vector `n`. So OS calls keep vector 1, as every earlier proposal has it.
* **`MBOX` notifications can't share vector 1.** A handler couldn't tell an OS call from a notification without a trap-cause register. `MBOX Rr, Rl` can raise any vector, so notifications move to vector 2, as the old proposal proposed. This is ParticleMan's convention only: Parcore is a separate build, and its core 0 keeps taking its redirects on vector 1.
* **One notification vector each way is enough.** What arrived (a reply, a load command, a request) is in the channel, which the handler reads anyway. A worker waiting in `WAIT` for a reply is woken by the same `MBOX`.
* **Stopping gets its own vector (3)**, so `kill` reaches a worker that is busy and not reading its channel, and the stub can stop the program at once and report the exit.
* **The timer on 4** keeps it apart from everything else, and only core 0 needs it at first (preemption of its tasks, 603).
* **Vectors 5–13 stay free** for programs and for later OS uses.

### 6.3 OS calls

Calls are synchronous for the caller and never block core 0. A worker's program executes `TRAP 1`; the stub sends the request over the worker's channel to core 0 and raises `MBOX` vector 2 on it; the stub then waits for the reply (in `WAIT`, so the core sleeps) and returns to the program.

Register convention (as the Particle Computer proposal, on the Action ABI):

| Register | Into `TRAP 1` | Out of it |
|---|---|---|
| `R1` | Call number | Result |
| `R2`–`R4` | Arguments 1–3 | `R2`: error code (0 is success); `R3`, `R4`: further results if the call defines them |

Larger arguments go as a pointer and a length; the stub copies the bytes into the request, since core 0 can't read a worker's memory.

On the wire, every request starts with a two-word header, as Mr4OS's: the caller's core, the call number and a sequence number; then the payload's length in words, so core 0 can drain a call it doesn't know without losing framing. Mr4OS's three classes are a good start: scalar calls, buffer out (the worker sends data), buffer in (the worker receives data).

The first calls: console write and read, open, read, write, close, stat, list a directory, change directory, get arguments, get environment, exit, spawn (later), get time.

### 6.4 Loading a program

As Mr4OS's streaming loader: core 0 picks a free worker, sends it a load header (load address, length, entry, BSS size, stack needed), then the image straight from the file, a block at a time, with no staging copy in core 0. The stub writes it to memory, loads the libraries it imports (section 7.5), sets the startup marker, and calls the entry. If `main` returns, the stub exits with its result.

### 6.5 The console

**The console is the serial port** (609), and it belongs to the kernel: StubOS, the kernel's messages, the shell and the foreground program all use it. In psim it is channel 0.

**Ownership,** as Mr4OS: the foreground process gets keyboard input and exclusive output; background processes are muted unless `fg --fgoutput` lets them through. Ctrl-Z sends the foreground to the background; Ctrl-C kills it. A process's ThinServer window (section 10.3) is separate from the console and isn't muted.

**A second console, later.** ThinServer is to get a serial console too (a terminal in a window), and it will also belong to the kernel. So the kernel has one **primary console** at a time, and a way to switch it. Agreed (610):

* The console is a role filled by a device: `/device/serial` (the board's serial port, always present) and later `/device/thinsrv/console`. The kernel reads and writes the primary console through the driver table, so nothing above the kernel knows which it is.
* It starts as the serial port. `console = "thinsrv"` in `boot.cfg`'s environment, or the shell command `console <device>`, switches it. A switch moves keyboard input and all console output; the old console gets one line saying where the console went.
* If the ThinServer console's session is lost (the server stops, or its lease expires), the kernel switches back to the serial port and says so there.
* No mirroring to both at first: it complicates input (whose keys count?) and isn't needed to move between them.

---

### 6.6 Throughput: not repeating Mr4OS's slow loads

In Mr4OS, starting a program or reading a file is very slow. From reading its code (not measured), the causes are:

* **The SD card is read a byte at a time:** one register write and a busy-wait per byte over SPI (about 12 MHz at most), through a function call each.
* **Every word costs a subroutine call.** The worker stub's copy loop calls `_noc_rx_word` for each 16-bit word, and its jumps are built with `LOAD16`: about ten instructions to move two bytes. Core 0 pushes each word from ACT4 the same way.
* **One request at a time, polled.** Core 0 serves OS calls from the same loop as the shell (`msg_pending`), with one shared sector buffer, and each read moves a small, fixed number of words and waits a full round trip before the next.
* **Small receive FIFOs** (16 words) with flow control, so a sender often stalls.

ParticleMan has the same shape, and one hop more on the Pano G2 (ThinServer, the I/O core, core 0, then the worker), so it would be as slow or slower if built the same way. Most of these causes are design choices, though, not limits of the hardware. The rules:

1. **Tight copy loops, in assembly.** Each hop's inner loop is a `FIFO.R` and a post-increment store (`ST32 (Rr++), Rl`, the pointer modes), unrolled: about 2–3 cycles per 32-bit word, in the stub, in core 0's forwarding and in the I/O core. Particle's channels carry 32-bit words, twice Mr4OS's per operation.
2. **Whole blocks, not small calls.** A program load streams the whole image as one transfer. An OS `read` moves the whole buffer the program asked for in one request, streamed in chunks, not a few words per call.
3. **Driven by `MBOX`, not polling.** A request wakes core 0 on vector 2 (6.2). Core 0 serves data transfers before the shell, and keeps a buffer per worker, so one slow transfer doesn't hold up the others.
4. **Several ThinServer reads in flight.** Over a network the round trip, not the wire, sets the speed: one 1 KiB read per round trip gives about 1 MiB/s at a 1 ms round trip. `thinsrv.mod` keeps a window of reads in flight (4–8 to start), which the protocol already allows: each read names its own offset, so the replies can arrive in any order and a retry is safe. This needs nothing new from ThinServer.
5. **Later, bulk data skips core 0.** With workers' own endpoints (599), core 0 can ask the I/O core to deliver a file read's data straight to the worker's channel, while core 0 keeps the session and the handles. The I/O core's message to core 0 has a destination field from the start, so this needs no change of format.
6. **Measured from the start.** Phase 6 adds a throughput test in psim: cycles per word for each hop, and the time to load a 32 KiB program and read a 256 KiB file from a `thinsrv` on the host. Its targets are set in phase 1, before the code, and it runs with the other tests, so a slow change shows at once.

## 7. Modules

### 7.1 Kinds

| Kind | Runs | Entry | Example |
|---|---|---|---|
| Mini program | Inside core 0, as a task | `ModuleMain(args)`; returning ends it | `shell.mod`; a cleaner of `/boot/temp` run periodically |
| Monitor | Inside core 0, as a task, for the life of the system | As a mini program, but expected never to return | A time keeper; a log writer |
| Driver | Inside core 0, called by the kernel | The driver table (section 8) | `thinsrv.mod`, `sd.mod` |
| Library | In core 0, or in a worker beside its program | Its exported functions, through its dispatch stub | A string-formatting library |
| Program (`.prg`, not a module) | Alone on a worker | `main` | User programs |

Monitors are for the smallest essential jobs; anything bigger or needing isolation runs on a worker and can talk to a small monitor in core 0.

### 7.2 One image format

Programs, modules and `PARTICLE.OS` share one simple format: a header and a flat image, not a full executable format. A proper format (like ELF) and a linking loader come later (596). Every module is a `.mod` file, whatever its kind; the kind is in the header (604).

| Offset | Field |
|---|---|
| 0 | FOURCC `PART` |
| 4 | A 2-word branch to the entry (so StubOS's jump to `+4` works for any image) |
| 8 | Format version; kind (OS, program, mini program, monitor, driver, library) |
| | Required `CAPS0` bits (a module that needs the multiplier refuses to load on a core without one) |
| | ABI version of the OS call and module interfaces |
| | Code and data size; BSS size; stack needed |
| | Load address (programs and the OS); 0 for a position-independent module |
| | Offsets of: the name, the export table, the import table, the relocation table |
| | Library version (major, minor) |
| | Header checksum, then image checksum |

The loader checks every field and every bound before copying anything (the Particle Computer proposal's rule).

### 7.3 Position independence

A module is loaded wherever the kernel (or a stub) has room. It works from any address because:

* **Code** uses only PC-relative transfers: `RCALL` is already `RJUMP disp16, R14` when long branches are on; `JUMP` and `BRA` are PC-relative; `JTBL` is relative to itself.
* **Data** is reached with `LEA disp16` (PC-relative, ±32 KiB), since a module's data follows its code in one image. A module is therefore limited to 64 KiB of code and data together, which is enough for the drivers and shell planned. There is no base register for larger modules for now (597).
* **Words that hold an address** (a function value in a global or a table, a pointer in a constant initializer) can't be PC-relative. pasm lists them in a **relocation table**, and the loader adds the load address to each. This is the "relocatable data" part: small, and done once at load.
* **No zero page and no vectors.** Those belong to the host (the kernel or the program). `fast` globals and trap handlers in a module are compile errors; a driver that needs an `MBOX` or the timer asks the kernel for it.
* **No heap of its own.** A module's `create` and `destroy` call the host's allocator, through an import (section 7.5).

### 7.4 Dynamic libraries: dispatch

As the notes describe: a library begins with a hidden dispatch stub and a function table. A call to `MyFunc` becomes a call to the library's dispatcher with `MyFunc`'s index; the dispatcher checks the index and jumps through the table:

```assembly
_Dispatch:                  ; R12 = index; R14 = return address; R1–R4 and the stack as the function expects
    LDI     R13, ExportCount
    LD      R11, R12
    SLT     R11, R13            ; R11 = 1 when index < count (unsigned)
    BRA.Z   R11, BadIndex       ; out of range: return an error
    JTBL    R12, 4              ; a table of 2-word BRA, one per export
    BRA     _MyFunc
    BRA     _OtherFunc
    ...
```

One change from the notes (597, agreed): the index goes in **R12** (a scratch register the call clobbers anyway), not as the first argument. With the index as the first argument, every argument would move one register along, a fourth argument would go to the stack, and the library's functions would have to be compiled differently from the same functions linked statically. In R12, a library function is an ordinary Action function.

**Indices are stable.** The compiler keeps each library's export list in a file beside its `action.json` (`<library>.exports`, checked in like `action.sum`): a new export is added at the end; removing or reordering one is an error unless the major version goes up. So a program built against version 1.2 works with 1.5.

### 7.5 Imports and loading

A program or module that imports a library gets an **import table**: one word per library, filled in by the loader with that library's dispatcher address, plus the library's name and the major version wanted. A call is then: load the index into R12, load the dispatcher's address from the import table (with `LEA` and a load), and call through it (`JMP Rn, R14`): about five instructions more than a direct call.

* **In core 0**, the kernel loads each library once and shares it between modules that import it.
* **In a worker**, the stub loads the libraries a program imports, after the program and before the heap, asking core 0 for the files. Each worker has its own copy, since memory isn't shared.
* **The OS itself** is reached the same way by modules in core 0 (the kernel exports its API as a library), and by `TRAP 1` from workers. The `particleman` package (section 13) hides the difference.

The allocator is an import too: every module imports `alloc` from its host, so the same module code works in core 0 and in a worker.

### 7.6 Running mini programs and monitors

Core 0 runs its mini programs and monitors as tasks. To start, cooperatively: the `protokernel` package already gives `task`, `yield` and `waitUntil`, and the shell spends most of its time waiting for input. Preemption needs the per-core timer (410) and is a later step (603). The kernel's own loop serves OS-call requests, the I/O core's datagrams, and the console between tasks; a task that never yields stalls all of them, so cooperative tasks must yield in their loops (the compiler can't check that).

---

## 8. Drivers and the device tree

### 8.1 The driver table

A driver is a library that exports this table, at these indices, in this order (from the notes):

| Index | Call | Arguments | Returns |
|---|---|---|---|
| 0 | `describe` | — | `DeviceDescription, DeviceErr` |
| 1 | `open` | `string name, bool create, DeviceEntryType type` | `DeviceHandle, DeviceErr` |
| 2 | `close` | `DeviceHandle` | `DeviceErr` |
| 3 | `read` | `DeviceHandle, u8 buffer[]` | `u32 read, DeviceErr` |
| 4 | `write` | `DeviceHandle, u8 buffer[]` | `u32 written, DeviceErr` |
| 5 | `position` | `DeviceHandle` | `u32 pos, DeviceErr` |
| 6 | `relocate` | `DeviceHandle, u32 position` | `u32 pos, DeviceErr` |
| 7 | `readEntry` | `DeviceHandle, DeviceContainerEntry entry` | `u32 read, DeviceErr` |
| 8 | `delete` | `string name` | `DeviceErr` |
| 9 | `rename` | `string name, string newName` | `DeviceErr` |
| 10 | `meta` | `string name` | `DeviceMetadata, DeviceErr` |
| 11 | `meta` | `DeviceHandle` | `DeviceMetadata, DeviceErr` |
| 12 | `setMeta` | `string name, DeviceMetadata` | `DeviceErr` |
| 13 | `special` | `DeviceSpecialArgs` | `u32 len, DeviceErr` |

Changes from the notes (607, agreed):

* `readentry` and `setmeta` are spelled `readEntry` and `setMeta`, so every name is camelCase (section 13.1).
* `read` takes no separate length: an Action array (slice) carries its own, so the length is the slice's.
* The two `meta` are an Action overload, so they need two indices (10 and 11).
* `mkdir` is `open` with `create` and a container type; `rmdir` is `delete` on a container.
* A call the device can't do returns `DeviceErrUnsupported` (new), so the table is always full; `describe`'s `can...` flags say in advance.

### 8.2 Data structures

As in the notes, with the spellings made consistent (`DeviceEntryContainer`, `DeviceErrFailed`) and two additions (`DeviceErrUnsupported`, `DeviceErrNotFound`):

```c
enum DeviceEntryType {
    DeviceEntryRegular,
    DeviceEntryContainer,
    DeviceEntryOther1, /* ... */ DeviceEntryOther10,
};

enum DeviceErr {
    DeviceErrNone,
    DeviceErrExists,
    DeviceErrNotFound,
    DeviceErrContainer,
    DeviceErrReadOnly,
    DeviceErrForbidden,
    DeviceErrUnsupported,
    DeviceErrFailed,
    DeviceErrHWError,
    DeviceErrIntError,
    DeviceErrOther,
};

type DeviceHandle { u32 handleId; };

type DeviceDescription {
    string name;
    string description;
    bool isPublic;            // listed in /device
    bool isBlocking;
    bool isCaseSensitive;     // new: FAT32 isn't, ThinServer is
    bool canCreate;
    bool canCreateContainers;
    bool canDelete;
    bool canDeleteContainers;
    bool canRename;
    bool canRenameContainers;
    bool canGetMeta;
    bool canSetMeta;
};

type DeviceSpecialArgs {
    u32          action;
    DeviceHandle handle;
    string       name;
    u32          arg;
    u8           data[];
    u8           result[];
};
```

`DeviceMetadata` starts small and grows as better filesystems are supported:

```c
type DeviceMetadata {
    u32  size;      // read only
    bool canRead;   // read and write (setMeta)
    bool canWrite;  // read and write (setMeta)
};

type DeviceContainerEntry {
    string          name;
    DeviceEntryType entryType;
    DeviceMetadata  meta;
};
```

Putting `DeviceMetadata` in each `DeviceContainerEntry` is practical: both devices planned already have it in their directory entries, so `ls` needs no extra call per entry.

| Field | ThinServer (`FILE_LIST_RESP`, `FILE_STAT_RESP`) | FAT32 (a directory entry) |
|---|---|---|
| `name` | `name` (32 bytes until long names, 10.4) | The short name, or the long name if the driver reads them |
| `entryType` | `entry_type`: `FILE` is `DeviceEntryRegular`, `DIR` is `DeviceEntryContainer` | The directory attribute |
| `size` | `size_lo`, `size_hi`; 0 for a directory | The size field; 0 for a directory |
| `canRead` | Always true (the server only lists what it can read) | Always true |
| `canWrite` | `attr_flags` bit 0 (read-only) clear | The read-only attribute clear |

`setMeta` changes `canWrite` through ThinServer's `FILE_SETMETA` (step 7 of 10.4) or the FAT32 read-only attribute; `canRead` can't be cleared on either device, so asking to clear it answers `DeviceErrUnsupported`. `size` is ignored by `setMeta`. Fields added later (times, first) go at the end, so a driver built against an older `DeviceMetadata` still fills in the fields it knows.

### 8.3 Proxy drivers

A driver can stand in front of another. ThinServer does four jobs; its driver can either show four entries itself, or be private (not in `/device`) behind four public proxy drivers. The notes leave both open; the first is less code, the second lets each job be replaced on its own (for example, time from NTP later).

---

## 9. Files, names and configuration

### 9.1 The namespace

| Path | What it is |
|---|---|
| `/boot` | The filesystem booted from (a mount of one of the devices below) |
| `/boot/work` | The user's directory, and default files from the OS |
| `/boot/PARTICLE.OS` | The OS image, at the root of the boot device |
| `/boot/prog` | Where user programs are searched for |
| `/boot/prog/mod` | User modules and libraries |
| `/boot/os` | OS files: OS modules (the shell, drivers, monitors), logs, configuration, `boot.cfg`, `boot.do` |
| `/boot/temp` | Temporary files, deleted at boot |
| `/device` | Loaded public drivers |
| `/device/thinsrv/files`, `/clock`, `/ui`, `/net` | ThinServer's four jobs |
| `/device/sd` | The SD card, if present |
| `/device/serial` | The board's serial port: the console (section 6.5) |
| `/device/thinsrv/console` | ThinServer's console, once ThinServer has one |

Names: FAT32 is case-insensitive; ThinServer is case-sensitive. Everything ParticleMan ships is lower case. ThinServer lists names of up to 255 bytes when asked for long names (`THINS_LIST_FLAG_LONG_NAMES`, section 10.4); `thinsrv.mod` always asks.

Search rules: a program in `/boot/prog` is run by its name without an extension; anywhere else it needs its path. `.prg` is a program, `.do` a shell script.

### 9.2 `boot.cfg`

TOML, as the notes say. The notes' example isn't valid TOML (strings need quotes); it should read:

```toml
shell = "os/shell.mod"
drivers = [
    "os/thinsrv.mod",
]

[env]
# environment variables to set
```

If the file is missing, those are the defaults. The kernel needs a TOML subset only: strings, integers, booleans, arrays of strings, and tables. There's no autodiscovery of drivers; the file lists them.

Paths are relative to `/boot`. Every module is `.mod` (604), so the notes' `thinsrv.drv` is `thinsrv.mod`; OS modules are in `os/` and user modules in `prog/mod/` (605).

### 9.3 `boot.do`

A script the shell runs once it has loaded, like `AUTOEXEC.BAT`. Its language is the shell's, so it should keep to what every shell understands.

---

## 10. ThinServer

### 10.1 What it gives today

* IPv4 UDP, port 9000 by default; datagrams of at most 1,024 bytes of payload, with a 12-byte header (version, message type, flags, `session_id`, `seq`, payload length, status).
* An IP allowlist; sessions with idle leases (`SESSION_PING` refreshes one).
* Reliability: `ACK_REQ` makes the receiver send `ACK`; the sender retries; duplicates are suppressed per IP and session.
* Discovery (`0x01`, `0x02`): a broadcast `SERVER_HELLO`, answered only to allowed addresses, with the server's name, port and capabilities.
* Files (`0x40`–`0x4E`): open, close, stat (with the modification time), read and write at an explicit offset (so retries are safe), a paginated directory list (with long names on request), delete, rename, make a directory, and set attributes and times. Paths are relative to a sandbox root. A file open in any session can't be deleted or renamed (`THINS_ERR_IN_USE`).
* Time (`0x50`, `0x51`): seconds since 1970 (UTC), milliseconds, and the host's time zone; answered without a session.
* Capability bits in `SESSION_OPEN_RESP` and `SERVER_HELLO_RESP` say which of these a server has.
* UI (`0x10`–`0x3F`): one window per session, tabs, display lists of neutral elements (label, button, toggle, choice, gauge, slider, input, divider, group, log), and events back to the session.
* Every field is unsigned, little-endian, and 16-bit aligned, which suits Particle as well as a 16-bit core.

### 10.2 Who does what

| Layer | Runs on | Does |
|---|---|---|
| Ethernet, ARP, IPv4, UDP | The I/O core | Frames in and out, checksums, ARP, one UDP endpoint per user (core 0, later workers) |
| ThinServer protocol | Core 0, in `thinsrv.mod` | Sessions, sequence numbers, `ACK` and retries, handles, the mapping to the driver table |
| UI elements | The process, through the OS | Display lists built by the program, sent through core 0 |

The ThinServer protocol runs in core 0 (598), keeping the I/O core a plain datagram service that the SD card's build doesn't need at all.

### 10.3 Sessions

A session is a window and a set of file handles. Session `1 + core number`: the kernel is session 1, for its own files and any windows its modules show; worker *n* is session *n* + 1, with its own window. The kernel's session is not the console: the console is the serial port (609, section 6.5). When a process ends, the kernel closes its session, which closes its window and files on the server too.

### 10.4 What ParticleMan asked ThinServer for

ThinServer belongs to another team, so what ParticleMan needs was written as a proposal for them: [ThinServer Additions for ParticleMan](Proposals/Other/ThinServerForParticleMan.md). Nothing is changed in ThinServer from here. Status as of ThinServer `8fe939b` (4 December 2026):

| Step | Addition | For | Status |
|---|---|---|---|
| 1 | Capability bits in `SESSION_OPEN_RESP`, and new error codes | Knowing what a server supports; old servers send 0 | Done |
| 2 | `FILE_DELETE` (`0x4B`) | The driver's `delete`; `rm`, `rmdir`, cleaning `/boot/temp` | Done |
| 3 | `FILE_RENAME` (`0x4C`) | The driver's `rename`; `mv` | Done |
| 4 | `DIR_CREATE` (`0x4D`) | `open` with a container type; `mkdir` | Done |
| 5 | `TIME_GET` (`0x50`, reply `0x51`) | `/device/thinsrv/clock` | Done |
| 6 | Long names in `FILE_LIST` (a flag) | Names longer than 32 bytes | Done |
| 7 | `FILE_SETMETA` (`0x4E`); the modification time in `FILE_STAT_RESP` (always sent) | The driver's `setMeta` and `meta` | Done |
| 8 | `SERVER_HELLO` (`0x01`, reply `0x02`) | StubOS finding the server when `ip` isn't set | Done |
| 9 | A network proxy | `/device/thinsrv/net` | Numbers reserved (`NET_OPEN` to `NET_WRITE_RESP`, `0x70`–`0x76`); not built or documented yet |
| 10 | A serial console | `/device/thinsrv/console` (section 6.5) | Numbers reserved (`CONSOLE_ATTACH`, `DETACH`, `TX`, `RX`, `0x80`–`0x83`); not built or documented yet |

`thinsrv.mod` reads the capability bits when it opens a session, and answers a call the server can't make (an older server, or steps 9 and 10 for now) with `DeviceErrUnsupported`, as `describe` says. StubOS sends `SERVER_HELLO` when its `ip` variable isn't set.

### 10.5 Limits to remember

* A read is at most about 1,000 bytes a round trip, so loading a 32 KiB program takes about 33 round trips; hence several reads in flight (6.6).
* The server handles datagrams once per frame of its window (every 16 ms), so a request waits up to 16 ms for an answer however fast the network is. One read at a time gives at most about 64 KiB/s; eight in flight, about 0.5 MiB/s. Handling datagrams on their own thread, apart from the window, would remove this limit (a change for the ThinServer team).
* The board's IP address must be on the server's allowlist.
* Sessions expire when idle: the kernel pings each open session.
* Retries are safe: a retried request with the same `seq` gets the original reply again, and isn't acted on twice.
* After a reset, the kernel and StubOS reopen their sessions before anything else. Reopening starts a new sequence space (so `seq` can start again from 1) and closes the files the session had open before the reset.

---

## 11. The I/O core

### 11.1 What it does

* **Owns** the Ethernet MAC: on the Pano G2, the Marvell PHY on the board (its reset pin is still unknown, [panog2.md](panog2.md)); in psim, a datagram device (11.2).
* **Runs** ARP (answering, and a small cache), IPv4 (no fragments: ThinServer keeps datagrams under the MTU), ICMP echo (for `ping`), and UDP. DHCP later.
* **Talks** to core 0 over a pair of channels. A message is a UDP datagram with its addresses and ports: a header with the length, the endpoint, and a destination (the channel the payload goes to: core 0's for now, a worker's later, 6.6), then the payload. It raises `MBOX` vector 2 on core 0 when a datagram arrives.
* **Later**, other workers get their own endpoint (599): core 0 routes a channel pair from the worker to the I/O core with `CONFIG`, and the worker's UI traffic goes straight to ThinServer. File traffic stays with core 0, which keeps the handles and the policy.

### 11.2 In psim

psim gets a device on one of the I/O core's channels that sends and receives UDP datagrams through a real socket on the host. The cluster runs against a real `thinsrv` on `127.0.0.1`. Raw Ethernet frames (so the I/O core's ARP and IP code can be tested before the board) come next: the same device, carrying frames to a TAP interface or a small in-psim network model.

---

## 12. The shell

`shell.mod` is a small Unix- or DOS-like shell. First it must launch programs and scripts and redirect input and output; later, sequential pipelines, parallel pipelines (one stage per core, joined by channels the kernel routes with `CONFIG`), and scripting (expressions, `if`/`else`/`endif`, `while`/`loop`).

Built-in commands (from the notes; Mr4OS is the precedent for how they behave):

| Command | What it does |
|---|---|
| `program [args]` | Runs the program or script in the foreground |
| `&program [args]` | Runs it in the background |
| `help`, `?` | The built-in commands |
| `ps` | Every core slot: PID, state, name, `[FG]` and `[OUT]` |
| `fg <pid>` | Gives `pid` the foreground: exclusive output and keyboard input |
| `fg --fgoutput <pid>` | Lets `pid` print, without taking the keyboard or muting others |
| `bg <pid>` | Mutes `pid`, and takes the keyboard back if it had it |
| `kill [--force] <pid>` | Stops `pid` cooperatively, or resets it (decision C); its handles are closed and its core freed |
| `pwd`, `cd [dir]` | The current directory |
| `ls [dir]`, `stat <path>` | Lists a directory; one entry's details |
| `mkdir <dir>`, `rmdir <dir>` | A directory (`rmdir` refuses one that is any process's current directory) |
| `cat <file>` | Prints a file |
| `write <file> <text>`, `append <file> <text>` | Writes or appends a line |
| `cp <src> <dst>`, `mv <src> <dst>`, `rm <file>` | Copies, moves, deletes, across devices too |
| `echo <text>` | Prints the text |
| `set <name> <value>`, `env [name]` | Environment variables |
| `clear` | Clears the terminal |
| `console [device]` | Shows the primary console, or switches it (section 6.5) |

(The notes list `pwd` twice; once is meant.) Unlike Mr4OS, naming a program runs it, since the search rules (9.1) say where programs are. Quoting rules for arguments and paths are still open, as in the Particle Computer proposal.

---

## 13. Changes to Action and the tools

### 13.1 Names

Every new name in Particle's code is CamelCase, never snake_case: functions (`ModuleMain`, `readEntry`, `setMeta`), types (`DeviceHandle`), constants (`ExportCount`) and assembly labels (`_Dispatch`, `BadIndex`). Names that come from another project keep that project's spelling: ThinServer's fields and constants (`session_id`, `THINS_MSG_FILE_READ`) are written as ThinServer writes them, wherever Particle code uses them. StubOS's variables (`bootdev`, `ip`, `myip`) stay one lower-case word each, as the notes have `bootdev`.

### 13.2 What to build

| # | Change | Why |
|---|---|---|
| 1 | **Output kinds:** `--emit program`, `--emit module`, `--emit library`, `--emit driver`, `--emit os`. Today's output stays the default (`--emit bare`). | Each kind has its own startup code, header and rules |
| 2 | **Programs for the stub:** linked at the worker's program base (`0x1000`), no vector table, trap handlers registered with the stub, `main`'s return becomes an exit | Section 5.1 |
| 3 | **Position-independent mode** for modules: data by `LEA`, calls by `RCALL` (`RJUMP`), no `LDI`-built addresses; `fast` globals and trap handlers are errors; the allocator is an import | Section 7.3 |
| 4 | **Relocation table:** pasm records every data word that holds a label's address, and puts the list in the image | Section 7.3 |
| 5 | **Exports:** a package built with `--emit library` exports its `pub` functions, in the order kept in `<library>.exports`; the compiler generates the dispatcher and table | Section 7.4 |
| 6 | **Imports:** a package of another library imported as dynamic (for example `import "github.com/jockm/plib/console" dynamic;`) compiles calls to it as dispatch calls through the import table; the compiler checks the call against the library's exported signatures, read from its interface | Section 7.5 |
| 7 | **Library interfaces:** building a library also writes an interface file (its exports' signatures, types, constants and indices), so a program can be built against a library without its source | So programs and libraries are built and versioned apart |
| 8 | **Driver conformance:** `--emit driver` checks that the package exports the driver table of section 8, with the right signatures, at the right indices | The kernel relies on the indices |
| 9 | **An image packer** (`pimg`, or a pasm option) writing the header of section 7.2, its checksums, and the export, import and relocation tables | One format for every loader |
| 10 | **The `particleman` package:** the OS API (files, console, processes, environment, time, UI) as Action functions; `TRAP 1` in a worker, a library call in core 0 | Programs and modules use the same code |
| 11 | **Multi-line `asm` blocks** | The kernel's trap entry and the stub's loader are easier in Action with them (also wanted for the conductor, road_to_ghz.md) |
| 12 | **`spawn`** on Particle: layer 5 of the [CSP proposal](Proposals/Action/action_csp_proposal.md), a request to the OS to load a process on a free core and route its channels | Today a compile error on Particle, waiting for ParticleMan |
| 13 | **`pbuild`** passes `--emit` through, runs the packer, and builds a library's interface | One command, as today |
| 14 | **psim** loads images (header, relocation), so a module can be tested at two load addresses | Tests of section 13.3 |

### 13.3 How it's checked

* A library loaded at two different addresses gives the same results (psim, one core).
* A program built against version 1.2 of a library runs with 1.5; with 2.0 it is refused at load.
* Calls with four arguments and with a fifth on the stack, through the dispatcher, give the same results as direct calls.
* An out-of-range index returns an error rather than jumping anywhere.
* A module with a `fast` global or a trap handler doesn't compile.
* The LLVM target builds libraries as ordinary static packages, so the same code still runs on a computer.

---

## 14. Hardware and psim work this needs

| Need | Where | Status |
|---|---|---|
| Core 0 as `CONFIG` sender (`configSender`) | HDL, psim | The option exists (mbox_design.md, 411) |
| A sequence bit against duplicate `MBOX` | HDL, psim | Planned "when ParticleMan needs it" (412) |
| A per-core timer | HDL, psim | Proposed (410). Needed for preemption and for ThinServer retries; until then a readable cycle counter is enough for retries |
| Reset of a worker by core 0 | HDL, psim | Agreed (601): a register in core 0's I/O space with a bit per worker; in psim, a cluster device. Not designed in detail |
| Console input in psim (the terminal's keys into channel 0) | psim | Exists: `FIFO.R` on an empty channel 0 polls stdin |
| A UDP datagram device in psim, then raw frames | psim | Section 11.2 |
| An Ethernet MAC for the Pano G2's PHY | HDL | Not started; the PHY's reset pin and interface to find |
| An SD-card controller for the ULX3S | HDL | Not started (the old proposal's section 9) |
| A ParticleMan top: core 0, the I/O core, workers, lean cores | HDL | The old proposal's section 9 layout (`hdl/particleman`, `firmware/particleman`, `apps/particleman`) still applies, with the I/O core added |

---

## 15. Open questions

None: 595–610 are answered (section 2).

Still to find out, not to decide: where the Pano G2's MAC address comes from, and whether StubOS keeps its variables in SPI flash (phase 10). New questions start at **PM-612**.

---

## 16. Plan of action

Each phase ends with something that runs and is tested. Phases 1–8 are in psim; 9 and 10 are the boards.

| Phase | Work | Done when |
|---|---|---|
| 0 | **Agree.** Done: 595–610 answered (December 2026) | No open question blocks phase 1 |
| 1 | **Contracts on paper.** The image format, the OS-call wire format and call numbers, the memory maps, the vectors, the driver table and its structures, the console role, the I/O core's channel messages; constants generated for Action and assembly from one source | Every later phase builds against these |
| 2 | **Toolchain, programs.** `--emit program`, the packer, psim loading images. A program runs at `0x1000` on one psim core with a stand-in stub | A test program loads, runs and exits with its status |
| 3 | **Toolchain, modules and libraries.** Position-independent mode, relocations, exports, imports, the dispatcher, interfaces, driver conformance (13.2, 3–9) | The checks of 13.3 pass in psim |
| 4 | **psim platform.** The ParticleMan cluster file (core 0, the I/O core, three workers), console input, the UDP device, worker reset | A test on core 0 echoes a datagram through the I/O core to a host socket |
| 5 | **The I/O core and StubOS.** The datagram service; StubOS's prompt, variables, `list` and `boot`; reading `PARTICLE.OS` from `thinsrv`, with several reads in flight (6.6) | psim boots a test OS image from a real `thinsrv` on the host |
| 6 | **The kernel's core.** Process table, the worker stub, loading and running a program, `TRAP 0` and `TRAP 1`, the first OS calls, console ownership, `kill` and `kill --force`, fault reports; the throughput test (6.6) | A program prints, reads a file through ThinServer, and exits; a faulting one is reported and its core freed; loading and reading meet the targets of 6.6 |
| 7 | **Modules in core 0.** The module loader, `boot.cfg`, cooperative tasks, `shell.mod` with the built-in commands, `boot.do`, the `particleman` package | psim boots to the shell from `boot.cfg`; the shell can be swapped without rebuilding the OS |
| 8 | **Drivers and ThinServer.** The driver framework and `/device`; `/device/serial` as the console; `thinsrv.mod` (files, then UI, then clock), using ThinServer's additions (10.4, steps 1–8 done) | `ls`, `cat`, `cp`, `rm`, `mv` and `mkdir` work on ThinServer; each process has its own window |
| 9 | **Libraries in workers; `spawn`.** The stub loads imported libraries; `spawn` (CSP layer 5) with channels routed by `CONFIG` | A program using a library runs on a worker; a `spawn`ed farm runs across cores |
| 10 | **The boards.** The Pano G2: the Ethernet MAC, the I/O core, ThinServer boot. The ULX3S: the SD controller and `sd.mod` with FAT32. The `hdl/particleman` package, configuration and make targets (the old proposal's section 9) | Both boards boot to the shell |
| 11 | **Later.** Preemption (with the timer), monitors, pipelines (sequential, then parallel), shell scripting, the ThinServer console and switching to it, discovery, DHCP, the network proxy, a proper executable format, a software MMU and linking loader | One at a time, by need |

Phases 2–4 can overlap: the toolchain and psim are independent. The ThinServer team can take up the proposal at any time, since its work isn't held by Particle's speed goal; phase 8 uses each step as it arrives.

---

## 17. What this replaces

`Documentation/Proposals/Other/ParticleMan.md` stays as the record of its decisions; this document supersedes its plan. `Notes/ParticleManOSThoughts.md` is unchanged.
