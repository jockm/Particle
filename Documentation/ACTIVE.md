# Active Step: 12.1 - Monitors

## Goal
A monitor is a small module that runs in core 0, as a task, for the life of
the system (modules.md 7.1, 7.6). The kernel starts the system's monitors at
boot, they can wait for time to pass without keeping core 0 busy, and one real
monitor shows it, in psim and on the Pano G2.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-725 (PM-713 and PM-720 open).

## What exists
- The kernel loads `PmKindMonitor` as it does a mini program: a task in one of 4 slots (PIDs 16 to 19), the shell in one of them.
- Tasks are cooperative: they give way in every OS call, and in `particleman.yield()`.
- Missing: starting monitors at boot; an OS call to sleep; `--type monitor` in the Action compiler and `pbuild`; what the kernel does when a monitor ends.
- A task can't take a stop itself, and a fault in a task halts core 0 (modules.md 7.6).

## Questions
- PM-721: the first real monitor.
- PM-722: how monitors start.
- PM-723: what happens when a monitor ends by itself.
- PM-724: an OS call to sleep.

## Tasks
- [ ] Agree PM-721 to PM-724; write the design in modules.md 7.6 and devices_and_files.md 9.2
- [ ] The sleep call: ABI, kernel, worker programs and tasks, `particleman` package
- [ ] `--type monitor`: the Action compiler, `pbuild`
- [ ] The kernel starts the monitors at boot, and deals with one that ends
- [ ] The first monitor, its tests in psim, then on the board
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-tasks test-particleman-shell test-particleman-prog-run test-particleman-hdl-shell
```

## Current State / Blockers
- 10.4 done (22 Dec 2026): the Pano G2 boots 10 cores to the shell over the LAN.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-721 to PM-724.
