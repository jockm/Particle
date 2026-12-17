# Project Notes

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
- Project Cleanup
  - Move Finished Documents
- ParticleMan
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
    - Generics (see [Road To Generics](road_to_generics.md))
    - LLVM
        - CSP and missing fatures (see [Road To CSP](road_to_csp.md))
    - Standard Library
        - Strings
        - Formatting
        - Sys
            - Posix
            - Particleman
