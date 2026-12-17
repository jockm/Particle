# TODO

<<<<<<< HEAD
- Verify road_to_ui.md is complete

- Port Mr OS 
    - Tools:
        - xi
        - cat
        - diff
        - find
        - grep
        - man
        - more
        - roff
        - tail
        - wc
    - Games
        - checkers
        - g2048
        - rogue

- Self Resident Development:
    - Port pasm to Actor
    - Port Actor to Actor

    - TableGen
        - Update it
        - Docs on using it to compile for Particle
        - port proper tools over

- Action:
=======
## Short Term Priorities
- console speed issue
- scripting
- pipelines
- Network Proxy

## Makefile Reform:

The Makefile is large and unweildy.  Consider these options:

### Move Complex Loops and Sweeps into Scripts (Keep Makefile Thin)
Right now, the Makefile contains multi-line shell loops, awk/sed parsing, SSH/Docker orchestration, and test runners (such as asic-sweep, asic-flow-sweep, test-csp, compiler-tests, llvm-tests, and particleman-programs).   

- What to do: Turn Makefile recipes into thin entry points that delegate real logic to Python or Dart scripts under scripts/ or apps/tools/ (similar to how asic_report.py, asic_sweep.py, and build_riscv_guest.sh already work).   
- Why it helps: You keep a single make <target> interface and dependency graph without debugging nested Make/shell quoting and loop logic inside recipes.

### Domain-Specific Driver Scripts (Like pbuild)
`pbuild` already acts as a clean single-command driver that hides multi-step flags, paths, and fallbacks. You can apply the same pattern to other heavy subsystems:   

- An ASIC runner script handling Docker/ORFS arguments, variants, asic-depth, and sweeps.   
- A board/FPGA runner script handling ULX3S or Pano Logic G2 SSH/JTAG/UART workflows.   
- Why it helps: Users and CI get discoverable flags (--help, subcommands, validation) instead of memorizing dozens of UPPER_CASE environment variables.

## TODO
- Verify road_to_ui.md is complete
- Project Cleanup
  - Move Finished Documents
- ParticleMan
    - we need a way to exit a program with a status code
    - define types! none of this returning naked u32s!!!    
    - we need a sys library that wrapes particleman calls for portability
    - we need types library
    - open needs more flags
  - Multiuser
    - Login
  - Thinserver
      - Console Switching
  - Resident tools
      - Full screen editor
      - GUI Editor/IDE
      - Build tool (pbuild)
      - Resident Assembler
      - Resident Compiler
      - my_basic port
  - Shell
      - scripting
      - pipelines
  - Network
      - DHCP
      - TCP/IP
      - Zeroconf
      - DNS
      - Network Proxy
- Cross Compilation
    - Update tablegen support
    - Scripts for compiling
- Action
>>>>>>> particleman
    - Missing ++/--
    - We need an err type
    - Rethink Channel Syntax:
        - new channel syntax where @type is an output channel, and type@ is an input, foo @= is a send, and @foo is a recieve
    - Better way to deal with:
        - xxx.interface.act 
        - *.exports
    - we need a sys library for basic file io
    - enums do not define a type
    - New Generics syntax (road_to_generics.md)
    - cannot initilize global strings at declaration
    - We need something like Go's `defer` keyword `onexit {}`, `cleanup {}`, `later {}`,
    - action/ --fetch/--vendor/--verify/--test
        - `--vendor`: Creates a self-contained, offline copy of the dependencies used by the build
        - `--verify`: Audits local dependencies against action.sum completely offline
        - `--fetch`: Finds the nearest action.json in the current directory or above it and resolves and populates the local module cache
        - `--test`: Run tests 
<<<<<<< HEAD

- Particleman
    - we need a way to exit a program with a status code
    - define types! none of this returning naked u32s!!!    
    - we need a sys library that wrapes particleman calls for portability
    - we need types library
    - open needs more flags
    - we need non-blocking console i/o
    - we need getc

- Particle 
=======
    - Generics (see [Road To Generics](road_to_generics.md))
    - LLVM
        - CSP and missing fatures (see [Road To CSP](road_to_csp.md))
    - Standard Library
        - Strings
        - Formatting
        - Sys
            - Posix
            - Particleman

>>>>>>> particleman
- Parcore
    - RISC-V Extensions to Add:
        - 32 Bit
        - 64 Bit
            - R64 support
            - D double precision floating point
                - At this point we would have R64G
        - Down the line:
            - Vector (Zv...)
            - Cryptography (Zk.../Zv...)
            - Privileged, Security & Debug (S...)
    - System Bringup (aka the conductor)
        - Signing/Security?

    - Proposals:
        - "The Plan"
            - Completed
            - In Progress
                1. Parcore Architecture Proposal 01: The Parcore Conductor
            - Pending
                1. Parcore Architecture Proposal 02: Parcore Cluster Performance Optimization and:
                    1. Zba (Address Generation):
                    2. Zbs (Single-Bit Manipulation):
                    3. Zicond (Integer Conditional Operations
                3. Add ISAs:
                    1. Add C (Compact) Instruction Set extension
                    2. Zcb (Additional 16-bit Compressed Instructions):
                    3. Zicsr (Control and Status Registers) + Zicntr (Base Counters/Timers)
                    4. Zifencei (Instruction-Fetch Fence)
                4. Parcore Architecture Proposal 03: Verification & Golden Trace Co-Simulation Suite
                5. Parcore Architecture Proposal 04: Parcore Multi-EX & Dynamic Out-of-Order Architecture
                6. Add ISAs:
                    1. F (32-Bit Floating Point)
                6. Parcore Architecture Proposal 05: Autonomous Accelerator & Functional Extension Subsystem
                7. Parcore Architecture Proposal 06: Unified Memory Hierarchy, Multi-Master L1/L2 Cache Coherency, and SDRAM DMA Fabric
                    1. Add A (Atomics) Instruction Set Extension
                8. Unified Interrupt Architecture, Real-Time Timer & Inter-Processor Interrupt (IPI) Subsystem
                9. Parcore Architecture Proposal 08: Tiered Execution Model — Interpreted Cold Paths & Hotspot JIT
                10. Parcore Architecture Proposal 09: Dynamic Code Cache Management, On-Stack Replacement (OSR), and Configurable Software-Assisted MMU
                11. Parcore Architecture Proposal 10: Dynamic Multi-ISA Personality Overlays and Runtime Reconfiguration
                12. Parcore Architecture Proposal 11: High-Speed Host Debug Engine, GDB Remote Serial Bridge & Non-Intrusive Trace Architecture
                13. Parcore Architecture Proposal 12: Particle 64-Bit Architecture Extension
            - Addenda
                1. Addendum A: CPU Hinting (`HINT` / `0xFE`)

# Thoughts

- you could have cores that do AOT compilation
- hotspot like JIT
- a core with 64+ particles that run a helios like OS
- the MMU is entirely software based (see transmeta)
- spare particle cores for specialized jobs like
    - garbage collection
    - power management
    - software updating
    - failover
- Implement python (or whatever) compiler/interpreter as a core triggered by the larger system

## Lightweight OLlama shell

### UI
- File browser on top.
- Prompt builder
    - A tree view of prompt elements.
    - Deliberately limited in width so you break things down
    - Pallet of premade elements?
- Tracking document
- Command requested to run

### Built in instructions
- you may request files or parts of files with this syntax
- you must track progress in this document
    - instructionas about what that means
- Responses should be short, etc

### if it requests a file
- Whole file: @whole_file: name
- Partial file: @partial_file: name,start,end
- Directory: @directory: name
- Declarations: @declarations: name
    -  line, declaration one per line
- Headers: @headers: name
    - for markdown files
    - line, header



## Thoughts on JIT

### Notes:
- HP Dynamo: https://dl.acm.org/doi/10.1145/358438.349303
    - https://cseweb.ucsd.edu/classes/sp00/cse231/dynamopldi.pdf
- HP PA-RISC to IA64 (Ares?) 
    - https://www.semanticscholar.org/paper/PA-RISC-to-IA-64%3A-Transparent-Execution%2C-No-Zheng-Thompson/da33e45c803199b6c5ed2acf76d1b6ea4dcaa66a
    - https://www.computer.org/csdl/magazine/co/2000/03/r3047/13rRUxNmPM9

Parcore could identify code ranges that when hit transfer control to a JITed replacement that would be run, and then the program counter would be updated:
```
    type JITReplacement {
        u64 startAddress
        u64 length
        u16 targetCore
        u32 targetAddress
    }

    JITReplacement jitReplacements[]
```

The trick becomes identifying these replacements, and what code can run in parallel. 

JIT for RISC-V should be fairly straightforward, however for other architectures it becomes more difficult and a table driven approach might be required.  This would mean hand crafted replacements for instructions... or possibly clusters of instructions providing some peephole optimization.


### AOT->JIT 

Levels of AOT:

- 3: A tool that takes risc-v binaries and does a stage 0 AOT on them.  Basically obvious translations
- 2: above but does peephole optimizations
- 1 above but also identifies AOT routines to cache and trigger

Normal Operation:

0: Straight CPU emulation (including tool converted binaries)

Levels JIT:

+ 1: Live identification of instruction level JIT
+ 2: Live identification of peephole
+ 3: Live identification of hotspots to JIT

and then what glues these all together is a new Parcore instruction:
HINT {8-bit CPU Hint}

what hints do is identify precompiled sections, areas of code the AOT has looked at and shouldn't be looked at by the CPU Hotspot system, static analysis of branch more likely to be taken, etc.  Anything that tunes the behavior of the running Parcore system.  

## Thoughts 




<<<<<<< HEAD
hdiutil attach /Volumes/Sidcar/ClaudeData.sparsebundle
=======
hdiutil attach /Volumes/Sidcar/ClaudeData.sparsebundle
>>>>>>> particleman
