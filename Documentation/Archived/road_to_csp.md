# Road to CSP

> **Archived 29 December 2026 (PM-766).** The main layers are built: the guide's [3.16](../action-language-guide.md#316-channels). What is left is in `Documentation/ROADMAP.md`, "Channels and processes, later", with the row numbers of the table in [Tracking](#tracking).

Particle cores are meant to work like transputers: each core runs from its own memory and talks to others only over channels, in the style of Hoare's Communicating Sequential Processes (CSP). The hardware is largely there (FIFO channels routed by each core's channel table over the network on chip, `MBOX` for interrupts between cores, `WAIT` to sleep until one arrives). What's missing is support for it in the language. Today an Action program uses channels through three built-ins that read and write words on a constant channel number.

This document collects what Action needs to make channel programming natural. It is separate from [Road to GHz](../road_to_ghz.md) and has a lower priority than that. It's a list of directions to agree on before any design, not a design. A concrete design built from these directions is proposed in [Channels and Processes in Action](../Proposals/Action/action_csp_proposal.md).

**Status.** Typed channels, `select`, `process`, `network`, ParticleMan's `spawn` and `mbox(N)` handlers are built (December 2026): the guide's [3.16](../action-language-guide.md#316-channels). The sections before [Tracking](#tracking) are from before that work, and are kept for their reasons.

## Where Action was before

* `readFifo(CH)`, `writeFifo(CH, value)` and `tryReadFifo(CH, x)` map one to one onto `FIFO.R`, `FIFO.W` and `FIFO.TRYR`, and carry one 32-bit word. `CH` must be a constant, though the instructions take the channel from a register.
* Tasks (`task`, and `yield`/`waitUntil`/`pkExit` from the `protokernel` package) let several pieces of code share one core cooperatively. `waitUntil(t, readFifo(0) == 1)` blocks the whole core rather than just the task: there's no "wait for this channel" that lets other tasks run.
* Trap handlers can handle an `MBOX`. Nothing in the language represents one core, the channels between cores, or starting code on another core.
* For the LLVM target, FIFOs are errors: channel code can't be tested on a computer.

## What MicroRISC4 did

MR4 added first-class CSP to its language Act4 (its Phase 3, track F.3):

* a `chan` type: a 16-bit handle for a core's data channel or its `mbox` doorbell, built with `chan(core)` and `mbox(core)`, usable as a constant, variable, parameter, array element or global;
* `send(ch, v)` and `recv(ch)`, compiled straight to the network's registers, with no cost for programs that don't use them;
* `select { case x = recv(ch): … case send(ch, v): … default: … }`, blocking or not, over data, `MBOX` and room to send;
* `spawn`: `spawn("/bin/app.prg")` starts a program on a free core through the OS and returns a channel to it; `spawn(fn)` starts a fiber on the same core;
* a small library (`csp.a4`) for the core's number, the number of cores, an `MBOX`'s sender and a channel's count, a demo, and an OS worker farm.

## Directions for Action

To be shaped to Action's design and its compiler, not copied from Act4:

1. **A channel type.** For example `chan` or `chan<T>`, holding a local channel number (which the channel table routes), so channels can be passed to functions and kept in arrays, and the channel number needn't be a constant. Typed channels could carry more than one word: a type's fields in order, or an array with its length.
2. **`send` and `recv`,** and their non-blocking forms, on any channel value; `FIFO.TRYW` gives a send that fails rather than drops.
3. **`select` (or `alt`):** wait on several channels at once, with guards, an optional `default`, and (once the per-core timer in road_to_ghz.md exists) a timeout. On hardware this can poll `FIFO.STAT`, or sleep in `WAIT` until something arrives, if `WAIT` learns to wake on data as well as on `MBOX`.
4. **Tasks that block on channels:** inside a task, `recv` on an empty channel yields to the other tasks instead of stalling the core, so `protokernel` becomes a small CSP scheduler on one core.
5. **`par` and `spawn`:**
   * on one core, tasks;
   * across cores, code started on another core, by the conductor or ParticleMan's loader, with the channels between them set up by `CONFIG` (the channel tables) and handed to it as `chan` values.
6. **`MBOX` in the language:** a doorbell `chan` (as Act4's `mbox(core)`), and a handler for `MBOX`es that reads the sender and value (the `NI_` registers, [mbox_design.md](../mbox_design.md)).
7. **Topology:** how a program says which cores connect to which. A build-time description (like psim's cluster JSON, which the conductor then sends as `CONFIG`) or calls at run time.
8. **The LLVM target:** channels as thread-safe queues and cores as threads, so CSP programs run and can be tested on a computer.
9. **psim** already runs clusters with routed channels; the CSP tests would run there first.

## Open questions

* `chan` with a type or untyped words? And how multi-word messages stay intact if two senders share a receiving channel.
* `select` by polling or by sleeping: what the hardware needs for the second (a `WAIT` that wakes on data).
* Who places code on cores: the compiler, a build description, the conductor at boot, or ParticleMan at run time.
* How much of this lives in the language and how much in packages (`csp`, `protokernel`).

## Tracking

| # | Item | Status |
|---|---|---|
| 1 | Agree on the directions above, then design | Done (row 2) |
| 2 | A design proposal: [Proposals/Action/action_csp_proposal.md](../Proposals/Action/action_csp_proposal.md) | Agreed for ParticleMan's phase 9 (PM-674 to 677): typed channels, then `in chan<T>` / `out chan<T>`, now `@T` / `T@` (row 18); Particle first: layers 1, 2, 4, then 5 |
| 3 | Layer 1: channel types and their operations, on Particle | Done (December 2026): the guide's 3.16; `make test-csp` |
| 4 | Layer 2: `select` | Done (December 2026): the guide's 3.16; `make test-csp` runs `l2`, a boss and two workers on three cores |
| 5 | Layer 4: `process` and `network` | Done (December 2026, PM-678 to 680): the guide's 3.16; `pbuild` builds an image for each core and the psim cluster file; `make test-csp` runs `l4_farm` |
| 6 | Layer 5: `spawn`, in ParticleMan | Done (December 2026, PM-681 to 686): the guide's 3.16; `farm` and `test/prog_spawn.prg` in `make test-particleman-shell` |
| 7 | Layer 3: channels in tasks: a channel operation (or a `select` without `default`) inside a `task` pauses the task, not the core; the `protokernel` runner | Later (the proposal's layer 3) |
| 8 | The LLVM target: channels as thread-safe queues, processes as threads, `select` on condition variables, a network as one program, so CSP programs run and are tested on a computer | Later; today `action_llvm` reports a program that uses channels or a network |
| 9 | A timeout case in `select` (`case after(ticks):`) | Waits for the per-core timer (road_to_ghz.md, 410) |
| 10 | Several processes on one core, as tasks | Later; needs item 7 |
| 11 | A core's image holds only its own process and what it calls, not the whole program | Later; today each image holds every process |
| 12 | More channels a core: the ISA and psim have 0 to 3 today (0 the console), so a process has at most three ends; the NoC's packets carry 4 bits, channels 0 to 15 (noc_design.md) | HDL and psim, with the speed line; a network can already ask for more in `action.json`'s `cluster` |
| 13 | Layer 6: a `WAIT` that wakes on a channel (data waiting, or room to send), so a waiting `select` sleeps instead of polling | If measurements show polling costs too much |
| 14 | `MBOX` in the language: a doorbell channel, and handlers for `MBOX` traps in Action | The handlers: done (December 2026; `mbox(N)`, PM-756 to PM-758). The doorbell channel: later |
| 15 | `spawn` passing values as well as ends (`spawn worker(jobs, answers, 3)`), and more than two ends a child (with row 12) | Later (PM-686) |
| 16 | Sending an end over a channel, and a child spawning children of its own with ends it was given | Later; today a child can spawn with channels it makes itself |
| 17 | A spawned process's image holding only that process and what it calls | Later; with row 11 |
| 18 | A lighter syntax: `@T c` receives, `T@ c` sends, `x = @c;`, `c @= x;`, `chan.create()` (AT-725 to AT-728) | Done (26 December 2026): the guide's 3.16; `make test-csp` runs `l4_forms` |
