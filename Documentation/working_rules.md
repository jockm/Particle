# Working rules for Particle (read at the start of every session)

## Two lines of work
Particle has two lines of work, each in its own sessions. The ParticleMan line comes first (below):
- **The speed line** (hardware): the raw performance of the silicon. Its priority is below.
- **The ParticleMan line** (software): the ParticleMan OS, Action's module and library support, and the tool and psim changes they need ([ParticleMan](ParticleMan/README.md), with its design documents in `Documentation/ParticleMan/`). Its priority is the software, not the hardware or its speed goal.

A session belongs to the line its work is about. When it isn't clear, ask.

## Which line comes first
The software and OS tasks come first for the whole project (PM-720, 22 December 2026): those under "Order after phase 10" in `Documentation/ROADMAP.md`. The speed line waits until they are done. Then the speed line comes first.

## The priority (the speed line)
On the speed line, raw performance of the silicon comes first: Particle at **700 MHz or more at 130 nm** (IHP SG13G2). Performance means work done per second: clock divided by cycles, not clock alone.

## Biggest wins first, then refine (the speed line)
- Do the biggest wins first. Refinement and polish come only after the big wins are taken.
- **After every measurement, and after every improvement**, say plainly:
  1. what the measurement showed;
  2. the ranked list of the next wins, with an estimated gain and cost for each;
  3. **the single biggest win to do next**, and why it beats the others.
- Never pick the next task because it is the next path in a timing report. Pick it because it is the biggest remaining win.
- Big swings are welcome: nothing built so far is precious if a bigger change wins more.
- Cheap levers that test the whole design (flow settings, floorplan, synthesis options) run alongside the design work, not after it.
- Keep a ranked "Biggest wins" list in `Documentation/road_to_ghz.md` and update it with every measurement.

## Measured limits on IHP (as of 2026-12-04)
- Each stage carries about 0.45 ns fixed (clock-to-Q, setup, uncertainty). A cell with its buffers is about 0.15 ns. 700 MHz leaves about 1.0 ns, 6 to 7 cells a stage; 500 MHz about 10.
- The SRAM macro reads in 3.2 ns: two-cycle reads cap the clock near 570 MHz with no logic after them. 700 MHz needs three-cycle reads or a fast buffer in front (MR4: loop buffer, 481 MHz).
- A forwarding pick, a 32-bit add and a result select need about 13 cells: a 5-stage core tops out near 350 to 400 MHz. 700 MHz needs about 10 to 12 stages, and a long pipeline only pays with branch prediction built first.

## Rules for the ParticleMan line
So the two lines don't undo each other's work:
1. **psim** is the speed line's reference (the differential ISA test). ParticleMan's psim changes only add things, are off unless a cluster file or an option asks for them, and `make test-sim`, `make test-sim-cluster` and `make test-particle-isa` pass before every commit.
2. **The Action compiler and pasm** build the speed line's benchmarks. The compiler's output may change to make code faster ([Road to fast Action](Archived/road_to_fast_action.md), OPT-1), but never its results: `make bench-action` passes before every compiler commit (the Action benchmarks give the results recorded in `apps/bench/action_bench.json`, in no more cycles), with the `.act` suite and the compiler's tests. Comparing `apps/bench`'s assembly before and after (`make particleman-bench-asm`, `diff -r`) shows what changed. pasm's output for a given source stays the same: new pasm behaviour goes behind new options or directives, so the hand-written benchmarks don't move.
3. **Shared files.** A zip carries only files its own line changed. Before changing a shared file (the `Makefile`, psim, the compiler, pasm, `lib/`), pull the current version first.
4. **Branches.** ParticleMan code goes on the `particleman` branch and is merged into `main` when its tests pass. Documents go on `main`.
5. **Make targets** for ParticleMan go in `make/particleman.mk`, included from the `Makefile` by one line.
6. **No hardware changes** in `hdl/particle` or `hdl/parcore` without the user's agreement; ParticleMan's own hardware goes in `hdl/particleman` (PM-688). An agreed change is off by default, so Parcore's generated SystemVerilog stays the same byte for byte (PM-692, PM-709, PM-740).
7. **`Documentation/road_to_ghz.md`** belongs to the speed line: the ParticleMan line doesn't edit it.
8. **When the two lines conflict, the ParticleMan line wins** until the software and OS tasks are done; after that, the speed line does (PM-720). Rules 1 to 7 hold either way.

## Question numbers
Each line numbers its own questions. The speed line uses plain numbers, continuing from the last one used. The next free numbers:

| Work | Numbers | Next free |
|---|---|---|
| The speed line | plain numbers | 611 |
| The ParticleMan line | `PM-` and a number, from PM-611 | in `Documentation/ACTIVE.md` |
| The Road to fast Action | `OPT-` and a number, from OPT-1 | in [road_to_fast_action.md](Archived/road_to_fast_action.md) |
| The Road to Action Tools | `AT-` and a number, from AT-709 | in [road_to_action_tools.md](road_to_action_tools.md) |

- ParticleMan's questions 595–610 were numbered before the split. The speed line used 595 and 596 too, so there those two numbers mean something else.
- The Road to Action Tools first used PM-709 to PM-723, which ParticleMan used as well. On 24 December 2026 they became AT-709 to AT-723. Commits and chats from before then still say `PM-`.
- Record every answer: ParticleMan's in [decisions.md](decisions.md), and the others' in their own documents.

## Roads and proposals
- When a road's work is done, archive it (PM-766): move its live parts out first (decisions still added to, work that is left, reference that is still used), then move it to `Documentation/Archived` and update every link to it. A link is never a reason to keep a road, and neither are a few items left for later: they go in `Documentation/ROADMAP.md`.
- A proposal that is built moves from `Documentation/Proposals/InProgress` to `Documentation/Proposals/Completed`, with its status line updated.

## Names
- ParticleMan and its tools are inspired by Unix, not a copy of it. Where a name can be clearer than Unix's, it is: `err>`, not `2>` (30 December 2026).

## Conversation rules
- Numbered questions; stop and ask only for a real decision, otherwise keep going. A number is only ever given to a question the user must answer, written as a question, with its options and a recommendation. A plan, a choice already made, or news is never numbered: it goes in the hand-back's prose.
- Every hand-back ends with the sections in `AGENTS.md`, "Handing work back": Install, Add and commit, Run locally, Send back from local runs, Run on the remote system, Send back from remote runs. Commands in fenced blocks. "None." for an empty section. The user has dyslexia: be consistent.
- The user keeps a terminal tab open for each project. Commands for each repository go in their own fenced blocks, labelled with the repository's name, without `cd`.
- The merge into `main` is one line with its own message and the push: `git merge --no-ff particleman -m "Merge particleman: ..." && git push` (29 December 2026).
- After handing over work with tests to run, write no new code, and nothing into the user's folder, until the user has reported the results of that run (29 December 2026). A run takes 20 minutes or more, and new files change what it tests. Answering questions and planning in the chat are fine.
- A hand-back asks only for the tests that its change can affect: `test-particleman` when ParticleMan's own code, or what the compiler makes of it, has changed (29 December 2026).
- When asking for output back from any run, never use vague phrases like "the summary lines" or "the top worst paths". Always give a ready-to-copy command or script that extracts the exact lines needed, or explicit start/end markers (30 December 2026).
- The user runs a hand-back's commands in the order they are written: the commit comes before the tests. So anything that must wait for the tests, such as the merge into `main`, stands after them.
