# Active Step: 12.1 - Monitors

## Goal
A monitor is a small module that runs in core 0, as a task, for the life of
the system (modules.md 7.1, 7.6). The kernel starts the system's monitors at
boot, they can wait for time to pass without keeping core 0 busy, and one real
monitor shows it, in psim and on the Pano G2.

## Constraints
- Software before hardware (PM-719). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-725 (PM-713 open).

## Decided
- PM-721: the first real monitor writes the kernel's reports to `/boot/os/kernel.log` (`os/log.mod`).
- PM-722: `monitors = [...]` in `boot.cfg`, started before the shell.
- PM-723: one that ends is started again, until 3 quick ends in a row; one that is killed stays ended.
- PM-724: `PmCallSleep`, `particleman.sleep(ms)`, for tasks and workers.
- The design, as built: modules.md 7.6, devices_and_files.md 9.2, contracts.md (the process calls).

## Tasks
- [x] Agree PM-721 to PM-724; write the design
- [x] The sleep call: ABI, kernel, `particleman` package, and a `sleep` program
- [x] `--type monitor`: the Action compiler, `pbuild`
- [x] The kernel starts the monitors at boot, and deals with one that ends
- [x] The log monitor, and `test-particleman-monitor`
- [ ] The tests on the Mac
- [ ] The board: `make particleman-pano-tree` (no board build), then read `kernel.log`
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-abi test-particleman-kill test-particleman-tasks test-particleman-shell test-particleman-prog-run test-particleman-window test-particleman-monitor
```

## Current State / Blockers
- 10.4 done (22 Dec 2026): the Pano G2 boots 10 cores to the shell over the LAN.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- thinsrv always sends a time zone of 0, so the log is in UTC: proposed in network.md 10.4, step 12.
- Blockers: none; the tests on the Mac and the board come next.
