# ParticleMan: Hardware, Boot and Memory

Part of [ParticleMan](README.md). What ParticleMan assumes of the hardware, how a board boots, and where everything sits in each core's memory.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 3. Hardware the OS assumes

Most of it exists already ([mbox_design.md](../mbox_design.md), [noc_design.md](../noc_design.md)):

* **Channels** routed over the network on chip; `FIFO.R`, `FIFO.W`, `FIFO.TRYR`.
* **`MBOX`** to any core with `MBOX Rr, Rl`, with `EPC`, `RETI`, `DI`/`EI`, a receive queue, and the sender's core in `NI_MBOX_SOURCE`.
* **`CONFIG`**: in ParticleMan, core 0 is the conductor. Its network interface is built with `configSender`, so it can route channels between workers at run time (needed for `spawn` and pipelines).
* **`LEA disp16`** and the other 2-word PC-relative instructions (`RJUMP`, `BRA`): position-independent code. Every ParticleMan core is built with them (`enableLongBranches`).

Still needed ([ROADMAP.md](../ROADMAP.md) lists what is left): a per-core timer (item 410), a sequence bit against duplicate `MBOX` (412), a reset line from core 0 to each worker, the Ethernet MAC on the Pano G2, and the SD-card controller on the ULX3S.

---

## 4. Boot

### 4.1 What runs at reset

Every core starts from its memory's initial contents: the bitstream's block RAM on an FPGA, or on the Pano G2 its boot image, which the hardware copies from a small ROM into the bottom of the core's DRAM region before the core starts (618); the cluster file's `binary` in psim:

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
| `list` | Lists the boot devices, then every ThinServer on the network that answers, with its address and name (PM-733) |
| `boot [device]` | Boots from the device, or from `bootdev` |

Variables. The notes have `bootdev` and `ip`. ThinServer also needs the board's own address, so StubOS has more (606):

| Variable | Meaning |
|---|---|
| `bootdev` | The default boot device (`thinsrv` or `sd`) |
| `ip` | ThinServer's IPv4 address |
| `port` | ThinServer's UDP port (default 9000) |
| `myip`, `netmask`, `gateway` | The board's own address. Not set, the I/O core gets them by DHCP (PM-734); with `myip` set, DHCP isn't used |
| `mac` | The board's MAC address, `xx:xx:xx:xx:xx:xx`: StubOS sets it at reset from the board's factory address when it can read one and `mac` isn't set (PM-697); not set, the I/O core's built-in address |

Variables are passed on to the OS (they become the start of its environment). The Pano G2's MAC address comes from its factory data block in the SPI flash, read through core 0's SPI flash port ([boards.md, 3.5](boards.md#35-the-factory-mac-address-step-2-fifth-part-pm-697-pm-698)). Whether StubOS keeps its variables across a power cycle (in SPI flash) is still open; psim doesn't need it.

As built (phase 5, step 3): `firmware/particleman/stubos/stubos.asm`, in assembly (595). At reset it prints its banner and counts down about 2 seconds (from `CPUINFO CLOCK_KHZ`); any key stops the countdown (Enter is dropped, any other key starts the command line), otherwise it boots `bootdev`, and if that fails it gives the prompt, `stubos> `. Lines are edited with Backspace or DEL. `set key=value` with an empty value removes the variable. The boot devices are `thinsrv` (phase 5, step 4) and `mem`, the image already at `PmBootPoint` (PM-627). The variables are at `PmStubOsEnvBase`, as the OS's environment (PM-628). StubOS's stack and its 128-byte command line are just below them. In psim, run it with `--console-input`, and a `--max-cycles` above 50,000,000 if the countdown should run out at the default 25 MHz (or a lower `--clock-khz`); `make test-particleman-stubos` is the example.

### 4.3 Loading the OS

StubOS reads `PARTICLE.OS` from the boot device into memory at `BOOTPOINT`. If the file is missing, it prints an error and returns to the prompt. If the first four bytes are `PART`, it jumps to `BOOTPOINT + 4`; otherwise it prints an error. From here it could be any OS (ParticleMan, Minix, ...).

To let `PARTICLE.OS` use the same image format as everything else (section [7.2](modules.md#72-one-image-format)), the word at offset 4 of every image is a 2-word branch over the header. StubOS stays as simple as the notes have it, and loaders that understand the header can read it.

On ThinServer, StubOS opens a session, reads the file with `FILE_OPEN` and `FILE_READ` (up to 1,024 bytes a datagram), and closes the session. ThinServer's sandbox rejects absolute paths, so the file is `PARTICLE.OS` at the sandbox root (605; section [9.1](devices_and_files.md#91-the-namespace) places the rest).

As built (phase 5, step 4): `boot thinsrv` (`firmware/particleman/stubos/thinsrv_client.inc`) goes through the I/O core. StubOS sends it a Config from `myip`, `netmask`, `gateway` and `mac` (0 when not set) and waits for the board's address (phase 12.5, below), then finds the server (PM-629): at `ip` if it is set, otherwise by a broadcast to `port`, after which `ip` is set to the server that answered. It opens its session (`session_id` 1, titled `StubOS`), opens `PARTICLE.OS` for reading, checks that it fits below the top of memory with 4 KB to spare, and reads it with `FILE_READ`s of 1,008 bytes (ThinServer's largest), 4 in flight; answers may come in any order and are matched by offset. A request with no answer in 500 ms is sent again, with the same `seq` (ThinServer answers a repeat with its first answer), up to 6 times. Then `FILE_CLOSE`, `SESSION_CLOSE`, and the jump. StubOS polls its channel and drops the I/O core's notifications (vector 2). In psim: `make test-particleman-boot THINSRV=<path to thinsrv>`, or by hand with `apps/particleman/thinsrv/thinsrv.toml` (its comment says how).

As built (phase 12.5): **the address and discovery.** Without `myip`, the I/O core gets the board's address by DHCP ([network.md, 11.1](network.md#111-what-it-does)), and StubOS waits for the Status that has it, up to 10 seconds (PM-735). It prints `the board's address (DHCP): 192.168.0.200`, or that no DHCP server answered, and then gives its prompt, where `myip` can be set or `boot` tried again. So a board that is switched on boots to the shell with nothing typed: the full system's bitstream has StubOS with `bootdev=thinsrv` (`PM_PANO_BOOT`; `mem`, the kernel test in the bitstream, for the designs without DDR2, and before phase 12.5 for all of them). `list` also sends a `SERVER_HELLO` to every ThinServer on `port` and shows the address and name of each that answers within a second (PM-733); booting still takes the first to answer, and `set ip=...` chooses another. StubOS takes as an answer only a message with `IS_REPLY` (PM-718: a message ThinServer sends by itself may have a request's `seq`), from the server it is talking to; a `SERVER_HELLO` has `seq` 0, which no request in a session has, so a second server's late answer isn't taken for the session's. `make test-particleman-dhcp` tests all of it, with a network in psim that gives an address, loses messages, renews, refuses, or has no DHCP server. The code and data of StubOS end at about `0x1750`, and its stack, some tens of bytes, goes down from `0x1800`: there is little room left there.

---

## 5. Memory maps (proposed)

Particle is byte-addressed; the vector table is at `0x0100` and the zero page below it ([memory_map_and_conventions.md](../memory_map_and_conventions.md)). The maps in 5.1 and 5.2 hold wherever a core's memory is: on the Pano G2 the core's private DRAM region, which starts at `0x00000000` ([5.4](#54-memory-on-the-pano-g2), 618), or block RAM on a board without DRAM. Only the top of memory moves: the stack starts at `CPUINFO TCM_BYTES`, the size of the core's memory.

**How much memory each core has (PM-652):** an equal share of the board's memory, for core 0 and every worker alike: 128 MB and 16 cores give each 8 MB, 32 cores 4 MB, 128 cores 1 MB. On the Pano G2, with 9 cores on DRAM (PM-710), each keeps 8 MB. The I/O core is the exception: 8 KiB of block RAM and no DRAM (616). Nothing in ParticleMan assumes a size: the kernel, StubOS and the stub take theirs from `CPUINFO TCM_BYTES`. The OS should stay as small as is reasonable, but isn't held to an artificial limit, so that it can grow (more peripherals, more drivers of its own). psim's ParticleMan cluster files give each core 8 MB, the Pano G2 rev C's share, and the I/O core 8 KiB. A board with only block RAM can't give core 0 megabytes; there core 0 needs a larger share than a worker: the kernel and the shell take about 120 KiB of it (phase 7). Until phase 7 these maps assumed the HDL's defaults, 64 KiB for a worker and 128 KiB for core 0, which is also psim's default for a core not given a size.

### 5.1 Worker cores

| Address | Contents |
|---|---|
| `0x0000`–`0x0027` | The stub's zero page: its state, the startup marker (decision B), the request sequence number, `HeapStart`, where the loader says the program's heap starts, past any libraries (620), and the stop words (643) |
| `0x0028`–`0x00F3` | The program's zero page (`fast` globals) |
| `0x00F4`–`0x00FF` | Trap words, as today |
| `0x0100`–`0x01FF` | Vectors: owned by the stub |
| `0x0200`–`0x0FFF` | The worker stub: loader, relocator, `trap 1` bridge, fault reporter, the program's trap-handler table. From `0x0900` to `0x0EFF`, when a program is debugged: the debugger's part, its registers, buffer and stack ([kernel.md, 6.7](kernel.md#67-debugging-a-program)) |
| `0x1000` up | The program image, then its BSS, then the libraries it imports, then the heap |
| top of memory, down | The stack |

A program doesn't bring a vector table: the stub owns the vectors, and a program that wants a trap handler registers it with the stub, which jumps to it from its vector. Libraries are loaded before the program starts, so the heap begins after the last one and the existing allocator works unchanged (`__image_end` becomes "the end of everything loaded").

### 5.2 Core 0

| Address | Contents |
|---|---|
| `0x0000`–`0x01FF` | Zero page and vectors: StubOS's, then the kernel's. The kernel rewrites every vector except vector 0, which stays StubOS's, so a reset always comes back through StubOS (which can boot again at once, or stop at its prompt). The kernel's startup keeps StubOS's vectors 1 to 15 first, and a return from its `main` puts them back before the `TRAP 0` (PM-704: `reboot`), so StubOS's own handlers are the ones in place while it loads the next OS |
| `0x0200`–`0x1FFF` | StubOS (8 KiB). It stays after boot (600), so a reset or a fatal error returns to its prompt cleanly, and the kernel can reuse its network-boot code |
| `0x2000` (`BOOTPOINT`) up | `PARTICLE.OS`: kernel code and data |
| above the kernel | The kernel heap, from which modules are given memory |
| top of memory, down | The kernel stack; each mini program and monitor gets its own stack from the heap |

Core 0 holds the kernel, the shell, every driver and monitor, and file and packet buffers. It has the same share as a worker (PM-652, above); a board with only block RAM must give it more.

As built (phase 7, step 2): the kernel heap is the runtime's allocator (`lib/alloc.asm`), from the end of the kernel's BSS up to 8 KiB below the top of memory (`KStackBytes` in `kernel_hw.asm`), which is left to the kernel's stack. The kernel calls the allocator only when the first free chunk that fits, or its break moved up, stays below that limit, so the break never passes it. A task takes two blocks from it: its image with its BSS, and its stack (the image's `StackBytes`, or 4 KiB when that is 0), with a guard word at the bottom that the kernel checks each time the task gives way. A module's own allocations (its `host` import) come from the same heap. Phase 7, step 3's kernel is about 72 KiB of image and 24 KiB of BSS, and the shell about 14 KiB with its 4 KiB stack, so 128 KiB left room for the shell alone; this is what led to PM-652. With 8 MB the heap is about 8 MB.

### 5.3 The I/O core

The I/O core is built as small as it can be (616), so that the chip's logic goes to general-purpose cores. It uses **8 KiB of block RAM and no DRAM**: its firmware (ARP, IPv4, UDP and ICMP echo, in assembly) and the ARP table. It stores no frames: it passes each one through, a word at a time, between the MAC and core 0 ([network.md, 11.1](network.md#111-what-it-does)). Its configuration, after Parcore's conductor, the leanest core so far:

| Option | Setting | Why |
|---|---|---|
| `tcmSizeBytes` | 8 KiB (4 block RAMs) | Firmware and the ARP table only |
| `fifoChannels` | 2 | Channel 0: the MAC. Channel 1: core 0 (`PmChanIoCore0`) |
| `enablePointerModes`, `enableSubword` | On | The copy loop (post-increment) and header fields: they meet the 4-cycles-a-word target (contracts.md) |
| `enableMultiplier`, `enableDivider` | Off | Never used: a DSP slice and the divider's logic saved |
| `enableShadowBank`, `enableMboxReceive`, `enableWaitHalt` | Off | It takes no traps and polls its two channels. It still sends `MBOX` to core 0 |
| `enableLongBranches`, `enableImmBextr`, `enableWideFetch` | Off | Its firmware is small, assembled with `--no-long-branches`, as the conductor's is |
| Both UARTs, writable routing tables | Off | Core 0 owns the console and does the routing |

The MAC beside it has its own small frame buffer (about 2 block RAMs), and the link runs at **100 Mbit/s** (616): a smaller MAC, clocked from the PHY's 25 MHz, and still far more than the cores can use.

### 5.4 Memory on the Pano G2

The Pano G2 has 128 MB of DRAM on two of the FPGA's memory controllers, and 536 KB of block RAM. Block RAM is too little for many cores with useful memory, so on the board (615, 617):

* **Every core but the I/O core runs from DRAM**, through an instruction cache and a data cache in block RAM (about 4 KiB each). Block RAM holds only the caches and what is inside the core; none of it is in a core's addresses (618).
* **The region starts at `0x00000000`** in every core (8 MB on rev C), so the memory map is the one of 5.1 and 5.2: the zero page and vectors at the bottom, the stub (or StubOS) at `0x0200`, programs at `PmWorkerProgramBase`. `CPUINFO TCM_BYTES` gives the region's size, and the stack starts there (618).
* **At reset, the hardware copies the core's boot image** (the worker stub, or StubOS on core 0) from a small ROM into the bottom of its region, then lets the core start; a worker reset (601) copies it again. Nothing else could put it there, since no other core can reach the region (618).
* **psim is already the same machine:** `--mem-size 8388608` gives a core 8 MB from `0x00000000`. The one difference is time: a trap's first fetch of its vector can miss in the cache, which matters to the speed line, not to ParticleMan.
* **Each core's DRAM region is private.** The hardware fixes its place and size when the FPGA is built; software can't change it. No core can reach another's region, core 0 included: with no MMU, anything else would let one program corrupt another (617).
* **So the caches need no coherence:** nothing is shared.
* **Programs are still loaded over channels,** as in Mr4OS: core 0 sends the image, and the worker's stub writes it into its own region (kernel.md, 6.4). ParticleMan stays a system of cores that share nothing and talk only through channels (CSP); kernel.md, 6.6 is how that stays fast.

**Later: an MMU.** Each core may have an MMU as an option, giving it a 4 GB address space of its own, a guaranteed slice of DRAM, and virtual memory. Until then every core gets a slice of the same size, none overlapping. The design keeps room for it: between a core and its caches one step turns the core's address into a DRAM address (today, the slice's base added), which an MMU replaces; the caches use DRAM addresses ([boards.md, 3.6](boards.md#36-ddr2-and-the-caches-step-3)).

**How many cores (PM-710, replacing 615's estimate).** With caches, logic (LUTs) is the limit, not block RAM. The rev C board's XC6SLX100 has 63,288 LUTs. Synthesized (18 December 2026; [boards.md, 3.6](boards.md#36-ddr2-and-the-caches-step-3)): a worker's core is 3,543 LUTs, 4,439 with its caches, and about 5,200 with its ring stop, not the 3,000 estimated before. So:

| Board | Workers | Cores in all | DRAM per core |
|---|---|---|---|
| Rev C (XC6SLX100) | 8 (7 if 8 won't build) | 10 (with core 0 and the I/O core) | 8 MB |

Each worker has the whole ISA. More cores would need fewer LUTs per core, which can come later.
