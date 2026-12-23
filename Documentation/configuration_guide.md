# Particle Configuration & Synthesis Guide

This guide covers configuring the Particle core through `CpuConfig`, generating synthesizable SystemVerilog, synthesizing it for the Lattice ECP5 (ULX3S board), and the VS Code tasks that run these steps.

---

## Your own settings (`local.mk`)

The Makefile reads `local.mk`, if there is one, before its own defaults (PM-655): settings for your checkout and machine, so you needn't give them on every command line. Make it from the template, which lists every setting, all commented out:

```sh
cp local.mk.example local.mk
```

Then uncomment and change what you need, as make assignments: `THINSRV = ../ThinServer/target/debug/thinsrv` (the ThinServer the ParticleMan tests and `make particleman-sim` run), the tools' paths (`DART`, `PYTHON`, `VERILATOR`, `YOSYS`, `OPENFPGALOADER`, ...), the Pano G2's (`PANO_HOST`, `PANO_ISE`, `PANO_DIR`, `PANO_PORT`) and Parcore's console port (`PMON_PORT`). A setting on the command line, `make NAME=value`, still replaces it. `local.mk` is in `.gitignore`; each worktree reads its own, so copy it (or link to one) in each.

## Core Configuration (`CpuConfig`)

The configuration is declared in `hdl/particle/lib/cpu_config.dart` and passed to `ParticleCpuCore` (and to the board top level, `ParticleSingleCoreTop`):

| Field | Default | Meaning |
|---|---|---|
| `trapTableBase` | `0x00000100` | Base address of the direct stride trap vector table |
| `trapStrideBytes` | `16` | Bytes per trap vector slot (8 instructions) |
| `fifoChannels` | `4` | Number of point-to-point streaming FIFO channels |
| `fifoDepth` | `256` | Depth of each FIFO channel, in 32-bit words |
| `coreId` | `0` | The core's identifier in multi-core topologies |
| `enableMultiplier` | `true` | Include the DSP multiplier (2 cycles). When `false`, the multiply opcodes take the illegal-opcode trap (vector 15) |
| `enableDivider` | `true` | Include the divider (34 cycles per divide). When `false`, the divide and remainder opcodes take the illegal-opcode trap (vector 15) |
| `enablePointerModes` | `true` | The loads and stores that pre/post increment or decrement their pointer register (modes 1–4 and 6–9 of `LD8`/`ST8`/`LD16`/`ST16`/`LD32`/`ST32`). When `false` they take the illegal-opcode trap (vector 15). |
| `enableSubword` | `true` | Byte and halfword loads and stores (`LD8`, `ST8`, `LD16`, `ST16`, every mode). When `false` they take vector 15. |
| `enableMboxReceive` | `true` | Taking `MBOX` traps from other cores. When `false` an incoming strobe is ignored; the core can still send. |
| `enableShadowBank` | `true` | The shadow registers S1–S15. When `false` `XCHG`, `XCHGALL` and `XCHGMOST` take vector 15, and the register file has one LUT-RAM bank. Firmware for such a core defines `NO_SHADOW_BANK` before including `lib/vectors.inc` (see that file). |
| `enableLoadOverlap` | `false` | The instruction after a load (or `TAS` or `MUL`) may run while the load's data is written, when it doesn't use the load's register: a load takes one cycle instead of two. The register file gets a second LUT-RAM write port (its two banks), so it needs `enableShadowBank` `false`. Costs LUTs and clock speed: on Parcore's cores 0 and 1 it saved about as much time as the slower clock lost, so Parcore leaves it off for now (472). See *Registers* in [hdl_architecture.md](hdl_architecture.md). |
| `enableWideFetch` | `false` | Fetch reads two halfwords a cycle from the memory's two banks, so `LDI`, `LDIS`, `LEA`, the 2-word branches and the immediate `BEXTR` take one cycle instead of two. The core then needs the memory's next halfword (`memPortARDataNext`, from `ParticleBlockRamTdp` with `wideA: true`), and gives bank 0's address (`memPortABank0Addr`, to the memory's `addrA0`). On in Parcore's cores and the conductor, and in `ParticleSingleCoreTop` (the ULX3S and Pano G2 builds). See *Wide fetch* in [hdl_architecture.md](hdl_architecture.md). |
| `tcmSizeBytes` | `65536` | On-chip tightly coupled block RAM, in bytes (64 KiB). In `ParticleGhzCore`, the data memory |
| `imemBytes` | `4096` | `ParticleGhzCore` only (road_to_ghz.md step B): its instruction memory, addresses 0 to `imemBytes - 1`. Code runs from the window `trapTableBase` to `imemBytes - 1`, and a fetch outside it takes vector 14; loads and stores in the window go to the instruction memory (the fetch waits a cycle; a store there refetches only when it hits code already fetched). A power of two |
| `mmioBaseAddr` | `0xF0000000` | Base address of the memory-mapped I/O and external memory window |
| `enableUlx3sFtdiUart` | `true` | Include the ULX3S on-board FTDI UART (not used by `ParticleSingleCoreTop`, which always has it) |
| `ulx3sUartFifoChannel` | `0` | FIFO channel of the FTDI UART (not used: `ParticleSingleCoreTop` puts it on channel 0) |
| `systemClockHz` | `25000000` | The core's clock: what `CPUINFO CLOCK_KHZ` reports (in kHz), and what the board designs work the UART baud divisors out from. `withClockHz(hz)` gives a copy of a configuration with another clock (Parcore's top does that for each core). `ParticleSingleCoreTop` defaults to 35 MHz (the ULX3S's PLL); the Pano G2 builds give 25 MHz |
| `systemCores` | `0` | The number of cores in the system, counted up to the highest core number: what `CPUINFO COUNTS` reports in bits 23:16. 0 means it isn't said. ParticleMan's designs give it, and its kernel finds its workers with it (PM-739) |
| `enableAuxGpioUart` | `true` | Include the auxiliary UART on the GPIO header pins (not used by `ParticleSingleCoreTop`, which always has it) |
| `auxUartFifoChannel` | `1` | FIFO channel of the auxiliary UART (not used: `ParticleSingleCoreTop` puts it on channel 1) |
| `auxUartDefaultBaud` | `115200` | Baud rate of the auxiliary UART. The core has no MMIO bus yet, so it can't be changed at run time |

See `hdl_architecture.md` for what the hardware implements today.

---

## Generating SystemVerilog

Each design has a `make` target, run from the repository root. Each fetches the hardware's Dart dependencies first (`make setup`).

| Command | Output | Design |
|---|---|---|
| `make generate-particle` | `hdl/particle/particle_top.sv` | The bare Particle core (`particle_cpu_core`): no memory, peripherals or pins. For simulation and for building into other designs. |
| `make generate-parcore` | `hdl/parcore/parcore_top.sv` | The Parcore RISC-V emulation cluster (see `parcore_architecture.md`). |
| `make generate-ulx3s` | `build/ulx3s/particle_ulx3s.sv`, `program_bank0.hex`, `program_bank1.hex` | The ULX3S board design (`ulx3s_board`), with a program in its block RAM. See *The ULX3S Board* below. |
| `make generate` | `particle_top.sv` and `parcore_top.sv` | |

The generators are Dart programs (`hdl/particle/bin/generate.dart`, `generate_ulx3s.dart`, and `hdl/parcore/bin/generate_parcore.dart`) that build the design with Intel ROHD (0.7) and write it with `dumpSystemVerilog()`.

---

## The ULX3S Board

`make ulx3s-bit` builds a bitstream for the ULX3S 85F: one Particle core at 35 MHz with 64 KiB of block RAM holding a program, the FTDI USB UART and a GPIO UART. It needs the OSS CAD Suite (Yosys, `nextpnr-ecp5`, `ecppack`; see *Prerequisites* in `GettingStarted.md`).

```bash
make ulx3s-bit                                    # apps/asm/ulx3s_echo.asm
make ulx3s-bit ULX3S_PROGRAM=apps/asm/myprog.asm  # another program
make ulx3s-prog                                   # load it into the board (openFPGALoader)
make ulx3s-term                                   # talk to it over the FTDI UART
```

| Target | Does |
|---|---|
| `make generate-ulx3s` | Builds `ULX3S_PROGRAM` with `pbuild --format hex` into `build/ulx3s/program.hex`, then runs `hdl/particle/bin/generate_ulx3s.dart`. That splits the image into the two block RAM banks (`program_bank0.hex`, `program_bank1.hex`, placed at `0x100`) and writes `particle_ulx3s.sv`, whose top level is `ulx3s_board`. |
| `make ulx3s-bit` | `generate-ulx3s`, then Yosys (`synth_ecp5`), nextpnr (`--85k --package CABGA381`, pins from `hdl/particle/boards/ulx3s/ulx3s_v20.lpf`) and `ecppack`, in `build/ulx3s`. Prints nextpnr's maximum frequency and the device totals (LUT4s, flip-flops, block RAMs, multipliers); the logs are `yosys.log` and `nextpnr.log`. The bitstream is `build/ulx3s/particle_ulx3s.bit`. |
| `make ulx3s-size` | `generate-ulx3s`, then Yosys again with the modules kept separate (`synth_ecp5 -noflatten`), and `hdl/particle/boards/size_report.py` prints the size of the core (core logic, register file, ALU, multiplier, divider) and of every module: LUT4s, carry cells, flip-flops, LUT RAM, block RAMs, multipliers. Saved in `build/ulx3s/size_report.txt`. About half a minute; no place and route. The totals are a little higher than nextpnr's, which packs a few LUTs away. |
| `make ulx3s-prog` | Loads the bitstream into the board's FPGA with `openFPGALoader -b ulx3s` (until the next power cycle). |
| `make ulx3s-flash` | Writes the bitstream to the board's configuration flash (`openFPGALoader -b ulx3s -f`), so it loads at every power-up. |
| `make ulx3s-term` | Opens the FTDI UART with `hdl/particle/boards/ulx3s/ulx3s_term.py`, a small terminal using only the Python standard library: the first `/dev/cu.usbserial-*` (macOS) or `/dev/ttyUSB*` (Linux) port, at 1 Mbps (`ULX3S_PORT`, `ULX3S_BAUD`). Ctrl-] leaves. |

Variables: `ULX3S_PROGRAM` (default `apps/asm/ulx3s_echo.asm`), `ULX3S_CLOCK_HZ` (default `35000000`, below the core's measured Fmax of about 40 MHz; `make ulx3s-timing` reports it for your build. The generator stops if the PLL can't make the clock exactly from 25 MHz: 35 and 37.5 MHz work, 36 and 38 don't), and `YOSYS`, `NEXTPNR_ECP5`, `ECPPACK`, `OPENFPGALOADER` for the tool commands.

The program is part of the bitstream, so changing it means running `make ulx3s-bit` again. The hardware implements every instruction in the spec (see `hdl_architecture.md`), so an Action program built with `pbuild` should run too; so far only `ulx3s_echo.asm` has been run on the ULX3S design (in simulation).

| Board | Pins | Use |
|---|---|---|
| FTDI USB UART | `ftdi_txd`, `ftdi_rxd` | FIFO channel 0, 1 Mbps 8-N-1 |
| GPIO UART | `gp[0]` (B11) transmit, `gp[1]` (A10) receive | FIFO channel 1, 115200 8-N-1 |
| Power button | `btn[0]` | Reset (also held until the PLL locks) |
| LEDs | `led[7:0]` | Low byte of the fetch address |

`apps/asm/ulx3s_echo.asm` prints `Particle ULX3S` on both UARTs and then sends back each byte it receives. Open the board's serial port at 1000000 baud in a terminal program: for example `screen /dev/cu.usbserial-<id> 1000000` on a Mac, or PuTTY on the board's COM port on Windows.

The pin file is the ULX3S project's `ulx3s_v20.lpf` (with its `LICENSE.md`), unchanged; it lists every pin on the board, and nextpnr warns about the ones the design doesn't use.

### Parcore on the ULX3S

`make parcore-bit` builds a bitstream for the ULX3S 85F running Parcore: the conductor and the four stage cores. At reset the conductor loads the stage firmware and a RISC-V guest program from an image built into the bitstream, checks its CRC-32 and releases the cores (see *Boot Image* in `parcore_architecture.md`). The guest's console is the FTDI UART.

```bash
make parcore-bit                                  # the demo guest, apps/riscv/hello.S
make parcore-bit PARCORE_GUEST=apps/riscv/my.S    # another guest program
make parcore-prog                                 # load it into the board
make ulx3s-term                                   # its console
```

Building the guest, like `make test-parcore-isa`, needs a RISC-V toolchain: a RISC-V GCC (`riscv64-elf-gcc` or similar), or LLVM with the RISC-V target (`clang`, `ld.lld` and `llvm-objcopy`). `apps/riscv/riscv_toolchain.sh` uses GCC if it finds one and LLVM otherwise; `RISCV_TOOLCHAIN=gcc` or `llvm` chooses, and `RISCV_LLVM_BIN=<dir>` points at an LLVM that isn't on the PATH (Homebrew's `/opt/homebrew/opt/llvm/bin` and `lld` are found by themselves). With LLVM, three Zbb tests (`sext_b`, `sext_h`, `zext_h`) load 64-bit constants with `li`, which LLVM's assembler rejects; the build keeps their low 32 bits, as GNU as does.

| Target | What it does |
|---|---|
| `make parcore-guest` | Builds `PARCORE_GUEST` into `build/riscv/<name>.bin`, linked at `0x500` (`apps/riscv/link.ld`) |
| `make parcore-image` | `firmware` and `parcore-guest`, then the boot image `build/parcore_ulx3s/parcore_image.bin` |
| `make parcore-bit` | Generates the design with that image, then Yosys, nextpnr (`--router router2`) and `ecppack`, in `build/parcore_ulx3s`: `parcore_ulx3s.bit` |
| `make parcore-size` | The size of each kind of core and of every module, as `make ulx3s-size` does: `build/parcore_ulx3s/size_report.txt`. `parcore-bit` prints the device totals |
| `make parcore-timing` | The last build's Fmax and critical path |
| `make parcore-profile` | Runs `PARCORE_PROFILE_GUEST` (default `apps/riscv/bench.S`) on Parcore in Verilator: cycles per RISC-V instruction and the effective MHz (a clock over the cycles per RISC-V instruction) at 10 MHz, 100 MHz, 1 GHz and 10 GHz, and at `PARCORE_PROFILE_MHZ` (default 100) when it isn't a power of ten, where each stage core's cycles go, and the writeback round trip (core 1 to cores 2 and 3 and back), part by part. Needs Verilator and a RISC-V toolchain |
| `make parcore-profile-branches` | The same, plus for each core the bubbles after taken branches and jumps and after other instructions, by opcode and by instruction, with how often each branch was taken (`profile_parcore.dart --branches`) |
| `make parcore-profile-ghz-cores` | Parcore with cores 0 to 3 `ParticleGhzCore` (road_to_ghz.md step B2b; `ParcoreTop(ghzCores: true)`), measured in Verilator with the bubble counters (`--ghz-cores --branches`), the effective MHz at `PARCORE_PROFILE_GHZ_MHZ` (default 1000) |
| `make parcore-profile-ghz` | The same, plus an estimate of the run on the GHz core (`--ghz`): each core's own cycles today and with the GHz core's costs, the instructions costing the most bubbles there, and the cycles per RISC-V instruction and effective MHz (at 10 MHz to 10 GHz, and at `PARCORE_PROFILE_GHZ_MHZ`, default 1000, when it isn't a power of ten), at best and scaled |
| `make parcore-prog` | Loads the bitstream into the board (lost at power-off) |
| `make parcore-flash` | Writes it to the board's configuration flash |

Variables: `PARCORE_GUEST` (default `apps/riscv/hello.S`), `PARCORE_CLOCK_HZ` (default `25000000`).

| Board | Use |
|---|---|
| Power button (`btn[0]`) | Reset: the conductor boots everything again |
| FIRE1 | Once the cores are running: the conductor reloads the image and restarts them |
| LEDs | While booting, LED 0 and one more per section loaded; on a fault, its code on LEDs 0–3 with LED 7 flashing (1 bad magic, 2 bad version, 3 bad section count, 4 bad section, 5 CRC mismatch); once running, the guest's (`0x1000_0008`) |
| Buttons | The guest reads them at `0x1000_000C` |

### Other designs

For another design `<top>.sv` whose top module is `<top>`:

```bash
yosys -p "read_verilog -sv <top>.sv; synth_ecp5 -top <top> -json <top>.json"
nextpnr-ecp5 --85k --package CABGA381 --json <top>.json \
    --lpf hdl/particle/boards/ulx3s/ulx3s_v20.lpf --textcfg <top>.config
ecppack <top>.config <top>.bit
```

Use `--25k` or `--45k` for the smaller boards. The top level's port names must match the pin file's (`clk_25mhz`, `led`, `btn`, `gp`, …).

## The Pano Logic G2

A second board, being brought up: the Pano Logic G2 rev C, a thin client with a Spartan-6 XC6SLX100-3 (`xc6slx100-3-fgg484`). Its FPGA is built with ISE 14.7, which runs in Xilinx's ISE VM; the make targets run on the host, reach the VM with `ssh`, run the scripts in `hdl/particle/boards/panog2` there, and copy the results back to `build/panog2`. ISE reads Verilog-2001 and VHDL only, so the generated SystemVerilog will need converting first (with `sv2v`), when Particle and Parcore are built for it. See [panog2.md](panog2.md) for the board's clock, pins and setup.

| Target | What it does |
|---|---|
| `make pano-vm-check` | Checks that ISE's command-line tools are in the VM, and lists the JTAG chain with iMPACT (the XC6SLX100 should be in it) |
| `make blink-pano` | Builds the LED test, `panog2_blink.v` (the three LEDs lit in turn), in the VM: `build/panog2/panog2_blink.bit`, with the XST, map, place-and-route and timing reports beside it |
| `make uart-pano` | Builds the serial console test, `panog2_uart.v`: it echoes what it receives and sends a banner after loading and at each press of the Pano button, at `PANO_BAUD` from a `PANO_CLOCK_HZ` clock: `build/panog2/panog2_uart.bit` |
| `make uart-rohd-pano` | The same echo from Particle's own UART (`lib/panog2_uart_rohd.dart`): generates its SystemVerilog (`bin/generate_panog2.dart`), converts it with `sv2v` (`SV2V`), and builds that in the VM: `build/panog2/panog2_uart_rohd.bit` |
| `make particle-pano` | One Particle core (`ParticleSingleCoreTop`) running `PANO_PROGRAM` from its 64 KiB of block RAM, at the 25 MHz clock: assembles the program, generates the design (`generate_panog2.dart --design particle`: the Verilog-2001 wrapper `panog2_board` and the core's SystemVerilog), converts the core with `sv2v`, and builds them in the VM with the block RAM contents: `build/panog2/panog2_particle.bit`. The console is FIFO channel 0, the Pano button resets the core, and the LED shows red in reset, green blinking while running, blue for console traffic |
| `make parcore-pano` | Parcore running `PARCORE_GUEST` (`apps/riscv/hello.S`; `make parcore-image` builds the image, which needs a RISC-V toolchain), booted from an on-chip ROM: `generate_parcore_panog2.dart` (in `hdl/parcore`) writes the same `panog2_board` wrapper around Parcore's top, converted with `sv2v` and built in the VM with the memories' contents: `build/panog2/panog2_parcore.bit`. The guest's UART is the console; pmon isn't wired yet. The light shows LED 7 red, LED 0 green and LED 1 blue |
| `make pano-prog` | Loads the last bitstream a `*-pano` target built (noted in `build/panog2/last_bit`, so `make particle-pano pano-prog` loads what it just built), or `PANO_BIT=...` if given, into the FPGA over JTAG with iMPACT. The board's flash is untouched: a power cycle brings back what it holds |
| `make pano-term` | Opens the serial console on the host (`PANO_PORT`, default the first `/dev/cu.usbserial-*`, `/dev/cu.wchusbserial*` or `/dev/ttyUSB*`; `PANO_BAUD`). Ctrl-] leaves |

Variables: `PANO_HOST` (default `ise-vm`, an ssh host), `PANO_ISE` (`/opt/Xilinx/14.7/ISE_DS`), `PANO_PART` (`xc6slx100-3-fgg484`), `PANO_DIR` (the work directory in the VM, relative to its home: `Projects/particle-pano`), `PANO_JTAG_POS` (the FPGA's place in the JTAG chain, `1`), `PANO_BIT` (the bitstream `pano-prog` loads: by default the last one built), `PANO_CLOCK_HZ` (the design's clock, `25000000`: the clock on Y13, with the Ethernet PHY held in reset. For `particle-pano` and `parcore-pano` any other frequency comes from a Spartan-6 PLL in the wrapper, if it can make it exactly, such as `40000000`; the generator says so if it can't), `PANO_BAUD` (`1000000`), `PANO_PORT`, `PANO_PROGRAM` (`apps/asm/panog2_echo.asm`), `SV2V` (`sv2v`).

Targets that build something name the goal first and the board second (`particle-pano`); targets that only make sense for the board keep its name first (`pano-prog`, `pano-term`, `pano-vm-check`).

---

## ASIC (OpenROAD)

One Particle core can be placed and routed on its own with OpenROAD-flow-scripts (ORFS), run in its Docker image (`openroad/orfs:latest`; see GettingStarted.md). This is step A of [Road to GHz](road_to_ghz.md): the baseline every change to the core is measured against. The core's memory ports are pins, timed in `asic/particle_core/constraint.sdc` as an SRAM answering in one cycle, which is what today's core expects: read data the macro's clock-to-output after the clock edge, and address, write data and enables the macro's setup time before the next. The defaults are Nangate45's `fakeram45_1024x32` (0.309 ns and 0.050 ns). The TCM, the network interface and the UART aren't part of it.

| Target | What it does |
|---|---|
| `make asic-preflight` | Writes the core (`hdl/parcore/bin/generate_asic_core.dart`) to `build/asic/particle_core_ASIC_CORE/particle_core.sv`, rejects FPGA-only constructs, and checks it with Yosys (`hierarchy -check`, `check -assert`) |
| `make asic-baseline` | The preflight, then ORFS in Docker (`ORFS_TARGET`, default `finish`), then `asic-report`. Outputs below (`ASIC_VARIANT`) |
| `make asic-report` | Summarises a finished run (`asic/asic_report.py`): area, power, the clock's minimum period and fmax, worst and total negative slack, the router's violations, and the worst setup path with its slowest steps |
| `make asic-paths` | The worst paths of a finished run (`asic/report_paths.tcl`, through ORFS's `run`): the 30 worst endpoints, the 30 worst register-to-register endpoints, and the 3 worst register-to-register paths in full; also in `paths.log` beside the run's logs |
| `make asic-clean` | Removes a run's ORFS outputs, so the next starts afresh |

Variables: `ASIC_CORE` (the configuration: `single`, the single-core design's with every option; or Parcore's `conductor`, `core0`, `core1`, `core2`, `core3`, of which `core1` is the lean stage core that sets Parcore's pace; or `ghz`, below; default `single`), `ASIC_PLATFORM` (`nangate45`; `asap7` too), `ASIC_CLOCK_PERIOD` (the target; empty for `asic/particle_core/config.mk`'s, 3.0 ns on Nangate45, near what today's core is expected to reach, so the repair steps don't churn; the report gives the real period either way), `ASIC_VARIANT` (the run's own folder, ORFS's `FLOW_VARIANT`, default `base`: a run with another `ASIC_CLOCK_PERIOD` under another name keeps the baseline), `ORFS_DOCKER_IMAGE`, `ORFS_TARGET`. Outputs are under `build/asic/orfs/{logs,reports,results}/ASIC_PLATFORM/particle_core_ASIC_CORE/ASIC_VARIANT`.

`ASIC_CORE=ghz` is the GHz core (road_to_ghz.md step B): `ParticleGhzTop`, which is `ParticleGhzCore` with core 1's options and its instruction and data memories, each a `fakeram45_1024x32` macro (4 KiB). ORFS takes the macros from the platform's LEF and Liberty files (Yosys's preflight check uses the black box in `asic/particle_core/fakeram_bb.sv`). The die is fixed at 380 × 380 µm, and the target is 1.0 ns. Only the network interface's FIFO and MBOX signals and the I/O port are pins. `ASIC_CORE=ghzfull` is the same with every option (step B2: the multiplier, divider, shadow bank and MBOX receive).

## VS Code Tasks

`.vscode/tasks.json` provides tasks for the common steps (**Terminal → Run Task…**). They run the `make` targets and the tools in `build/tools`, from the repository root:

| Task | Runs |
|---|---|
| Particle: Build Tools | `make tools` |
| Particle: Build Firmware and Applications | `make build` (the default build task) |
| Particle: Assemble Current File | `pasm` on the open file, into `build/<name>.bin` |
| Particle: Lint Current File | `pasm_lint` on the open file |
| Action: Build and Run Current File in psim | `./pbuild <file> --sim` |
| Action: Build and Run Current File on This Computer (LLVM) | `./llbuild <file> --run` |
| Particle: Generate SystemVerilog (Core) | `make generate-particle` |
| Parcore: Generate SystemVerilog | `make generate-parcore` |
| ULX3S: Build Bitstream | `make ulx3s-bit` |
| ULX3S: Load Bitstream into the Board | `make ulx3s-prog` |
| Parcore: Build ULX3S Bitstream | `make parcore-bit` |
| Parcore: Load ULX3S Bitstream into the Board | `make parcore-prog` |
| ULX3S: Open the FTDI UART | `make ulx3s-term` |
| Particle: Run ROHD Tests | `make test-particle` |
| Parcore: Run ROHD Tests | `make test-parcore` |
| Run Compiler and Language Server Tests | `make compiler-tests` |
| Run All Hardware and Simulator Tests | `make test` (the default test task) |

On Windows the tasks need the shell set up by `pdev.cmd`: start VS Code from that shell (`code .`), so the tasks find Git Bash, `make` and the tools.
