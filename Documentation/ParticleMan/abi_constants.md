# ParticleMan: ABI Constants

<!-- Generated from firmware/particleman/abi/particleman_abi.json by gen_abi.py: don't edit; edit the source and run `make particleman-abi`. -->

Part of [ParticleMan](README.md). Every number ParticleMan's programs share, generated from [`firmware/particleman/abi/particleman_abi.json`](../../firmware/particleman/abi/particleman_abi.json). What they mean, and the formats built from them, are in [contracts.md](contracts.md). Action code imports them as the package `github.com/jockm/Particle/lib/particleman/abi` (`abi.PmVectorOsCall`); assembly includes `lib/particleman/abi/abi.inc`.

ABI version: **2**.

## Versions

Versions of the formats below. A loader refuses an image whose versions it doesn't know.

| Name | Value | Meaning |
|---|---|---|
| `PmAbiVersion` | `2` | Version of the OS-call, message and module interfaces (contracts.md, all sections). 2: the stub's zero page grew by the stop words (phase 6, step 4). |
| `PmImageFormatVersion` | `1` | Version of the image header (contracts.md, Images). |

## MemoryMap

Fixed addresses in a worker's and in core 0's memory (kernel.md 5.1, 5.2).

| Name | Value | Meaning |
|---|---|---|
| `PmStubZeroPageBase` | `0x00000000` | Worker: the stub's zero-page words (PmStubZp layout). |
| `PmStubZeroPageBytes` | `0x00000028` | Worker: bytes of zero page kept for the stub. |
| `PmProgramZeroPageBase` | `0x00000028` | Worker: first zero-page address a program's `fast` globals may use. |
| `PmTrapWordsBase` | `0x000000F4` | Trap words, as lib/vectors.inc (memory_map_and_conventions.md). |
| `PmVectorTableBase` | `0x00000100` | The vector table: 16 vectors of 16 bytes. |
| `PmVectorStride` | `16` | Bytes per vector. |
| `PmWorkerStubBase` | `0x00000200` | Worker: the stub's code and data. |
| `PmWorkerProgramBase` | `0x00001000` | Worker: where a program image is loaded (the stub ends below it). |
| `PmStubOsBase` | `0x00000200` | Core 0: StubOS's code and data. |
| `PmStubOsEnvBase` | `0x00001E00` | Core 0: StubOS's variables, the start of the OS's environment: `key=value` strings, each ending in a NUL, then an empty one (PM-628). |
| `PmStubOsEnvBytes` | `0x00000200` | Core 0: bytes kept for StubOS's variables, up to PmBootPoint. |
| `PmBootPoint` | `0x00002000` | Core 0: where StubOS loads PARTICLE.OS; it jumps to PmBootPoint + 4. |

## StubZeroPage

The worker stub's words in the zero page, from PmStubZeroPageBase. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmStubZpStartupMarkerOffset` | `0` | PmStartupMarker while a program runs; a vector-0 entry with it set is the program's exit (decision B). (4 bytes) |
| `PmStubZpRequestSeqOffset` | `4` | Sequence number of the last OS call sent (low 8 bits are used). (4 bytes) |
| `PmStubZpStateOffset` | `8` | The stub's state (PmStubState values). (4 bytes) |
| `PmStubZpExitStatusOffset` | `12` | The program's exit status, while it is reported to core 0. (4 bytes) |
| `PmStubZpHandlerTableOffset` | `16` | Address of the program's handler table (0: none): 16 words by vector, each where the stub jumps for a TRAP n or an MBOX on it, or 0. It jumps with every register as it was but R14, which is on the stack. The program's startup code writes it; the stub clears it when the program ends. (4 bytes) |
| `PmStubZpHeapStartOffset` | `20` | Where the program's heap starts, written by the loader past any libraries (PM-620); 0: just after the program's image. A cold start leaves it as it is. (4 bytes) |
| `PmStubZpFromCore0Offset` | `24` | 1 when core 0 loaded the program: its exit and its OS calls go to core 0. 0 for a program found in memory at reset (standalone, phase 2): its exit is printed. (4 bytes) |
| `PmStubZpNotifyOffset` | `28` | The last notify word from core 0 (PmNotify), put there by the stub's vector-2 handler; 0 once the stub has taken it. (4 bytes) |
| `PmStubZpStopWantedOffset` | `32` | 1 when the program checks for stops itself (PM-643, set by the library's stopsChecked()): a cooperative kill then only sets StopRequested; 0: the stub stops the program at once. (4 bytes) |
| `PmStubZpStopRequestedOffset` | `36` | 1 once core 0 has asked the program to stop (an MBOX on PmVectorStop); the program checks it at its safe points, and may clear it and carry on. (4 bytes) |
| `PmStubZpBytes` | `40` | Bytes in all. |

## StubState

Values of the worker stub's State word.

| Name | Value | Meaning |
|---|---|---|
| `PmStubStateIdle` | `0` | Waiting for a load command. |
| `PmStubStateLoading` | `1` | Receiving an image. |
| `PmStubStateRunning` | `2` | Running a program. |
| `PmStubStateWaitingForOs` | `3` | In an OS call, waiting for core 0's reply. |
| `PmStubStateStopping` | `4` | Reporting the program's exit. |

## Markers

Magic values. Four-character codes are little-endian, first character in the low byte, as CPUINFO's 'PART'.

| Name | Value | Meaning |
|---|---|---|
| `PmImageMagic` | `0x54524150` | 'PART': the first word of every image (decision F). |
| `PmStartupMarker` | `0x4E524D50` | 'PMRN': the stub's StartupMarker while a program runs. |
| `PmExitTrapBase` | `0x0000FF00` | Exit status of a program ended by an unhandled trap: PmExitTrapBase | vector. |
| `PmExitStopped` | `0x0000FF03` | Exit status of a program stopped by a cooperative kill: PmExitTrapBase | PmVectorStop. |

## Vectors

ParticleMan's use of the 16 vectors (decision 602; kernel.md 6.2).

| Name | Value | Meaning |
|---|---|---|
| `PmVectorReset` | `0` | Reset; on a worker, TRAP 0 with the startup marker set is the program's exit. |
| `PmVectorOsCall` | `1` | TRAP 1: an OS call. |
| `PmVectorNotify` | `2` | MBOX notification: a request, a grant, a reply or a load (PmNotify). |
| `PmVectorStop` | `3` | MBOX from core 0 to a worker: stop the program cooperatively (kill). |
| `PmVectorTimer` | `4` | The per-core timer, once it exists (item 410). |
| `PmVectorPatch` | `4` | MBOX from core 0 to a worker whose program is debugged: put a PmDebugStop at the address in the value (AT 6b.3); bit 0 set: the last one, tell core 0 (PmNotifyKindPatched). |
| `PmVectorFirstFree` | `5` | First vector free for programs (TRAP n), registered with the stub. |
| `PmVectorLastFree` | `13` | Last vector free for programs. |
| `PmVectorMisaligned` | `14` | Fault: misaligned access or odd PC (TRAP_ALIGN in lib/common.inc). |
| `PmVectorUndefined` | `15` | Fault: undefined opcode (TRAP_ILLEGAL in lib/common.inc). |

## Channels

Which local channel carries what. Each core has channels 0-3 today (the NoC plans 0-15).

| Name | Value | Meaning |
|---|---|---|
| `PmChanConsole` | `0` | Core 0: the serial console (in psim, stdout and stdin). |
| `PmChanCore0Io` | `1` | Core 0: to and from the I/O core. |
| `PmChanCore0Workers` | `2` | Core 0: to and from the worker that holds the grant (contracts.md, Talking to core 0). |
| `PmChanCore0Flash` | `3` | Core 0: the SPI flash port, on a board with one (PM-698): FIFO.W a byte address (bits 23:0); FIFO.STAT bit 31 busy, bit 30 always 1, bits 15:0 the two bytes there, big-endian. Without one it reads as an unused channel (1), so check bit 30 before writing. |
| `PmChanWorkerOs` | `1` | Worker: to and from core 0. |
| `PmChanIoCore0` | `1` | I/O core: to and from core 0. |
| `PmChanIoDevice` | `0` | I/O core: the MAC (boot_and_memory.md 5.3); in psim, the cluster file's udp_device on channel 0. |

## NotifyWord

The value sent with an MBOX on PmVectorNotify (read from NI_MBOX_VALUE). The sender's core is in NI_MBOX_SOURCE.

| Name | Value | Meaning |
|---|---|---|
| `PmNotifyKindShift` | `0` | What happened (PmNotifyKind values). Bit 0 up. |
| `PmNotifyKindMask` | `0xFF` | 8 bits, before shifting. |
| `PmNotifySeqShift` | `8` | Sequence number of the request it belongs to. Bit 8 up. |
| `PmNotifySeqMask` | `0xFF` | 8 bits, before shifting. |
| `PmNotifyCallShift` | `16` | The OS call (PmCall values), for a request. Bit 16 up. |
| `PmNotifyCallMask` | `0xFFFF` | 16 bits, before shifting. |

## NotifyKind

Values of a notify word's Kind.

| Name | Value | Meaning |
|---|---|---|
| `PmNotifyKindRequest` | `1` | Worker to core 0: I have a request; grant me the channel. |
| `PmNotifyKindGrant` | `2` | Core 0 to worker: the channel is yours; send the request now. |
| `PmNotifyKindReply` | `3` | Core 0 to worker: the reply is on your channel. |
| `PmNotifyKindLoad` | `4` | Core 0 to worker: an image follows on your channel. |
| `PmNotifyKindExited` | `5` | Worker to core 0: the program ended; an exit report follows when granted. |
| `PmNotifyKindDatagram` | `6` | I/O core to core 0: a message is coming on PmChanCore0Io (the notify comes before its words). |
| `PmNotifyKindTick` | `7` | I/O core to core 0: TickMs have passed (PmNetConfig's TickMs; until the per-core timer, PM-637). |
| `PmNotifyKindPatched` | `8` | Worker to core 0: the breakpoints sent on PmVectorPatch are there (AT 6b.3). |

## MessageHeader

First word of every message on a channel between a worker and core 0. The second word is a PmLen word: the payload's length and whether more messages follow.

| Name | Value | Meaning |
|---|---|---|
| `PmMsgCallShift` | `0` | The OS call (PmCall values); a reply echoes it. Bit 0 up. |
| `PmMsgCallMask` | `0xFFFF` | 16 bits, before shifting. |
| `PmMsgCoreShift` | `16` | The worker's core number; a reply echoes it. Bit 16 up. |
| `PmMsgCoreMask` | `0xFF` | 8 bits, before shifting. |
| `PmMsgSeqShift` | `24` | The request's sequence number; a reply echoes it. Bit 24 up. |
| `PmMsgSeqMask` | `0xFF` | 8 bits, before shifting. |

## MessageLength

Second word of every message between a worker and core 0.

| Name | Value | Meaning |
|---|---|---|
| `PmLenWordsShift` | `0` | Payload words that follow (at most PmChunkWords). Bit 0 up. |
| `PmLenWordsMask` | `0xFFFF` | 16 bits, before shifting. |
| `PmLenMoreShift` | `31` | Set when another message of the same transfer follows (same Call, Core and Seq). Bit 31 up. |
| `PmLenMoreMask` | `0x1` | 1 bits, before shifting. |

## MessageSizes

Sizes of messages and of the chunks a block transfer is cut into (kernel.md 6.6, rule 2).

| Name | Value | Meaning |
|---|---|---|
| `PmMsgHeaderWords` | `2` | Words before the payload: the header word and the payload length. |
| `PmReplyFixedWords` | `2` | Payload words every reply starts with: result (R1) and error (R2). |
| `PmChunkWords` | `256` | Largest payload of one message: 1 KiB, as one ThinServer read. |
| `PmNetHeaderWords` | `3` | Words before an I/O-core message's payload: header, remote address, ports. |

## OsCalls

OS call numbers: R1 at TRAP 1, and the Call field of a message (kernel.md 6.3). Bits 7:0 are the call; bits 8 and 9 its buffer (PM-636): PmCallOut, PmCallIn, both, or neither (scalar).

| Name | Value | Meaning |
|---|---|---|
| `PmCallOut` | `0x100` | Bit of a call number: the stub sends a buffer, R3 its address and R4 its bytes (for in-out, R2 bytes). |
| `PmCallIn` | `0x200` | Bit of a call number: the reply's bytes go into a buffer, R3 its address and R4 its size. |
| `PmCallExit` | `0x01` | Report the program's exit status (sent by the stub, not by programs). |
| `PmCallGetArgs` | `0x202` | Copy the program's arguments into a buffer (in): each argument ends in a NUL; R1 = bytes. |
| `PmCallGetEnv` | `0x303` | Look up an environment variable (in-out): the buffer holds the name (R2 bytes) and gets its value; R1 = the value's bytes. |
| `PmCallSpawn` | `0x104` | Start a process of the caller's program on a free worker (out: the process's name; R2: a PmSpawn word, its ends; phase 9, step 5; PM-677, PM-681 to 686): its image, <program>.<name>.prg beside the program's own, gets the ends on its worker's channels 2 and 3, in order, and the kernel routes each to the caller's channel it names. R1 = the child's core; PmErrNoFreeCore when no worker is free (the ends given are then closed). The child writes where the caller writes, and is stopped when the caller ends. Action's spawn makes this call. |
| `PmCallConsoleWrite` | `0x108` | Write bytes to the console (out; R2: PmWriteMessage for a message, not output): R1 = bytes written (a muted process's too). |
| `PmCallConsoleRead` | `0x209` | Read bytes from the console (in; R2: PmReadKeys, and a time limit, PmReadTimed): waits for at least one; R1 = bytes read. PmErrTimedOut when none came in time. |
| `PmCallOpen` | `0x110` | Open a file or directory (out: the path; driver call open). |
| `PmCallClose` | `0x11` | Close a handle. |
| `PmCallRead` | `0x212` | Read from a handle (R2) into a buffer (in). R2 can also hold a time limit (PmReadTimed), for a pipe or a connection: PmErrTimedOut when nothing came in time. A file never waits for one. |
| `PmCallWrite` | `0x113` | Write a buffer to a handle (R2) (out). |
| `PmCallPosition` | `0x14` | Get a handle's position. |
| `PmCallRelocate` | `0x15` | Set a handle's position. |
| `PmCallReadEntry` | `0x216` | Read the next entry of an open directory (R2) (in). |
| `PmCallDelete` | `0x117` | Delete a file or empty directory (out: the path). |
| `PmCallRename` | `0x118` | Rename or move (out: the two paths, each ending in a NUL; R2: PmRenameReplace). |
| `PmCallMeta` | `0x319` | Get a name's metadata (in-out: the path, then the metadata). |
| `PmCallSetMeta` | `0x11A` | Set a name's metadata (out: a PmMetaInfo layout, only its Flags used, then the path). |
| `PmCallChangeDir` | `0x11B` | Change the process's current directory (out: the path; phase 8, step 1). A process starts in its parent's; the shell, in /boot. |
| `PmCallGetDir` | `0x21C` | Get the process's current directory (in): its absolute path, ending in a NUL. R1 = the bytes. |
| `PmCallGetTime` | `0x220` | The time of day (in; phase 8, step 1): a PmTime layout, from /device/thinsrv/clock. R1 = its bytes. |
| `PmCallKill` | `0x21` | Stop the program on core R2 (phase 6, step 4): cooperatively, or with R3's PmKillForce set by resetting the core. R1 = 0. |
| `PmCallConsoleMode` | `0x22` | Set the caller's console mode (R2: a PmConsole value; PM-640): in raw mode Ctrl-C reaches the program as a byte. R1 = the mode it had. |
| `PmCallRun` | `0x123` | Run a program on a free worker, or a mini program (a .mod) as a task in core 0 (out: its command line, "name args"; R2: PmRun flags; phase 7). A name with no '/' is /boot/prog/<name>.prg; a module is named by its path. R1 = its process id (a worker's core, or PmProcTaskBase and up for a task); in the foreground unless PmRunBackground. |
| `PmCallWait` | `0x24` | Wait for the program on core R2 to end (phase 7). R1 = its exit status; at once if it has ended. |
| `PmCallProcesses` | `0x225` | List the processes (in, phase 7): a PmProcEntry layout and its name (PmProcNameBytes) for each worker with a program, then each task in core 0. R1 = the bytes. |
| `PmCallForeground` | `0x26` | Give the console to process R2 (fg, phase 7): its keyboard input, and output that mutes every other process; the caller's own id takes it back. R3: PmFg flags (step 3) to let R2 print without taking the keyboard (fg --fgoutput), or to mute it (bg). R1 = the process that had the console. |
| `PmCallStopClear` | `0x27` | The caller carries on after a stop it took itself (stop.clear(), PM-643): the kernel forgets the stop. While a stop is pending, a console read or a wait ends at once with PmErrInterrupted. R1 = 0. |
| `PmCallYield` | `0x28` | A task in core 0 gives way to the others and to the kernel (PM-645), then carries on; for a program on a worker it does nothing. Every OS call a task makes gives way once anyway. R1 = 0. |
| `PmCallSetEnv` | `0x129` | Set an environment variable (out: the name, R2 bytes, then the value; phase 7, step 3; PM-648): StubOS's variables, one environment for the whole system. An empty value removes it. R1 = 0; PmErrNoMemory when the variables' space is full. |
| `PmCallConsole` | `0x32B` | Show or switch the primary console (in-out; phase 8, step 2): the buffer holds a device's path (R2 bytes; 0 to only show it), /device/serial or /device/thinsrv/console, and gets the console's path, ending in a NUL. R1 = its bytes. |
| `PmCallEnvList` | `0x22A` | Every environment variable (in; phase 7, step 3): `name=value` strings, each ending in a NUL. R1 = the bytes. |
| `PmCallWindow` | `0x12C` | Give the caller a window of its own on ThinServer (out: its title; phase 8, step 4; PM-663, PM-664): a terminal on session 1 + its process id, where its console writes and reads go from then on, with its own Ctrl-C and Ctrl-\ (PM-666). It stays open after the program ends (PM-665). R1 = 0; DeviceErrUnsupported when the server has no console, DeviceErrHWError without a server. |
| `PmCallUi` | `0x12D` | Send a widget message to the caller's window (out: ThinServer's payload; R2 its message type, a tab, display-list or element message, 0x18 to 0x24; phase 8, step 5; PM-667 to 670). The window is opened first if the caller has none (PM-669). R1 = 0; PmErrBadArgument for another message type or more than 1,024 bytes, DeviceErrUnsupported or DeviceErrHWError as PmCallWindow, DeviceErrFailed if the server didn't take it. lib/particleman/ui builds the messages. |
| `PmCallUiEvent` | `0x22E` | The caller's window's oldest event (in; phase 8, step 5; PM-668): ThinServer's UI_EVT payload (tab, element, kind, value as two halves, text length, text). R2: PmUiWait to wait for one (Ctrl-C, or a stop, ends the wait with PmErrInterrupted). R1 = its bytes, 0 when none waits (without PmUiWait). |
| `PmCallLoad` | `0xF0` | Internal: core 0 loading an image into a worker (PmLoad layout). |
| `PmCallSystem` | `0x22F` | What the system has (in; phase 9): a PmSystem layout: its cores, the workers' first and last core, and core 0's task slots (ps prints it). R1 = its bytes. |
| `PmCallChannel` | `0x30` | A channel of the caller's own for a child (phase 9, step 5; PM-682, PM-708): one of its worker's channels PmSpawnFirstChannel and up. R2 is the end the caller keeps: PmChannelKeepOut takes the channel's output half, PmChannelKeepIn its input half, so one number carries a link each way, to different children; 0 takes the whole channel. R1 = its number; PmErrNoChannel when none is free. It goes back when the child it went to ends, or a spawn with it fails. Action's chan.create() makes this call, saying which end the caller keeps when the other goes to a spawn in the same function. |
| `PmCallWindowClose` | `0x31` | Close the caller's window now (phase 11, step 6; PM-707): its session on ThinServer ends, and its writes and reads go to the console again. A program with its own Quit makes this call, so its window doesn't stay after it ends (PM-665 keeps the window of a program that doesn't). R1 = 0, with or without a window. lib/particleman/ui's close() makes this call. |
| `PmCallReboot` | `0x32` | Start the whole system again, from StubOS (phase 11, step 8; PM-704): every other program is asked to stop, as by Ctrl-C; when they have all ended, every task ends, every worker is reset, the windows and ThinServer's session close, and the kernel goes back to StubOS, which boots as at power on. R2: PmRebootForce resets the programs still running when the time is up; R3: how long to wait, in ms. No answer when it reboots; PmErrTimedOut when programs were still running when the time was up (they go on), PmErrInterrupted if the caller is stopped meanwhile, PmErrBadArgument while another reboot waits. |
| `PmCallSleep` | `0x33` | Wait R2 milliseconds (phase 12, step 1; PM-724), for a program on a worker or a task in core 0: at least that long, and up to two of the kernel's 50 ms ticks longer. R1 = 0; PmErrInterrupted when a stop ends it early, DeviceErrHWError when the kernel has no ticks (no ThinServer). |
| `PmCallLogRead` | `0x234` | Read the kernel's reports (in; phase 12, step 1; PM-721): what the kernel itself has printed on the console since the last read, as text, oldest first. Each byte is given once, to whoever reads it: the log monitor. R2: PmLogWait to wait for some. The kernel keeps the last 2,048 bytes; when older ones were lost, a line says how many. R1 = the bytes, 0 when there are none (without PmLogWait); PmErrBadArgument without room for 64 bytes, or while another process waits here; PmErrInterrupted when a stop ends the wait. |
| `PmCallPipe` | `0x35` | Make a pipe (phase 12, step 2; PM-725): a buffer in core 0, what is written to one end is read from the other, in order. R1 = two of the caller's handles: the end to read in bits 7:0, the end to write in bits 15:8. PmCallRun gives an end to a program (PmRunInShift, PmRunOutShift). A read waits until there is something, and gives 0 bytes once it is empty and the end to write is closed; a write waits while the buffer is full. PmErrNoMemory when there is no room for it, DeviceErrFailed without two free handles. |
| `PmCallDriver` | `0x136` | Load or unload a driver (phase 12, step 10; PM-660, PM-750, PM-751; out: R2 PmDriverLoad: its file's path, on ThinServer; PmDriverUnload: its name in /device). The kernel says on the console what it loaded or unloaded, or why a load failed. R1 = 0, or for DeviceErrInUse the files open on the device in bits 15:0 and the processes whose current directory is on it in bits 31:16. DeviceErrNotFound when no such driver is loaded, DeviceErrUnsupported for a device built into the kernel. |
| `PmCallDebugged` | `0x337` | Internal: a program that is debugged has stopped, or has done what it was told (in-out; made by the debugger's part on its worker). Its reply is the next PmDebugCommand. |
| `PmCallDebug` | `0x338` | Tell a program that the caller debugs what to do (in-out; R2 bytes: words, a PmDebugOp value, the process, and what the PmDebugOp value says). |
| `PmCallFbOpen` | `0x339` | Open or reconfigure a framebuffer on the caller's ThinServer session (in-out; native UI phase 2, PM-768): the buffer holds ThinServer's 12-byte FB_OPEN payload (R2 bytes) and receives the 12-byte FB_OPEN_RESP payload. Opens the caller's window first if it has none. R1 = 12; DeviceErrUnsupported without THINS_CAP_FB, DeviceErrHWError without a server, PmErrBadArgument for bad dimensions/format/sizes. |
| `PmCallFb` | `0x13A` | Send a framebuffer message on the caller's ThinServer session (out; native UI phase 2, PM-768): R2 bits 7:0 are the message type (0x62 FB_CLOSE, 0x63 FB_RECT, 0x64 FB_FILL, 0x65 FB_PALETTE, 0x66 FB_FLIP), bit 16 (PmFbFlagMore) sets THINS_FLAG_MORE. Payload is at most 1,016 bytes for FB_RECT. R1 = 0; PmErrBadArgument for another type or bad size, DeviceErrNotFound when no framebuffer is open, DeviceErrHWError without a server, DeviceErrFailed if refused. |
| `PmCallFbEvent` | `0x23B` | The caller's oldest framebuffer input event (in; native UI phase 2, PM-768): ThinServer's 16-byte FB_INPUT payload. R2: PmFbWait to wait for one (Ctrl-C or a stop ends the wait with PmErrInterrupted). R1 = 16, or 0 when none waits without PmFbWait. |
| `PmCallFbExtEvent` | `0x23C` | The caller's oldest extended framebuffer event (in; THINS_CAP_FB_A11Y): a 2-byte message type (0x68 FB_TEXT or 0x6E FB_A11Y_ACTION) followed by the raw ThinServer payload. R1 = bytes written, or 0 when none waits. |

## FbFlags

Constants for PmCallFbOpen, PmCallFb, and PmCallFbEvent (native UI phase 2, PM-768, PM-769).

| Name | Value | Meaning |
|---|---|---|
| `PmFbWait` | `4` | PmCallFbEvent's R2: wait for an event rather than answer at once. |
| `PmFbFlagMore` | `65536` | PmCallFb's R2 bit 16: sets THINS_FLAG_MORE on the ThinServer packet header. |
| `PmFbOpenMsg` | `0x60` | THINS_MSG_FB_OPEN. |
| `PmFbCloseMsg` | `0x62` | THINS_MSG_FB_CLOSE. |
| `PmFbRectMsg` | `0x63` | THINS_MSG_FB_RECT. |
| `PmFbFillMsg` | `0x64` | THINS_MSG_FB_FILL. |
| `PmFbPaletteMsg` | `0x65` | THINS_MSG_FB_PALETTE. |
| `PmFbFlipMsg` | `0x66` | THINS_MSG_FB_FLIP. |
| `PmFbInputMsg` | `0x67` | THINS_MSG_FB_INPUT. |
| `PmFbTextMsg` | `0x68` | THINS_MSG_FB_TEXT. |
| `PmFbA11yBeginMsg` | `0x69` | THINS_MSG_FB_A11Y_BEGIN. |
| `PmFbA11yNodesMsg` | `0x6A` | THINS_MSG_FB_A11Y_NODES. |
| `PmFbA11yCommitMsg` | `0x6B` | THINS_MSG_FB_A11Y_COMMIT. |
| `PmFbA11yClearMsg` | `0x6C` | THINS_MSG_FB_A11Y_CLEAR. |
| `PmFbA11yAnnounceMsg` | `0x6D` | THINS_MSG_FB_A11Y_ANNOUNCE. |
| `PmFbA11yActionMsg` | `0x6E` | THINS_MSG_FB_A11Y_ACTION. |
| `PmFbOpenRespA11yBytes` | `22` | Size of FB_OPEN_RESP including trailing a11y caps. |
| `PmFbFlagA11y` | `4` | THINS_FB_FLAG_A11Y in FB_OPEN.flags. |
| `PmFbMaxWidth` | `1280` | ThinServer framebuffer maximum width. |
| `PmFbMaxHeight` | `1024` | ThinServer framebuffer maximum height. |
| `PmFbMaxChunkBytes` | `1000` | Maximum pixel data bytes in one FB_RECT payload. |
| `PmFbOpenBytes` | `12` | Size of FB_OPEN and FB_OPEN_RESP payloads. |
| `PmFbInputBytes` | `16` | Size of an FB_INPUT payload. |
| `PmFbFormatRgb565` | `1` | RGB565 pixel format (2 bytes per pixel LE). |
| `PmFbFormatRgba8888` | `2` | RGBA8888 pixel format (4 bytes per pixel). |
| `PmFbFormatIndexed8` | `3` | INDEXED8 pixel format (1 byte per pixel + 256-entry palette). |

## Spawn

PmCallSpawn's R2 (phase 9, step 5): each end's channel in the caller (4 bits each, the first end lowest), how many ends, and which the child receives on.

| Name | Value | Meaning |
|---|---|---|
| `PmSpawnEndBits` | `4` | Bits of each end's channel: end i is bits 4i+3 to 4i. |
| `PmSpawnCountShift` | `8` | Where the number of ends is (2 bits). |
| `PmSpawnInShift` | `12` | Bit 12 + i: the child's end i is an in end (it receives); else it sends. |
| `PmSpawnFirstChannel` | `2` | The child's first end is its worker's channel 2, the second channel 3 (PM-682). |
| `PmSpawnMaxEnds` | `2` | Ends a spawned process can have. |
| `PmChannelKeepOut` | `1` | PmCallChannel's R2: the caller keeps the out end, and takes the channel's output half (PM-708). |
| `PmChannelKeepIn` | `2` | PmCallChannel's R2: the caller keeps the in end, and takes the channel's input half (PM-708). |

## LogFlags

PmCallLogRead's R2 (PM-721).

| Name | Value | Meaning |
|---|---|---|
| `PmLogWait` | `1` | Wait until there is something to read. |

## ConsoleReadFlags

PmCallConsoleRead's R2 (phase 12, step 2).

| Name | Value | Meaning |
|---|---|---|
| `PmReadKeys` | `1` | Read the keys even when the program's input is a file or a pipe (more, whose text comes from a pipe). |

## ReadLimit

A time limit in R2 of PmCallConsoleRead and PmCallRead (phase 12, step 11; PM-753).

| Name | Value | Meaning |
|---|---|---|
| `PmReadTimed` | `128` | Wait only so long: R2's bits 31:PmReadMsShift are the milliseconds, 0 to answer at once. At least that long, and up to two of the kernel's 50 ms ticks longer. |
| `PmReadMsShift` | `8` | Where the milliseconds start. |
| `PmReadMsMost` | `0xFFFFFF` | The most milliseconds there is room for: about 4.6 hours. |

## RebootFlags

PmCallReboot's R2 (PM-704).

| Name | Value | Meaning |
|---|---|---|
| `PmRebootForce` | `1` | Reset the programs still running when the time is up, rather than give up (reboot -f). |

## KillFlags

PmCallKill's R3.

| Name | Value | Meaning |
|---|---|---|
| `PmKillForce` | `1` | Reset the core (kill --force) rather than ask the program to stop. |

## ForegroundFlags

PmCallForeground's R3 (phase 7, step 3; PM-651).

| Name | Value | Meaning |
|---|---|---|
| `PmFgOutput` | `1` | Let the process print while another has the console (fg --fgoutput), without taking the keyboard or muting the others. |
| `PmFgMute` | `2` | Mute the process (bg); if it has the console, the caller takes it back. |

## ConsoleModes

PmCallConsoleMode's R2 (PM-640).

| Name | Value | Meaning |
|---|---|---|
| `PmConsoleNormal` | `0` | Ctrl-C asks the foreground program to stop; a second, while it is stopping, resets its core. |
| `PmConsoleRaw` | `1` | Ctrl-C reaches the program as a byte (3). Ctrl-\ stops it in either mode. |
| `PmConsoleAsk` | `2` | Changes nothing: R1 = the mode, with the PmConsoleGiven bits. |
| `PmConsoleTakeStop` | `3` | Changes no mode: R1 = 1 when a Ctrl-C has been typed to the caller, which has the console, and not read; it is taken out, with what was typed before it. Else 0 (a shell script, which reads no keys between its lines; phase 12, step 3). |
| `PmConsoleGivenIn` | `256` | The program's input is a file or a pipe, not the keys (phase 12, step 2). |
| `PmConsoleGivenOut` | `512` | The program's output goes to a file or a pipe, not the console. |
| `PmConsoleGivenMessages` | `1024` | The program's messages go to a file or a pipe, not the console (AT 6.3). |

## RunFlags

PmCallRun's R2.

| Name | Value | Meaning |
|---|---|---|
| `PmRunBackground` | `1` | Leave the console where it is: the program runs muted (&program in the shell). |
| `PmRunWindow` | `2` | Give the program a window of its own before it starts, as PmCallWindow would (run --window in the shell; PM-664). |
| `PmRunDebugged` | `4` | The caller debugs the program (AT 6b.3): it is stopped before its first instruction, and does what the caller says (PmCallDebug). Only a program on a worker. |
| `PmRunJobNew` | `8` | The program starts a new job of the caller's: programs that run together, as a pipeline's do (phase 12, step 2). The foreground job's programs all may print and read the keys, and Ctrl-C stops them all. |
| `PmRunJobJoin` | `16` | The program joins the caller's newest job. |
| `PmRunWords` | `32` | The command line is words that each end in a NUL, not text to split at spaces, so an argument can hold a space (the shell's quotes; phase 12, step 3). |
| `PmRunQuiet` | `64` | The kernel doesn't print that the program isn't there: the caller deals with it (the shell looks for a script; phase 12, step 3). |
| `PmRunInShift` | `8` | Bits 15:8 of R2: the caller's handle of a file or a pipe that the program's console reads read instead of the keys (0: none). The program has it from then on, and the caller no longer does. |
| `PmRunOutShift` | `16` | Bits 23:16 of R2: the caller's handle that the program's console writes go to, the same way (0: none). |
| `PmRunMessageShift` | `24` | Bits 31:24 of R2: the caller's handle that the program's messages go to, the same way (0: none; AT-768). |
| `PmRunAll` | `128` | The program's messages go where its output goes (all> in the shell; AT-771). |
| `PmUiWait` | `4` | PmCallUiEvent's R2: wait for an event (ui.next) rather than answer at once (ui.poll). |

## DebugOps

The first word of PmCallDebug's buffer; the second is the process. The reply's bytes are said for each.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugOpWait` | `1` | Wait until the program is stopped or has ended. The reply: a PmDebugState layout. PmErrInterrupted when the caller is asked to stop meanwhile. |
| `PmDebugOpRead` | `2` | Read the stopped program's memory: the address, the bytes (at most PmDebugDataBytes). The reply: the bytes. |
| `PmDebugOpWrite` | `3` | Write its memory: the address, the bytes, then the bytes. |
| `PmDebugOpGo` | `4` | Let it go on: the address. It has the registers of PmDebugRegs. |
| `PmDebugOpBreak` | `5` | Put a PmDebugStop in the program while it runs: how many (at most PmDebugBreaks), then their addresses. R1 = how many; 0: the ones before aren't there yet, ask again. |

## DebugState

The reply of PmDebugOpWait. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugStateEndedOffset` | `0` | 0: stopped. 1: ended; its worker is free for another program from now on. (4 bytes) |
| `PmDebugStateWhyOffset` | `4` | Stopped: a PmDebugWhy value, or the vector of a fault. Ended: its exit status. (4 bytes) |
| `PmDebugStatePcOffset` | `8` | Ended by a fault: where. A stopped program's is in its registers (step.act says which). (4 bytes) |
| `PmDebugStateBytes` | `12` | Bytes in all. |

## DebugPart

The debugger's part on a worker (AT 6b.3): code that the kernel loads with a program that is debugged, between the stub and the program.

| Name | Value | Meaning |
|---|---|---|
| `PmStubTrapExitAt` | `0x00000208` | The stub's code for a trap that nobody handles: R13 its vector, R14 where. The part goes there with one that isn't its own. |
| `PmDebugPartBase` | `0x00000900` | Where its code is; it is also the entry of a program that is debugged. |
| `PmDebugRegs` | `0x00000B00` | The stopped program's registers: 16 words, why it stopped (as PmDebugStateWhy), then R1 to R15. |
| `PmDebugEntryAt` | `0x00000B40` | The program's own entry. |
| `PmDebugBuffer` | `0x00000B80` | What it sends and gets. |
| `PmDebugDataBytes` | `512` | The most bytes of memory in one command. |
| `PmDebugStackTop` | `0x00000F00` | Its stack, down from here; the stub's is above it. |
| `PmDebugStepAt` | `0x00000904` | Where a `JMP Rx, Rx` after an instruction that is stepped goes: Rx is this address before the instruction runs. |
| `PmDebugStop` | `0xA30E` | A breakpoint: TRAP 14, in place of an instruction. |
| `PmDebugBreaks` | `3` | The most breakpoints in one PmDebugOpBreak: they wait in the worker's MBOX queue. |

## DebugWhy

Why a program that is debugged has stopped; else the vector of a fault: 14 for a breakpoint too, 15.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugWhyStart` | `0` | It is loaded, and hasn't run. |
| `PmDebugWhyStep` | `1` | The instruction after which there was a JMP Rx, Rx has run. |

## DebugCommands

The first word of PmCallDebugged's reply; then the address, the bytes, and for a write the bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugCommandFault` | `0` | Nobody debugs the program: end it, as the stub does for a fault. |
| `PmDebugCommandGo` | `1` | Go on at the address. |
| `PmDebugCommandRead` | `2` | Send the bytes at the address. |
| `PmDebugCommandWrite` | `3` | Write the bytes at the address. |

## ProcStates

A process's state (kernel.md 6.1), in PmProcEntry.

| Name | Value | Meaning |
|---|---|---|
| `PmProcFree` | `0` | No program. |
| `PmProcLoading` | `1` | Its image is being loaded. |
| `PmProcRunning` | `2` | Running. |
| `PmProcWaitingForOs` | `3` | In an OS call that waits: a console read, or waiting for another program. |
| `PmProcStopping` | `4` | Its exit is being reported. |
| `PmProcNameBytes` | `16` | Bytes of a process's name after its PmProcEntry: the program's name, NUL-padded (cut to 15 bytes). |
| `PmProcTaskBase` | `16` | Process ids from here are tasks in core 0 (mini programs); below it, a process id is its worker's core. |
| `PmProcFlagForeground` | `1` | PmProcEntry Flags: it has the console. |
| `PmProcFlagStopAsked` | `2` | PmProcEntry Flags: a cooperative stop has been asked for. |
| `PmProcFlagOutput` | `4` | PmProcEntry Flags: it may print without the console (fg --fgoutput; phase 7, step 3). |
| `PmProcFlagWindow` | `8` | PmProcEntry Flags: it has a window of its own (phase 8, step 4). |

## ProcEntry

PmCallProcesses's answer: this, then the name (PmProcNameBytes), for each process. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmProcEntryCoreOffset` | `0` | Its core: the process id. (4 bytes) |
| `PmProcEntryStateOffset` | `4` | A PmProc state. (4 bytes) |
| `PmProcEntryFlagsOffset` | `8` | PmProcFlag bits. (4 bytes) |
| `PmProcEntryBytes` | `12` | Bytes in all. |

## ExitReport

The payload of a PmCallExit message (PM-641). Offsets are bytes. A stub before ABI version 2 sent the status alone.

| Name | Value | Meaning |
|---|---|---|
| `PmExitReportStatusOffset` | `0` | The exit status. (4 bytes) |
| `PmExitReportPcOffset` | `4` | For a fault (vectors 14, 15), the faulting instruction; for an unhandled TRAP n, the instruction after it; otherwise 0. (4 bytes) |
| `PmExitReportBytes` | `8` | Bytes in all. |

## DriverActions

PmCallDriver's R2.

| Name | Value | Meaning |
|---|---|---|
| `PmDriverLoad` | `1` | Load the driver in the file, and add it to /device. |
| `PmDriverUnload` | `2` | Unload the driver, unless its device is in use. |

## WriteFlags

PmCallConsoleWrite's R2.

| Name | Value | Meaning |
|---|---|---|
| `PmWriteMessage` | `1` | A message to the person, not the program's output (AT-768): it goes to the console or the program's window, or where PmRunMessageShift says. |

## RenameFlags

PmCallRename's R2.

| Name | Value | Meaning |
|---|---|---|
| `PmRenameReplace` | `1` | A file that has the new name is replaced, in one step (AT 6.3). |

## OpenFlags

PmCallOpen's R2.

| Name | Value | Meaning |
|---|---|---|
| `PmOpenCreate` | `1` | Make the entry if it isn't there. |
| `PmOpenContainer` | `2` | The entry is a container (a directory). |
| `PmOpenTruncate` | `4` | The file is empty once it is open (AT 6.3). |
| `PmOpenAppend` | `8` | The first write goes to the end of the file, as it is when it is opened (AT 6.3). |

## EntryInfo

PmCallReadEntry's answer: this, then the entry's name and a NUL. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmEntryTypeOffset` | `0` | A DeviceEntryType value. (4 bytes) |
| `PmEntrySizeOffset` | `4` | Bytes, for a regular entry. (4 bytes) |
| `PmEntryFlagsOffset` | `8` | PmMeta flags. (4 bytes) |
| `PmEntryBytes` | `12` | Bytes in all. |

## MetaInfo

PmCallMeta's answer. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmMetaInfoSizeOffset` | `0` | Bytes. (4 bytes) |
| `PmMetaInfoFlagsOffset` | `4` | PmMeta flags. (4 bytes) |
| `PmMetaInfoTypeOffset` | `8` | A DeviceEntryType value (phase 8, step 1). (4 bytes) |
| `PmMetaInfoModifiedOffset` | `12` | When it was last written: seconds since 1 January 1970, UTC; 0 when that is not known (AT 6.3). (4 bytes) |
| `PmMetaInfoBytes` | `16` | Bytes in all. |

## Time

PmCallGetTime's answer (phase 8, step 1). Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmTimeSecondsOffset` | `0` | Since 1 January 1970, UTC. (4 bytes) |
| `PmTimeMillisOffset` | `4` | Milliseconds into the second. (4 bytes) |
| `PmTimeZoneMinutesOffset` | `8` | The host's offset from UTC in minutes, east positive, as two's complement. (4 bytes) |
| `PmTimeBytes` | `12` | Bytes in all. |

## System

PmCallSystem's answer (phase 9). The layout is fixed for psim's ParticleMan cluster until the boards find theirs at boot (phase 10). Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmSystemCoresOffset` | `0` | Cores in all: core 0, the I/O core, and the workers. (4 bytes) |
| `PmSystemFirstWorkerOffset` | `4` | The first worker's core. (4 bytes) |
| `PmSystemLastWorkerOffset` | `8` | The last worker's core. (4 bytes) |
| `PmSystemTasksOffset` | `12` | Task slots in core 0 (mini programs, the shell). (4 bytes) |
| `PmSystemBytes` | `16` | Bytes in all. |

## MetaFlags

The flags of PmEntry and PmMetaInfo (DeviceMetadata's canRead and canWrite).

| Name | Value | Meaning |
|---|---|---|
| `PmMetaCanRead` | `1` | It can be read. |
| `PmMetaCanWrite` | `2` | It can be written. |

## LoadHeader

The payload of a PmCallLoad message, before the image's words. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmLoadAddressOffset` | `0` | Where the image goes (PmWorkerProgramBase for a program). (4 bytes) |
| `PmLoadSizeOffset` | `4` | Bytes of image that follow (padded to whole words). (4 bytes) |
| `PmLoadEntryOffset` | `8` | Address the stub calls to start it. (4 bytes) |
| `PmLoadBssBytesOffset` | `12` | Bytes after the image the stub zeroes. (4 bytes) |
| `PmLoadStackTopOffset` | `16` | R15 for the program. (4 bytes) |
| `PmLoadFlagsOffset` | `20` | PmLoadFlags: PmLoadMore when another PmLoad follows (phase 9: a library, or a word to patch), the last one starting the program; each repeats the program's Entry and StackTop. (4 bytes) |
| `PmLoadHeaderBytes` | `24` | Bytes in all. |

## LoadFlags

PmLoad's Flags (phase 9, step 1).

| Name | Value | Meaning |
|---|---|---|
| `PmLoadMore` | `1` | Another PmLoad follows this one's image: the stub loads it too before it starts the program. |

## OsErrors

Errors an OS call returns in R2 beyond the device errors (DeviceErr values 0-31 are passed through).

| Name | Value | Meaning |
|---|---|---|
| `PmErrBadCall` | `32` | Unknown call number. |
| `PmErrBadHandle` | `33` | The handle isn't open in this process. |
| `PmErrBadArgument` | `34` | An argument is out of range (a length over the buffer, say). |
| `PmErrNoFreeCore` | `35` | No worker is free to run a program, or no task slot in core 0 for a mini program. |
| `PmErrNoMemory` | `36` | The image or its stack doesn't fit the core's memory. |
| `PmErrBadImage` | `37` | The image's header is wrong (magic, version, checksum, bounds or required CAPS0 bits). |
| `PmErrInterrupted` | `38` | The call was cut short by a stop request. |
| `PmErrNotRunning` | `39` | No program runs on that core (PmCallKill). |
| `PmErrNoChannel` | `40` | The caller has no channel free to give a child (PmCallChannel). |
| `PmErrTimedOut` | `41` | What was waited for didn't happen in time: a reboot's programs were still running (PmCallReboot). |
| `PmErrPipeClosed` | `42` | Nothing reads the pipe any more: its end to read is closed. |
| `PmErrNoConnection` | `43` | A connection (/device/thinsrv/net) couldn't be made, or was lost. |

## ImageHeader

The header at the start of every image: programs, modules and PARTICLE.OS (modules.md 7.2). Little-endian; offsets are bytes from the image's start.

| Name | Value | Meaning |
|---|---|---|
| `PmImageMagicOffset` | `0` | PmImageMagic. (4 bytes) |
| `PmImageEntryBranchOffset` | `4` | A 2-word branch to the entry, so a jump to the image's start + 4 runs it. (4 bytes) |
| `PmImageFormatVersionOffset` | `8` | PmImageFormatVersion. (2 bytes) |
| `PmImageKindOffset` | `10` | PmKind value. (2 bytes) |
| `PmImageCapsRequiredOffset` | `12` | CAPS0 bits the image needs; a core without them refuses it. (4 bytes) |
| `PmImageAbiVersionOffset` | `16` | PmAbiVersion it was built for. (2 bytes) |
| `PmImageFlagsOffset` | `18` | PmImageFlags. (2 bytes) |
| `PmImageSizeOffset` | `20` | Bytes of the image, header included: what a loader loads. The section table, if there is one, follows them in the file. (4 bytes) |
| `PmImageBssBytesOffset` | `24` | Bytes of zeroed data after the image. (4 bytes) |
| `PmImageStackBytesOffset` | `28` | Stack the image needs. (4 bytes) |
| `PmImageLoadAddressOffset` | `32` | Where it must load; 0 for a position-independent module. (4 bytes) |
| `PmImageEntryOffset` | `36` | Offset of the entry from the image's start (EntryBranch goes there). (4 bytes) |
| `PmImageNameOffset` | `40` | Offset of its name, a NUL-terminated UTF-8 string. (4 bytes) |
| `PmImageExportsOffset` | `44` | Offset of the export table; 0 if none. (4 bytes) |
| `PmImageImportsOffset` | `48` | Offset of the import table; 0 if none. (4 bytes) |
| `PmImageRelocsOffset` | `52` | Offset of the relocation table; 0 if none. (4 bytes) |
| `PmImageLibVersionMajorOffset` | `56` | A library's major version (0 for other kinds). (2 bytes) |
| `PmImageLibVersionMinorOffset` | `58` | A library's minor version. (2 bytes) |
| `PmImageHeaderChecksumOffset` | `60` | Sum32 of the header with both checksum fields 0. (4 bytes) |
| `PmImageFileChecksumOffset` | `64` | Sum32 of the image's Size bytes with both checksum fields 0 (not of the sections after them). (4 bytes) |
| `PmImageHeaderBytes` | `68` | Bytes in all. |

## ImageKind

Values of the header's Kind.

| Name | Value | Meaning |
|---|---|---|
| `PmKindOs` | `1` | PARTICLE.OS. |
| `PmKindProgram` | `2` | A program, run alone on a worker (.prg). |
| `PmKindMiniProgram` | `3` | A mini program, run as a task in core 0 (.mod). |
| `PmKindMonitor` | `4` | A monitor, a task in core 0 for the life of the system (.mod). |
| `PmKindDriver` | `5` | A driver (.mod). |
| `PmKindLibrary` | `6` | A dynamic library (.mod). |

## ImageFlags

The header's Flags (phase 12, step 8).

| Name | Value | Meaning |
|---|---|---|
| `PmImageHasSections` | `1` | A section table (PmSections) follows the image, at offset Size in the file. |

## SectionTable

Start of the section table (phase 12, step 8; PM-743), in the file at the offset the header's Size gives; Count entries (PmSection) follow. A loader never needs it, and skips a kind it doesn't know.

| Name | Value | Meaning |
|---|---|---|
| `PmSectionsCountOffset` | `0` | Number of entries. (4 bytes) |
| `PmSectionsChecksumOffset` | `4` | Sum32 of the table, its entries included, with this field 0. (4 bytes) |
| `PmSectionsFixedBytes` | `8` | Bytes in all. |

## Section

One entry of the section table.

| Name | Value | Meaning |
|---|---|---|
| `PmSectionKindOffset` | `0` | PmSectionKind value. (2 bytes) |
| `PmSectionFlagsOffset` | `2` | Reserved, 0. (2 bytes) |
| `PmSectionAtOffset` | `4` | Its offset in the file, a multiple of 4. (4 bytes) |
| `PmSectionBytesOffset` | `8` | Its size, a multiple of 4. (4 bytes) |
| `PmSectionChecksumOffset` | `12` | Sum32 of its bytes; 0 for PmSectionKindImage, which the header's FileChecksum covers. (4 bytes) |
| `PmSectionEntryBytes` | `16` | Bytes in all. |

## SectionKind

Values of a section's Kind.

| Name | Value | Meaning |
|---|---|---|
| `PmSectionKindImage` | `1` | The image itself: the header's Size bytes from the file's start, the only part that is loaded. Always the first entry. |
| `PmSectionKindNames` | `2` | The names of its functions, for fault reports (PM-744): PmNames, then PmName entries, then the texts. |
| `PmSectionKindDebug` | `3` | The debug information of a program built with --debug: a PmDebug layout (AT 6b.1; AT-773). |

## DebugSection

The debug section starts with this (contracts.md, The debug section). Its offsets are from its start; addresses are offsets from Base. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugMagicOffset` | `0` | PmDebugMagic. (4 bytes) |
| `PmDebugVersionOffset` | `4` | PmDebugVersion. (2 bytes) |
| `PmDebugHeaderBytesOffset` | `6` | Bytes of this layout, so a later version can add to it. (2 bytes) |
| `PmDebugBaseOffset` | `8` | The address the program was built for, which the addresses count from. (4 bytes) |
| `PmDebugCodeBytesOffset` | `12` | Bytes of the code it is about; 0 in a program file, whose image it is beside. (4 bytes) |
| `PmDebugCodeSumOffset` | `16` | The sum of that code's words. (4 bytes) |
| `PmDebugFilesOffset` | `20` | How many source files. (4 bytes) |
| `PmDebugFilesAtOffset` | `24` | Where they are: each a word, the offset of its path (a text that ends in a NUL). (4 bytes) |
| `PmDebugFunctionsOffset` | `28` | How many functions. (4 bytes) |
| `PmDebugFunctionsAtOffset` | `32` | Where they are: PmDebugFunction entries, in order of address. (4 bytes) |
| `PmDebugLinesOffset` | `36` | How many lines. (4 bytes) |
| `PmDebugLinesAtOffset` | `40` | Where they are: PmDebugLine entries, in order of address. (4 bytes) |
| `PmDebugTypesOffset` | `44` | How many types. This and what follows are there when HeaderBytes says so (AT 6b.2). (4 bytes) |
| `PmDebugTypesAtOffset` | `48` | Where they are: PmDebugType entries, numbered from 0. (4 bytes) |
| `PmDebugFieldsOffset` | `52` | How many fields, of all the types. (4 bytes) |
| `PmDebugFieldsAtOffset` | `56` | Where they are: PmDebugField entries. (4 bytes) |
| `PmDebugVariablesOffset` | `60` | How many variables. (4 bytes) |
| `PmDebugVariablesAtOffset` | `64` | Where they are: PmDebugVariable entries, a function's in the order they are declared. (4 bytes) |
| `PmDebugKindsOffset` | `68` | How many kinds. (4 bytes) |
| `PmDebugKindsAtOffset` | `72` | Where they are: PmDebugKindOf entries, in order of address. (4 bytes) |
| `PmDebugBytes` | `76` | Bytes in all. |

## DebugFunction

One function of the debug section. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugFunctionAtOffset` | `0` | Its first instruction. (4 bytes) |
| `PmDebugFunctionBodyOffset` | `4` | From here R10 points to its frame: the caller's R10, then the return address. (4 bytes) |
| `PmDebugFunctionLeaveOffset` | `8` | From here R10 is the caller's again, and the return address is on top of the stack. (4 bytes) |
| `PmDebugFunctionEndOffset` | `12` | Just past its last instruction. (4 bytes) |
| `PmDebugFunctionNameOffset` | `16` | The offset of its name, as the source writes it. (4 bytes) |
| `PmDebugFunctionFileOffset` | `20` | The file it is declared in, counted from 0; Files when it is in none. (2 bytes) |
| `PmDebugFunctionFlagsOffset` | `22` | 0. (2 bytes) |
| `PmDebugFunctionLineOffset` | `24` | The line it is declared at. (4 bytes) |
| `PmDebugFunctionBytes` | `28` | Bytes in all. |

## DebugLine

One entry of the lines: the code from At up to the next entry is of this line. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugLineAtOffset` | `0` | Where a statement starts. (4 bytes) |
| `PmDebugLineFileOffset` | `4` | Its file, as in PmDebugFunction, with PmDebugLineAgain and PmDebugLineInline. (2 bytes) |
| `PmDebugLineLineOffset` | `6` | Its line; 65535 for one past that. (2 bytes) |
| `PmDebugLineBytes` | `8` | Bytes in all. |

## DebugType

One type of the debug section. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugTypeKindOffset` | `0` | A PmDebugKind... value. (2 bytes) |
| `PmDebugTypeOfOffset` | `2` | The type it is made of: an array's items, what a reference is to, an enum's numbers; PmDebugNoType: none. (2 bytes) |
| `PmDebugTypeBytesOffset` | `4` | Its size. (4 bytes) |
| `PmDebugTypeCountOffset` | `8` | The items of an array in place; the dimensions of an open array; the fields of a record, an Err or an enum. (4 bytes) |
| `PmDebugTypeFirstOffset` | `12` | The first of its fields. (4 bytes) |
| `PmDebugTypeNameOffset` | `16` | The offset of its name, as the source writes it; empty for an array and a reference. (4 bytes) |
| `PmDebugTypeBytes` | `20` | Bytes in all. |

## DebugField

One field of a record, or member of an enum. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugFieldValueOffset` | `0` | Bytes from the record's start; or the member's value. (4 bytes) |
| `PmDebugFieldTypeOffset` | `4` | Its type; PmDebugNoType for a member. (2 bytes) |
| `PmDebugFieldPadOffset` | `6` | 0. (2 bytes) |
| `PmDebugFieldNameOffset` | `8` | The offset of its name. (4 bytes) |
| `PmDebugFieldBytes` | `12` | Bytes in all. |

## DebugVariable

One variable, for the code where it can be seen. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugVariableFromOffset` | `0` | The first address of that code. (4 bytes) |
| `PmDebugVariableUntilOffset` | `4` | Just past it; PmDebugEverywhere for a global. (4 bytes) |
| `PmDebugVariableAtOffset` | `8` | Where it is, as Place says. (4 bytes) |
| `PmDebugVariableTypeOffset` | `12` | Its type. (2 bytes) |
| `PmDebugVariablePlaceOffset` | `14` | A PmDebugPlace... value, with PmDebugHidden. (2 bytes) |
| `PmDebugVariableNameOffset` | `16` | The offset of its name. (4 bytes) |
| `PmDebugVariableBytes` | `20` | Bytes in all. |

## DebugKindOf

What type has an address in the first word of an Err, or in the table of a value of an interface. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugKindOfAtOffset` | `0` | The address. (4 bytes) |
| `PmDebugKindOfTypeOffset` | `4` | The type. (2 bytes) |
| `PmDebugKindOfPadOffset` | `6` | 0. (2 bytes) |
| `PmDebugKindOfBytes` | `8` | Bytes in all. |

## DebugValues

Values of the debug section.

| Name | Value | Meaning |
|---|---|---|
| `PmDebugMagic` | `0x62446D50` | The bytes PmDb. |
| `PmDebugVersion` | `1` | The version of these layouts. |
| `PmDebugLineAgain` | `0x8000` | In PmDebugLine File: the line goes on here (a loop's step, or after an inline function), so a breakpoint isn't put here. |
| `PmDebugLineInline` | `0x4000` | In PmDebugLine File: the line is an inline function's, whose code is in place of its call. |
| `PmDebugNoType` | `65535` | No type. |
| `PmDebugEverywhere` | `0xFFFFFFFF` | In PmDebugVariableUntil: the variable is a global. |
| `PmDebugPlaceFrame` | `0` | At: from where R10 points (signed). |
| `PmDebugPlaceProgram` | `1` | At: an address, from Base. |
| `PmDebugPlaceFixed` | `2` | At: an address as it is (`fast`, `@`). |
| `PmDebugPlaceInline` | `3` | No variable: the code of the inline function Name, which sees only the variables after this one. |
| `PmDebugHidden` | `32768` | In Place: a word that goes with another variable: `a.len`, `a.len1`, `s.table`. |
| `PmDebugKindUnsigned` | `1` | A type's kind. A number. |
| `PmDebugKindSigned` | `2` | A type's kind. A number with a sign. |
| `PmDebugKindBool` | `3` | A type's kind. false is 0. |
| `PmDebugKindFloat` | `4` | A type's kind. An f32 or f64. |
| `PmDebugKindEnum` | `5` | A type's kind. One of its fields' values. |
| `PmDebugKindString` | `6` | A type's kind. The address of a text that ends in a NUL; 0: empty. |
| `PmDebugKindText` | `7` | A type's kind. A text in place, of up to Bytes. |
| `PmDebugKindRecord` | `8` | A type's kind. Its fields. |
| `PmDebugKindError` | `9` | A type's kind. An Err: its first word says its kind (PmDebugKindOf), and 0 is no error. |
| `PmDebugKindReference` | `10` | A type's kind. The address of its Of; 0: empty. |
| `PmDebugKindArray` | `11` | A type's kind. Count of Of, in place. |
| `PmDebugKindHeap` | `12` | A type's kind. The address of an array; its length is in the word before it. |
| `PmDebugKindOpen` | `13` | A type's kind. An array parameter: its address, with its lengths in hidden variables. |
| `PmDebugKindInterface` | `14` | A type's kind. The address of a value, whose table is in the next word or in a hidden variable. |
| `PmDebugKindFunction` | `15` | A type's kind. The address of a function. |

## NamesSection

Start of a PmSectionKindNames section; Count entries (PmName) follow, in order of address, then the texts.

| Name | Value | Meaning |
|---|---|---|
| `PmNamesCountOffset` | `0` | Number of entries. (4 bytes) |
| `PmNamesFixedBytes` | `4` | Bytes in all. |

## NameEntry

One entry of a names section: a function, up to the next entry's.

| Name | Value | Meaning |
|---|---|---|
| `PmNameAtOffset` | `0` | Offset of its first instruction from the image's start. (4 bytes) |
| `PmNameTextOffset` | `4` | Offset of its name from the section's start, a NUL-terminated UTF-8 string. (4 bytes) |
| `PmNameEntryBytes` | `8` | Bytes in all. |

## ExportTable

Start of the export table; NameOffset words follow, one per export, in index order.

| Name | Value | Meaning |
|---|---|---|
| `PmExportsCountOffset` | `0` | Number of exports. (4 bytes) |
| `PmExportsDispatcherOffset` | `4` | Offset of the dispatcher from the image's start. (4 bytes) |
| `PmExportsFixedBytes` | `8` | Bytes in all. |

## ImportEntry

One entry of the import table, which starts with a word giving the number of entries.

| Name | Value | Meaning |
|---|---|---|
| `PmImportSlotOffset` | `0` | Offset of the word the loader fills with the library's dispatcher address. (4 bytes) |
| `PmImportNameOffset` | `4` | Offset of the library's name. (4 bytes) |
| `PmImportVersionMajorOffset` | `8` | Major version wanted: must equal the library's. (2 bytes) |
| `PmImportVersionMinorOffset` | `10` | Lowest minor version wanted. (2 bytes) |
| `PmImportEntryBytes` | `12` | Bytes in all. |

## RelocTable

Start of the relocation table; Count words follow, each the offset of a word in the image to which the loader adds the load address (a multiple of 4).

| Name | Value | Meaning |
|---|---|---|
| `PmRelocsCountOffset` | `0` | Number of entries. (4 bytes) |
| `PmRelocsFixedBytes` | `4` | Bytes in all. |

## HostAlloc

The host's allocator, which a module or library imports as the library named host (PM-619): the export indices, and the version of this interface, which a host gives as its LibVersion.

| Name | Value | Meaning |
|---|---|---|
| `PmHostAllocZero` | `0` | Allocate R1 bytes, zeroed; R1 is the payload, or 0 when there is no room. |
| `PmHostFree` | `1` | Free the payload in R1. |
| `PmHostRealloc` | `2` | Resize the payload in R1 to R2 bytes; R1 is the new payload, or 0. |
| `PmHostExportCount` | `3` | Exports a host has: exactly these. |
| `PmHostVersionMajor` | `1` | Major version of the host interface. |
| `PmHostVersionMinor` | `0` | Minor version of the host interface. |

## LibraryCalls

Indices that every library's dispatcher knows besides its exports (AT-734).

| Name | Value | Meaning |
|---|---|---|
| `PmLibEnd` | `4294967295` | The library ends: it destroys the heap strings it started with. Called before a library is freed. One without start code answers PmErrBadCall. |

## DriverCalls

Indices of the driver table: the export index of each driver call (devices_and_files.md 8.1).

| Name | Value | Meaning |
|---|---|---|
| `PmDrvDescribe` | `0` | describe |
| `PmDrvOpen` | `1` | open |
| `PmDrvClose` | `2` | close |
| `PmDrvRead` | `3` | read |
| `PmDrvWrite` | `4` | write |
| `PmDrvPosition` | `5` | position |
| `PmDrvRelocate` | `6` | relocate |
| `PmDrvReadEntry` | `7` | readEntry |
| `PmDrvDelete` | `8` | delete |
| `PmDrvRename` | `9` | rename |
| `PmDrvMetaByName` | `10` | meta(string name) |
| `PmDrvMetaByHandle` | `11` | metaOf(DeviceHandle): its own name, not a second meta (PM-623) |
| `PmDrvSetMeta` | `12` | setMeta |
| `PmDrvSpecial` | `13` | special |
| `PmDrvUnload` | `14` | unload |
| `PmDrvCount` | `15` | Number of driver calls: a driver exports exactly these. |
| `PmDrvVersion` | `2` | The version of the driver calls, which a driver gives in DeviceDescription.version. 2: open's flags, the time in open and write, and rename's replace (AT 6.3). |

## DeviceErr

Errors a driver returns (devices_and_files.md 8.2). Values 0-31 are kept for device errors.

An Action `enum DeviceErr`.

| Name | Value | Meaning |
|---|---|---|
| `DeviceErrNone` | `0` | Success. |
| `DeviceErrExists` | `1` | The target already exists. |
| `DeviceErrNotFound` | `2` | Nothing has that name. |
| `DeviceErrContainer` | `3` | A container was given where a regular entry is needed. |
| `DeviceErrReadOnly` | `4` | The entry or device can't be changed. |
| `DeviceErrForbidden` | `5` | Not allowed (outside the sandbox, say). |
| `DeviceErrUnsupported` | `6` | The device can't do this call. |
| `DeviceErrFailed` | `7` | The call failed for another reason. |
| `DeviceErrHWError` | `8` | A hardware error. |
| `DeviceErrIntError` | `9` | An internal error in the driver. |
| `DeviceErrOther` | `10` | Anything else. |
| `DeviceErrInUse` | `11` | The entry is open (ThinServer's IN_USE). |
| `DeviceErrNotEmpty` | `12` | A container to delete isn't empty. |
| `DeviceErrFull` | `13` | The device has no room left (phase 8, step 3). |

## DeviceEntryType

Types of entry (devices_and_files.md 8.2).

An Action `enum DeviceEntryType`.

| Name | Value | Meaning |
|---|---|---|
| `DeviceEntryRegular` | `0` | A file. |
| `DeviceEntryContainer` | `1` | A directory. |
| `DeviceEntryOther1` | `2` | Device-defined. |
| `DeviceEntryOther2` | `3` | Device-defined. |
| `DeviceEntryOther3` | `4` | Device-defined. |
| `DeviceEntryOther4` | `5` | Device-defined. |
| `DeviceEntryOther5` | `6` | Device-defined. |
| `DeviceEntryOther6` | `7` | Device-defined. |
| `DeviceEntryOther7` | `8` | Device-defined. |
| `DeviceEntryOther8` | `9` | Device-defined. |
| `DeviceEntryOther9` | `10` | Device-defined. |
| `DeviceEntryOther10` | `11` | Device-defined. |

## NetHeader

First word of every message between the I/O core and core 0 (network.md 11.1). Then the remote IPv4 address, a PmNetPort word, and the payload bytes packed little-endian into words. Bits 28-31 are reserved, 0.

| Name | Value | Meaning |
|---|---|---|
| `PmNetBytesShift` | `0` | Payload bytes (a UDP payload is at most 1,472 on Ethernet). Bit 0 up. |
| `PmNetBytesMask` | `0xFFF` | 12 bits, before shifting. |
| `PmNetKindShift` | `12` | PmNetKind value. Bit 12 up. |
| `PmNetKindMask` | `0xF` | 4 bits, before shifting. |
| `PmNetDestCoreShift` | `16` | Core the payload is for: core 0 for now, a worker later (decision 599). Bit 16 up. |
| `PmNetDestCoreMask` | `0xFF` | 8 bits, before shifting. |
| `PmNetDestChannelShift` | `24` | That core's channel. Bit 24 up. |
| `PmNetDestChannelMask` | `0xF` | 4 bits, before shifting. |

## NetPorts

Third word of an I/O-core message.

| Name | Value | Meaning |
|---|---|---|
| `PmNetPortRemoteShift` | `0` | The remote UDP port. Bit 0 up. |
| `PmNetPortRemoteMask` | `0xFFFF` | 16 bits, before shifting. |
| `PmNetPortLocalShift` | `16` | The local UDP port (the endpoint). Bit 16 up. |
| `PmNetPortLocalMask` | `0xFFFF` | 16 bits, before shifting. |

## NetKind

Values of an I/O-core message's Kind.

| Name | Value | Meaning |
|---|---|---|
| `PmNetKindDatagram` | `1` | A UDP datagram, in either direction. |
| `PmNetKindConfig` | `2` | Core 0 to I/O core: set the addresses (PmNetConfig layout). |
| `PmNetKindStatus` | `3` | I/O core to core 0: link and address status. The answer to a Config, and sent again whenever DHCP changes the address. |

## NetConfig

The payload of a PmNetKindConfig message. Offsets are bytes; addresses are in network order packed little-endian (192.168.1.2 is 0x0201A8C0).

| Name | Value | Meaning |
|---|---|---|
| `PmNetConfigMyIpOffset` | `0` | The board's IPv4 address (StubOS's myip); 0: the I/O core gets one by DHCP, or keeps the one it has (PM-734). (4 bytes) |
| `PmNetConfigNetmaskOffset` | `4` | netmask (4 bytes) |
| `PmNetConfigGatewayOffset` | `8` | gateway (4 bytes) |
| `PmNetConfigMacLowOffset` | `12` | First four bytes of the MAC address. (4 bytes) |
| `PmNetConfigMacHighOffset` | `16` | Last two bytes of the MAC address, in the low half. (4 bytes) |
| `PmNetConfigTickMsOffset` | `20` | Milliseconds between the I/O core's PmNotifyKindTick notifies to core 0; 0 for none (PM-637). Counted by the I/O core's idle polls, so late while it is busy. (4 bytes) |
| `PmNetConfigBytes` | `24` | Bytes in all. |

## NetStatus

The payload of a PmNetKindStatus message. Offsets are bytes.

| Name | Value | Meaning |
|---|---|---|
| `PmNetStatusLinkUpOffset` | `0` | 1 when the Ethernet link is up. (4 bytes) |
| `PmNetStatusMyIpOffset` | `4` | The address in use (0: none yet). (4 bytes) |
| `PmNetStatusDroppedOffset` | `8` | Datagrams dropped since the last status (no room, or for an unknown port). (4 bytes) |
| `PmNetStatusBytes` | `12` | Bytes in all. |
