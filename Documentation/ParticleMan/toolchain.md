# ParticleMan: Changes to Action and the Tools

Part of [Road to ParticleMan](../road_to_particleman.md). Naming, the new compiler outputs and modes, the image packer, and how the changes are checked.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 13. Changes to Action and the tools

### 13.1 Names

Every new name in Particle's code is CamelCase, never snake_case: functions (`ModuleMain`, `readEntry`, `setMeta`), types (`DeviceHandle`), constants (`ExportCount`) and assembly labels (`_Dispatch`, `BadIndex`). Names that come from another project keep that project's spelling: ThinServer's fields and constants (`session_id`, `THINS_MSG_FILE_READ`) are written as ThinServer writes them, wherever Particle code uses them. StubOS's variables (`bootdev`, `ip`, `myip`) stay one lower-case word each, as the notes have `bootdev`.

### 13.2 What to build

| # | Change | Why |
|---|---|---|
| 1 | **Output kinds:** `--type program`, `--type module`, `--type library`, `--type driver`, `--type os`. Today's output stays the default (`--type bare`). *Phase 2: `bare` and `program` exist. Phase 3, step 1: `module`, a mini program. Step 2: `library`. Step 3: a library may be made of a package. Step 6: `driver`. Phase 5, step 2: `os` (626): PARTICLE.OS at `PmBootPoint`, which sets its own stack and owns the zero page. Phase 6, step 1: an OS's `trap(n)` handlers (n from 1 to 15) are installed by its startup code, which copies the slots for vectors 1–15 over StubOS's; a vector with no handler records the trap at `0xF4` (as lib/vectors.inc) and halts (632). These handlers return through R14, so they suit `TRAP` and faults, not `MBOX` traps (which need `RETI`). Phase 6, step 3: a program's or an OS's globals that start as zeros are its BSS, after the image (`BssBytes` in the header, pasm's `.reserve`), not in it; the stub zeroes a program's, an OS zeroes its own at startup (StubOS loads only the image), and the allocator's heap starts after the BSS. Modules and libraries keep theirs in the image for now.* | Each kind has its own startup code, header and rules |
| 2 | *Done in phase 2.* **Programs for the stub:** linked at the worker's program base (`0x1000`), the image header written by the compiler in assembly, no vector table, `fast` globals from `PmProgramZeroPageBase` (not `0x0004`, which the stub's zero page overlaps), trap handlers registered with the stub, `main`'s return becomes an exit | Section [5.1](boot_and_memory.md#51-worker-cores) |
| 3 | **Position-independent mode** for modules: data by `LEA`, calls by `RCALL` (`RJUMP`), no `LDI`-built addresses; `fast` globals and trap handlers are errors; the allocator is an import. *Phase 3, step 1: `--type module` loads every label's address with `LEA`; `fast` globals, trap handlers and `main` are errors. Step 4: allocation goes to the host's allocator, through the `host` import (619)* | Section [7.3](modules.md#73-position-independence) |
| 4 | **Relocation table** listing every data word that holds a label's address, in the image. *Phase 3, step 1: found by assembling the module twice, at two bases: a word that differs by the bases' difference holds an address; any other difference is position-dependent code, an error (`pm_image.py link`). pasm is unchanged* | Section [7.3](modules.md#73-position-independence) |
| 5 | **Exports:** a package built with `--type library` exports its `pub` functions, in the order kept in `<library>.exports`; the compiler generates the dispatcher and table. *Phase 3, step 2: done for libraries made of plain files: the dispatcher, the export table, and `<first source>.exports` with the version; `make test-particleman-libraries`* | Section [7.4](modules.md#74-dynamic-libraries-dispatch) |
| 6 | **Imports:** a package of another library imported as dynamic (for example `import "github.com/jockm/plib/console" dynamic;`) compiles calls to it as dispatch calls through the import table; the compiler checks the call against the library's exported signatures, read from its interface. *Phase 3, step 3: done: `import "path" dynamic;`, dispatch calls with the index from the library's `.exports` file, and the import table; `pm_image.py bind` links them as the loader will; `make test-particleman-imports`* | Section [7.5](modules.md#75-imports-and-loading) |
| 7 | **Library interfaces:** building a library also writes an interface file (its exports' signatures, types, constants and indices), so a program can be built against a library without its source. *Phase 3, step 5: done (621): `<package>.interface.act`, Action declarations only; a dynamic import reads it when it is there* | So programs and libraries are built and versioned apart |
| 8 | **Driver conformance:** `--type driver` checks that the package exports the driver table of section [8](devices_and_files.md#8-drivers-and-the-device-tree), with the right signatures, at the right indices. *Phase 3, step 6: done (622, 623): `--type driver` checks a driver against `lib/particleman/device/driver/driver.interface.act`; `make test-particleman-drivers`* | The kernel relies on the indices |
| 9 | **An image packer** writing the header of section [7.2](modules.md#72-one-image-format), its checksums, and the export, import and relocation tables. *Phase 2: `firmware/particleman/image/pm_image.py` checks a program's header (which the compiler writes) and fills in its checksums. Phase 3, step 1: `extract` cuts the image out of pasm's binary (which starts at `0x0100`), `link` makes a module's relocation table, `place` puts a module at an address as a loader would; the export and import tables come later in phase 3. Phase 12, step 8: `seal --symbols` adds the section table and the functions' names.* | One format for every loader |
| 10 | **The `particleman` package:** the OS API (files, console, processes, environment, time, UI) as Action functions; `TRAP 1` in a worker, a library call in core 0. *Phase 7, step 1: `lib/particleman/particleman`: the console, arguments and environment, files and processes, each through the built-in `osCall` (647), a `TRAP 1` in place, in a worker and in core 0 alike (646); `make test-particleman-run`* | Programs and modules use the same code |
| 11 | **Multi-line `asm` blocks** | The kernel's trap entry and the stub's loader are easier in Action with them (also wanted for the conductor, road_to_ghz.md) |
| 12 | **`spawn`** on Particle: layer 5 of the [CSP proposal](../Proposals/Action/action_csp_proposal.md), a request to the OS to load a process on a free core and route its channels | Today a compile error on Particle, waiting for ParticleMan |
| 13 | **`pbuild`** passes `--type` through, runs the packer, and builds a library's interface. *Phase 2: it passes `--type` through; `make test-particleman-stub` runs the packer.* | One command, as today |
| 14 | **psim** loads images (header, relocation), so a module can be tested at two load addresses. *Phase 2: `--load FILE@ADDR` loads a program beside the stub. Phase 3, step 1: a module placed by `pm_image.py place` is loaded the same way.* | Tests of section [13.3](#133-how-its-checked) |

### 13.3 How it's checked

* A library loaded at two different addresses gives the same results (psim, one core). *Phase 3, step 1: a mini program does (`make test-particleman-modules`).*
* A program built against version 1.2 of a library runs with 1.5; with 2.0 it is refused at load. *Phase 3, step 3: done in `pm_image.py bind`, which stands in for the loader (its tests).*
* Calls with four arguments and with a fifth on the stack, through the dispatcher, give the same results as direct calls. *Phase 3, step 2: done, with the library at two addresses (`make test-particleman-libraries`).*
* An out-of-range index returns an error rather than jumping anywhere. *Phase 3, step 2: done (`PmErrBadCall`).*
* A module with a `fast` global or a trap handler doesn't compile. *Phase 3, step 1: done (the compiler's tests).*
* The LLVM target builds libraries as ordinary static packages, so the same code still runs on a computer.
