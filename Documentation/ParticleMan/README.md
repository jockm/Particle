# ParticleMan

ParticleMan is two things: a build of many Particle cores (a "molecule", like MicroRISC4's node, cluster and mega cluster), and the operating system that runs on Particle cores that are not part of a Parcore. These documents are about the OS and the changes to Action it needed.

| To find | Read |
|---|---|
| The current step, and the next ones | [ACTIVE.md](../ACTIVE.md) and [ROADMAP.md](../ROADMAP.md) |
| What was decided, and why | [decisions.md](../decisions.md) |
| How it was built: the phases and their steps | [Road to ParticleMan](../Archived/road_to_particleman.md), which is finished and archived |

## The documents

The design is in these documents; sections are numbered across all of them, so a number such as 6.5 names one place.

| Document | Sections | Covers |
|---|---|---|
| [Hardware, Boot and Memory](boot_and_memory.md) | 3, 4, 5 | What ParticleMan assumes of the hardware, how a board boots, and where everything sits in each core's memory. |
| [The Kernel](kernel.md) | 6 | Processes, traps and vectors, OS calls, loading programs, the console, and moving data quickly. |
| [Modules and Dynamic Libraries](modules.md) | 7 | The kinds of module, the image format, position independence, and how library calls are dispatched and linked. |
| [Drivers, Devices and Files](devices_and_files.md) | 8, 9 | The driver table, its data structures, the device tree, the file namespace, and the boot configuration. |
| [ThinServer and the I/O Core](network.md) | 10, 11 | What ThinServer provides, how ParticleMan uses it, and the I/O core that carries its datagrams. |
| [The Shell](shell.md) | 12 | The shell module and its built-in commands. |
| [Standard Programs](programs.md) | — | The programs that come with ParticleMan, where their sources go, how to add one, how to debug one, and how to add files to the boot tree. |
| [Writing UI Programs](ui_programs.md) | — | How to write a program with a window: its elements, its events, and examples. |
| [Changes to Action and the Tools](toolchain.md) | 13 | Naming, the new compiler outputs and modes, the image packer, and how the changes are checked. |
| [What is Missing](missing.md) | — | What the OS can't do yet, or does poorly: the list for the next roadmap. |
| [Contracts](contracts.md) | — | The binary contracts (phase 1): memory, vectors, how a worker talks to core 0, loading, the image format, the I/O core's messages, throughput targets. |
| [ABI Constants](abi_constants.md) | — | Every number of the contracts, generated from `firmware/particleman/abi/particleman_abi.json`. |

## 1. Summary

* **Core 0** runs the OS. At reset it runs **StubOS**, a small boot loader with a prompt, which loads `PARTICLE.OS` from a boot device and jumps to it.
* **The I/O core** owns the Ethernet MAC and runs ARP, IPv4 and UDP. Core 0 talks to ThinServer through it over channels. (Agreed: a dedicated I/O core, not a driver in core 0 and not a hardware offload.)
* **Worker cores** each run one program at a time. Each holds a small resident **worker stub** that loads programs and libraries into its own memory and forwards OS calls to core 0.
* **Modules** are self-relocating code blocks that core 0 loads without rebuilding the OS: mini programs (the shell is one), monitors (daemons), drivers, and dynamic libraries. Dynamic libraries can also be loaded into a worker's memory for its program; the OS has them first.
* **Drivers** answer a fixed table of entry points and appear in a device tree (`/device/...`). ThinServer's driver gives files, UI, time and a network proxy.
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
