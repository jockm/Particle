# Particle Processor & Toolchain Fabric

**Particle** is a 32-bit load/store RISC processor architecture utilizing compact 16-bit instructions, inspired by the Hitachi SH-2, ARM Thumb, and lessons learned from the MiniRISC4 computing fabric. It is targeted for synthesis on FPGAs (the Lattice ECP5 of the ULX3S and the Xilinx Spartan-6 of the Pano Logic G2) and implemented cleanly in **Intel ROHD (Rapid Open Hardware Development in Dart)** with zero legacy Verilog source codebases.

The project has four main parts:

* **Particle**: the processor, its assembler (`pasm`) and its simulator (`psim`).
* **Action**: a small systems language, compiled for Particle and, through LLVM, for your own computer.
* **ParticleMan**: an operating system for many Particle cores. It boots over the network to a shell, and runs each program on a core of its own. It runs in `psim` and, with 10 cores, on the Pano Logic G2.
* **Parcore**: RISC-V emulation on a cluster of Particle cores.

---

## Key Architectural Dimensions

* **Native 32-Bit Datapath**: Registers ($R0$–$R15$), arithmetic units, address space, and internal buses operate at 32-bit width.
* **Compact 16-Bit Instruction Format**: Instructions are strictly 16 bits wide, fetched sequentially over a dedicated synchronous bus without slot packing.
* **Register File & Hardware Shadow Bank**: 16 registers ($R0$ hardwired to 0, $R1$–$R15$ general purpose) paired with a dedicated hardware shadow bank enabling single-cycle, zero-memory-spill context switches via `XCHG`, `XCHGALL`, and `XCHGMOST`.
* **Direct Stride Exception Vectoring**: Base address `0x00000100` with fixed 16-byte (8-instruction) strides per vector slot, jumping directly into vector logic without indirect pointer tables.
* **Unified Dual-Port Memory System**: Byte-addressed memory mapped to on-chip True Dual-Port Block RAM (Port A: synchronous instruction fetch; Port B: data read/write, MMIO, and atomic access).
* **Multi-Core & Hardware Streaming**: Built-in point-to-point streaming FIFO channels (`FIFO.R`, `FIFO.W`, `FIFO.STAT`, `FIFO.TRYR`, `FIFO.TRYW`) and cross-core hardware strobe signaling (`MBOX`).

---

## Directory Structure

```text
particle/
├── README.md                          # Project root overview and quickstart
├── GettingStarted.md                  # Installing, building and testing, step by step
├── Documentation/
│   ├── action-language-guide.md       # Action language guide and reference
│   ├── particle_spec.md               # Master architectural specification
│   ├── pasm_assembler.md              # Macro assembler documentation
│   ├── particle_simulator_documentation.md  # Simulator & p4db debugger reference
│   ├── cluster_config_example.json    # Example psim multi-core cluster file
│   ├── hdl_architecture.md            # ROHD hardware: the core, modules and designs
│   ├── parcore_architecture.md        # Parcore: RISC-V emulation on a Particle cluster
│   ├── decisions.md                   # ParticleMan: every decision, with its number
│   ├── ParticleMan/                   # ParticleMan's design, one document for each part
│   ├── ROADMAP.md, ACTIVE.md          # The next steps, and the current one
│   ├── road_to_*.md                   # Plans: Action's tools, and the processor's speed
│   ├── SPEC.md                        # Short reference to all of it, also for LLM agents
│   ├── panog2.md                      # The Pano Logic G2 board
│   ├── configuration_guide.md         # CpuConfig, SystemVerilog generation, synthesis, VS Code tasks
│   ├── memory_map_and_conventions.md  # Memory map, vector layout and calling convention
│   └── Notes/                         # Project notes
├── AGENTS.md                          # How LLM agents work on this project
├── Makefile                           # Build, test and tool targets ('make help')
├── make/particleman.mk                # ParticleMan's targets ('make particleman-help')
├── runtest                            # Runs make targets, with one line for each that passes
├── action.json                        # Project file for the Action language server
├── pbuild, pbuild.cmd                 # Build (and run) a Particle program in one step
├── llbuild, llbuild.cmd               # Build (and run) an Action program for this computer
├── pdev.cmd                           # Windows: opens a Git Bash shell set up for this project
├── hdl/
│   ├── particle/                      # Particle core in ROHD (lib, test, bin/generate.dart)
│   ├── parcore/                       # Multi-core Parcore fabric in ROHD
│   └── particleman/                   # ParticleMan's system on chip, and the Pano G2 board
├── firmware/
│   ├── parcore/                       # Parcore pipeline microkernels (assembly)
│   └── particleman/                   # StubOS, the kernel, the workers' stub, drivers, the shell
├── lib/
│   ├── common.inc                     # Architectural macros, vector defines & tiered loads
│   ├── particle_runtime.asm           # Vector table & cold-boot entry for hand-written assembly (not used by the compiler)
│   ├── alloc.asm                      # Heap allocator
│   ├── int64.asm                      # 64-bit division and shifts
│   ├── integer.act, string.act        # The Action prelude: Integer and string methods
│   ├── std/                           # Action's standard library (so far: os, io, strings, fmt, collections, path,
│   │                                  # flag, glob, scan, regex, json, sha256, math, testing)
│   ├── protokernel/                   # The protokernel package
│   ├── particleman/                   # The packages ParticleMan's programs use
│   ├── tools/                         # What the tools in Action are made of
│   └── *.act                          # Other Action libraries
├── apps/
│   ├── action_tools/                  # The tools in Action (so far: pasm_lint, pasm, and part of psim)
│   ├── asm/                           # Assembly validation suites
│   ├── act/                           # Action programs and the compiler's test programs
│   ├── bench/                         # Benchmarks
│   ├── particleman/                   # ParticleMan's standard programs and tests
│   ├── riscv/                         # RISC-V guest programs for Parcore
│   └── tools/                         # The toolchain, in Dart (built into build/tools)
│       ├── action/                    # Action compiler (action, action_llvm)
│       ├── action_lsp/                # Action language server
│       ├── pasm/, pasm_lint/          # Assembler and assembly linter
│       ├── pasm_lsp/                  # Assembly language server
│       ├── psim/                      # Instruction-accurate simulator & p4db
│       └── vscode/                    # VS Code extensions for Action and Particle assembly
├── TableGen/                          # LLVM backend description of the Particle ISA
├── asic/                              # ASIC builds with OpenROAD
└── third_party/
    └── riscv-tests/                   # Official RISC-V ISA tests (git submodule)
```

---

## Toolchain & Build Quickstart

For complete setup instructions, VS Code installation, and test commands, see
[Getting Started](GettingStarted.md).

### For Windows Users
Run `pdev.cmd`, at the root of the project, to open a Git Bash shell set up for
this project, and run every command below from that shell. See the Windows
section of [Getting Started](GettingStarted.md#windows).

### Prerequisites
See [Prerequisites](GettingStarted.md#prerequisites) and
[Installing dependencies](GettingStarted.md#installing-dependencies) in Getting
Started for what to install on macOS, Windows and Linux.

### 0. Clone this project
```bash
git clone https://github.com/jockm/Particle.git
cd Particle
git submodule update --init
```

If you have cloned some other way, or neglected to do the submodule update, then make sure you do:

```bash
git submodule update --init third_party/riscv-tests
```

### 1. Build the Tools
```bash
make tools                             # compiler, assembler, linter, simulator, language servers
```

### 2. Build and Run an Action Program
```bash
./pbuild apps/act/helloworld.act -o build/helloworld.bin --sim
```

`pbuild` compiles, lints, assembles and, with `--sim`, runs the program in the
simulator; `--sim --debug` runs it under the p4db debugger instead. The tools can
also be run one at a time, and `build/tools/action run apps/act/helloworld.act` does
the same from any folder (`action help` lists its commands):

```bash
build/tools/action apps/act/helloworld.act -o build/helloworld.asm
build/tools/pasm build/helloworld.asm -I lib -o build/helloworld.bin --format bin
build/tools/psim build/helloworld.bin          # add -d for the p4db debugger
```

A program built with `--debug` shows its Action lines and variables in p4db
(`./pbuild apps/act/helloworld.act -o build/helloworld.bin --sim --debug`).

### 3. Run the Tests
```bash
make compiler-tests                    # Action compiler, language server and test programs
make test                              # hardware and simulator tests
```

A package's own tests are in its files ending `_test.act`:
`build/tools/action test FOLDER` runs them in the simulator, and on this computer
with `--target llvm` (guide, 2.13).

### 4. Build Action Programs for Your Computer (LLVM)

Action also compiles through LLVM to native programs for 64-bit macOS,
Linux and Windows, which is handy for testing algorithms and libraries off the hardware.
It needs clang (LLVM 15 or later).

```bash
make llvm-tools                        # builds build/tools/action_llvm
./llbuild apps/act/helloworld_llvm.act --run   # compile, link with clang, and run
make llvm-tests                        # run the Action test programs natively
./llbuild main.act --debug             # build, and open in LLDB
```

`llbuild` accepts several `.act` files, C sources and libraries (`-l`), and
optimization levels (`-O0` to `-O3`); the programs carry debug information for
`lldb`/`gdb` (`make lldb-tests` checks it). The language is the same, with additions only the LLVM compiler
has so far (`f64`, and `extern` C functions such as
`printf`); Particle hardware features (inline assembly, FIFOs, trap handlers)
are not available. See section 2.10 of the
[Action language guide](Documentation/action-language-guide.md).

One program can target both: a file that starts with `//act:build llvm` (or
`particle`) is compiled only for that target, and `pbuild` and `llbuild`
define constants such as `COMPILER_TARGET_LLVM` for smaller differences. See
section 2.11 of the guide.

### 5. Run ParticleMan in the Simulator

ParticleMan loads its kernel, programs and files over UDP from **ThinServer**, a
program on your computer. Clone and build
[ThinServer](https://github.com/jockm/ThinServer) beside this project first.

```bash
make particleman-sim THINSRV=../ThinServer/target/debug/thinsrv   # boots to the shell
make test-particleman THINSRV=../ThinServer/target/debug/thinsrv  # every ParticleMan test
```

The tests start ThinServer with its window minimized; `make particleman-sim` leaves it
open, as programs with a window show it there.

At the shell, `ls /boot/prog` lists the programs, `man intro` shows a manual page, and
Ctrl-] stops the simulator. `debug wc FILE` runs a program under ParticleMan's own
[debugger](Documentation/ParticleMan/programs.md#the-debugger). You can set `THINSRV` once in `local.mk` (see
`local.mk.example`).

To learn more, read [ParticleMan](Documentation/ParticleMan/README.md). To
run it on a Pano Logic G2, follow [ParticleMan on boards](Documentation/ParticleMan/boards.md#37-how-to-test-on-the-board-step-by-step).

### 6. Run ROHD Hardware Tests & Generate SystemVerilog
```bash
make test-particle                     # Particle ROHD tests
make generate-particle                 # emits synthesizable particle_top.sv
```

Both fetch the hardware's Dart dependencies first (`make setup`). `make test`
and `make generate` cover Parcore as well.

## How LLMs Are Used in This Project.
The project makes use of LLM's in a Spec -> Revise -> Generate -> Test loop.  Normally for specific features or goals.  Each step is reviewed by a human, as is the output.

In addition human hands have extensively revised code and documents directly and created original code. 

Decisions and the direction of development are always made by a human, all research and references are always checked.

Multiple LLMs have been used:
- Google Gemini
- Anthropic Claude
- Microsoft Copilot

