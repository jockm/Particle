# Active Step: 12.4 - The ThinServer console

## Goal
The console in ThinServer's window on the Mac instead of the serial port, and
switching between them, on the Pano G2 (kernel.md 6.5; decision 610).

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-733 (PM-713 open).

## Decided
- PM-732: the kernel looks for a lost thinsrv every 5 seconds, without holding up the shell. The console stays on the serial port until it is moved again.
- The design, as built: kernel.md 6.5.

## Tasks
- [x] The console in ThinServer's window on the board, from the shell (22 Dec 2026)
- [x] Agree PM-732, and build it
- [x] `test-particleman-lost`: the switch from the shell, thinsrv stopped and started
- [ ] The tests on the Mac
- [ ] The board: thinsrv stopped and started (no board build)
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-files test-particleman-console test-particleman-shell test-particleman-prog-run test-particleman-window test-particleman-monitor test-particleman-lost test-particleman-hdl-shell
```

## Current State / Blockers
- 12.3 done (22 Dec 2026): shell scripts, tested on the board.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none; the tests on the Mac and the board come next.
