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

## What exists
- `console thinsrv/console` and `console serial` at the shell; `set console=thinsrv` at StubOS's prompt, for the whole boot.
- Checked in psim by hand (22 Dec 2026): there and back from a script, and a stopped thinsrv gives the console back to the serial port.
- When thinsrv is restarted at once, the kernel opens its session again. When it doesn't answer for a few seconds, the kernel gives it up until the next reboot.

## Questions
- PM-732: whether the kernel looks for a lost thinsrv again.

## Tasks
- [ ] Try it on the board
- [ ] Agree PM-732, and build it
- [ ] A test of the switch from the shell (`test-particleman-console` starts there by `set console=thinsrv`)
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-console test-particleman-shell test-particleman-window test-particleman-monitor
```

## Current State / Blockers
- 12.3 done (22 Dec 2026): shell scripts, tested on the board.
- To find out: at one boot on 22 Dec 2026 the board went back to StubOS in the middle of the kernel's banner. The button, or a reset of its own?
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-732.
