# ParticleMan: The Kernel

Part of [ParticleMan](README.md). Processes, traps and vectors, OS calls, loading programs, the console, and moving data quickly.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 6. The kernel

The kernel, its modules and the `particleman` package are written in Action wherever that is practical, and in Particle assembly where it isn't (trap entry, say). StubOS is assembly, as are the worker stub and the I/O core's firmware, which are small and must fit their reserved space (595).

### 6.1 Processes

As in the proposal and Mr4OS: one process per worker core; PID = core number; core 0 is PID 0 (the kernel). Each worker has a record:

| Field | Purpose |
|---|---|
| State | `free`, `loading`, `running`, `waiting for OS`, `stopping` |
| Program name, arguments | As launched |
| Current directory | Inherited from the parent; changed by the process only for itself |
| Console bits | Foreground input owner; output allowed (`[FG]`, `[OUT]` in `ps`) |
| Open handles | Closed when the process ends, however it ends |
| Pending request | The OS call in progress, with its sequence number |
| Exit status | `0xFF00 | vector` for an unhandled trap, as Mr4OS |

```text
free -> loading -> running <-> waiting for OS -> stopping -> free
```

As built (phase 7, step 1): a program runs another with `PmCallRun` ("name args"; a name with no `/` is `/boot/prog/<name>.prg`, 9.1) on the first free worker, in the foreground unless `PmRunBackground`, and gets its core, its PID. `PmCallWait` waits for it to end and gives its exit status (at once if it has ended); a stop ends the wait with `PmErrInterrupted`. When a foreground program ends, the console goes back to the one that ran it. `PmCallProcesses` lists the processes (`PmProcEntry` and the name: core, state, flags for the console and a stop asked for), and `PmCallForeground` gives the console to a process (`fg`), or takes it back for the caller (`bg`); a process without it is muted, as before. The `particleman` package (`lib/particleman/particleman`) gives these and the earlier calls as Action functions, each a `TRAP 1` through the built-in `osCall` (PM-646, PM-647), so a program needs no assembly. `make test-particleman-run THINSRV=...` runs `prog_run`, which uses only the package.

As built (phase 7, step 2): a **task** in core 0 is a process too. Its PID is `PmProcTaskBase` (16) and up, one for each of the kernel's four task slots, so a PID below 16 is still a worker's core. `PmCallRun` runs a mini program (a `.mod` of kind `PmKindMiniProgram` or `PmKindMonitor`, named by its path, such as `prog/mod/mod_task.mod`; 9.1) as a task, and a program on a worker; the kernel tells them apart by the image's kind. Every call above works for a task as for a program: a task waits for, kills, lists and gives the console to programs and tasks alike, and `ps` lists the workers, then the tasks. The kernel reports a task as `task 16: ...`, as it does `worker 2: ...`. A process's name in `PmCallProcesses` is now the name it was run by without its path or its extension (`mod_task`, not `prog/mod/mod_task.mod`); its arguments keep the whole name. How tasks run is in [modules.md, 7.6](modules.md#76-running-mini-programs-and-monitors).

As built (phase 8, step 1): each process has its **current directory**, as the table above has it: it starts as its parent's (the kernel's is `/boot`), and every path a process gives is resolved against it ([devices_and_files.md, 9.1](devices_and_files.md#91-the-namespace)).

### 6.2 Traps and vectors

Particle's vectors are not Mr4OS's: vector 14 is a misaligned access and 15 an undefined opcode, so Mr4OS's "kill with trap 14" can't carry over. Agreed (602):

| Vector | On a worker | On core 0 |
|---|---|---|
| 0 | Reset, and `TRAP 0` = exit (decision B) | Reset |
| 1 | `TRAP 1`: an OS call | `TRAP 1`: an OS call from a module running in core 0 (the same API) |
| 2 | `MBOX` from core 0: a reply is ready, or a load command | `MBOX` from a worker or the I/O core: a request is ready |
| 3 | `MBOX` from core 0: stop cooperatively (`kill`) | — |
| 4 | `MBOX` from core 0, only for a program that is debugged: a breakpoint ([6.7](#67-debugging-a-program)) | The per-core timer, once it exists (410) |
| 5–13 | Free for programs (`TRAP n`), registered with the stub | Free |
| 14, 15 | Faults: reported to core 0 as an exit | Faults: the kernel prints and carries on, or halts |

`kill --force` doesn't use a vector: core 0 asserts the worker's reset (601), a store of the worker's bit to `NI_RESET` (624).

Why this layout:

* **`TRAP 1` must be vector 1:** `TRAP n` always raises vector `n`. So OS calls keep vector 1, as every earlier proposal has it.
* **`MBOX` notifications can't share vector 1.** A handler couldn't tell an OS call from a notification without a trap-cause register. `MBOX Rr, Rl` can raise any vector, so notifications move to vector 2, as the old proposal proposed. This is ParticleMan's convention only: Parcore is a separate build, and its core 0 keeps taking its redirects on vector 1.
* **One notification vector each way is enough.** What arrived (a reply, a load command, a request) is in the channel, which the handler reads anyway. A worker waiting in `WAIT` for a reply is woken by the same `MBOX`.
* **Stopping gets its own vector (3)**, so `kill` reaches a worker that is busy and not reading its channel, and the stub can stop the program at once and report the exit.
* **The timer on 4** keeps it apart from everything else, and only core 0 needs it at first (preemption of its tasks, 603).
* **Vectors 5–13 stay free** for programs and for later OS uses.

As built (phase 6, step 1): the kernel takes vectors 1–15 from StubOS at startup (PM-632). Vector 2 is an `MBOX` trap, which must return with `RETI` and keep every register; an Action `trap()` handler returns through R14, as a `TRAP` does, so the kernel's vector 2 is assembly (`firmware/particleman/kernel/kernel_hw.asm`, `_KNotify`): it records the notify word per core for the main loop, which serves them and sleeps in `WAIT` between. Since phase 12, step 13, Action has handlers for `MBOX` traps, `mbox(N)` (PM-756; the language guide, 3.12). The kernel's vector 2 stays in assembly (PM-757): it runs for every message to core 0.

As built (phase 12, step 13; PM-758): **a program's own handlers**. A program on a worker may have `mbox(N)` and `trap(N)` handlers on vectors 5 to 13. Its startup code gives the stub a table of them (`HandlerTable` in the stub's zero page: 16 words by vector); the stub jumps to the handler with every register as it was, but R14, which it leaves on the stack, and clears `HandlerTable` when the program ends. With no handler, a `TRAP n` ends the program, as before, and an `MBOX` is dropped, also when no program runs: both come to the same vector, and the stub tells them apart by the instruction before R14, which is the `TRAP` after a trap. The stub's own handlers for vectors 2 and 3 keep their registers on the stack, not in the shadow registers, which a trap handler of the program may be using. `particleman.sendMbox` sends to a program on another worker. The boards copy the stub from a ROM of 512 words, so the board's build leaves out what only psim uses; `make` checks its size.

As built (phase 6, step 4): **`kill`** is an `MBOX` on vector 3 (decision C, 601). The stub sets the zero page's `StopRequested`. A program that hasn't said it checks for stops is stopped at once, if it is running its own code, or at the end of the OS call it is in (once the reply is all read, so nothing is left in its channel); it exits with `PmExitStopped` (`0xFF03`). A program that has said so (`stop.checked()`, in `lib/particleman/stop`; PM-643) carries on where it was, and looks at `stop.requested()` at its own safe points: it saves and ends, or calls `stop.clear()` and carries on. The stub can't run a handler and then resume the program, as no instruction reads `EPC`, so the program is told rather than called. A console read or a wait the program is in ends first, with `PmErrInterrupted`, and so does one it starts while the stop is pending (the stop may come just after a read before it ended, step 4's race); a program that takes stops ends that with `stop.clear()` (`PmCallStopClear`, phase 7). If the program hasn't ended 2 s later, the kernel says `worker N: still stopping` and does nothing more (PM-642). **`kill --force`** resets the core (`NI_RESET`, 624): the kernel frees it, closes its files and drops anything it had sent; a core left loading by a load that failed part way is only freed this way. `PmCallKill` (R2 the core, R3 `PmKillForce`) does either, for a program and later the shell; it answers first, so a program can stop itself. **Fault reports** (PM-641): the exit report carries the PC after the status (`PmExitReport`): for a fault, the faulting instruction; for an unhandled `TRAP n`, the one after it. The kernel prints `worker 2: fault 14 (misaligned access) at 0x00001EBE, ended, exit 0x0000FF0E`. `make test-particleman-kill THINSRV=...` runs seven cases of `prog_kill`.

**The function in a fault report** (phase 12, step 8; PM-744). When a program ends with a fault or an unhandled trap, the kernel opens the file it was loaded from, reads its names section ([contracts.md, "Images"](contracts.md#images)) and says which function it was in: `worker 2: fault 14 (misaligned access) at 0x00001DC0 in OddRead+0x4, ended, exit 0x0000FF0E`. `+0x4` is the distance from the function's start. The kernel keeps only the path and the image's checksum of each running program. The report has no function, and is otherwise the same, when the file has no names, is damaged, or has changed since the program was loaded, when ThinServer is away, or when the address is in no image of the program's (after a jump to a wrong address). A fault in a library the program imports (phase 12, step 9; PM-746) names the library's function, from the library's file: the kernel also keeps where each running program's libraries are. After a `TRAP n` the address is the next instruction's, so the function is looked up from the `TRAP` itself. Trap 15 is both an undefined opcode and the compiler's checks (an array index out of bounds, a null reference).

As built (phase 7, step 2): on core 0, **vector 1** is the kernel's too (`_kOsCallSlot` in `kernel_hw.asm`, put there at startup as vector 2's is): a task's `TRAP 1` goes straight to the kernel's `taskCall`, on the task's own stack (PM-646). It keeps R3–R10 and the stack pointer, as the stub does. **Stopping a task:** `kill` asks it to stop as it asks a program: a console read or a wait it is in ends with `PmErrInterrupted`, and the task ends with `PmExitStopped` at the end of that OS call, or of its next one (a task runs only between its calls, so that is always soon, unless it loops without calling the OS). Ctrl-C at the console does the same for a task in the foreground. `kill --force` ends a task at once (`task 17: ended (kill --force)`); the kernel closes its files and frees its memory. A module can't take a stop itself yet (`lib/particleman/stop` is for programs: it uses the worker stub's zero page). A fault in a task is not caught yet: core 0's vectors 14 and 15 halt core 0, as before.

### 6.3 OS calls

Calls are synchronous for the caller. One call at a time waits for a blocking driver, ThinServer's (638), and the calls that don't need ThinServer are served meanwhile (PM-752; below). A worker's program executes `TRAP 1`; the stub raises `MBOX` vector 2 on core 0 to ask for its channel, sends the request when core 0 grants it, then waits for the reply (in `WAIT`, so the core sleeps) and returns to the program.

Register convention (as the Particle Computer proposal, on the Action ABI):

| Register | Into `TRAP 1` | Out of it |
|---|---|---|
| `R1` | Call number | Result |
| `R2`–`R4` | Arguments 1–3 | `R2`: error code (0 is success); `R3`, `R4`: further results if the call defines them |

Larger arguments go as a pointer and a length; the stub copies the bytes into the request, since core 0 can't read a worker's memory.

The wire format is fixed in [contracts.md, Talking to core 0](contracts.md#talking-to-core-0), including how workers take turns on core 0's channel (PM-614). In outline, every request starts with a two-word header, as Mr4OS's: the caller's core, the call number and a sequence number; then the payload's length in words, so core 0 can drain a call it doesn't know without losing framing. Mr4OS's three classes are a good start: scalar calls, buffer out (the worker sends data), buffer in (the worker receives data).

The first calls: console write and read, open, read, write, close, stat, list a directory, change directory, get arguments, get environment, exit, spawn (later), get time.

As built (phase 7, step 2): a task's call is the same call, served by the same code (`serveCall`), with no channel: the kernel reads the task's out bytes from core 0's memory and writes its in bytes there. A call that waits (a console read, a wait) gives way to the other tasks and to the workers until its answer comes; every call gives way once more after it is served, so a task that calls the OS in a loop can't keep the workers waiting (PM-645). `PmCallYield` (`particleman.yield()`) only gives way: a task that loops without calling the OS must call it in its loop. On a worker it does nothing.

As built (phase 7, step 3): **what the kernel starts.** StubOS's `run` variable, when it is set and not empty, names the one program the kernel runs, and no shell: a hook for tests and debugging (PM-650). The test kernels that still have compiled-in programs run those. Otherwise the kernel reads `/boot/os/boot.cfg` ([devices_and_files.md, 9.2](devices_and_files.md#92-bootcfg)) and starts its `shell` in the foreground, as process 16 when it is a mini program. When the shell ends (it returns, it is killed, or it doesn't start), the kernel says `shell: starting it again` and does; after `shell_restarts` ends in a row each within 5 s of the start (3 by default; 0: never), it says `shell: it has ended N times in a row, back to StubOS`, stops every process with `kill --force`, and ends (PM-649). From the second quick end on, it waits 1 s first. Every start but the first gives the shell the argument `--restart`, so it runs `boot.do` only once a boot (phase 7, step 4; PM-653). **The environment** (PM-648) is StubOS's variables, one for the whole system: `PmCallSetEnv` sets or removes one, `PmCallEnvList` lists them all. **`fg --fgoutput`** (PM-651): `PmCallForeground` with `PmFgOutput` lets a process print while another has the console; plain `fg` gives the console and mutes everyone else; `PmFgMute` (`bg`) mutes a process and takes the console back if it had it.

As built (phase 12, step 12): **while a call waits for ThinServer** (PM-752). The driver has one buffer to send from and one to receive in, so one call at a time has ThinServer: here it is called the owner. The owner waits on its own stack, in the driver (`waitMessage`, and `HwStream` for a file read or a load). When a tick or a worker's request comes, the driver calls the kernel's `meanwhile` before it sleeps again, and `meanwhile` serves what doesn't need ThinServer:

* reads of the keys on the serial port, pipes, files in a loaded driver such as the RAM disk, prints on the serial port;
* `sleep`, time limits, `wait`, Ctrl-C, `kill`, the log's reads, `ps`, the arguments, the environment, the current directory;
* the tasks in core 0, until they make a call that needs ThinServer.

A call that needs ThinServer is kept, with its words, and the kept calls are served in the order they came. `needsServer` in `kernel.act` decides which are which; a call it doesn't list only waits for its turn, so a new call is safe before anyone thinks of it. The words of each kept call (at most 2 KB) are in memory of their own from core 0's heap, so the kept calls never take the room of a call that could be served now. Until 27 December 2026 they shared 4 KB, given back only when no call was kept: with two programs and a mini program always writing files, it filled, and every other program stood still. While a call waits, these wait too: opening any path, windows, printing when the console is in ThinServer's window, `kill --force`, the end of a program, and anything a program does before it is all started.

How it works: `HwMeanwhile` runs `meanwhile` on the kernel's own stack, also when the owner is a task, so tasks need no bigger stacks. The buffers all calls share (`reqWords`, `replyBytes`, `outBytes`) and the route of the workers' channel are put back before the owner goes on. A tick with nothing to serve costs only a check (`somethingNow`), and loads stay in their budget (6.6). The driver's time limits run on meanwhile. A program's time limit on a connection's read is checked only afterwards: the answer on its way may hold the data for it, which would be lost if the read had already ended (found 25 December 2026). If a call that needs ThinServer is ever served by mistake, the serial port says `a call for ThinServer inside another`.

Once the owner is done, the main loop (`nextPending`) serves a tick first, then the exits, then the kept calls. After a tick, a worker that waits goes before the next tick. Otherwise a mini program whose every call waits for ThinServer longer than a tick (50 ms) would bring a new tick each time, and no program's exit would be seen (26 December 2026).

`make test-particleman-async` holds each of ThinServer's answers until another program has printed two more lines, with programs on workers and tasks in core 0 in every combination, and with three programs that write 2 KB blocks without a pause, then stops programs while answers come late and some are lost. A file read whose answer takes more than 500 ms is asked for again with a new number, so ThinServer must answer reads within that time, as before.

### 6.4 Loading a program

As Mr4OS's streaming loader: core 0 picks a free worker, sends it a load header (load address, length, entry, BSS size, stack needed), then the image straight from the file, a block at a time, with no staging copy in core 0. The stub writes it to memory, loads the libraries it imports (section [7.5](modules.md#75-imports-and-loading)), sets the startup marker, and calls the entry. If `main` returns, the stub exits with its result.

As built (phase 6, step 3): the file calls through the ThinServer driver, built into the kernel (633): open (R2 the `PmOpen` flags: create, a container), close, read, write, position, relocate, read entry (the `PmEntry` layout, then the name and a NUL; 0 bytes at the end of the container), and meta (the `PmMetaInfo` layout). Each process has up to 8 files open; its handles are its own (1 to 8), and the kernel closes them when it ends (639). `/boot` and `/device/thinsrv/files` are the server's root, and a path with no leading `/` is in `/boot`. The kernel starts the driver when StubOS's `ip` names a server (StubOS sets it when it boots from one): it gives the I/O core its Config with ticks every 50 ms (637), opens its session, and pings it every 10 s. `make test-particleman-files THINSRV=...` boots the kernel from a real thinsrv and runs a program that reads, writes and lists files there; `make particleman-sim THINSRV=...` runs the same in psim with the terminal as the console.

As built (phase 6, step 2): the first calls are console write and read, get arguments and get environment (PM-636 for their buffers). The environment is StubOS's variables, read where they are (PM-628). A program's arguments are NUL-ended strings the kernel keeps from when it started it. The foreground process, until the shell (phase 7) the program started last, owns the console: its writes are printed and its reads served; another's writes are dropped and reported as written, and its reads wait. A read waits for at least one byte; while one waits, the kernel polls the console rather than sleeping, as console input raises no `MBOX`. Only the serial console fills the role yet; ThinServer's comes in step 3 (PM-635).

As built (phase 6, step 1): `firmware/particleman/kernel/kernel.act` loads a program compiled into it (`BootProgram`, made by `pm_image.py embed`) onto worker 2, a block of up to `PmChunkWords` words per message; the worker stub writes it into place and starts it. Loading from ThinServer comes in step 3.

### 6.5 The console

**The console is the serial port** (609), and it belongs to the kernel: StubOS, the kernel's messages, the shell and the foreground program all use it. In psim it is channel 0.

**Ownership,** as Mr4OS: the foreground process gets keyboard input and exclusive output; background processes are muted unless `fg --fgoutput` lets them through. Ctrl-Z sends the foreground to the background (with the shell, phase 7); Ctrl-C stops it, unless it is in raw mode (below). A process's ThinServer window (section [10.3](network.md#103-sessions)) is separate from the console and isn't muted. As built (phase 8, step 4): a process with a window of its own writes and reads there, never on the console, and is never the console's foreground; Ctrl-C and Ctrl-\ typed in its window stop it (PM-666).

**The console keys** (PM-640, PM-643). Each process's console is in one of two modes, normal unless it asks for raw:

| Key | Normal mode (the default) | Raw mode |
|---|---|---|
| Ctrl-C | The kernel asks the foreground process to stop (or the one with a window that it waits for, PM-763); a second press while it is stopping resets its core | Comes to the process as a byte (3), like any other key: a text editor's copy, say |
| Ctrl-\ | As Ctrl-C | As Ctrl-C in normal mode: the key the kernel always keeps, so a raw process that hangs can still be stopped from the keyboard |

* **Asking for raw mode:** `PmCallConsoleMode` with `PmConsoleRaw` (`PmConsoleNormal` to go back); it returns the mode the process had. The mode is the process's own: it goes back to normal when the process ends. A program that wants Ctrl-C for itself uses raw mode; the shell does, so at its prompt Ctrl-C clears the line being typed (phase 7).
* **Taking a stop:** a stop asked for by Ctrl-C, `kill` or `PmCallKill` ends a program at once, unless it has said it checks for stops itself (`stop.checked()`, `lib/particleman/stop`). Then it carries on where it was, and looks at `stop.requested()` at its own safe points: it saves and ends, or calls `stop.clear()` and carries on. A console read or a wait it is in ends at once with `PmErrInterrupted`, and so does one it starts while the stop is pending. `stop.clear()` tells the kernel too (`PmCallStopClear`), so its reads and waits wait again, and a later Ctrl-C asks again rather than resetting it.
* **What can't be caught:** a reset: `kill --force`, or a second press of Ctrl-C or Ctrl-\ while the process is stopping.
* **With no process running,** the key is only shown (`^C`).

**A second console, later.** ThinServer is to get a serial console too (a terminal in a window), and it will also belong to the kernel. So the kernel has one **primary console** at a time, and a way to switch it. Agreed (610):

* The console is a role filled by a device: `/device/serial` (the board's serial port, always present) and later `/device/thinsrv/console`. The kernel reads and writes the primary console through the driver table, so nothing above the kernel knows which it is.
* It starts as the serial port. `console = "thinsrv"` in `boot.cfg`'s environment, or the shell command `console <device>`, switches it. (As built, phase 7, step 3: the kernel chooses the console from StubOS's variables before it reads `boot.cfg`, so a `console` in `[env]` takes effect at the next boot, as the variables stay; the `console` command, `PmCallConsole`, came in phase 8, step 2: `console thinsrv/console` moves it, `console serial` brings it back, and the old console gets a line saying where it went.) A switch moves keyboard input and all console output; the old console gets one line saying where the console went.
* If the ThinServer console's session is lost (the server stops, or its lease expires), the kernel switches back to the serial port and says so there.
* No mirroring to both at first: it complicates input (whose keys count?) and isn't needed to move between them.

As built (phase 6, step 3b, 635): the console is a role. `console=thinsrv` in StubOS's variables moves it to ThinServer's console window, on the kernel's session, when the server has one (`THINS_CAP_CONSOLE`); the serial port says `console: on thinsrv`. Output goes as `CONSOLE_TX`, a line at a time, each newline as CR LF (the window is a terminal); input comes as `CONSOLE_RX`, each acknowledged and one sent again dropped, Enter's CR as a newline. The kernel echoes what a console read takes, as neither psim's terminal (raw mode now) nor the window echoes. If the session is lost the console goes back to the serial port, which says why; it goes back there too when the kernel ends. `make test-particleman-console THINSRV=...` checks it through a relay that types a line in. The device path `/device/thinsrv/console` and the shell's `console <device>` come with the device tree and the shell (phase 7).

As built (phase 12, step 4; PM-732): **a ThinServer that goes away.** When it hasn't answered for about 3 s, the kernel says so (`thinsrv: no answer; the kernel looks for it every 5 seconds`), after the console has come back to the serial port if it was in the window. Until then a call that needs ThinServer waits; from then on it fails at once (`the device didn't answer`), and programs that don't need it go on. Every 5 s the driver sends one `SESSION_OPEN` and waits for nothing, so the shell isn't held up. When the answer comes, a new session is open (`thinsrv: found again`): files and programs work, handles from before are refused, and windows from before are closed. The console stays on the serial port until it is moved again. A ThinServer that was away for less than that is asked for its session again, as before, and keeps the console. `make test-particleman-lost THINSRV=...` moves the console from the shell, and stops and starts thinsrv.

As built (phase 6, step 4; PM-640): the kernel reads console input as it comes, so a key acts at once, and keeps the rest for reads. Ctrl-C asks the foreground process to stop, and a second while it is stopping resets its core. A process in raw mode (`PmCallConsoleMode` with `PmConsoleRaw`; a text editor, say, or the shell) gets Ctrl-C as a byte (3) instead, and the kernel doesn't echo what it reads (phase 7, step 3): it shows what it likes, as the shell does when it edits its line. Ctrl-\ acts as Ctrl-C does in either mode, so a raw program can always be stopped from the keyboard. With no process running, the key is only shown (`^C`). Without the I/O core's ticks (no ThinServer) the kernel polls the console rather than sleeping, and "still stopping" is never said. In psim, `--console-keys` passes the keys to the console from a terminal, Ctrl-] ending psim; `make particleman-sim` used it until phase 7; it now boots to the shell, where `prog_kill spin` (in its boot tree) tries them, with your keys passed through a pipe (Ctrl-] ends psim).

**Output, messages, and what a program runs** (AT 6.3; [contracts.md](contracts.md)). Each process has three slots after its handles: its input, its output and its messages, when they aren't the console's. `printSlot` finds where a write goes: the process's own slot, then its window, then those of the process that ran it (`procShares`), and else the console. When a process ends, those it ran are its parent's, and the console goes back to that one after them.

**Reads with a time limit** (phase 12, step 11; PM-753; [contracts.md](contracts.md)). The kernel serves such a read as any other. If it has to wait, the kernel keeps its limit (`limitRead`), and the tick after the time is up ends the wait (`checkLimits`). The kernel looks at the ticks before it takes the next request, so programs that ask again and again without waiting don't hold up the clock or the others' input.

---

### 6.6 Throughput: not repeating Mr4OS's slow loads

In Mr4OS, starting a program or reading a file is very slow. From reading its code (not measured), the causes are:

* **The SD card is read a byte at a time:** one register write and a busy-wait per byte over SPI (about 12 MHz at most), through a function call each.
* **Every word costs a subroutine call.** The worker stub's copy loop calls `_noc_rx_word` for each 16-bit word, and its jumps are built with `LOAD16`: about ten instructions to move two bytes. Core 0 pushes each word from ACT4 the same way.
* **One request at a time, polled.** Core 0 serves OS calls from the same loop as the shell (`msg_pending`), with one shared sector buffer, and each read moves a small, fixed number of words and waits a full round trip before the next.
* **Small receive FIFOs** (16 words) with flow control, so a sender often stalls.

This matters all the more because programs are always loaded over channels, even on the Pano G2 with its DRAM: no core can reach another's memory (617; [boot_and_memory.md, 5.4](boot_and_memory.md#54-memory-on-the-pano-g2)).

ParticleMan has the same shape, and one hop more on the Pano G2 (ThinServer, the I/O core, core 0, then the worker), so it would be as slow or slower if built the same way. Most of these causes are design choices, though, not limits of the hardware. The rules:

1. **Tight copy loops, in assembly.** Each hop's inner loop is a `FIFO.R` and a post-increment store (`ST32 (Rr++), Rl`, the pointer modes), unrolled: about 2–3 cycles per 32-bit word, in the stub, in core 0's forwarding and in the I/O core. Particle's channels carry 32-bit words, twice Mr4OS's per operation.
2. **Whole blocks, not small calls.** A program load streams the whole image as one transfer. An OS `read` moves the whole buffer the program asked for in one request, streamed in chunks, not a few words per call.
3. **Driven by `MBOX`, not polling.** A request wakes core 0 on vector 2 ([6.2](#62-traps-and-vectors)). Core 0 serves data transfers before the shell, and keeps a buffer per worker, so one slow transfer doesn't hold up the others.
4. **Several ThinServer reads in flight.** Over a network the round trip, not the wire, sets the speed: one 1 KiB read per round trip gives about 1 MiB/s at a 1 ms round trip. `thinsrv.mod` keeps a window of reads in flight (4–8 to start), which the protocol already allows: each read names its own offset, so the replies can arrive in any order and a retry is safe. This needs nothing new from ThinServer.
5. **Later, bulk data skips core 0.** With workers' own endpoints (599), core 0 can ask the I/O core to deliver a file read's data straight to the worker's channel, while core 0 keeps the session and the handles. The I/O core's message to core 0 has a destination field from the start, so this needs no change of format.
6. **Measured from the start.** Phase 6 adds a throughput test in psim: cycles per word for each hop, and the time to load a 32 KiB program and read a 256 KiB file from a `thinsrv` on the host. Its targets are set in phase 1, before the code, and it runs with the other tests, so a slow change shows at once.

As built (phase 6, step 3c): StubOS's `run` variable, `name args`, makes the kernel load `/boot/prog/<name>.prg` from ThinServer onto worker 2, with `name args` as its arguments; without it, or without a server, the compiled-in programs run as before. The kernel reads the image's header and checks it (the magic, a program, the size), sends the Load notify and a first message holding the `PmLoad` header and the image's header, then calls the driver's `readTo`, which sends the rest of the file to the worker a message a block (1,008 bytes, 252 words) as the answers come. The loop that does it is assembly (`HwStream` in `kernel_hw.asm`): it keeps 4 reads in flight, checks that an answer is the next block's, and copies its words from the I/O core's channel straight to the worker's; a block that comes early waits in the driver until the ones before it are sent. The copy loops of all three hops are unrolled (rule 1), the first pass entering part way so that no separate loop does the last few words: core 0's by 32 (a `FIFO.R`, a `FIFO.TRYW` and its branch a word, as a write to a full channel is dropped), the stub's by 32 (a `FIFO.R` and a post-increment store), the I/O core's by 4 (it is built without long branches). Between a message's notify and its words core 0 polls, and otherwise sleeps; `datagramWaiting` now counts the messages notified and not yet read, as a flag left set by a message already read made core 0 poll through whole round trips. `make test-particleman-load THINSRV=...` loads a program with 32 KiB of data and one with a word, checks that each saw its arguments and all its data, and measures the load with psim's `--core-stats` (the results are in [contracts.md](contracts.md#throughput-targets)).
As built (phase 6, step 3d): the OS `read` call moves the whole of what the program asked for in one reply (rule 2), at most what is left of the file, with no cap: the reply's first message holds the result and the error, then `readTo` streams the data as for a load. The stub puts a reply's words straight into the buffer, 32 at a time, while the buffer is word-aligned and the message fits; otherwise, as before, a byte at a time. Since the worker is told the bytes before they come, a read that fails part way sends zeros for the rest, and the serial console says so. The same target reads a 256 KiB file through the call, 16 KiB a call, and takes each core's busy share of the time between two marks in the program (`pasm --symbols` gives their addresses; psim's `--core-idle` keeps the I/O core's poll loop out of its busy cycles). `_kTicks` and `_datagramWaiting` are in the kernel's image, not its BSS: with a large program compiled in, the BSS goes past 0x10000, beyond `LDI`'s reach.

### 6.7 Debugging a program

As built (AT 6b.3 and 6b.4, 30 December 2026). One program debugs another on a worker of its own. [`debug`](programs.md#the-debugger) does it with the package `lib/particleman/debug`, which has these calls as functions. `make test-particleman-debug` tests it, and on a board, `test/debug.do` in the shell.

**Starting.** `PmCallRun` with `PmRunDebugged` loads the program, and with it the **debugger's part** (`firmware/particleman/kernel/debugger_part.inc`, about 400 bytes, kept in the kernel's image): code at `PmDebugPartBase`, between the stub and the program. The part is what the stub starts. It puts itself in the worker's vectors 4, 14 and 15, and stops before the program's first instruction. The stub isn't changed: the boards' ROM for it is full.

**Stopped.** The part keeps the registers at `PmDebugRegs` and makes an OS call, `PmCallDebugged`. Its answer is a command: read memory, write memory, or go on. It makes the call again with what it read. So a stopped program is one that waits in an OS call, and `kill` works as for any other. The registers are memory too: the debugger reads and writes them there.

**The debugger's side** is `PmCallDebug`, with a `PmDebugOp` value: wait for a stop or the end, read, write, go on, and put breakpoints in a program that runs. The kernel only passes these on; what a line, a breakpoint or a step is, it doesn't know.

| Stops at | How |
|---|---|
| A breakpoint | `PmDebugStop` (`TRAP 14`) in place of an instruction. It changes R14, so it goes only where R14 isn't in use: in a debug build, where a line starts, and where a function returns to |
| One instruction | Jumps and branches are worked out (`lib/particleman/step`). Any other runs with `JMP Rx, Rx` after it, which goes to `PmDebugStepAt`. The debugger puts Rx back |
| A fault | Vectors 14 and 15. The program can be looked at where it is, but not go on |
| A line of a program that runs | Core 0 sends an `MBOX` on vector 4 for each breakpoint, with its address, at most `PmDebugBreaks` at a time. The part puts it there, and says so after the last (`PmNotifyKindPatched`) |

**Ctrl-C** typed for a program that is debugged, at the console or in its window, goes to its debugger: the debugger's wait ends with `PmErrInterrupted`.

**The end.** When a program that is debugged ends, the console says so, and then its debugger's next wait does; until then no other program gets its worker. When the debugger ends first, the kernel stops what it debugs. The vectors stay the part's, also for the next program on that worker: at a fault it asks the kernel, hears that nobody debugs this program, and goes to the stub's own code (`PmStubTrapExitAt`).

**What it can't do:** programs in core 0 (the kernel must go on); code past 64 KiB (the part's branch back doesn't reach); a stop in an `mbox` handler or in code with `DI`, as the part's OS call turns the `MBOX` traps on; and a step over `RETI`, `XCHGALL`, `XCHGMOST` and `HALT`.
