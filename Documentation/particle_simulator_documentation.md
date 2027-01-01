# Particle Instruction Simulator & Debugger (`psim`)

`psim` is an instruction-accurate, cycle-counting simulator and interactive debugger (`p4db`) for the Particle processor architecture, written in Dart (`apps/tools/psim`, built into `build/tools/psim` by `make tools`). An Action port (`apps/action_tools/psim`, built into `build/action_tools/psim`) matches it, with `p4db` on `lib/tools/inspect`; ParticleMan's tests and `make particleman-sim` use the Action one by default (`PSIM=build/tools/psim` runs the Dart one; AT-789). It models the 32-bit datapath, the register file with its shadow bank, byte-addressed memory, the streaming FIFO channels, and the direct stride trap vectors.

It runs a single core from a binary image, or several cores together (a *cluster*) described by a JSON file: their FIFO channels routed between cores, a shared memory window, and `MBOX` traps from one core to another.

---

## 1. Command-Line Usage

```bash
# One core
build/tools/psim <binary_file> [options]

# A cluster of cores
build/tools/psim -C <cluster.json> [options]
```

| Option | Parameter | Description |
| :--- | :--- | :--- |
| `binary` | `<path>` | Binary image to load and run on a single core. Without it (and without `-C`), psim starts the debugger with empty memory. |
| `-C`, `--cluster` | `<file.json>` | Run the cluster described by the file (see §3). Not with a binary. |
| `-b`, `--base` | `<addr>` | Load address of the binary (default `0x00000100`, the reset vector). |
| `-d`, `--debug` | — | Start the `p4db` debugger instead of running (§4). |
| `--max-cycles` | `<n>` | Stop after `n` cycles (default 10,000,000). |
| `--no-exit-on-reset` | — | `TRAP 0` jumps to the reset vector like any other trap, instead of ending the run. |
| `--core-stats` | `<core>:<addr>` | Each time core `<core>` (its name in the cluster file) is about to run the instruction at `<addr>`, print every core's cycles so far and how many of them it was busy: `[SIM] stats at worker2 0x00001044: core0 cycles=… busy=…, …`. Busy cycles ran an instruction; the others were stalls (on a channel, an `MBOX` not yet sent, or `WAIT`). Repeatable; a cluster only. ParticleMan's throughput test uses it (phase 6, step 3c). |
| `--core-idle` | `<core>:<start>-<end>` | With `--core-stats`: the instructions core `<core>` runs from `<start>` up to (not at) `<end>` are a polling loop, and are not counted as busy. Repeatable. ParticleMan's throughput test gives it the I/O core's poll loop (phase 6, step 3d). |
| `--profile` | `[<core>:]<file>` | Writes the cycles spent at each instruction to `<file>`, one address and its count a line, in address order. In a cluster, `<core>` names the core (the first when not given), and the file is rewritten every 20 million cycles too, so a run that is stopped still leaves one. `apps/tools/psim/tool/psim_profile.py <file> <listing>` gives them by function, from pasm's listing of the same image (Road to fast Action, step 0). |
| `--registers` | | At the end of a run, prints R1 to R4 (`[SIM] R1 = 0x...`). `make bench-action` reads a benchmark's result from R1. |
| `--console-keys` | — | With console input from a terminal: Ctrl-C, Ctrl-\ and Ctrl-Z reach the core as bytes (3, 28, 26), the terminal's signal keys turned off while psim runs (`stty -isig`, put back after), and Ctrl-] ends psim instead of Ctrl-C. ParticleMan's kill keys (PM-640). (`make particleman-sim` passes your keys through a pipe instead, since phase 7.) Piped input passes every byte through, with or without it. |
| `--console-input` | — | The host's input (typed, or piped in) goes into channel 0, which the program reads with `FIFO.R` (ParticleMan). Piped input goes in as it comes. From a terminal, each key goes in as it is pressed (raw mode; ParticleMan phase 6, step 3), and the program echoes what it wants shown: Enter arrives as a newline (10), and Ctrl-C stops psim. A byte the program writes to channel 0 is then printed only, not also put into its own channel 0. If the input ends while the program waits for it, the run ends with exit 19. Not in the debugger yet. |
| `--load` | `<file>@<addr>` | Also load `file` at `addr`, after the binary (repeatable; single core only). A ParticleMan worker test loads the worker stub as the binary and a program with `--load build/hello.prg@0x1000`. |
| `--no-multiplier` | — | The core has no multiplier: `MULL`, `MULH`, `SMULH`, `MULHSU` (`0x78`–`0x7F`) raise vector 15, as in a core built with `enableMultiplier: false`. |
| `--no-divider` | — | The core has no divider: `DIV`, `MOD`, `SDIV`, `SMOD` raise vector 15 (`enableDivider: false`). |
| `--no-pointer-modes` | — | The core has no pointer modes: those loads and stores raise vector 15, as in a core built with `enablePointerModes: false`. |
| `--no-subword` | — | No byte or halfword loads and stores (vector 15). |
| `--no-shadow-bank` | — | No shadow bank: `XCHG`, `XCHGALL` and `XCHGMOST` raise vector 15. |
| `--no-long-branches` | — | No 2-word PC-relative instructions (`BRA`, `BRA.Z`/`NZ`/`N`/`P`, `RJUMP disp16`, `BEQ`, `BNE`, `LEA`): they raise vector 15. |
| `--no-imm-bextr` | — | No immediate `BEXTR`/`SBEXTR` (`0x8D`): it raises vector 15. |
| `--no-wait-halt` | — | No `WAIT`/`HALT` (`0xEA`/`0xEB`): they raise vector 15. |
| `--no-mbox-receive` | — | The core ignores `MBOX` traps from other cores. In a cluster, set these per core in the cluster file instead (below). |
| `--mem-size` | `<bytes>` | The core's memory (default 131072; a power of two). `CPUINFO TCM_BYTES` reports it. |
| `--clock-khz` | `<kHz>` | What `CPUINFO CLOCK_KHZ` reports (default 25000): psim has no clock of its own. |
| `--core-id` | `<n>` | What `CPUINFO CORE_ID` reports (default 0). |
| `--load-overlap` | — | Report load overlap in `CPUINFO CAPS0` (bit 9). psim doesn't model timing, so nothing else changes. |
| `--wide-fetch` | — | Report wide fetch in `CPUINFO CAPS0` (bit 10). As for `--load-overlap`, nothing else changes. |
| `--fpu32` | — | Enable `XTRA` (`0xF0`) full IEEE 754 binary32 FPU32, `F0`–`F15`, and `FPCSR` (sets `CPUINFO CAPS0` bits 11–12). Cluster JSON key: `"fpu32": true`. In `p4db`, `r` also displays `F0`–`F15` and `FPCSR`. |
| `--fpu32-fma` | — | Enable `FMADD.S` and `FMSUB.S` with single exact rounding (sets `CPUINFO CAPS0` bit 13; implies `--fpu32`). Cluster JSON key: `"fpu32_fma": true`. |

### Exit codes

| Code | Meaning |
| :--- | :--- |
| 0 | The run ended with `TRAP 0` (in a cluster: every core did). |
| 15 | A `TRAP 15` instruction (an out-of-bounds or sentinel trap). |
| 16 | A simulator error: file not found, bad arguments, or a cluster file that cannot be used. |
| 17 | The cycle limit was reached. |
| 18 | The PC ran past the end of memory. |
| 19 | A cluster deadlocked: every running core is waiting on an empty FIFO. |

In a cluster, the exit code is 0 when every core ended with `TRAP 0`; otherwise it is the code of the lowest-numbered core that ended another way.

---

## 2. Simulation Conventions

These are specific to the simulator (see also §5 of `particle_spec.md`):

* **Console**: Channel 0 is the console. `FIFO.W` to channel 0 prints `Rr[7:0]` to stdout (unless a cluster routes channel 0 to another core).
* **Ending a run**: `TRAP 0` ends the run on that core, printing `R1` (unless `--no-exit-on-reset`). `TRAP 15` ends it as an out-of-bounds or sentinel trap (in a cluster, a core with `trap_15_to_vector` goes on at vector 15 instead). Every other trap, including a misaligned access (vector 14), goes to its vector as on hardware. A misaligned load, store or `TAS` changes no register and no memory (not even a pointer update) before taking vector 14, whose R14 is the faulting instruction's address.
* **FIFOs**: Each core has 4 channels of 256 entries; a channel number is taken modulo 4. `FIFO.R` on an empty channel stalls: the PC stays on the instruction, and the stalled cycles count. A write to a full channel is dropped (`FIFO.TRYW` reports it in `R14`).
* **Memory**: 128 KiB per core by default; data addresses wrap within it.
* **Unlisted opcodes** take vector 15 with R14 = their address, as on hardware.
* **R0** always reads 0; writes to it are discarded.
* **Alignment**: misaligned 16- and 32-bit accesses, and an odd PC, raise vector 14 before any state changes.

---

## 3. Clusters

`psim -C <file.json>` runs several cores in lock step: each cycle, every running core executes one instruction, in id order. A core that ends its run stops; the cluster run ends when every core has stopped, the cycle limit is reached, or the cluster deadlocks.

* **FIFO routing**: a core's `fifo_connections.tx` routes each local channel to a receive channel on another core. A write to a routed channel (`FIFO.W`, `FIFO.TRYW`) goes into the target core's channel, where its `FIFO.R`/`FIFO.TRYR` read it. A channel that is not routed stays local, as on a single core. `FIFO.STAT` reports the core's own (receiving) channel.
* **Shared memory**: when `shared_memory_size` is not 0, the window from `shared_memory_base` is the same memory on every core. Loads, stores and `TAS` in it are seen at once by all cores, so `TAS` works as a lock between cores.
* **MBOX** (`Documentation/mbox_design.md`): `MBOX Rr, Imm4` raises trap `Imm4` on the core's default target (in a two-core cluster the other core; otherwise its `mbox_target`), and `MBOX Rr, Rl` on core `Rl[7:0]` with vector `Rl[11:8]` (`0xFF`: every other core). It goes into the target's queue (4 deep, plus one slot for a broadcast) and waits while that is full; the target takes it before its next instruction unless masked (`DI`/`EI`). Taking it sets `EPC` to the interrupted instruction (a stalled one runs again), masks, and leaves R14 and memory alone; the handler loads the value from `0xFFFF_FF04` and the sender from `0xFFFF_FF08`, and `RETI` returns to `EPC` and unmasks. An `MBOX` to a core that has stopped does nothing. With a single core, `MBOX` does nothing.
* **CPUINFO:** gives what the hardware's would for a core built the same way: `TCM_BYTES` is the memory size, `CORE_ID` the core's number, `CLOCK_KHZ` the `--clock-khz` value, `COUNTS` 4 channels of 256 entries and, in a cluster with `"report_cores": true` beside its `topology`, the number of cores (up to the highest `id`; otherwise 0, not said), and `CAPS0` the multiplier and divider (psim always has them) and the features the options leave in. The differential ISA test passes the hardware core's values. Test program `hdl/particle/test/isa/19_cpuinfo.asm`.
* **WAIT and HALT:** `WAIT` stalls the core until an `MBOX` is pending: unmasked it is taken, with `EPC` past the `WAIT`; masked (`DI`) the core goes on after the `WAIT` and the `MBOX` stays queued. A run in which every core still running is in a `WAIT` or an empty `FIFO.R`, with nothing in flight, is a deadlock (exit 19), and the message names each core's `WAIT`. `HALT` stops the core, as `TRAP 0` does (exit 0): on its own the run ends, and in a cluster the core stops and an `MBOX` to it does nothing. Cluster test `wait_halt`.
* **Deadlock**: when every running core is waiting (on an empty FIFO, or to send) and no `MBOX` trap can be taken, nothing can change. psim stops with exit code 19 and names each core and the channel it waits on.

### Cluster file

```json
{
  "shared_memory_base": "0x80000000",
  "shared_memory_size": 4096,
  "cores": [
    {
      "id": 0,
      "name": "producer",
      "mem_size": 131072,
      "binary": "build/producer.bin",
      "base_addr": "0x00000100",
      "initial_registers": { "R13": 0, "SP": "0x00010000" },
      "fifo_connections": {
        "tx": [ { "channel": 1, "target_core": 1, "target_channel": 1 } ]
      }
    },
    {
      "id": 1,
      "name": "consumer",
      "binary": "build/consumer.bin",
      "initial_registers": { "R13": 1 }
    }
  ]
}
```

| Field | Default | Meaning |
| :--- | :--- | :--- |
| `shared_memory_size` | `0` | Bytes of shared memory; `0` for none. |
| `shared_memory_base` | `0x80000000` | Address of the shared window. |
| `cores` | — | The cores, at least one. |
| `id` | its position | The core's number, used by routes, `mbox_target` and the exit code. |
| `name` | `core<id>` | The core's name in messages and the debugger. |
| `mem_size` | `131072` | The core's own memory, in bytes (a power of two). |
| `binary` | none | Binary image to load; a relative path is relative to the cluster file's folder. |
| `base_addr` | `0x00000100` | Where `binary` is loaded. |
| `initial_registers` | none | Starting values: `R0`–`R15` or `SP`. |
| `fifo_connections.tx` | none | Routes: local `channel` (0–3) to `target_channel` (0–3, default the same) on `target_core`. |
| `mbox_target` | the other core of a pair | The core this core's `MBOX` signals. |
| `multiplier`, `divider`, `pointer_modes`, `subword`, `shadow_bank`, `mbox_receive`, `long_branches`, `imm_bextr`, `wait_halt` | `true` | The core's optional features, as the options above: `false` leaves one out. |
| `load_overlap` | `false` | As `--load-overlap`: only what `CPUINFO CAPS0` reports. |
| `wide_fetch` | `false` | As `--wide-fetch`: only what `CPUINFO CAPS0` reports. |
| `clock_khz` | `25000` | As `--clock-khz`. (`CPUINFO CORE_ID` reports the core's `id`.) |
| `trap_15_to_vector` | `false` | `TRAP 15`, a check of the compiler's that failed, goes to vector 15, as on hardware, instead of ending the run on this core. ParticleMan's workers have it: the stub there reports the fault. |
| `udp_device` | none | ParticleMan's UDP device on one of the core's channels (below). |
| `frame_device` | none | ParticleMan's Ethernet frame device on one of the core's channels (below). |
| `spi_flash` | none | ParticleMan's SPI flash port on one of the core's channels (below). |
| `console_input` | `false` | As `--console-input`, for this core (one core at most; its channel 0 not routed). While the input hasn't ended, a cluster whose cores all wait isn't deadlocked: psim waits for the host. |

**`udp_device`** (ParticleMan, `Documentation/ParticleMan/network.md`, 11.2) puts a UDP socket on the host behind one of the core's channels: `{ "channel": 2, "port": 0, "port_file": "...", "dest_core": 0, "dest_channel": 1 }`. `channel` (0–3) is the core's channel (channel 0 is the console otherwise; the ParticleMan I/O core has its MAC there, and a core with the device on channel 0 can't have `console_input`); `port` the port to bind on `127.0.0.1` (0, the default: any free one), and `port_file`, if given, a file psim writes the port into (relative to the cluster file's folder), so a test on the host can find it. What the core writes to the channel is read as messages in the `PmNet` format of `firmware/particleman/abi/particleman_abi.json`: a header word (the payload's bytes in bits 11:0, the kind in 15:12), the remote IPv4 address (its first byte in bits 7:0), a ports word (the remote port in bits 15:0), then the payload's bytes in words, little-endian, the last padded. Each datagram (kind 1) is sent to its remote address and port (a broadcast, `255.255.255.255`, to `127.0.0.1`: the host is the simulation's whole network, PM-629); other kinds are dropped with a warning. A datagram that arrives is put into the channel's queue in the same format, its header for `dest_core` and `dest_channel`, its ports word giving the sender's port and the device's; a long one goes in as the core reads it. A cluster with a UDP device isn't deadlocked while every core waits: psim waits for a datagram from the host instead (a millisecond, then a cycle, at a time), until `--max-cycles`. It isn't in the debugger yet.

**`frame_device`** (ParticleMan, PM-700, `Documentation/ParticleMan/boards.md` 3.3) puts the board's Ethernet behind one of the core's channels, in the frames of the board's MAC, and plays the network: `{ "channel": 0, "port": 0, "port_file": "...", "host_ip": "10.0.2.2", "host_mac": "02:00:00:00:00:02", "pings": 0, "mdio_channel": 2 }`. A frame, either way, is a header word and the frame's bytes (destination address to the end of the payload) after two bytes of padding, four to a word, the first in bits 31:24. The core writes the length (bits 15:0), then ceil((length + 2) / 4) words; a frame for the core comes as a header with the length in bits 15:0 (60 at least: the sender pads) and the words that follow in bits 31:16, ceil((length + 6) / 4), the FCS in the last four bytes, as the MAC gives them. The network is one host, at `host_ip` and `host_mac`: it answers ARP for every address but the asker's own, answers a ping to itself, and carries UDP: a datagram to the host or to a broadcast goes to `127.0.0.1` (the host is the simulation's whole network), one to any other address to that address, from the device's socket (`port`, 0 for any free one; `port_file` as `udp_device`'s). A datagram that arrives at the socket comes to the core as a UDP frame to the core's address (a broadcast until the device knows it) and the port the core last wrote from to that sender's port, its source port the sender's, and its source address the one the core wrote to (127.0.0.1, or another), or the host's. The device learns the core's addresses from what it sends. With `pings` above 0 it pings the core that many times, once it knows its address, one after each reply, and prints each reply (`ping reply from ..., seq n`). With `dhcp`, a list of addresses (`["10.0.2.15"]`), the network has a DHCP server: it gives the core the first address, with the mask 255.255.255.0 and the host as gateway, for `dhcp_lease` seconds (86,400 if not given); it renews an address once, then refuses it and gives the next, and keeps renewing the last; `dhcp_lose`, a list of numbers from 1, names the core's DHCP messages that get lost. Each message is printed (`DHCP: DISCOVER, 10.0.2.15 offered`). With `mdio_channel`, that channel of the core is the board's MDIO port (`hdl/particleman/lib/particleman_mdio.dart`): a word written there is a command (bits 31:30 the operation, 01 write or 10 read; 29:25 the PHY; 24:20 the register; 15:0 the data), and `FIFO.STAT` on it gives the status (bit 31 busy, never in psim; bits 15:0 the data last read). It answers as one PHY at address 1, with a Marvell identifier (0x0141, 0x0CC2) and the link up; any other address reads 0xFFFF. Each write is printed (`MDIO write: PHY 1, register 9 = 0x0000`). The board's MAC address, as the device sees it in what the core sends, is printed when it first shows and whenever it changes (`the board's MAC address is 00:1c:02:70:43:66`). It isn't in the debugger yet.

In a cluster every core is stepped every cycle. A core waiting to read an empty FIFO, or at a WAIT with no MBOX pending, costs psim little: its instruction isn't decoded again until something can change. One core runs at about 18 million cycles a second.

**`spi_flash`** (ParticleMan, PM-698, `Documentation/ParticleMan/boards.md` 3.5) puts the board's SPI flash port on one of the core's channels (1 to 3, not routed): `{ "channel": 3, "image": "factory_block.bin", "at": "0x6c0000", "bytes": 8388608 }`. The flash is `bytes` long (8 MiB if not given), erased (0xFF) but for the file `image` (its path relative to the cluster file), placed from `at`. A word written to the channel is a command, bits 23:0 a byte address; `FIFO.STAT` on it gives the status: bit 31 busy (never in psim), bit 30 always 1 (the port is there), bits 15:0 the two bytes at the address, big-endian, as the board's port (`hdl/particleman/lib/particleman_spi_flash.dart`) gives them.

**`ni_reset`** (top level, ParticleMan, PM-624): `true` gives the cluster the worker reset. A store to `NI_RESET` (`0xFFFF_FF10`) from core 0 resets each core whose bit is set (bit *n*, core *n*; bit 0 is ignored): its memory is cleared and its `binary` loaded again, its registers set to their `initial_registers` and the rest to 0, its channels and MBOX state cleared, and it starts at the reset vector, a halted core too. A store to it from any other core does nothing. Without `ni_reset`, the address is memory, as before. It needs a core 0.

Numbers may be JSON numbers or strings (`"0x80000000"`). Other fields are ignored.

`topology` (at the top of the file) is `"point_to_point_fifo"` (the default: a write goes straight into the target core's FIFO) or `"ring"`: the network on chip of `noc_design.md`, step 2. On a ring:

* The cores form a one-way ring in the order they are listed. A packet moves one router a cycle; a router delivers a packet for its own core and passes the rest on, and its core may put a packet on only when no packet is passing. Routers keep running after their cores stop.
* A write on a routed channel spends a credit (256 to start: the receiver's buffer) and joins the core's injection queue (8 packets). Without a credit the word is dropped, as a `FIFO.W` to a full FIFO is; with the queue full, `FIFO.W` waits and `FIFO.TRYW` returns 0.
* Each word the receiver reads is a credit for the sender, sent back in a `CREDIT` packet once 16 are owed, or sooner when the receiver has nothing else to send. A receiving channel can have only one sender.
* `FIFO.STAT` on a routed channel gives the words held (256 minus the credits, so it counts words in flight and read words not yet credited), full when a write wouldn't be taken (no credit, or the queue is full), and empty when every credit is back.
* A store of a channel number to `0xFFFF_FF00` (the network interface's `FLUSH` register) sends a `FLUSH` on that channel. It follows the words sent before it; the receiver empties that channel's buffer and owes the sender a credit for each word it discarded.
* An `MBOX` is a packet. The receiver answers `ACK`, or `NACK` when its queue is full; the sender keeps its `MBOX` until the answer, sends it again 8 cycles after a `NACK`, and waits with its next `MBOX` until then. A broadcast goes round the ring once (each core takes a copy) and needs no answer.
* A store to `0xFFFF_FF0C` (`NI_CONFIG`) sends a `CONFIG` packet setting one entry of a core's table. The word: bits 31:24 the core (`0xFF`: every core), 23:20 the entry (0 a channel's route, 1 the sender of a channel's input, 2 the default `MBOX` target), 19:16 the channel, 15:8 a core and 3:0 a channel, the new value. A new route gets 256 credits. (In the HDL only an interface built with `configSender`, in Parcore the conductor's, has this register; psim lets any core use it.)
* On the `point_to_point_fifo` topology (PM-631), a store to `NI_CONFIG` takes effect at once, as the packet's arrival does on the ring: entry 0 sets a channel's route, and entry 2 the default `MBOX` target. Entry 1 changes nothing there, as that topology has no credits. Before, such a store did nothing.
* `"two_way_channels": true` (top level, ring only; ParticleMan, PM-631) makes the channels carry words both ways, as on ParticleMan's boards. `FIFO.STAT` on a routed channel then gives the words that have come and "empty" for them, and "full" for a write that wouldn't be taken (the hardware's `NiStatus.both`). Several cores may be routed to one channel, for a `CONFIG` to give to one at a time; the first one listed is its sender at the start. A core's `fifo_connections` may have an `"rx"` list too, `{ "channel": 1, "source_core": 0, "source_channel": 2 }`: who gets that channel's credits at the start, when that core isn't routed to it yet. Credits of an earlier route that come after a `CONFIG` are counted for the new one, as in the hardware (in 9 bits); if a word is lost by it, the run stops with "overflowed".
* The devices and `ni_reset` work on the ring too. A reset core's queues are emptied, what was on its way to it is lost, and its links start again with their credits.
* The run prints the number of packet hops.


`Documentation/cluster_config_example.json` is a working file with every field: after `make test-sim-cluster` has built the programs, `build/tools/psim -C Documentation/cluster_config_example.json` runs it. The cluster tests (`make test-sim-cluster`, part of `make test`) are further examples: `apps/asm/cluster/` has a producer and consumer (`stream.json`), an `MBOX` that interrupts a stalled core (`mbox.json`), a counter in shared memory under a `TAS` lock (`shared.json`), and a deadlock (`deadlock.json`); `MBOX` queueing with masking and `RETI` (`mbox_queue.json`) and `MBOX` to chosen cores and a broadcast (`mbox_any.json`); and on a ring, a stream past a stopped core (`ring_stream.json`), flow control with a slow reader (`ring_flow.json`), `FLUSH` (`ring_flush.json`), the two `MBOX` tests again with `ACK`/`NACK` (`ring_mbox_queue.json`, `ring_mbox_any.json`), and `CONFIG` moving a route and the default `MBOX` target (`ring_config.json`); and `CONFIG` on the point-to-point topology (`p2p_config.json`, the same programs).

---

## 4. Interactive Debugger (`p4db`)

`psim -d` (with a binary or a cluster) stops before the first instruction and gives a prompt. In a cluster, `r`, `m`, `w`, `wh`, `wb`, `b` and `fifo` work on the selected core (marked `*`).

| Command | Arguments | Description |
| :--- | :--- | :--- |
| `s` | `[count]` | Step one cycle (or `count`). In a cluster, every core steps, and each core's PC is shown. |
| `c` | — | Continue until a breakpoint on any core, every core stops, the cycle limit, or (in a cluster) a deadlock. Selects the core that hit the breakpoint. |
| `b` | `<addr>` | Set a breakpoint on the selected core. |
| `r` | — | Show the PC, cycles, `R0`–`R15` and the shadow registers `S0`–`S15`. |
| `m` | `<addr> [count]` | Hex and ASCII dump of `count` bytes (default 16). Addresses in the shared window show shared memory. |
| `w` | `<addr> <v> ...` | Write 32-bit words. |
| `wh` | `<addr> <v> ...` | Write 16-bit halfwords. |
| `wb` | `<addr> <v> ...` | Write bytes. |
| `cores` | — | List the cores: PC, cycles, and `RUNNING`, `STALLED` (with the channel) or `HALTED`. |
| `switch` | `<n>` | Select core `n` (its position, as `cores` lists it). |
| `fifo` | — | The selected core's channels: entries, the head value, `EMPTY`/`FULL`, and where writes are routed. |
| `help` | `[cmd]` | List the commands, or describe one. |
| `q` | — | Quit. |

### Action programs

A program built with `action build --debug` (or `pbuild --debug`) has its debug information beside it: `NAME.dbg` for `NAME.bin`. p4db reads it by itself, also for `--load` and for each core of a cluster. One of another build isn't used, and p4db says so. These commands then work on the selected core, and `s`, `c` and `b` are theirs. The rest of the table above stays; one instruction is `stepi`.

| Command | Description |
| :--- | :--- |
| `step`, `s` `[count]` | To the next line, into a function that is called. |
| `next`, `n` `[count]` | To the next line, over the functions that are called. |
| `out`, `o` | Out of this function, to where it was called. |
| `continue`, `c` | On to a breakpoint, the end, the cycle limit or a deadlock. |
| `break`, `b` `<where>` | A breakpoint at `FILE.act:LINE`, a `LINE` of the file shown, a `FUNCTION` (`strings.toU32`) or `0xADDRESS`. A file is named by its path or the end of it. A line without code gives the next one with code. Alone: the breakpoints. |
| `delete` `[n]` | Forget breakpoint `n`, or all of them. |
| `list`, `l` `[where]` | Ten lines of the source: around here, around a place, or further on. |
| `calls` `[n]` | The calls that led here, the innermost first. With a number: `print`, `locals` and `list` are about that call, until the program goes on. |
| `print`, `p` `<what>` | A variable, or a part of it: `x`, `p.y`, `a[2]`, `a[i].name`, `ages["Ann"]`, `a.len`. A global of a package is `package.name`. |
| `locals` | The function's parameters and variables, each in one line. |
| `stepi`, `si` `[count]` | One instruction. |

* Enter alone repeats a step or a `list`.
* A stop shows the function, the file and the line. The source is read from the folder where psim was started.
* An `inline` function's code is in place of its call. `step` shows its lines, `next` goes over them, and `calls` doesn't list it.
* A line whose loop is on it too, such as `while (a < b) a += 1;`, is one step.
* A variable is shown as Action writes it: `Point p = {x: 1, y: -2}`, `u32 a[] = length 3: {1, 2, 3}`, `Mode mode = RUN`, `Err e = NotFound {line: 12}` or `none`. A reference shows what it refers to, or `empty`; a value of an interface, its own type and fields; a `List`, a `Map` and a `Set`, what is in them.
* `print` shows a long value over several lines, with at most 100 items of an array. `locals` cuts it.
* A variable is there from its declaration to the end of its block. In an `inline` function's code, only that function's own are.
* `print` of a variable at a fixed address (`@`) reads psim's memory, not a device's register. p4db doesn't change variables (`w` writes memory) and doesn't calculate.
* A cluster with a `udp_device`, a `frame_device` or `console_input` can't be run in p4db, so ParticleMan can't.

`make test-p4db` types the sessions in `apps/tools/psim/test/debug` and compares the answers.

## 5. The version in Action

There is a second psim, written in Action: `make test-port-psim` builds it as `build/action_tools/psim`, and checks that it does the same as this one. It takes the same options, has the same debugger, and is 6 to 11 times as fast. ParticleMan's tests and `make particleman-sim` use it; `PSIM=build/tools/psim` gives them this one. On ParticleMan it is the program `psim`. Where the two differ is in [road_to_action_tools.md](road_to_action_tools.md), 7.3.
