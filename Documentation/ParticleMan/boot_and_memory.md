# ParticleMan: Hardware, Boot and Memory

Part of [Road to ParticleMan](../road_to_particleman.md). What ParticleMan assumes of the hardware, how a board boots, and where everything sits in each core's memory.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 3. Hardware the OS assumes

Most of it exists already ([mbox_design.md](../mbox_design.md), [noc_design.md](../noc_design.md)):

* **Channels** routed over the network on chip; `FIFO.R`, `FIFO.W`, `FIFO.TRYR`.
* **`MBOX`** to any core with `MBOX Rr, Rl`, with `EPC`, `RETI`, `DI`/`EI`, a receive queue, and the sender's core in `NI_MBOX_SOURCE`.
* **`CONFIG`**: in ParticleMan, core 0 is the conductor. Its network interface is built with `configSender`, so it can route channels between workers at run time (needed for `spawn` and pipelines).
* **`LEA disp16`** and the other 2-word PC-relative instructions (`RJUMP`, `BRA`): position-independent code. Every ParticleMan core is built with them (`enableLongBranches`).

Still needed (section [14](../road_to_particleman.md#14-hardware-and-psim-work-this-needs) lists them all): a per-core timer (item 410), a sequence bit against duplicate `MBOX` (412), a reset line from core 0 to each worker, the Ethernet MAC on the Pano G2, and the SD-card controller on the ULX3S.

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

To let `PARTICLE.OS` use the same image format as everything else (section [7.2](modules.md#72-one-image-format)), the word at offset 4 of every image is a 2-word branch over the header. StubOS stays as simple as the notes have it, and loaders that understand the header can read it.

On ThinServer, StubOS opens a session, reads the file with `FILE_OPEN` and `FILE_READ` (up to 1,024 bytes a datagram), and closes the session. ThinServer's sandbox rejects absolute paths, so the file is `PARTICLE.OS` at the sandbox root (605; section [9.1](devices_and_files.md#91-the-namespace) places the rest).

---

## 5. Memory maps (proposed)

Particle is byte-addressed; the vector table is at `0x0100` and the zero page below it ([memory_map_and_conventions.md](../memory_map_and_conventions.md)). Sizes below assume the HDL default of 64 KiB for a worker and 128 KiB for core 0 (psim's default for every core).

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
