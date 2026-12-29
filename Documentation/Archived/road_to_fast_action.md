# Road to fast Action

Action's Particle back end is a plain one: every local lives in the stack frame, every operation pushes and pops its operands, and every array access is checked. That made it easy to get right, and ParticleMan's programs run on it; but they pay several times the cycles the same work needs. This road makes the back end generate good code, step by step, each step measured and each keeping every test passing.

It comes after ParticleMan's phase 11 (PM-706). The LLVM back end, the language and the HDL don't change. Questions on this road are numbered **OPT-1** and up (ParticleMan's stay PM-).

**The road is done (OPT-2):** its steps 0 to 7 are taken (4 measured and not kept), and section [6](#6-where-the-road-ended) sums up where it ended and what was left.

## 1. Where the cycles go today

### 1.1 What the code looks like

The particle back end (`apps/tools/action/lib/src/particle/`) walks the tree and emits a fixed pattern for each node. `fractal.escape`, the Mandelbrot inner loop `uimand` and `mandel` share, shows it. Reading the local `x`:

```
    LDI     R14, 0x0014          ; its offset in the frame
    ADD     R14, R15             ; its address
    LD32    R1, (R14)            ; its value
```

Particle has no base-plus-offset addressing (it was taken out of the ISA; `particle_spec.md` §4.2), so each access to a local costs three instructions. `x2 + y2 > 4 * One` pushes the left side, loads the right, pops the left, then compares. On entry the whole frame is zeroed a word at a time. A loop's test is an inverted compare, a hop over a jump, and a jump.

Meanwhile R5 to R10, six callee-saved registers, are never used by compiled code (`memory_map_and_conventions.md`, "Register Roles").

### 1.2 Measured

The four Action benchmarks (`apps/bench/*.act`), in psim:

| Benchmark | Cycles | Frame addressing | Pushes and pops |
|---|---|---|---|
| `hash` | 57,071 | 27% of its instructions | 13% |
| `particles` | 76,755 | 20% | 13% |
| `qsort` | 92,767 | 26% | 13% |
| `sieve` | 93,520 | 26% | 11% |

(The two right-hand columns count the instructions in the code, not those run; most of the rest load and store the values they address.)

`sieve` written by hand (`apps/bench/hand/sieve.asm`), with its locals in R5 to R10 and the same bounds check on every store, takes **20,990 cycles: 4.5 times fewer**, and finds the same 109 primes. Its inner loop (`flags[j] = 0; j += i`) is 7 instructions; the compiled one is about 45.

In ParticleMan (phase 11, in psim): `checkers` takes about 17 million cycles a move at depth 4 (145 million at depth 6, so it plays at depth 4); `mandel` takes about 3.4 s of psim's time on one worker; `xi`'s page down took 3.2 s before its redraw was rewritten to do less.

## 2. The steps

Each step: built, the whole test suite passing (the `.act` suite, `make test-csp`, `make test-particleman`, the compiler's unit tests), and measured on the table in 1.2 plus ParticleMan's programs. A step that doesn't pay for itself is taken out again.

0. **Measuring.** `make bench-action`: the four benchmarks, their cycles and results (R1 at `HALT`, checked against those recorded in `apps/bench/action_bench.json`), and the hand-written ceilings beside them (`apps/bench/hand/`, `sieve.asm` first; not in `apps/bench` itself, so `make bench-ghz`'s set stays). psim gains `--profile FILE` (additive: cycles by function, from the pasm listing's labels), so a ParticleMan program can be profiled too (`apps/tools/psim/tool/psim_profile.py` names the functions). The table in 1.2 becomes the baseline. 
1. **Locals in registers.** Up to six scalar locals and parameters of a function, those whose address is never taken, live in R5 to R10 for the whole function; the prologue saves the ones it uses and the epilogue restores them. The most used go first (uses in loops counted more). Expected to be the largest single gain: most of the frame traffic goes.
   * **1b. Open-array parameters.** An open-array parameter of one dimension that is only indexed and asked its `.len` has its address and its length in two of the same registers, so a loop over it doesn't load them from the frame each pass.
2. **Expressions in registers.** Temporaries go in free registers (R1 to R4, R11, R12) rather than on the stack; a push only when an expression is deeper than the registers, or a value must live across a call.
3. **Branches.** A compare goes straight into a branch on the condition, the right way round, with no hop: pasm's `JUMP.Z`/`JUMP.NZ` already take the short or the long form a target needs, as `JUMP` does, so pasm needn't change. Loops test below their bodies.
4. **The frame.** Zeroed only where the language needs it (arrays and records, and scalars read before they are written), not word by word for the whole frame; a function with nothing in its frame makes none.
5. **Bounds checks.** One that can't fail is dropped: an index from a `for` over `0..x.len`, or one already compared with the length (as in `while (j < n)` with `n = flags.len`), or a constant index below a fixed array's length. The check stays everywhere else; arrays stay safe.
6. **Small functions inline.** A leaf function of a few statements (`fractal.mul`, `term.put`) is compiled into its callers when it is called in a loop. (As done: a function that only works a value out of its parameters, as `checkers`' `isRed` and `mayGo`; see section 5.)
7. **Peephole.** A last pass over the instructions: a store followed by a load of the same place, a jump to the next instruction, a jump to a jump. (As done, most of it went where the code is made, so the waste isn't emitted at all; see section 5.)

1 to 3 are the core of the road; 4 to 7 are measured first and taken in the order they pay.

After step 3, `sieve`'s inner loop ran 19 instructions a pass against 8 by hand (whose bounds check is its loop test). Ranked by what each would save there: open-array parameters in registers (step 1b, and for any function walking an array it is given), bounds checks that can't fail (step 5), copies left over (step 7). Step 1b took it to 14, step 5 to 11, step 7 to 7. (These counts were first given as 16 and 13: they left out two copies.)

### 2.1 Profiling a ParticleMan program

`make particleman-sim` passes `PM_PSIM_ARGS` to psim. To see where `checkers` spends its cycles, profile the worker it runs on (the first free one, worker 2, when nothing else runs):

```
make particleman-sim THINSRV=... PM_PSIM_ARGS="--profile worker2:/tmp/checkers.prof"
python3 apps/tools/psim/tool/psim_profile.py /tmp/checkers.prof build/particleman/prog/checkers.lst
```

The profile counts everything that ran on that worker in the session, so run only the program being measured there. (The profile is written every 20 million cycles and when psim stops.)

## 3. What stays the same

* The language, its checks (bounds, null) and its errors. A program that traps today traps the same way.
* The ABI (R1 to R4, R14, R15, R5 to R10 preserved): assembly that calls compiled code, or is called by it, keeps working.
* The LLVM back end.
* `hdl/particle` and `hdl/parcore`.

## 4. Decisions

| # | Decision | |
|---|---|---|
| OPT-1 | The optimisations are on by default from step 1. The rule that `--type bare` output stays byte-identical is replaced by `make bench-action`: the Action benchmarks give the results recorded, in no more cycles (working rules, rule 2). The asm diff stays as a report. pasm's output for a given source doesn't change: new pasm behaviour goes behind options or directives. | A |
| OPT-2 | The road ends with its steps: the results are written up (section 6), and the work goes back to ParticleMan's phase 10. What was left (section 6.2) waits for a road of its own, if it is ever wanted. | A |

No questions are open. New ones start at **OPT-3**.

The questions as they were asked:

**OPT-1. What becomes of the rule that `--type bare` output stays byte-identical?** (working rules; checked by `make particleman-bench-asm` and `diff -r`.) This road changes the compiler's output on purpose, so the rule can't stand as it is.

* **A (recommended):** the optimisations are on by default from step 1. The byte-identical check is replaced by `make bench-action` (step 0): the benchmarks give the same results as before, and no more cycles. The asm diff stays, as a report of what changed rather than a gate. Every test then runs the code the programs will run.
* **B:** the optimisations sit behind `-O` until the road is done; without it the output stays byte-identical, so the rule holds meanwhile. The suites run twice, with and without `-O`, and the default changes at the end.
* **C:** `-O` on by default for ParticleMan's images (`--type program`, `os`, `module`) only; `--type bare` stays byte-identical, and Parcore's firmware and the core-level benchmarks don't move.

**OPT-2. What next, now that the road's steps are done?** Against where it started, `sieve` is 3.81 times as fast, `hash` 2.18, `qsort` 1.77 and `particles` 1.33; what `checkers` spends now is mostly its frame (`legal` and `jumps` have more locals than R5 to R10 hold).

* **A (recommended):** close the road here: write up the results, and go back to phase 10.
* **B:** one more step on the frame: a function that calls nothing keeps locals in R1 to R4, R11 and R12 as well, which no call can disturb there. It helps `worth`, `play` and inner loops; not `legal` and `jumps`, which call.
* **C:** inline functions with locals of their own (`fractal.mul`): a larger change, as the body needs a frame of its own in the caller.

## 5. Tracking

| Step | Status |
|---|---|
| 0. Measuring | Done: `make bench-action` (the baseline in `apps/bench/action_bench.json`; `apps/bench/hand/sieve.asm` the first ceiling, 4.46 times fewer cycles than the compiler's), psim's `--profile` and `--registers`, and `apps/tools/psim/tool/psim_profile.py` |
| 1. Locals in registers | Done: `hash` 27.8% fewer cycles, `qsort` 21.0%, `sieve` 27.5%, `particles` 2.2% (its time is in a method on fields). Up to six `u32`/`s32` locals and parameters a function, those nothing needs the address of, in R5 to R10, the most used first (uses in loops counting more); the function keeps the caller's. Not yet in a task, a trap handler, an inline function, a function with more than four parameter slots, or one whose inline assembly names R5 to R10. `-O0` gives the old output exactly. On the way: `_rt_free` and `_rt_realloc` (`lib/alloc.asm`) didn't keep R10, as the ABI says they must; they do now. `apps/act/test_reg_locals.act` |
| 2. Expressions in registers | Done: against step 1, `hash` 28.1% fewer cycles, `qsort` 17.9%, `sieve` 21.4%, `particles` 10.0%; against the start, `hash` 48.1% fewer (1.93 times as fast), `qsort` 35.1%, `sieve` 43.0%, `particles` 12.0%. An operand that is only a load (a literal, a constant, a scalar's value) needs no push, in an expression or a condition; a literal from 0 to 15 uses the ISA's Imm4 form; an operation on a register local works on its register (`j += i` is one `ADD`); an element given a literal, a constant or a register local is stored with no push, and from R0 for 0; an element's index is kept across its base only when the base is more than a load (a field, an expression). `apps/act/test_expr_operands.act` |
| 3. Branches | Done: against step 2, `hash` 6.5% fewer cycles, `qsort` 7.7%, `sieve` 11.0%, `particles` 10.6%; against the start, `hash` 51.5% fewer (2.06 times as fast), `qsort` 40.1%, `sieve` 49.3% (1.97 times), `particles` 21.3%. A comparison leaves its result in R1 (`SLT`/`SSLT` for `<` and `>=`, with their Imm4 forms for a small literal; a register local on the right compared in place) and branches once on it with pasm's `JUMP.Z`/`JUMP.NZ`, which reach any distance as `JUMP` does: no hop. `!c` branches on `c` the other way. `while` and `for` loops test below their bodies, one branch a pass. Nothing in pasm changed: `JUMP.Z`/`JUMP.NZ` were there, and hand-written code that doesn't use them keeps its exact instructions. `apps/act/test_branches.act` |
| 4. The frame | Measured, not kept: clearing only the words that may be read before they are written saved nothing (`hash` 7 cycles, `qsort` one cycle worse). Since step 1 most of what was in a frame is in registers, so there is little left to clear |
| 1b. Open-array parameters in registers | Done: `sieve` 19.2% fewer cycles than step 3 (38,330; the hand-written one is now 1.83 times as fast, from 2.26); the other three take no open array, and are unchanged. An open-array parameter of one dimension whose elements are numbers (not strings, records or references), used only as `a[i]`, `a.len` and `a.capacity`, has its address and its length in two of R5 to R10, chosen with the locals of step 1 as one pair weighed by the uses of both. One passed on, to a function or to `osCall`, stays in the frame. `sieve`'s inner loop is 14 instructions a pass, from 19. `apps/act/test_open_regs.act`, `apps/act/test_open_regs_bounds_fail.act` |
| 5. Bounds checks | Done: against step 1b, `sieve` 18.1% fewer cycles (31,388; the hand-written one is now 1.50 times as fast), `particles` 4.1%, `qsort` 2.6%; `hash` indexes strings, and is unchanged. Against the start: `sieve` 66.4% fewer (2.98 times as fast), `hash` 51.5%, `qsort` 41.7%, `particles` 24.5%. No check for an index a test has just shown in range: in the body of `for (u32 i : lo..E)`, if the body never changes `i`; from the start of the body of `while (j < E)` or `if (j < E)` (or `E > j`) up to the first statement that changes `j`. `E` is `a.len` (or `.capacity`), a local declared `u32 n = a.len;` and never changed, or a constant; the index is a `u32` register local (so only a statement naming it can change it, and it can't be below 0). It covers an open array of one dimension, whose length is fixed, and a fixed array of one dimension, also by a constant bound or the length of a fixed array no longer than it. A constant index below a fixed array's length needs no check either. Strings, heap arrays and anything else keep every check, and so does all of `-O0`. The listing says where a check was left out (`; a[j] is in range: no check`). On the way, the index of an element's field (`ps[i].x`) may now be a register local (it put `particles`' loop variables in the frame). `bounds_facts.dart`; `apps/act/test_bounds_proven.act`, `apps/act/test_bounds_proven_fail.act` |
| 6. Small functions inline | Done: `checkers`' search (a new benchmark, `apps/bench/long/checkers.act`: its search at depth 4 from the opening, 9,772,581 cycles before this step, 12,362,843 at `-O0`) takes 8,124,585 cycles, 16.9% fewer; the other four call nothing small in their loops, and are unchanged. A call of a small function is compiled as its body, in the caller, with the arguments in place of the parameters: no call, no frame, the caller's registers. Small: a plain function of any package (not a method, `inline`, `asm`, a task or a trap handler), declared once, with number and `bool` parameters and result, whose body is `return e;` or a chain of `if (c) return e;` ending in one, using only its parameters, constants, operators, conversions and other small functions, in at most 24 nodes. An argument is put in place only if it changes nothing (no call or assignment) and reads nothing volatile or at a fixed address; if it may trap (an element, a field, a division), only if the body reads its parameter on every path, so the trap still happens. A `u8` (or other narrower) parameter is given its argument converted, as the call would. With constant arguments the body may become a constant expression that doesn't compile where the call would wrap (`-x` of the smallest `s32`): then it is called. Programs grow by the copies: `checkers` 3.8%, `mandel` 3.1%, `xi` 1.7%. Not covered: a function with locals or statements of its own (`fractal.mul`), or one that changes something (`term.put`); they need the frame and the order of what they do kept, and are left. What `checkers` spends now is its frame: `legal` and `jumps` have more locals than R5 to R10 hold, and a record declared in a loop is cleared each pass, as the language requires. Unit tests that look at the labels calls go to now build with `-O0`. `inline_small.dart`; `apps/act/test_inline_small.act`, `apps/act/test_inline_small_fail.act` |
| 7. Peephole | Done: against step 5, `sieve` 21.9% fewer cycles (24,523: the hand-written one is now 1.17 times as fast), `hash` 5.6%, `qsort` 3.4%, `particles` 0.5%. Against the start: `sieve` 73.8% fewer (3.81 times as fast), `hash` 54.2% (2.18 times), `qsort` 43.6% (1.77 times), `particles` 24.9% (1.33 times). Nearly all of it is where the code is made: an assignment or `op=` that is a statement of its own doesn't copy its value to R1, as nothing reads it; a literal, constant or variable goes straight into a register local (a declaration, `=`, a for loop's start and end) rather than through R1; an index in a register local that needs no check is added to the address where it is, not copied twice. `sieve`'s inner loop is 7 instructions a pass (8 by hand). Then the pass itself (`peephole.dart`), over each function once it is made: a `JUMP` to the label right after it goes (most are a `return` that ends a function, or a `continue` that ends a loop), and so does a register copy made twice in a row, or to itself. It is small: a few cycles, and 0.3% to 0.6% of a program's size (`checkers` 140 bytes, `xi` 228, `mandel` 128). A function with inline assembly is left as written. Not done: a store followed by a load of the same place doesn't occur in the benchmarks or `checkers`; a jump to a jump does (once or twice in each benchmark, 72 times in `checkers`' 14,000 instructions), and is left for later, as it saves a cycle only when the jump is taken. `apps/act/test_assign_values.act` |

## 6. Where the road ended

### 6.1 The numbers

The Action benchmarks in psim (`make bench-action`), in cycles:

| Benchmark | At the start | At the end | Fewer | As fast | By hand |
|---|---|---|---|---|---|
| `sieve` | 93,520 | 24,523 | 73.8% | 3.81 times | 20,990: 1.17 times faster than the compiled (4.46 at the start) |
| `hash` | 57,071 | 26,131 | 54.2% | 2.18 times | |
| `qsort` | 92,767 | 52,282 | 43.6% | 1.77 times | |
| `particles` | 76,755 | 57,616 | 24.9% | 1.33 times | |
| `checkers` (step 6's) | 12,362,843 (`-O0`) | 8,124,585 | 34.3% | 1.52 times | |

What each step gave is in section 5. The largest were the first three, as expected: locals in registers, expressions without pushes, and branches; then for array code, open arrays in registers (1b), bounds checks a test has already made (5) and the copies left out (7). `-O0` still gives the code as it was before the road, byte for byte, and every check `-O0` makes is made where the compiler can't show it can't fail.

`sieve`'s inner loop, `flags[j] = 0; j += i;`, went from about 45 instructions a pass to 7, one fewer than the hand-written one's 8.

### 6.2 What was left

* **The frame of a function with many locals.** Six callee-saved registers aren't enough for `checkers`' `legal` and `jumps`, which keep the rest in the frame, at 3 to 4 instructions an access (an offset past 15 needs a `LOAD16`). A function that calls nothing could also use R1 to R4, R11 and R12 (OPT-2 B).
* **Inlining a function with locals** (`fractal.mul`) or with effects (`term.put`) (OPT-2 C).
* **A record declared in a loop** is cleared word by word on each pass, as the language requires; a record every field of which is written before it is read needn't be.
* **A jump to a jump** (step 7): 72 in `checkers`, once or twice in each benchmark.
* **Conditions on a call of a small function** make its value, 0 or 1, and then test it, where the inlined comparison could branch directly.

