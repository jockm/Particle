# Road to ParticleMan

ParticleMan is two things: a build of many Particle cores (a "molecule", like MicroRISC4's node, cluster and mega cluster), and the operating system that runs on Particle cores that are not part of a Parcore. This document is about the OS, the changes to Action it needs, and the order to build it in.

It merges three sources:

* `Notes/ParticleManOSThoughts.md`: the current thinking (boot, StubOS, modules, drivers, the device tree, the shell). Where the sources disagree, the notes win, unless this document says otherwise and why.
* `Documentation/Proposals/Other/ParticleMan.md`: the earlier proposal (core 0 as the OS core, process states, `trap 0` and `trap 1`, `kill`, the HDL and build layout). Its agreed decisions are kept (section 2).
* [ThinServer](https://github.com/jockm/ThinServer) (`docs/ARCHITECTURE_AND_PROTOCOL.md`): file and UI serving over UDP, to be extended with time and a network proxy.

MicroRISC4's Mr4OS (`Documentation/mr4os_guide.md` in that repository) is the precedent for the worker stub, the streaming loader, console ownership and the shell commands.

**Priority.** By the working rules, compiler, firmware and OS work waits until Particle runs at 700 MHz or more at 130 nm. This document is the plan for when that work starts. Until then, only agreeing on this document, and the ThinServer protocol work (another repository), go ahead.

Questions continue from the last number used (594): they start at **595**.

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

Variables. The notes have `bootdev` and `ip`. ThinServer also needs the board's own address, so StubOS needs more (question 606):

| Variable | Meaning |
|---|---|
| `bootdev` | The default boot device (`thinsrv` or `sd`) |
| `ip` | ThinServer's IPv4 address |
| `port` | ThinServer's UDP port (default 9000) |
| `myip`, `netmask`, `gateway` | The board's own address, until there is DHCP |
| `mac` | The board's MAC address, if not built in |

Variables are passed on to the OS (they become the start of its environment). Whether they are kept across a power cycle (in SPI flash on the Pano G2) is part of question 606.

### 4.3 Loading the OS

StubOS reads `PARTICLE.OS` from the boot device into memory at `BOOTPOINT`. If the file is missing, it prints an error and returns to the prompt. If the first four bytes are `PART`, it jumps to `BOOTPOINT + 4`; otherwise it prints an error. From here it could be any OS (ParticleMan, Minix, ...).

To let `PARTICLE.OS` use the same image format as everything else (section 7.2), the word at offset 4 of every image is a 2-word branch over the header. StubOS stays as simple as the notes have it, and loaders that understand the header can read it.

On ThinServer, StubOS opens a session, reads the file with `FILE_OPEN` and `FILE_READ` (up to 1,024 bytes a datagram), and closes the session. ThinServer's sandbox rejects absolute paths, so the file is `PARTICLE.OS` at the sandbox root (question 605 places the rest).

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
| `0x0000`–`0x01FF` | Zero page and vectors: StubOS's, then the kernel's (the kernel rewrites them) |
| `0x0200`–`0x1FFF` | StubOS (8 KiB). The kernel may reclaim it (question 600) |
| `0x2000` (`BOOTPOINT`) up | `PARTICLE.OS`: kernel code and data |
| above the kernel | The kernel heap, from which modules are given memory |
| top of memory, down | The kernel stack; each mini program and monitor gets its own stack from the heap |

Core 0 needs more memory than a worker: it holds the kernel, the shell, every driver and monitor, and file and packet buffers. 128 KiB is a reasonable start.

### 5.3 The I/O core

Its firmware, a few receive and send buffers (1,536 bytes each), and the ARP table. 32 KiB should do.

---

## 6. The kernel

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

Particle's vectors are not Mr4OS's: vector 14 is a misaligned access and 15 an undefined opcode, so Mr4OS's "kill with trap 14" can't carry over. Proposed (question 602):

| Vector | On a worker | On core 0 |
|---|---|---|
| 0 | Reset, and `TRAP 0` = exit (decision B) | Reset |
| 1 | `TRAP 1`: an OS call | `TRAP 1`: an OS call from a module running in core 0 (the same API) |
| 2 | `MBOX` from core 0: a reply is ready, or a load command | `MBOX` from a worker or the I/O core: a request is ready |
| 3 | `MBOX` from core 0: stop cooperatively (`kill`) | — |
| 4 | — | The per-core timer, once it exists (410) |
| 5–13 | Free for programs (`TRAP n`), registered with the stub | Free |
| 14, 15 | Faults: reported to core 0 as an exit | Faults: the kernel prints and carries on, or halts |

`kill --force` doesn't use a vector: core 0 asserts the worker's reset (question 601).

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

### 6.5 Console ownership

As Mr4OS: the foreground process gets keyboard input and exclusive output; background processes are muted unless `fg --fgoutput` lets them through. Ctrl-Z sends the foreground to the background; Ctrl-C kills it. In ThinServer's UI, each process gets its own window (section 10.3), so muting matters only on the serial console.

---

## 7. Modules

### 7.1 Kinds

| Kind | Runs | Entry | Example |
|---|---|---|---|
| Mini program | Inside core 0, as a task | `miniMain(args)`; returning ends it | `shell.mod`; a cleaner of `/boot/temp` run periodically |
| Monitor | Inside core 0, as a task, for the life of the system | As a mini program, but expected never to return | A time keeper; a log writer |
| Driver | Inside core 0, called by the kernel | The driver table (section 8) | `thinsrv.mod`, `sd.mod` |
| Library | In core 0, or in a worker beside its program | Its exported functions, through its dispatch stub | A string-formatting library |
| Program (`.prg`, not a module) | Alone on a worker | `main` | User programs |

Monitors are for the smallest essential jobs; anything bigger or needing isolation runs on a worker and can talk to a small monitor in core 0.

### 7.2 One image format

Programs, modules and `PARTICLE.OS` share one format (question 604 is about extensions only):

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
* **Data** is reached with `LEA disp16` (PC-relative, ±32 KiB), since a module's data follows its code in one image. A module is therefore limited to about 64 KiB of code and data together; larger needs a base register (question 597 notes it).
* **Words that hold an address** (a function value in a global or a table, a pointer in a constant initializer) can't be PC-relative. pasm lists them in a **relocation table**, and the loader adds the load address to each. This is the "relocatable data" part: small, and done once at load.
* **No zero page and no vectors.** Those belong to the host (the kernel or the program). `fast` globals and trap handlers in a module are compile errors; a driver that needs an `MBOX` or the timer asks the kernel for it.
* **No heap of its own.** A module's `create` and `destroy` call the host's allocator, through an import (section 7.5).

### 7.4 Dynamic libraries: dispatch

As the notes describe: a library begins with a hidden dispatch stub and a function table. A call to `MyFunc` becomes a call to the library's dispatcher with `MyFunc`'s index; the dispatcher checks the index and jumps through the table:

```assembly
_dispatch:                  ; R12 = index; R14 = return address; R1–R4 and the stack as the function expects
    LDI     R13, EXPORT_COUNT
    LD      R11, R12
    SLT     R11, R13            ; R11 = 1 when index < count (unsigned)
    BRA.Z   R11, bad_index      ; out of range: return an error
    JTBL    R12, 4              ; a table of 2-word BRA, one per export
    BRA     _myfunc
    BRA     _otherfunc
    ...
```

One change from the notes, for question 597: the index goes in **R12** (a scratch register the call clobbers anyway), not as the first argument. With the index as the first argument, every argument would move one register along, a fourth argument would go to the stack, and the library's functions would have to be compiled differently from the same functions linked statically. In R12, a library function is an ordinary Action function.

**Indices are stable.** The compiler keeps each library's export list in a file beside its `action.json` (`<library>.exports`, checked in like `action.sum`): a new export is added at the end; removing or reordering one is an error unless the major version goes up. So a program built against version 1.2 works with 1.5.

### 7.5 Imports and loading

A program or module that imports a library gets an **import table**: one word per library, filled in by the loader with that library's dispatcher address, plus the library's name and the major version wanted. A call is then: load the index into R12, load the dispatcher's address from the import table (with `LEA` and a load), and call through it (`JMP Rn, R14`): about five instructions more than a direct call.

* **In core 0**, the kernel loads each library once and shares it between modules that import it.
* **In a worker**, the stub loads the libraries a program imports, after the program and before the heap, asking core 0 for the files. Each worker has its own copy, since memory isn't shared.
* **The OS itself** is reached the same way by modules in core 0 (the kernel exports its API as a library), and by `TRAP 1` from workers. The `particleman` package (section 13) hides the difference.

The allocator is an import too: every module imports `alloc` from its host, so the same module code works in core 0 and in a worker.

### 7.6 Running mini programs and monitors

Core 0 runs its mini programs and monitors as tasks. To start, cooperatively: the `protokernel` package already gives `task`, `yield` and `waitUntil`, and the shell spends most of its time waiting for input. Preemption needs the per-core timer (410) and is a later step (question 603). The kernel's own loop serves OS-call requests, the I/O core's datagrams, and the console between tasks; a task that never yields stalls all of them, so cooperative tasks must yield in their loops (the compiler can't check that).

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
| 7 | `readentry` | `DeviceHandle, ContainerEntry entry` | `u32 read, DeviceErr` |
| 8 | `delete` | `string name` | `DeviceErr` |
| 9 | `rename` | `string name, string newName` | `DeviceErr` |
| 10 | `meta` | `string name` | `DeviceMetadata, DeviceErr` |
| 11 | `meta` | `DeviceHandle` | `DeviceMetadata, DeviceErr` |
| 12 | `setmeta` | `string name, DeviceMetadata` | `DeviceErr` |
| 13 | `special` | `DeviceSpecialArgs` | `u32 len, DeviceErr` |

Changes from the notes, for question 607:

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

`DeviceMetadata` and `ContainerEntry` are still to be written: at least the type, size, attributes and (where the device has them) times.

### 8.3 Proxy drivers

A driver can stand in front of another. ThinServer does four jobs; its driver can either show four entries itself, or be private (not in `/device`) behind four public proxy drivers. The notes leave both open; the first is less code, the second lets each job be replaced on its own (for example, time from NTP later).

---

## 9. Files, names and configuration

### 9.1 The namespace

| Path | What it is |
|---|---|
| `/boot` | The filesystem booted from (a mount of one of the devices below) |
| `/boot/work` | The user's directory, and default files from the OS |
| `/boot/prog` | Where user programs are searched for |
| `/boot/os` | OS files: logs, configuration, `boot.cfg`, `boot.do` |
| `/boot/temp` | Temporary files, deleted at boot |
| `/device` | Loaded public drivers |
| `/device/thinsrv/files`, `/clock`, `/ui`, `/net` | ThinServer's four jobs |
| `/device/sd` | The SD card, if present |

Names: FAT32 is case-insensitive; ThinServer is case-sensitive. Everything ParticleMan ships is lower case. ThinServer's directory listing carries names of up to 32 bytes; longer names are cut (a ThinServer change, section 10.4).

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

Two things in the notes disagree and need settling (questions 604 and 605): the example names the driver `thinsrv.drv` though drivers are modules (`.mod`), and the text puts modules in `prog/mod` while the example puts them in `os/`.

### 9.3 `boot.do`

A script the shell runs once it has loaded, like `AUTOEXEC.BAT`. Its language is the shell's, so it should keep to what every shell understands.

---

## 10. ThinServer

### 10.1 What it gives today

* IPv4 UDP, port 9000 by default; datagrams of at most 1,024 bytes of payload, with a 12-byte header (version, message type, flags, `session_id`, `seq`, payload length, status).
* An IP allowlist; sessions with idle leases (`SESSION_PING` refreshes one).
* Reliability: `ACK_REQ` makes the receiver send `ACK`; the sender retries; duplicates are suppressed per IP and session.
* Files (`0x40`–`0x4A`): open, close, stat, read and write at an explicit offset (so retries are safe), and a paginated directory list. Paths are relative to a sandbox root.
* UI (`0x10`–`0x3F`): one window per session, tabs, display lists of neutral elements (label, button, toggle, choice, gauge, slider, input, divider, group, log), and events back to the session.
* Every field is unsigned, little-endian, and 16-bit aligned, which suits Particle as well as a 16-bit core.

### 10.2 Who does what

| Layer | Runs on | Does |
|---|---|---|
| Ethernet, ARP, IPv4, UDP | The I/O core | Frames in and out, checksums, ARP, one UDP endpoint per user (core 0, later workers) |
| ThinServer protocol | Core 0, in `thinsrv.mod` | Sessions, sequence numbers, `ACK` and retries, handles, the mapping to the driver table |
| UI elements | The process, through the OS | Display lists built by the program, sent through core 0 |

Where the ThinServer protocol runs is question 598: core 0 is proposed, keeping the I/O core a plain datagram service that the SD card's build doesn't need at all.

### 10.3 Sessions

A session is a window and a set of file handles. Proposed: session `1 + core number`, so the kernel is session 1 (its window is the system console) and worker *n* is session *n* + 1, with its own window. When a process ends, the kernel closes its session, which closes its window and files on the server too.

### 10.4 What ParticleMan needs added to ThinServer

These are changes to the ThinServer repository (question 608). Free opcodes are used; `0x60` is left for the framebuffer layer ThinServer already plans.

| Need | Proposed message | Why |
|---|---|---|
| Delete a file or empty directory | `FILE_DELETE` (`0x4B`) | The driver's `delete`; `rm`, `rmdir`, cleaning `/boot/temp` |
| Rename or move | `FILE_RENAME` (`0x4C`) | The driver's `rename`; `mv` |
| Make a directory | `DIR_CREATE` (`0x4D`) | `open` with a container type; `mkdir` |
| Set attributes | `FILE_SETMETA` (`0x4E`) | The driver's `setmeta` (optional) |
| Names longer than 32 bytes in a listing | A listing flag for long names | Names are cut today |
| Time of day | `TIME_GET` / `TIME_GET_RESP` (`0x50`, `0x51`): seconds since 1970 as `lo`/`hi`, and the host's time-zone offset | `/device/thinsrv/clock` |
| Network proxy | A `0x70` group: open a TCP or UDP connection through the host, send, receive, close | `/device/thinsrv/net` (design later) |
| Discovery | A broadcast `HELLO` the server answers | StubOS finding the server without `ip` (the notes' "one day") |

### 10.5 Limits to remember

* A read is at most about 1,000 bytes a round trip, so loading a 32 KiB program takes about 33 round trips: fine on a LAN, and worth a read-ahead window later.
* The board's IP address must be on the server's allowlist.
* Sessions expire when idle: the kernel pings each open session.

---

## 11. The I/O core

### 11.1 What it does

* **Owns** the Ethernet MAC: on the Pano G2, the Marvell PHY on the board (its reset pin is still unknown, [panog2.md](panog2.md)); in psim, a datagram device (11.2).
* **Runs** ARP (answering, and a small cache), IPv4 (no fragments: ThinServer keeps datagrams under the MTU), ICMP echo (for `ping`), and UDP. DHCP later.
* **Talks** to core 0 over a pair of channels. A message is a UDP datagram with its addresses and ports: one header word for the length and endpoint, then the payload. It raises `MBOX` vector 2 on core 0 when a datagram arrives.
* **Later**, other workers get their own endpoint (question 599): core 0 routes a channel pair from the worker to the I/O core with `CONFIG`, and the worker's UI traffic goes straight to ThinServer. File traffic stays with core 0, which keeps the handles and the policy.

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

(The notes list `pwd` twice; once is meant.) Unlike Mr4OS, naming a program runs it, since the search rules (9.1) say where programs are. Quoting rules for arguments and paths are still open, as in the Particle Computer proposal.

---

## 13. Changes to Action and the tools

### 13.1 What to build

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
| 14 | **psim** loads images (header, relocation), so a module can be tested at two load addresses | Tests of section 13.2 |

### 13.2 How it's checked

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
| Reset of a worker by core 0 | HDL, psim | Not designed (question 601) |
| Console input in psim (the terminal's keys into channel 0) | psim | To check; needed for the prompt and the shell |
| A UDP datagram device in psim, then raw frames | psim | Section 11.2 |
| An Ethernet MAC for the Pano G2's PHY | HDL | Not started; the PHY's reset pin and interface to find |
| An SD-card controller for the ULX3S | HDL | Not started (the old proposal's section 9) |
| A ParticleMan top: core 0, the I/O core, workers, lean cores | HDL | The old proposal's section 9 layout (`hdl/particleman`, `firmware/particleman`, `apps/particleman`) still applies, with the I/O core added |

---

## 15. Open questions

595. **The kernel's language.** Proposed: the kernel and modules in Action; StubOS, the worker stub and the I/O core's firmware in assembly (they are small, and must fit their reserved space).

596. **Are programs position-independent too?** Proposed: no. Each worker's memory is its own, so a fixed base (`0x1000`) is simpler and keeps the zero page. Only modules and libraries are position-independent.

597. **The dispatch index in R12, not the first argument** (section 7.4)? And is 64 KiB enough for one module, or is a base register for larger ones wanted now?

598. **Where the ThinServer protocol runs.** Proposed: core 0 (`thinsrv.mod`), with the I/O core a plain datagram service.

599. **Workers' own network endpoints.** Proposed: later. First everything goes through core 0; then UI traffic can go straight from a worker to the I/O core.

600. **StubOS after boot.** Keep it in core 0's memory (so the kernel can reuse its network-boot code, or return to the prompt on a fatal error), or reclaim its 8 KiB?

601. **Force-kill.** Proposed: a reset line from core 0 to each worker (a register in core 0's I/O space; in psim, a cluster device). Cooperative `kill` stays an `MBOX` to vector 3.

602. **The vectors of section 6.2.** In particular, `TRAP 1` keeps vector 1 and `MBOX` notifications move to vector 2, as the old proposal proposed.

603. **Scheduling in core 0.** Proposed: cooperative tasks (`protokernel`) first; preemption after the per-core timer.

604. **File extensions.** One extension, `.mod`, for every module (the kind is in the header), as the notes' text says? Or `.drv` for drivers and `.lib` for libraries, as the `boot.cfg` example suggests?

605. **Where modules live.** OS modules (the shell, drivers, monitors) in `/boot/os` and user modules and libraries in `/boot/prog/mod`? And `PARTICLE.OS` at the root of the boot device?

606. **Network settings.** The variables of section 4.2; where the MAC address comes from on the Pano G2; and whether StubOS keeps its variables in SPI flash.

607. **The driver table changes** of section 8.1, and what `DeviceMetadata` and `ContainerEntry` hold.

608. **The ThinServer additions** of section 10.4, and in which order.

609. **Sessions:** `1 + core number`, the kernel's window being the system console (section 10.3)?

---

## 16. Plan of action

Each phase ends with something that runs and is tested. Phases 1–8 are in psim; 9 and 10 are the boards.

| Phase | Work | Done when |
|---|---|---|
| 0 | **Agree.** Answer 595–609; update this document | No open question blocks phase 1 |
| 1 | **Contracts on paper.** The image format, the OS-call wire format and call numbers, the memory maps, the vectors, the driver table and its structures, the I/O core's channel messages; constants generated for Action and assembly from one source | Every later phase builds against these |
| 2 | **Toolchain, programs.** `--emit program`, the packer, psim loading images. A program runs at `0x1000` on one psim core with a stand-in stub | A test program loads, runs and exits with its status |
| 3 | **Toolchain, modules and libraries.** Position-independent mode, relocations, exports, imports, the dispatcher, interfaces, driver conformance (13.1, 3–9) | The checks of 13.2 pass in psim |
| 4 | **psim platform.** The ParticleMan cluster file (core 0, the I/O core, three workers), console input, the UDP device, worker reset | A test on core 0 echoes a datagram through the I/O core to a host socket |
| 5 | **The I/O core and StubOS.** The datagram service; StubOS's prompt, variables, `list` and `boot`; reading `PARTICLE.OS` from `thinsrv` | psim boots a test OS image from a real `thinsrv` on the host |
| 6 | **The kernel's core.** Process table, the worker stub, loading and running a program, `TRAP 0` and `TRAP 1`, the first OS calls, console ownership, `kill` and `kill --force`, fault reports | A program prints, reads a file through ThinServer, and exits; a faulting one is reported and its core freed |
| 7 | **Modules in core 0.** The module loader, `boot.cfg`, cooperative tasks, `shell.mod` with the built-in commands, `boot.do`, the `particleman` package | psim boots to the shell from `boot.cfg`; the shell can be swapped without rebuilding the OS |
| 8 | **Drivers and ThinServer.** The driver framework and `/device`; `thinsrv.mod` (files, then UI, then clock); the ThinServer additions (10.4) in its repository | `ls`, `cp`, `mv`, `rm`, `mkdir` work on ThinServer; each process has its own window |
| 9 | **Libraries in workers; `spawn`.** The stub loads imported libraries; `spawn` (CSP layer 5) with channels routed by `CONFIG` | A program using a library runs on a worker; a `spawn`ed farm runs across cores |
| 10 | **The boards.** The Pano G2: the Ethernet MAC, the I/O core, ThinServer boot. The ULX3S: the SD controller and `sd.mod` with FAT32. The `hdl/particleman` package, configuration and make targets (the old proposal's section 9) | Both boards boot to the shell |
| 11 | **Later.** Preemption (with the timer), monitors, pipelines (sequential, then parallel), shell scripting, discovery, DHCP, the network proxy, a software MMU and linking loader | One at a time, by need |

Phases 2–4 can overlap: the toolchain and psim are independent. Phase 8's ThinServer additions can be done in the ThinServer repository at any time, since that work isn't held by Particle's speed goal.

---

## 17. What this replaces

`Documentation/Proposals/Other/ParticleMan.md` stays as the record of its decisions; this document supersedes its plan. `Notes/ParticleManOSThoughts.md` is unchanged.
