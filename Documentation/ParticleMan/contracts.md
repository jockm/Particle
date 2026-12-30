# ParticleMan: Contracts

Part of [ParticleMan](README.md). The binary contracts every part of ParticleMan builds against: memory, vectors, how a worker talks to core 0, how a program is loaded, the image format, the I/O core's messages, and the throughput targets. This is phase 1 of the plan.

Every number is a named constant, defined once in [`firmware/particleman/abi/particleman_abi.json`](../../firmware/particleman/abi/particleman_abi.json) and listed with its value in [ABI Constants](abi_constants.md). This document names the constants and doesn't repeat their values, so the two can't disagree. Action code imports them (`import "github.com/jockm/Particle/lib/particleman/abi";`, then `abi.PmVectorOsCall`); assembly includes `lib/particleman/abi/abi.inc`.

A number in brackets such as (601) is a decision, listed in the overview.

---

## Changing a contract

1. Edit the JSON source, never a generated file.
2. Run `make particleman-abi`. It checks the source (CamelCase names, no name twice, values that fit, aligned layouts, bit fields that don't overlap) and rewrites the Action package, the `.inc`, the two self-checks and [ABI Constants](abi_constants.md).
3. `make test-particleman-abi` checks the generated files are current and that the Action package and the `.inc` both carry every value.
4. A change that an older stub, kernel or image can't follow (a field moved, a number reused) raises `PmAbiVersion`, or `PmImageFormatVersion` for the image header. Adding a constant, or a call number not used before, doesn't.

Names follow the naming rule (toolchain.md, 13.1): CamelCase, with `Pm` in front of everything except the driver types (`DeviceErr...`, `DeviceEntry...`), which keep the names section 8.2 gives them.

Three kinds of group generate their own names:

| Kind | From a field `Name` of a group with prefix `PmX` | Example |
|---|---|---|
| Layout (bytes in memory) | `PmXNameOffset`, and the group's size | `PmImageKindOffset`, `PmImageHeaderBytes` |
| Bit field (parts of a word) | `PmXNameShift` and `PmXNameMask` (the mask before shifting) | `PmMsgSeqShift`, `PmMsgSeqMask` |
| Enum | An Action `enum` of the group's name; plain `.define`s in assembly | `abi.DeviceErr`, `abi.DeviceErrNotFound` |

So a field is read with `(word >> PmMsgSeqShift) & PmMsgSeqMask`, in either language.

---

## Memory

The maps are in [boot_and_memory.md, 5](boot_and_memory.md#5-memory-maps-proposed); these are the addresses that are fixed.

**A worker:**

* `PmStubZeroPageBase` up to `PmStubZeroPageBytes`: the stub's words, laid out by the `PmStubZp` group. `PmStubZpStartupMarkerOffset` holds `PmStartupMarker` while a program runs (decision B). `StopWanted` and `StopRequested` are a program's side of a stop (PM-643; phase 6, step 4, which grew the zero page by them and raised `PmAbiVersion` to 2).
* From `PmProgramZeroPageBase`: the program's `fast` globals. Today's compiler starts them at `0x0004`; `--type program` starts them here (toolchain.md, 13.2).
* `PmTrapWordsBase` and `PmVectorTableBase`: as every Particle program has them. The stub owns the vectors.
* `PmWorkerStubBase` up to `PmWorkerProgramBase`: the stub.
* `PmWorkerProgramBase`: the program's image (programs aren't position-independent, 596).

**Core 0:** StubOS from `PmStubOsBase`; `PARTICLE.OS` at `PmBootPoint`, entered at `PmBootPoint + 4` (decision F). StubOS stays after boot (600), and vector 0 stays StubOS's.

---

## Vectors and exits

The vectors are the `PmVector` group (602; [kernel.md, 6.2](kernel.md#62-traps-and-vectors)).

A worker's program ends in one of three ways, and the stub reports each to core 0 with a `PmCallExit` request whose argument is the exit status:

| How | Exit status |
|---|---|
| `main` returns | `main`'s result (R1) |
| `TRAP 0` while the startup marker is set | R1 at the trap |
| A `TRAP n` or a fault the program has no handler for (vector `n`); an `MBOX` without a handler is dropped (PM-758) | `PmExitTrapBase \| n` |
| A stop (kill), for a program that doesn't take stops itself | `PmExitStopped`, which is `PmExitTrapBase \| PmVectorStop` |

The report's payload is the `PmExitReport` layout: the status, then the PC (PM-641): for a fault, the faulting instruction; for an unhandled `TRAP n`, the instruction after it; otherwise 0. A stub before `PmAbiVersion` 2 sent the status alone, and the kernel still takes that. The stub clears the marker after reporting, and a forced reset clears the whole zero page (decision B, 601).

Core 0 asks a program to stop with an `MBOX` on `PmVectorStop` (its value isn't used); the stub's side is in [kernel.md, 6.2](kernel.md#62-traps-and-vectors). `kill --force` is a reset (`NI_RESET`).

---

## Talking to core 0

Each core has four channels today (0–3), so core 0 can't give every worker a channel of its own. And if several workers wrote to one channel at once, their words would interleave. So workers take turns: a worker asks for the channel with an `MBOX`, core 0 grants it to one worker at a time, and only that worker writes.

**Agreed (PM-614).** The other way, a channel pair per worker, needs the NoC's planned 16 channels and still limits a molecule to about 14 workers.

### The channels

| Core | Channel | Carries |
|---|---|---|
| Core 0 | `PmChanConsole` | The serial console |
| Core 0 | `PmChanCore0Io` | Messages to and from the I/O core |
| Core 0 | `PmChanCore0Workers` | Messages to and from the worker that holds the grant |
| A worker | `PmChanWorkerOs` | Messages to and from core 0 |
| The I/O core | `PmChanIoCore0` | Messages to and from core 0 |

A worker's `PmChanWorkerOs` routes to core 0's `PmChanCore0Workers` from boot, and never changes. Core 0 changes two entries of its own table with `CONFIG` ([mbox_design.md, part 6](../mbox_design.md)): the route of its `PmChanCore0Workers` output (which worker it sends to), and the sender its `PmChanCore0Workers` input accepts (which worker holds the grant).

### Notifications

An `MBOX` on `PmVectorNotify` carries a notify word (the `PmNotify` bit field): what happened (`PmNotifyKind...`), the request's sequence number, and its call number. The receiver reads the sender's core from `NI_MBOX_SOURCE`.

### Messages

Every message on these channels is:

1. A header word (`PmMsg` bit field): the call (`PmCall...`), the worker's core, and the sequence number. A reply echoes all three, so a mixed-up reply is caught.
2. A length word (`PmLen` bit field): the payload's words, at most `PmChunkWords`, and `PmLenMore` when another message of the same transfer follows.
3. The payload.

A transfer bigger than `PmChunkWords` is several messages with the same header, all but the last with `More` set. Every reply's first message starts with `PmReplyFixedWords` words: the result (R1) and the error (R2).

### An OS call

```text
program            worker stub                         core 0
TRAP 1 ----------> Seq + 1; MBOX core 0, Notify:
                   Request (Seq, Call) -------------->  queue it (one per worker)
                   WAIT                                 when the channel is free:
                                                          CONFIG input sender = worker
                                                          CONFIG output route = worker
                   <---------------------------------- MBOX worker, Notify: Grant
                   send the message(s): header,
                   length, R2-R4, any buffer -------->  read it all; the next worker
                   WAIT                                 may be granted now
                                                        ... do the call (ThinServer, say) ...
                                                          CONFIG output route = worker
                   <---------------------------------- MBOX worker, Notify: Reply
                   <---------------------------------- the reply message(s)
                   read the reply; R1 = result,
<----------------- R2 = error; return
```

Core 0 sends to a worker without a grant: it is the only sender to a worker's `PmChanWorkerOs`. It sends the `Reply` notification first, then the reply's words, so the worker is reading while they come: a `FIFO.W` to a full channel is dropped (particle_spec.md), and a reply can be longer than a channel holds. Both sides write with `FIFO.TRYW` and wait while the channel is full. (Phase 6, step 1: until then this said the words came first.)

Arguments: R1 is the call number, R2–R4 its arguments (kernel.md, 6.3). A call's buffer is in its number (PM-636): bits 7:0 are the call, and bit 8 (`PmCallOut`) and bit 9 (`PmCallIn`) say which way bytes go, so the stub needs no table of calls:

| Class | Bits | R2 | R3 | R4 | Bytes |
|---|---|---|---|---|---|
| Scalar | neither | an argument | an argument | an argument | none |
| Out (console write, write) | `PmCallOut` | an argument (a handle, say) | the buffer | its bytes | sent after R2–R4, packed into words, first byte lowest |
| In (console read, read, get arguments) | `PmCallIn` | an argument | the buffer | its room | come after the result and the error; the stub copies at most R4 of them, and R1 in all |
| In-out (get environment) | both | the bytes to send | the buffer | its room for the answer | sent, then the answer copied into the same buffer |

A transfer longer than a message holds is several messages, each with the same header and `More` on all but the last. R1 is the bytes moved; R2 the error. Errors are `DeviceErr` values (0–31) passed through from a driver, or `PmErr...` values (32 up) from the kernel.

### The file calls

As built in phase 6, step 3 (the classes of the table above):

| Call | Class | R2 | R3, R4 | R1 |
|---|---|---|---|---|
| `PmCallOpen` | Out | `PmOpen` flags: `PmOpenCreate`, `PmOpenContainer`, `PmOpenTruncate` (the file is empty once it is open) and `PmOpenAppend` (the first write goes to its end, as it is when it is opened) | the path | the process's handle (1 to 8) |
| `PmCallClose` | Scalar | the handle | | 0 |
| `PmCallRead` | In | the handle | the buffer, its room | bytes read: all the room asked for, fewer at the end of the file (no cap; phase 6, step 3d); a pipe or a connection can have a time limit (below) |
| `PmCallWrite` | Out | the handle | the bytes | bytes written |
| `PmCallPosition` | Scalar | the handle | | the position |
| `PmCallRelocate` | Scalar | the handle | R3: the new position | the position |
| `PmCallReadEntry` | In | the handle of a container | the buffer, its room | the `PmEntry` layout, the name and a NUL; 0 at the end |
| `PmCallMeta` | In-out | the path's bytes | the path, then the `PmMetaInfo` layout comes back (size, flags, its `DeviceEntryType`, phase 8, and when it was last written, in seconds since 1970; 0 when that is not known, AT 6.3) | its bytes |
| `PmCallDelete` | Out | | the path | 0; a container must be empty (`DeviceErrNotEmpty`) and no process's current directory (`DeviceErrInUse`) |
| `PmCallRename` | Out | `PmRenameReplace` or 0 | the two paths, each ending in a NUL | 0; both on the same device (else `DeviceErrUnsupported`), the second not there (`DeviceErrExists`). With `PmRenameReplace` a file that has the second name is replaced, unless the two names differ only in upper and lower case: a server that takes those for the same name would delete the file |
| `PmCallSetMeta` | Out | | the `PmMetaInfo` layout (only its flags used), then the path | 0; without `PmMetaCanWrite` the file is read-only; `PmMetaCanRead` can't be cleared |
| `PmCallChangeDir` | Out | | the path | 0; it must be a container (else `DeviceErrNotFound`) |
| `PmCallGetDir` | In | | the buffer, its room | the current directory, absolute, and a NUL |
| `PmCallGetTime` | In | | the buffer, its room | the `PmTime` layout: seconds since 1970 (UTC), milliseconds, the host's offset from UTC in minutes |

`PmCallConsole` (in-out; phase 8, step 2): the buffer holds a device's path (R2 its bytes; 0 only asks) and gets the primary console's path back, with a NUL: `/device/serial` or `/device/thinsrv/console`.

The last six in the table are phase 8, step 1's; a directory is made with `PmCallOpen` and `PmOpenCreate | PmOpenContainer`. A path is resolved against the process's current directory, which starts as its parent's (the shell's: `/boot`); `.` and `..` work. `/boot` and `/device/thinsrv/files` are ThinServer's root ([devices_and_files.md, 9.1](devices_and_files.md#91-the-namespace)).

### The process calls

As built in phase 6, step 4 (kill, the console mode), phase 7, step 1 (the rest) and step 2 (tasks, `PmCallYield`). A process is known by its id: a worker's core, or `PmProcTaskBase` (16) and up for a task in core 0; "the core" below is either.

| Call | Class | R2 | R3 | R1 |
|---|---|---|---|---|
| `PmCallKill` | Scalar | the core | `PmKillForce` to reset it | 0; `PmErrBadArgument` for a core that isn't a worker, `PmErrNotRunning` for one with no program |
| `PmCallConsoleMode` | Scalar | `PmConsoleNormal` or `PmConsoleRaw` | | the mode it had |
| `PmCallRun` | Out | `PmRunBackground`; `PmRunWindow`: a window of its own first (phase 8, step 4) | the command line, "name args" | its core (phase 7), or its task's id for a mini program (a `.mod`, step 2); `PmErrNoFreeCore` (no free worker, or no free task), `PmErrNoMemory` (no room in core 0), `DeviceErrNotFound`, `PmErrBadImage` |
| `PmCallWait` | Scalar | the core | | its exit status, once it has ended; `PmErrInterrupted` if the caller is stopped |
| `PmCallProcesses` | In | | the buffer, its room | bytes: for each process the `PmProcEntry` layout, then its name (`PmProcNameBytes`) |
| `PmCallForeground` | Scalar | the core (the caller's own: take it back) | `PmFgOutput`: let it print too (`fg --fgoutput`); `PmFgMute`: mute it, and take the console back if it had it (`bg`); 0: give it the console, muting every other (step 3) | the core that had the console |
| `PmCallStopClear` | Scalar | | | 0: the caller carries on after a stop it took itself (`stop.clear()`); until then its console reads and waits end at once with `PmErrInterrupted` |
| `PmCallYield` | Scalar | | | 0: a task in core 0 has given way to the others and to the kernel (step 2); on a worker it does nothing |
| `PmCallSetEnv` | Out | the name's bytes | the name, then the value | 0: set (an empty value removes it); `PmErrNoMemory` when StubOS's 512 bytes of variables are full (step 3, PM-648) |
| `PmCallEnvList` | In | | the buffer, its room | bytes: every variable, `name=value` with a NUL, as many whole ones as fit |
| `PmCallChannel` | Scalar | the end the caller keeps: `PmChannelKeepOut` (1), `PmChannelKeepIn` (2), or 0 | | a channel of the caller's for a child, `PmSpawnFirstChannel` (2) or 3 (phase 9, step 5; PM-682, PM-708): with R2 1 or 2, only that half of it, its output or its input, so one number carries a link each way, to different children; with 0, the whole channel. `PmErrNoChannel` when no such half is free. A half goes back when the child it went to ends, or when a spawn with it fails (with the whole channel's other half, when it was taken whole and not used). A spawned child's own ends are its channels' halves too, so it gets the other halves for its own children. `chan.create()` makes this call |
| `PmCallWindowClose` | Scalar | | | 0: the caller's window is closed, its session on ThinServer ended, and its writes and reads go to the console again; 0 too without a window (phase 11, step 6; PM-707). `ui.close()` makes this call |
| `PmCallReboot` | Scalar | `PmRebootForce` or 0 | R3: how long to wait, in ms | no answer when it reboots: every other program is asked to stop, and once all have ended every task ends, every worker is reset, the windows and ThinServer's session close, and the kernel's `main` returns to StubOS (phase 11, step 8; PM-704). `PmErrTimedOut` when programs were still running when the time was up (they go on; with `PmRebootForce` they are reset and the reboot goes ahead), `PmErrInterrupted` if the caller is stopped meanwhile, `PmErrBadArgument` while another reboot waits |
| `PmCallSleep` | Scalar | how long, in ms | | 0, after at least that long, and up to two of the kernel's 50 ms ticks longer (phase 12, step 1; PM-724); 0 at once for 0 ms. `PmErrInterrupted` if the caller is stopped meanwhile, `DeviceErrHWError` when the kernel has no ticks (no ThinServer) |
| `PmCallLogRead` | In | `PmLogWait` to wait for some | the buffer (64 bytes at least), its room | bytes: what the kernel itself has printed since the last read, as text, oldest first (phase 12, step 1; PM-721). Each byte is given once, to whoever reads it. The kernel keeps the last 2,048 bytes; when older ones were lost, `(N bytes lost)` comes first. 0 when there is nothing (without `PmLogWait`); `PmErrBadArgument` with too little room, or while another process waits here; `PmErrInterrupted` if the caller is stopped meanwhile |
| `PmCallPipe` | Scalar | | | two of the caller's handles: the end to read in bits 7:0, the end to write in bits 15:8 (phase 12, step 2; PM-725). `PmErrNoMemory` without room, `DeviceErrFailed` without two free handles |
| `PmCallDriver` | Out | `PmDriverLoad` or `PmDriverUnload` | the driver's file (load) or its name (unload) | 0, or for `DeviceErrInUse` the open files in bits 15:0 and the programs whose current directory is there in bits 31:16 (phase 12, step 10; PM-750) |
| `PmCallSpawn` | Out | a `PmSpawn` word: each end's channel in the caller (4 bits each), how many (bits 9:8), which the child receives on (bit 12 + i) | the process's name | the child's core: the kernel runs `<program>.<name>.prg` (beside the caller's image) on a free worker, its end i on channel 2 + i, each routed to the caller's channel with `CONFIG` before it starts. `PmErrNoFreeCore`, and the ends given are closed (PM-681); `PmErrBadArgument` for an end that isn't the caller's or is already given; the run's own errors. The child writes where the caller writes (PM-684) and is reset when the caller ends (PM-683). Action's `spawn` makes this call |
| `PmCallSystem` | In | | the buffer, its room | bytes: the `PmSystem` layout: the cores, the workers' first and last core, core 0's task slots (phase 9; the cores are what `CPUINFO COUNTS` says, PM-739) |
| `PmCallUi` | Out | ThinServer's message type, `0x18` to `0x24` | its payload, at most 1,024 bytes | 0: sent to the caller's window (opened first if it has none); `PmErrBadArgument`, `DeviceErrUnsupported`, `DeviceErrHWError`, `DeviceErrFailed` (phase 8, step 5) |
| `PmCallUiEvent` | In | `PmUiWait` to wait | the buffer, its room | bytes: the window's oldest event, ThinServer's `UI_EVT` payload; 0 when none (without `PmUiWait`); `PmErrInterrupted` if stopped while waiting; `DeviceErrNotFound` without a window |
| `PmCallWindow` | Out | | its title | 0: the caller has a window of its own, a terminal where its console writes and reads go from then on (phase 8, step 4; network.md 10.3); `DeviceErrUnsupported` when the server has no terminal, `DeviceErrHWError` without a server |

`ps`'s flags gain `PmProcFlagOutput` (it may print without the console) and `PmProcFlagWindow` (it has a window of its own; phase 8, step 4).

A task makes these calls, and every other, with `TRAP 1` on core 0 (PM-646): the same registers, with no channel between. The kernel reads the out bytes from the task's memory and writes the in bytes there.

What the modes do to Ctrl-C and Ctrl-\, and how a program takes a stop itself, is in [kernel.md, 6.5](kernel.md#65-the-console).

**Input and output that aren't the console** (phase 12, step 2). `PmCallRun`'s R2 can give the program two of the caller's handles, a file or the right end of a pipe: `PmRunInShift` (bits 15:8), what its console reads read, and `PmRunOutShift` (bits 23:16), where its console writes go. The program has them from then on; if the run fails, the caller keeps them. The program makes the same calls as ever:

* `PmCallConsoleRead` gives 0 bytes at the end of the file, or once the pipe is empty and its other end is closed. With `PmReadKeys` in R2 it reads the keys all the same.
* **A read with a time limit** (phase 12, step 11; PM-753): `PmCallConsoleRead` and `PmCallRead` take one in R2, `PmReadTimed` and the milliseconds in bits 31:8 (with `PmCallRead`'s handle in bits 6:0). It is for reads that wait: the console's or a window's keys, a pipe, a connection. When nothing has come in time the answer is 0 bytes and `PmErrTimedOut`, which tells it from the end (0 bytes and no error). 0 ms answers at once. A longer limit takes at least that long, and up to two of the kernel's 50 ms ticks more; without ticks it is `DeviceErrHWError`. A file never waits, so its limit does nothing.
* `PmCallConsoleWrite` to a pipe nothing reads any more gives `PmErrPipeClosed`, and the program is asked to stop. To a file that can't be written, the same, and the kernel says why.
* `PmCallConsoleMode` with `PmConsoleAsk` changes nothing, and says which of them it has (`PmConsoleGivenIn`, `PmConsoleGivenOut`, `PmConsoleGivenMessages`).
* **Messages** (AT-768): `PmCallConsoleWrite` with `PmWriteMessage` in R2 writes what is for the person rather than the output. It goes to the console or the program's window, whatever the output goes to. `PmRunMessageShift` (bits 31:24) gives the program a handle for its messages, and `PmRunAll` sends them where its output goes (AT-771).
* **What a program runs** prints where the program prints, output and messages, unless it was given files of its own (AT-772). When the program ends first, what comes later goes where the program that ran it prints: the console, for one run at the shell.
* What a `spawn`ed process prints goes where its parent's lines go.

**A pipe** is a buffer in core 0's heap. A write is always taken whole; its answer waits while more than 4,096 bytes are in the pipe, so a fast writer waits for a slow reader. There are at most 16 pipes.

**A job** is a set of programs that run together: `PmRunJobNew` starts one, `PmRunJobJoin` joins the caller's newest. Every program of the job that has the console may print and read the keys, Ctrl-C stops them all, and the console goes back to the caller when the last one ends.

### Loading a program

```text
core 0                                             worker stub (idle, in WAIT)
CONFIG output route = worker
MBOX worker, Notify: Load -----------------------> read the message(s);
message(s): Call = PmCallLoad, payload =
  the PmLoad header, then the image's words -----> write the image at Address;
                                                   zero BssBytes after it;
                                                   R15 = StackTop (0: the top of
                                                   memory); set the marker;
                                                   call Entry
```

The `Load` notification comes first, as the `Reply` does, so the stub reads the image as it streams. A program core 0 loaded reports its end with `Exited` (the call `PmCallExit`), then, when granted, a message whose payload is the exit status; there is no reply, and the stub waits for the next load. (Phase 6, step 1; the stub keeps `FromCore0` and the last `Notify` word in its zero page.)

The stub reads the image straight from the channel into place, a word at a time, with no copy in between (kernel.md, 6.6).

**More than one image (phase 9, step 1).** With `PmLoadMore` in its `Flags`, another `PmLoad` follows on the channel once this one's image and BSS are done, with no notify between; the last one (no `PmLoadMore`) starts the program. Each repeats the program's `Entry` and `StackTop`. The stub clears `HeapStart` when a load begins, so the heap is just after the program unless a later `PmLoad` writes it. For a program that imports libraries, core 0 sends: the program, each library (relocated already to its place), a one-word `PmLoad` for each of the program's import slots (the dispatcher's address), and last a one-word `PmLoad` writing `HeapStart` past the last library ([modules.md, 7.5](modules.md#75-imports-and-loading)).

---

## Images

Every image (a program, a module, `PARTICLE.OS`) starts with the header of the `PmImage` group ([modules.md, 7.2](modules.md#72-one-image-format)):

* **The first word is `PmImageMagic`.** StubOS checks it and jumps to `+4` (decision F); the word at `PmImageEntryBranchOffset` is a 2-word branch to `EntryOffset`, so that jump runs any image.
* **The loader checks before it copies:** the magic, `PmImageFormatVersion`, `PmAbiVersion`, the kind, `CapsRequired` against the core's `CAPS0`, that every offset and size lies inside `Size`, and both checksums. Anything wrong is `PmErrBadImage`.
* **Sum32,** the checksum: the sum of the little-endian 32-bit words of the range, modulo 2^32, with both checksum fields counted as 0. `Size` is a whole number of words (an image is padded with zeros). Sum32 is cheap to check on a core, and finds a truncated or misplaced image; UDP and the NoC already check each packet.
* **The section table** (`PmSections`; phase 12, step 8): with `PmImageHasSections` in `Flags`, at offset `Size` in the file: the number of entries and the table's Sum32, then one `PmSection` entry each. The first entry is the image. Every other section lies after the table, starts and ends on a word, and has its own Sum32; `FileChecksum` covers only the image. The table isn't loaded, so a reader of the names checks it, and a loader doesn't.
* **The names section** (`PmNames`): the number of entries, then one `PmName` entry per function in order of address (its offset in the image, its name's offset in the section), then the names. A function reaches to the next entry. The names are as written in Action, with only the last part of a package's path and without argument types: `main`, `term.putNum`.
* **The debug section** (`PmDebug`, kind `PmSectionKindDebug`; AT 6b.1 and 6b.2), only in a program built with `--debug`. The kernel never loads it. After the `PmDebug` header come:
  * the source files: for each a word, the offset of its path;
  * the functions (`PmDebugFunction`), in order of address: where each starts and ends, its name, and where it is declared. From `Body` to `Leave`, R10 points to its frame: the caller's R10, then the return address. So the calls can be followed from any place in it. In `main` of a bare program and in a trap handler both words are 0;
  * the lines (`PmDebugLine`), in order of address: each entry's code goes up to the next one;
  * the types (`PmDebugType`) that the program's variables have, by number, and the fields (`PmDebugField`) of the records and enums. What each kind's bytes mean is at the `PmDebugKind...` values;
  * the variables (`PmDebugVariable`): where each is, and the code that sees it. A local is at a distance from R10. Of two with one name, the later one hides the other. An `inline` function's code, in place of its call, has an entry of its own (`PmDebugPlaceInline`), and sees only the locals after it. A global has the address where it is, also one past the image, in the BSS;
  * what type an address stands for (`PmDebugKindOf`): the first word of an `Err`, or the table of a value of an interface;
  * the texts, each ending in a NUL.

  Offsets count from the section's start, and addresses from the image's. `pasm --debug-info` writes the same layout to a file of its own, `NAME.dbg`, with addresses from 0x100 and the sum of the code it is about; `pm_image.py seal --debug` puts that in a program file. A reader refuses another `Version`; a later layout of the header can be longer (`HeaderBytes`), as this one is than AT 6b.1's, which had no variables.
* **Strings** (names) are UTF-8 with a NUL at the end.
* **The export table** (`PmExports`): the number of exports and the dispatcher's offset, then one name offset per export, in index order ([modules.md, 7.4](modules.md#74-dynamic-libraries-dispatch)). A library's `Entry` is its dispatcher, and its header gives its version (`LibVersionMajor`, `LibVersionMinor`).
* **Calling a library:** the export's index in R12, the arguments as for any call, then a call to the dispatcher. An index past the last export returns 0 in R1 and `PmErrBadCall` in R2.
* **The import table:** a word giving the number of entries, then that many `PmImport` entries. For each, the loader finds the library (major version equal, minor version at least the one asked for) and writes its dispatcher's address into the word at `Slot`. A library's name is its image's name. Programs may have an import table (since phase 3, step 3), but no relocation table.
* **The host (619):** the import named `host` is the allocator of whoever loaded the image. A host exports exactly `PmHostExportCount` functions at the `PmHost...` indices and gives the host interface's version (`PmHostVersionMajor`, `PmHostVersionMinor`) as its `LibVersion`. A program that imports libraries is their host; its only exports are these.
* **The relocation table** (`PmRelocs`): a word giving the number of entries, then one word per entry: the offset of a word in the image to which the loader adds the load address ([modules.md, 7.3](modules.md#73-position-independence)). Every offset is a multiple of 4, between the header and the table. In the image, each such word holds its target's offset from the image's start.
* **Modules** (mini programs, monitors, drivers and libraries) are position-independent: `LoadAddress` is 0, and they load at any multiple of 4. A mini program's `Entry` is its `ModuleMain`, an ordinary function its host calls and that returns.
* **Driver modules** export exactly `PmDrvCount` calls, at the `PmDrv...` indices ([devices_and_files.md, 8.1](devices_and_files.md#81-the-driver-table)), as the driver interface (`lib/particleman/device/driver`) declares them; `--type driver` checks it, and the image's kind is `PmKindDriver`.

---

## The I/O core

Messages between the I/O core and core 0 ([network.md, 11.1](network.md#111-what-it-does)) are:

1. A header word (`PmNet` bit field): the payload's bytes, the kind (`PmNetKind...`), and the destination core and channel (core 0's `PmChanCore0Io` for now; a worker's later, 599).
2. The remote IPv4 address.
3. A ports word (`PmNetPort` bit field): the remote and the local UDP port.
4. The payload bytes, packed little-endian into words, the last one padded with zeros.

`PmNetHeaderWords` words come before the payload. The I/O core sends `PmNotifyKindDatagram` to core 0 before a message's words, so core 0 reads them as they come. Core 0 sets the board's addresses with a `PmNetKindConfig` message (the `PmNetConfig` layout, from StubOS's variables); the I/O core reports with `PmNetKindStatus` (the `PmNetStatus` layout). The Config's `TickMs` asks for `PmNotifyKindTick` every so many milliseconds (PM-637; 0 for none). An IPv4 address is a word in network order, packed little-endian: `192.168.1.2` is the word whose low byte is 192.

---

## Throughput targets

From [kernel.md, 6.6](kernel.md#66-throughput-not-repeating-mr4oss-slow-loads), rule 6: set before the code, and checked by the throughput test from phase 6 on. Cycles are psim's.

| Hop | Target |
|---|---|
| The worker stub, channel to memory | At most 3 cycles a word |
| Core 0, I/O-core channel to a worker's channel | At most 4 cycles a word |
| The I/O core, between the MAC (psim's datagram device) and core 0 | At most 4 cycles a word |
| Loading a 32 KiB program, counting only core 0's and the worker's cycles | At most 50,000 cycles in all |
| Reading a 256 KiB file through ThinServer on the host | Limited by the host, not the cores: each core busy at most half the time |

Measured (phase 6, steps 3c and 3d; `make test-particleman-load THINSRV=...`): psim's `--core-stats` gives each core's busy cycles, the cycles it ran an instruction rather than stalled, and the test takes the difference between loading a program with 32 KiB of data and the same program with one word. A word's cycles here include everything the hop does for the load (the requests, the checks, the message headers), not only its copy loop.

| Hop | Measured | Target |
|---|---|---|
| The worker stub | 2.16 cycles a word (its copy loop: 2.06) | At most 3 |
| Core 0 | 3.86 cycles a word (its copy loop: 3.06) | At most 4 |
| The I/O core | Its copy loop: 3.5 cycles a word (counted from the code: its busy cycles include its idle polling) | At most 4 |
| Loading 32 KiB, core 0 and the worker | 49,349 cycles | At most 50,000 |
| Reading 256 KiB, 16 KiB a call | 1,600,322 cycles in all; busy: core 0 19.1%, the I/O core 16.1% (its poll loop not counted), the worker 9.3% | Each core at most 50% |

The margin on the load is small (1.4%): a word costs core 0 at least 3 cycles, as a write to a full channel is dropped and each word needs a `FIFO.TRYW` and its branch, and the stub at least 2.

---

## What psim needs for these contracts

Found while writing them down. Each is an addition that's off unless asked for (working rules, rule 1):

* **`TRAP 0` reaching vector 0.** psim ends the run on `TRAP 0`; the stub needs it as a program's exit. psim's `--no-exit-on-reset` already does it, for a single core and for a cluster.
* **More than one binary on a core.** The stub at `PmVectorTableBase` and a program at `PmWorkerProgramBase`: psim's `--load FILE@ADDR` (phase 2) loads more binaries on a single core. A cluster entry's list of binaries comes when a cluster needs it (phase 4).
* **A datagram device** on the I/O core's channel (phase 4, `udp_device`), and **a worker reset** from core 0 (601, 624: `NI_RESET`, `ni_reset` in the cluster file).
