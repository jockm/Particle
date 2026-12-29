# Proposal: Channels and Processes in Action

**The syntax has changed since** (26 December 2026, AT-725 to AT-728). This document keeps the one it was written with:

| Here | Now |
|---|---|
| `in chan<T> c`, `out chan<T> c` | `@T c`, `T@ c` |
| `c.send(x);` | `c @= x;` |
| `c.recv()`, `c.recv(x);` | `@c`, `x = @c;` |
| `case c.recv(u32 x):`, `case c.send(x):` | `case u32 x = @c:`, `case c @= x:` |
| `(out chan<T> a, in chan<T> b) = chan<T>.create();` | `(T@ a, @T b) = chan.create();` |
| `chan<T> a, b;` in a network | `chan T a, b;` |

Status: **being built for ParticleMan's phase 9** (PM-673 to 677): typed channels as written here (`in chan<T>`, `out chan<T>`), on Particle first, in the order layer 1, layer 2, layer 4, then layer 5 in ParticleMan; `spawn` starts a `process` of the same program. **Layer 1 is built** (Particle): the types, `send`, `trySend`, `recv`, `recv(x)`, `tryRecv`, `ready`, `count`, and two additions: `chan<T>.input(n)` and `chan<T>.output(n)`, the ends of a local channel number, until networks and `spawn` hand them out. **Layer 2 is built** (Particle): `select` with guards, `default` and round robin, as written here; its cases need no braces, and `continue` directly in a case is an error. **Layer 5 is built** (ParticleMan, PM-681 to 686): `chan<T>.create()` and `spawn` as written here, a spawned process's ends on its worker's channels 2 and 3, ends only for now. **Layer 4 is built** (Particle, PM-678 to 680): `process` and `network` as written here, an image for each core and a psim cluster file, the channels numbered by the compiler; the cluster's size is psim's (4 channels a core, so the farm above, whose boss has four ends, needs a bigger cluster) unless `action.json` says otherwise. Moving ends (one sender, one receiver) comes with `spawn`; the LLVM target and layer 3 come later. The guide's [3.16](../../action-language-guide.md#316-channels) describes what is built. The rest of this document was written before any of it, and turns the directions in [Road to CSP](../../Archived/road_to_csp.md) into one concrete design, to argue with when the time comes. It comes after the silicon work in [Road to GHz](../../road_to_ghz.md) (700 MHz at 130 nm first).

## Summary

Five additions, in layers. Each layer is useful without the ones after it.

| Layer | What it adds | Needs |
|---|---|---|
| 1. Channels | `in chan<T>` and `out chan<T>`: typed, one-way channel ends, with `send`, `recv` and their non-blocking forms | Nothing new: today's FIFO instructions |
| 2. `select` | Wait on several channels at once, with guards and `default` | Nothing new (polling); a better `WAIT` later |
| 3. Tasks | A channel operation inside a `task` pauses the task, not the core | `protokernel` |
| 4. Networks | `process` and `network`: which code runs on which core, and which channels join them, fixed at build time | The conductor's `CONFIG` |
| 5. `spawn` | Start a process at run time and hand it channels | An OS (ParticleMan) on Particle; threads on LLVM |

The same program runs on both targets:
* **On Particle**, a channel is a hardware FIFO channel routed by the network on chip, and a process is a core.
* **On LLVM**, a channel is a bounded queue between threads, and a process is a thread. So CSP programs can be written and tested on a computer, as Go's goroutines are.

## Design rules

These come from the hardware and from Action as it is.

1. **Channels are one-way and point to point.** A Particle input channel has exactly one sender: its network interface returns credits to one core. So a channel has exactly one `out` end and one `in` end, and the compiler checks it. This is occam's rule, not Go's (where any number of goroutines share a channel).
2. **No shared memory.** Each core has its own memory, so a message carries values, never references. A message type with a reference, a heap array or a string in it is a compile error.
3. **A message is never split.** A `send` waits until the receiver has room for the whole message, then writes all its words at once. With one sender per channel, a multi-word message always arrives in one piece.
4. **No cost when unused.** A program with no channels compiles exactly as today.
5. **Action's style.** Operations are methods on the channel end (as `len`, `exists` and `destroy` are). The new keywords are contextual (as `task` and `as` are), so existing names like `in` and `out` keep working everywhere else.

## Layer 1: Channels

### The types

```c
in chan<u32> results;     // the receiving end of a channel of u32
out chan<Job> jobs;       // the sending end of a channel of Job
```

`in` and `out` are keywords only directly before `chan`. `T` can be:
* a scalar (`u8` … `u32`, `s8` … `s32`, `bool`; also `u64`, `s64`, `f32`, `f64` on LLVM);
* a user-defined type whose fields are all scalars or fixed arrays of scalars;
* a fixed array of those.

A message of `T` is `sizeof(T)` rounded up to whole words. The compiler checks that a message is at most 64 words: a quarter of a receive buffer (256 words), so a sender never waits for space that can't appear.

**What an end is.** On Particle, a channel end is a local channel number, 1–15 (channel 0 is the console). On LLVM it's a reference to a queue. Either way it's held in 4 bytes and passed by value. Channel numbers are no longer constants, because `FIFO.R`, `FIFO.W` and the others already take the channel from a register.

**Ownership.** A channel end is owned like a heap reference (see the guide, section 1.10):
* assigning it to another variable **moves** it;
* passing it to a function **borrows** it;
* `spawn` (layer 5) moves it to the new process.

That gives the compiler what it needs to keep each channel to one sender and one receiver, with the checks Action already has.

### The operations

| Call | On | Does |
|---|---|---|
| `c.send(v)` | `out` | Waits until there's room for the whole message, then sends it |
| `c.trySend(v)` | `out` | Sends and returns `true` if there's room; otherwise returns `false` and sends nothing |
| `x = c.recv()` | `in` | Waits for a message and returns it (scalars only) |
| `c.recv(x)` | `in` | Waits for a message and stores it in `x`, which can be a variable, field, element, or a value of a user-defined type |
| `c.tryRecv(x)` | `in` | If a whole message is waiting, stores it in `x` and returns `true`; otherwise returns `false` and leaves `x` alone (as `tryReadFifo` does today) |
| `c.ready()` | both | `in`: a whole message is waiting. `out`: there's room for one |
| `c.count()` | `in` | How many whole messages are waiting |

`c.recv(x)` exists because Action never copies a value of a user-defined type by assignment: `Job j = c.recv();` would be one. So messages of user-defined types are received into an existing value:

```c
type Job {
    u32 id;
    s32 x;
    s32 y;
}

void serve(in chan<Job> jobs, out chan<s32> answers) {
    Job j;
    while (true) {
        jobs.recv(j);                 // three words, in field order
        answers.send(j.x * j.y);
    }
}
```

### On Particle

| Operation | Code |
|---|---|
| `send` | `FIFO.STAT` until the channel has room for the message's words, then one `FIFO.W` per word. Checking first matters: a `FIFO.W` without a credit is dropped |
| `recv` | One `FIFO.R` per word. The sender wrote the whole message at once, so the later words are already on their way |
| `trySend`, `tryRecv`, `ready`, `count` | `FIFO.STAT`, then the words, or nothing |

A one-word `send` could be a single `FIFO.TRYW` in a loop. Today's built-ins (`readFifo`, `writeFifo`, `tryReadFifo`) stay, for code that works with raw channel numbers.

### On LLVM

A channel is a ring buffer of 256 words with a lock and two condition variables, in the runtime (`action_rt`). The capacity matches the hardware's, so a program that relies on buffering behaves the same on both.

## Layer 2: `select`

`select` waits until one of several channel operations can go ahead, then does that one and runs its body:

```c
select {
    case res1.recv(u32 v): {
        sum += v;
        done += 1;
    }
    case res2.recv(u32 v): {
        sum += v;
        done += 1;
    }
    case jobs.send(next) if (next < last): {
        next += 1;
    }
    default: {
        polls += 1;
    }
}
```

* **Cases.** Each case is one `recv` or `send`. A `recv` case can declare its variable (`u32 v`, visible only in that case's body) or name an existing one.
* **Guards.** `if (cond)` after a case turns it off when `cond` is false. Guards are evaluated once, when the `select` starts.
* **`default`** runs when no case is ready, so the `select` doesn't wait.
* **Without `default`** it waits until a case is ready.
* **Bodies** end with an implicit `break`, as `switch` cases do.
* **Fairness.** When several cases are ready, the one after the case chosen last time goes first (round robin), so a busy channel can't starve the others. Go chooses at random; round robin is cheaper on Particle and gives the same result every run, which makes tests repeatable.
* **A timeout case** (`case after(ticks):`) once there's a per-core timer (road_to_ghz.md, 410).

**On Particle**, a waiting `select` checks each case with `FIFO.STAT` in a loop. With one hardware addition (layer 6), it could sleep in `WAIT` until one of its channels has data or room. **On LLVM** it waits on the queues' condition variables.

## Layer 3: Channels in tasks

Today a task that waits for a FIFO blocks the whole core (`waitUntil(t, readFifo(0) == 1)` reads inside the condition). The change: **inside a `task`, a channel operation that would wait pauses the task instead**, returning `PK_WAITING`, and tries again on the next call. A `select` without `default` does the same.

```c
type Echo {
    u16 lc;
    u32 n;
}

task echo(Echo t, in chan<u32> from, out chan<u32> to) {
    while (true) {
        t.n = from.recv();      // pauses this task until a word arrives
        to.send(t.n + 1);       // pauses this task until there's room
    }
}
```

* The compiler makes each such operation a resume point, as it does for `waitUntil`. The task's state is its first parameter, so nothing new needs to be written.
* The rule for locals stays: a value received before a pause and used after one must be kept in the state.
* A whole message is still sent or received at once, so a task never pauses half-way through one.
* `protokernel` gains a small runner that calls a set of tasks in turn and, when all of them are waiting, could put the core to sleep (layer 6).

So `protokernel` becomes a CSP scheduler on one core, with no other change to tasks.

## Layer 4: Processes and networks

This layer needs no operating system, so it can run on Particle as soon as the language has it. The program says, at build time, what runs on each core and how the channels join them. The tools turn that into one image per core and the channel tables the conductor writes with `CONFIG` (see [noc_design.md](../../noc_design.md), [mbox_design.md](../../mbox_design.md)).

```c
process boss(out chan<u32> job1, out chan<u32> job2,
             in chan<u32> res1, in chan<u32> res2) {
    job1.send(7);
    job2.send(11);
    u32 sum = 0;
    u32 done = 0;
    while (done < 2) {
        select {
            case res1.recv(u32 v): { sum += v; done += 1; }
            case res2.recv(u32 v): { sum += v; done += 1; }
        }
    }
    print("CSP FARM OK: 7^2 + 11^2 = ");
    printU32(sum);
    print("\r\n");
}

process worker(in chan<u32> jobs, out chan<u32> results) {
    while (true) {
        u32 n = jobs.recv();
        results.send(n * n);
    }
}

network farm {
    chan<u32> job1, job2, res1, res2;

    core 0: boss(job1, job2, res1, res2);
    core 1: worker(job1, res1);
    core 2: worker(job2, res2);
}
```

This is the MR4 demo from Act4 (`csp_farm.a4`), written for Particle. Two things are different:
* There's no shared receive channel. Each worker answers on its own channel, and the boss collects with `select`, because a Particle input channel has one sender.
* The boss doesn't send its own core number first. The network already says where each channel goes.

**`process`** declares a function that a network can place on a core. Its parameters are channel ends (and constants). When it returns, the core halts.

**`network`** declares the channels (a `chan<T>` here is both ends, not yet split) and places processes on cores. The compiler checks:
* each channel is passed to exactly one `out` parameter and one `in` parameter of the same `T`;
* the cores and their channels exist on the target cluster (how many cores, and which receive buffers each has, which the HDL fixes);
* no core is used twice.

It then numbers each core's channels (1–15) and gives each process its ends as constants, so the code is as small as today's hand-written channel numbers.

**The output:**
* **On Particle:** an image for each core, plus the `CONFIG` words the conductor sends at boot to route the channels. psim takes the same thing as a cluster file, so a network runs in the simulator first.
* **On LLVM:** one program that starts a thread per process.

`pbuild` builds a network as one project. Several processes on one core (as tasks) can come later.

## Layer 5: `spawn`

`spawn` starts a process at run time. A channel is made with `chan<T>.create()`, which returns its two ends, and the new process gets its ends by being passed them, which moves them:

```c
void main() {
    (out chan<u32> toW1, in chan<u32> w1In) = chan<u32>.create();
    (out chan<u32> w1Out, in chan<u32> fromW1) = chan<u32>.create();

    if (!spawn worker(w1In, w1Out)) {
        print("CSP FARM ERR: spawn failed\r\n");
        return;
    }
    // w1In and w1Out now belong to the worker: using them here is an error
    toW1.send(7);
    u32 sq = fromW1.recv();
}
```

* `spawn p(args)` returns `true` if the process started. If it didn't, the ends passed to it are closed.
* The move rules make sure the parent can't also use the ends it gave away.

**On LLVM** it starts a thread. That's the goroutine equivalent, and it can come with layer 1.

**On Particle** it needs an operating system (ParticleMan), because:
* a core can't load another core's memory itself;
* only the conductor can write the channel tables (`CONFIG`).

So `spawn` becomes a request to the OS:
1. The OS finds a free core and loads the process's image on it.
2. It routes the channels through the conductor.
3. It starts the core.

Until then, `spawn` on Particle is a compile error, and layer 4 is the way to use more than one core. On a single core, spawning a task (layer 3) is possible earlier.

Sending a channel end over a channel (as occam-π and Go can) needs the OS to change routes while the program runs. It's left out until then.

## Doorbells (`MBOX`)

These are smaller, and could come with layer 1:

| Call | Code | Does |
|---|---|---|
| `notify(core, vector, value)` | `MBOX Rr, Rl` | Raises `vector` on `core`, with `value` |
| `mboxValue()`, `mboxSource()` | loads from `0xFFFF_FF04` and `0xFFFF_FF08` | In a `trap(1)` handler: the value and the sender's core |
| `enableEvents()`, `disableEvents()` | `EI`, `DI` | Mask and unmask asynchronous traps |
| `waitEvent()` | `WAIT` | Sleep until one is pending |

They'd live in a `csp` package, with `coreId()` and `coreCount()`. On LLVM, `notify` runs the target thread's handler the next time it does a channel operation.

## Layer 6: What the hardware could add

These are ideas for after the 700 MHz work, not requests now:

* **`WAIT` that wakes on channels.** Today `WAIT` wakes only on an `MBOX`. A mask of channels (data waiting on an input, or room on an output) would let a `select`, or a core whose tasks are all waiting, sleep instead of polling. That saves power and leaves the ring quieter.
* **A `FIFO.W` that waits for a credit** instead of dropping the word. The compiler's check-then-write already makes `send` safe, so this only saves a `FIFO.STAT`.

## Testing and errors

* **psim** runs networks as clusters, with the differential tests as today.
* **Deadlock.** On LLVM, the runtime reports when every process is waiting ("all processes are blocked", as Go does), naming each process and the channel it waits on. psim can report the same for a cluster.
* **Compile-time checks:** one sender and one receiver per channel; the message types match; a message has no references; nothing uses a channel end it has given away.

## How this differs from MR4's Act4

| Act4 | This proposal | Why |
|---|---|---|
| `chan`: a 16-bit core handle | `in chan<T>` / `out chan<T>`: a typed, one-way end | Particle routes channels, not cores. The type lets the compiler check messages |
| `send(w, v)`, `recv(ch)` | `w.send(v)`, `ch.recv()` | Action's style: methods on the value |
| One shared receive channel (`CHAN_RX`) | One channel per sender, collected with `select` | A Particle input channel has one sender |
| Workers are told who sent the job | The network or `spawn` sets the routes | No core numbers in the messages |
| `spawn("/bin/app.prg")` | `spawn worker(ends…)`, plus `network` without an OS | Type-checked, and multi-core works before an OS |

## Order of work

1. **Layer 1, and `spawn` on LLVM.** Channels and threads on the computer, so CSP code can be written and tested at once.
2. **Layer 1 on Particle, and layer 2.** psim tests.
3. **Layer 3:** channel operations in tasks, and the `protokernel` runner.
4. **Layer 4:** `process`, `network`, the per-core images, the conductor's `CONFIG` words, `pbuild`.
5. **Layer 5 on Particle**, with ParticleMan.
6. **Layer 6** if measurements show polling costs too much.

## Open questions

* Typed channels (`chan<T>`) would be Action's first type with a parameter. Is that worth it, or should it be an untyped `chan` of words, with typing left for later?
* The spelling: `in chan<T>` / `out chan<T>`, or Go's `<-chan T` / `chan<- T`, or separate names?
* Should channels be closable (Go's `close`, letting a receiver loop until the sender is done), or should programs say so in their messages, as occam does?
* `select` fairness: round robin (repeatable), or random (Go)?
* Who places processes on cores: the program (`core 1:`), `pbuild` from a cluster file, or both?
* What should `spawn` on Particle do when no core is free: fail at once, or wait?
