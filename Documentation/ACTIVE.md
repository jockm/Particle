# Active Step: 12.2 - Pipelines in the shell

## Goal
`a | b | c` at the shell: what each program writes is what the next one reads
(shell.md; programs.md, "The terminal and text packages"). Tested in psim and
on the Pano G2.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-728 (PM-713 open).

## What exists
- `wc`, `grep` and `roff` read the console when they are given no file (`text.Reader`); every program writes with `PmCallConsoleWrite`. So the kernel can give a program another input or output without changing the program.
- The shell has no `|`, `>`, `>>` or `<`. The kernel splits a command line at spaces and has no quotes.
- The shell's own commands (`ls`, `cat`, `ps`) run inside the shell, in core 0.

## Questions
- PM-725: how the programs of a pipeline run, and what holds the data between them.
- PM-726: `>`, `>>` and `<` in this step too, or later.
- PM-727: whether the shell's own commands can start a pipeline.

## Tasks
- [ ] Agree PM-725 to PM-727; write the design in shell.md and contracts.md
- [ ] The kernel: a process's input and output that aren't the console
- [ ] The shell: `|` (and what PM-726 and PM-727 decide)
- [ ] Tests in psim, then on the board
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-kill test-particleman-shell test-particleman-prog-run test-particleman-window test-particleman-monitor
```

## Current State / Blockers
- 12.1 done (22 Dec 2026): monitors, the log monitor and sleep, tested on the board.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-725 to PM-727.
