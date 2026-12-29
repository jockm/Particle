# ParticleMan: Modules and Dynamic Libraries

Part of [Road to ParticleMan](../road_to_particleman.md). The kinds of module, the image format, position independence, and how library calls are dispatched and linked.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 7. Modules

### 7.1 Kinds

| Kind | Runs | Entry | Example |
|---|---|---|---|
| Mini program | Inside core 0, as a task | `ModuleMain(args)`; returning ends it | `shell.mod`; a cleaner of `/boot/temp` run periodically |
| Monitor | Inside core 0, as a task, for the life of the system | As a mini program, but expected never to return | A time keeper; a log writer |
| Driver | Inside core 0, called by the kernel | The driver table (section [8](devices_and_files.md#8-drivers-and-the-device-tree)) | `thinsrv.mod`, `sd.mod` |
| Library | In core 0, or in a worker beside its program | Its exported functions, through its dispatch stub | A string-formatting library |
| Program (`.prg`, not a module) | Alone on a worker | `main` | User programs |

Monitors are for the smallest essential jobs; anything bigger or needing isolation runs on a worker and can talk to a small monitor in core 0.

### 7.2 One image format

Programs, modules and `PARTICLE.OS` share one format: a header and a flat image, and, in a program's file, a table of sections after the image (phase 12, step 8; PM-743). The kernel is the linking loader (596): it links the libraries that programs and modules import (7.5). Every module is a `.mod` file, whatever its kind; the kind is in the header (604).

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

**Sections** (phase 12, step 8; PM-743). `Size` is the image: what is loaded. When the header's `Flags` have `PmImageHasSections`, a section table follows the image in the file, then the sections it lists, each with its kind, its place in the file and its checksum. A loader reads `Size` bytes and never needs the rest, so sections cost a program no load time and no memory in its worker. A reader skips a kind it doesn't know, so a new kind doesn't need a new format.

| Section | Holds |
|---|---|
| `PmSectionKindImage` | The image itself, code and data together: always the first entry |
| `PmSectionKindNames` | The names of the program's functions, for fault reports (PM-744; [kernel.md, 6.2](kernel.md#62-traps-and-vectors)) |

Code and data are one section because they are mixed in the image: the allocator's code comes after the program's data. Programs and libraries have sections; the other modules don't: a fault in one halts core 0, so nothing could report its functions. Programs still load at `PmWorkerProgramBase` (PM-745, PM-746): each worker runs one, so nothing needs another address.

### 7.3 Position independence

A module is loaded wherever the kernel (or a stub) has room. It works from any address because:

* **Code** uses only PC-relative transfers: `RCALL` is already `RJUMP disp16, R14` when long branches are on; `JUMP` and `BRA` are PC-relative; `JTBL` is relative to itself.
* **Data** is reached with `LEA disp16` (PC-relative, ±32 KiB), since a module's data follows its code in one image. A module is therefore limited to 64 KiB of code and data together, which is enough for the drivers and shell planned. There is no base register for larger modules for now (597).
* **Words that hold an address** (a function value in a global or a table, a pointer in a constant initializer) can't be PC-relative. They are listed in a **relocation table**, and the loader adds the load address to each. This is the "relocatable data" part: small, and done once at load. The table is found by assembling the module twice, at two bases, and comparing: a word that differs by exactly the bases' difference holds an address, and any other difference is code that isn't position-independent, which is an error (`pm_image.py link`). So pasm needs no change, and nothing position-dependent gets through unnoticed.
* **No zero page and no vectors.** Those belong to the host (the kernel or the program). `fast` globals and trap handlers in a module are compile errors; a driver that needs an `MBOX` or the timer asks the kernel for it.
* **No heap of its own.** A module's `create` and `destroy` call the host's allocator, through an import (section [7.5](#75-imports-and-loading)).

**Big modules** (phase 12, step 3). A module's code reaches its variables and texts with `LEA`, 32 KiB either way. In a module of more than about 27 KiB of code the Action compiler puts them in the middle of the code, so both ends reach them, up to the 64 KiB a module may have. The shell is the first that needs it.

### 7.4 Dynamic libraries: dispatch

As the notes describe: a library begins with a hidden dispatch stub and a function table. A call to `MyFunc` becomes a call to the library's dispatcher with `MyFunc`'s index; the dispatcher checks the index and jumps through the table:

```assembly
_Dispatch:                  ; R12 = index; R14 = return address; R1–R4 and the stack as the function expects
    LDI     R13, ExportCount
    LD      R11, R12
    SLT     R11, R13            ; R11 = 1 when index < count (unsigned)
    BRA.Z   R11, BadIndex       ; out of range: return an error
    JTBL    R12, 4              ; a table of 2-word BRA, one per export
    BRA     _MyFunc
    BRA     _OtherFunc
    ...
```

As built (phase 3, step 2): the dispatcher is the library's entry (so a jump to the image's `+4` reaches it), uses only R11–R13, which a call may clobber, and jumps rather than calls, so R1–R4, R14 and the stack, a fifth argument and up included, reach the function as the caller left them. An index past the last export returns 0 in R1 and `PmErrBadCall` in R2.

One change from the notes (597, agreed): the index goes in **R12** (a scratch register the call clobbers anyway), not as the first argument. With the index as the first argument, every argument would move one register along, a fourth argument would go to the stack, and the library's functions would have to be compiled differently from the same functions linked statically. In R12, a library function is an ordinary Action function.

**A library's start and end** (AT-733, AT-734, AT-737; steps AT 1.3 and AT 1.4). A library may have global strings on the heap with starting values (`string name[] = "text";`, `ref string words[3] = {...}`), and it and the packages compiled into it may each have a `void init()` and a `void teardown()`. The Action compiler puts them together in two pieces of code, only for a library that needs them: the start makes the strings and then calls each `init`; the end calls each `teardown`, in the opposite order, and then destroys the strings.

* **The start** runs at the first call of any export. The dispatcher looks at a word of the library's own (3 instructions more in each call); when it is 0, it keeps the call's registers, sets the word, runs the start and goes on with the call. So it runs once for each copy of the library, whoever calls first, on the caller's stack and with the host's allocator. A library that it calls starts at that call, in the same way. Neither the loader nor the importer does anything for it, and a program built before the library had a start works with it.
* **The end** runs when the dispatcher is called with the index `PmLibEnd` (0xFFFFFFFF, past any export): the library runs its end and clears the word. One that never started, or has already ended, does nothing. A library without a start answers `PmErrBadCall`, as for any index past the last. Core 0's kernel calls it before it frees a library or a driver (`endLib`); it ends all the libraries that are to go before it frees the first. On a worker nothing calls it: the program, its libraries and its heap go together.

* **Neither calls the OS or another library** (AT-736); the compiler checks it. In core 0 a task gives way at every OS call, so another could call the library half set up, and one stopped there would leave it so. The kernel runs the end itself, and calls drivers itself, where OS calls don't work.

**A mini program's end.** When a package in it has a `teardown`, the compiler gives the mini program a `ModuleMain` of its own, which runs the start, the program's `ModuleMain` and then every `teardown`. One that is stopped, faults or calls `exit()` doesn't get there: what it has in the kernel's heap stays until the next boot. Its `init` and `teardown` may call the OS.

The rule is the language's, not ParticleMan's: the compiler makes the start and the end the same way for every target, and what calls them belongs to the platform. Anything that loads a library while a program runs, on any system, runs its start no later than its first call, and its end before it takes the library away.

**Indices are stable.** The compiler keeps each library's export list in a file, `<library>.exports`, checked in like `action.sum`: a new export is added at the end; removing or reordering one is an error unless the major version goes up. So a program built against version 1.2 works with 1.5.

As built (phase 3, step 2), the file is beside the library's first source file and named after it. It holds a `version MAJOR.MINOR` line, which goes into the image's header, then the exports' names, one a line, in index order; `#` starts a comment. The compiler makes the file when there is none (version 1.0), and adds each new `pub` function at the end. An export the file lists that is no longer a `pub` function is an error; to take one out, raise the major version in the file and delete its line. Each version of an overloaded function is an export of its own, listed with its parameter types, as `put(u32, u8[])` (step AT 1.1c). When a function listed by its name alone gets another version, the compiler can't know which of them programs already call by its index, so it stops and says what to write in that line. It does the same when only one version is left, which is listed by its name alone. A library is made of plain source files for now, and exports the `pub` functions declared in them, not those of files they import; libraries made of packages come with imports.

### 7.5 Imports and loading

A program or module that imports a library gets an **import table**: one word per library, filled in by the loader with that library's dispatcher address, plus the library's name and the major version wanted. A call is then: load the index into R12, load the dispatcher's address from the import table (with `LEA` and a load), and call through it (`JMP Rn, R14`): about five instructions more than a direct call.

* **In core 0**, the kernel loads each library once and shares it between modules that import it. As built (phase 8, step 3), drivers are the first: the kernel loads each one `boot.cfg` lists and calls it through its dispatcher (devices_and_files.md 8.1). As built (phase 12, step 9; PM-746, PM-747), a mini program, a monitor or a driver can import libraries, and a library others: the kernel looks in the module's own folder, then in `/boot/lib`, loads the library with its BSS into its heap, relocates it where it is, and links it. There is one copy of each library file, **shared by all the modules that import it, its variables too**. It is freed when the last module that uses it ends (a driver never does), so the next module to import it starts it afresh. At most 16 are loaded at once, nested 5 deep. While a library is loaded its file isn't read again, so a changed file is used only after it has been freed.
* **In a worker**, the stub loads the libraries a program imports, after the program and before the heap, asking core 0 for the files. Each worker has its own copy, since memory isn't shared. As built (phase 9, step 1; PM-671, PM-672), core 0 does the finding and linking, and the stub only places what it is sent: the kernel reads the program's import table, finds each library's file (`<name>.mod` in the program's own folder first, then `/boot/lib`), checks it is a library with the same major version as the import and a minor one at least as new, reads it into core 0's memory, relocates it to its place after the program's BSS (or the library before it), and fills its own imports: the program's allocator for `host` (the program's export table), or another library, loaded the same way (up to 8, nested 4 deep). Then it sends the program, each library, each of the program's import slots, and the heap's start, as `PmLoad`s ([contracts.md](contracts.md#loading-a-program)). A library not found, of the wrong version or kind, or that can't be read is reported (`run: library numbers: not found (in the program's folder, or /boot/lib)`) and the program isn't run (`PmErrBadImage`). The 32 KiB load test is unchanged: a program with no imports loads as before.
* **The OS itself** is reached the same way by modules in core 0 (the kernel exports its API as a library), and by `TRAP 1` from workers. The `particleman` package (section [13](toolchain.md#13-changes-to-action-and-the-tools)) hides the difference.

The allocator is an import too: every module imports `alloc` from its host, so the same module code works in core 0 and in a worker.

**As built (phase 3, step 3).**

* **Importing:** `import "path" dynamic;` imports a package as a library. The library's functions and globals are not compiled into the importer; its types and constants are, as for any package. A package is imported `dynamic` everywhere in a program or nowhere, and a dynamic import needs a ParticleMan image (`--type program`, `module` or `library`).
* **Building against it:** the importer is compiled with the library's interface when its folder has one, else with its source. Building a library made of a package writes the interface, `<package>.interface.act` (621, step 5): the package's imports, its `pub` types, enums and constants as written, its templates whole, with the `pub` lines that make functions of them, and a prototype for each `pub` function (an `inline` one whole, since it is copied into its callers). `pub` variables are left out. A normal import never reads an interface file. Each export's index comes from the library's `.exports` file, so the library is built first. A library ships as its `.mod`, `.exports` and interface.
* **A library made of a package** is named after the package, its `.exports` file is `<package>.exports` in its folder, and its exports are named without the package (`add`, `Point.sum`).
* **The import table** has one entry per library: its slot, its name and the version built against. A call loads the slot (with `LEA` in a module, `LOAD32` in a program), puts the index in R12 and calls: four instructions where a direct call has one.
* **The loader** checks each import's name and version (the same major version, a minor version at least the one built against) and writes the library's dispatcher address into the slot. Until the stub and the kernel load libraries (phases 6 and 9), `pm_image.py bind` does this for the tests.
* **The allocator (619, step 4):** a module or library whose code allocates imports the library named `host`. Its allocations (`new`, arrays, heap strings) call the host's allocator through that slot: `PmHostAllocZero`, `PmHostFree` and `PmHostRealloc`, the host interface's version in the ABI. A program that imports libraries exports its allocator to them through a dispatcher of its own, its version in its header's `LibVersion`; core 0's kernel will do the same. So everything in a worker shares one heap, and a program frees what a library gives it. `pm_image.py bind --host` links the `host` import for the tests.
* **The heap's start (620, step 4):** the stub loads libraries after the program, so the heap can't start at the program's end: the loader writes the heap's start into the stub's `HeapStart` word, and the program's startup code gives it to the allocator before `main`. Standalone, a test preloads the word.

### 7.6 Running mini programs and monitors

Core 0 runs its mini programs and monitors as tasks. To start, cooperatively: the `protokernel` package already gives `task`, `yield` and `waitUntil`, and the shell spends most of its time waiting for input. Preemption needs the per-core timer (410) and is a later step (603). The kernel's own loop serves OS-call requests, the I/O core's datagrams, and the console between tasks; a task that never yields stalls all of them, so cooperative tasks must yield in their loops (the compiler can't check that).

As built (phase 7, step 2). The tasks are stackful (PM-645), not `protokernel`'s: each has a stack of its own, so a task can wait inside any function, as a program can.

* **Running one.** `PmCallRun` with a module's path (`prog/mod/mod_task.mod x`) loads it as a task; StubOS's `run` variable can name one too. There are four task slots; a task's id is `PmProcTaskBase` (16) plus its slot.
* **Loading.** The kernel reads the image's header from ThinServer and checks it: the kind (`PmKindMiniProgram` or `PmKindMonitor`), `LoadAddress` 0, the size, both checksums, the entry, and every relocation and import against the image's bounds. It takes the image and BSS and a stack from its heap (boot_and_memory.md, 5.2), reads the file into the first, adds the load address to each relocated word, and fills the `host` import with the address of the kernel's dispatcher (`_KHost`: `PmHostAllocZero`, `PmHostFree`, `PmHostRealloc` on the kernel heap; PM-619). Any other import is a library, loaded and shared as in 7.5. A module that fails is reported (`run: <path>: why`) and `PmCallRun` returns `PmErrBadImage`, `PmErrNoMemory` or `PmErrNoFreeCore`.
* **Running.** The entry is `ModuleMain()`; what it returns is the task's exit status (`task 16: exit 0x...`). Its arguments come from `particleman.args()`, as a program's. It calls the OS with `TRAP 1` on core 0 (PM-646), served directly by the kernel's `taskCall` on the task's stack (kernel.md, 6.3).
* **Switching.** The kernel's main loop runs each task that can go on, in turn, between serving the workers. A task gives way in an OS call: one that waits (a console read, a wait) until its answer comes, and every call once after it is served. `particleman.yield()` only gives way. A switch keeps R5–R10 and the return address on the stack it leaves (`HwToTask`, `HwToKernel` in `kernel_hw.asm`).
* **Ending.** A task ends when `ModuleMain` returns, when it is stopped (at the end of an OS call), or with `kill --force` (at once). The kernel closes its files, answers a wait for it, gives the console back to its parent, and frees its memory.
* **Monitors** (phase 12, step 1; PM-721 to PM-723). A monitor is a module built with `pbuild --type monitor`: the same as `--type module`, but of the kind `PmKindMonitor`. The kernel starts the monitors `boot.cfg` lists (devices_and_files.md, 9.2) after the drivers and before the shell, in the background, from the last task slot down, so the shell keeps PID 16. There are four slots and the shell needs one, so at most three monitors; each one leaves a slot fewer for mini programs.
    * One that ends by itself is started again after 1 s. When it has ended within 5 s of its start 3 times in a row (or couldn't be started), it is left ended. The kernel says each of these (`monitor os/log.mod: starting it again`).
    * One that is killed stays ended, until the next boot.
    * A monitor waits with `particleman.sleep`, or in a call that waits for something. One that loops without an OS call stops the whole kernel, as any task does.
* **The log monitor** (`firmware/particleman/monitors/log`, `os/log.mod`; PM-721) writes what the kernel itself prints to `/boot/os/kernel.log`: programs started and ended, faults, failures. What programs print isn't in it. Each line has its date and time, from ThinServer's clock (UTC for now: network.md 10.4, step 12). It writes at most once a second, and opens the file each time, so the file is whole after every write; the last second before a reboot can be missing. While ThinServer is away it keeps what it can't write, up to 2,048 bytes, and writes it when ThinServer is back. When the file is over 64 KiB at a boot, it becomes `kernel.old.log` (replacing the one there) and a new one is started.
* **Not yet:** a task can't take a stop itself (`lib/particleman/stop` is for programs), and a fault in a task isn't caught: it halts core 0, as any fault there does. A task that loops without calling the OS stops the whole kernel until it does.

`make test-particleman-tasks THINSRV=...` runs `mod_task` this way (`apps/particleman/kernel`): its arguments, a table of function values (relocated words), the heap through `host` (allocate, grow, free), a second task, a program on a worker, `ps`, `kill` both ways, a console read, Ctrl-C at a task in the foreground, a file, and a module that isn't there.
