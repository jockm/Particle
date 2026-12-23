# Active Step: 12.2 - Pipelines in the shell

## Goal
`a | b | c` at the shell: what each program writes is what the next one reads
(shell.md; programs.md, "The terminal and text packages"). Tested in psim and
on the Pano G2.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-728 (PM-713 open).

## Decided
- PM-725: all at once, each program on its own worker; the kernel passes the data through a buffer (`PmCallPipe`).
- PM-726: `>`, `>>` and `<` in this step too.
- PM-727: the shell's own commands can be the first of a pipeline, only.
- The design, as built: shell.md 12, contracts.md (the process calls).

## Tasks
- [x] Agree PM-725 to PM-727; write the design
- [x] The kernel: pipes, jobs, a program's input and output that aren't the console
- [x] The shell: `|`, `>`, `>>`, `<`; `tail`, `more` and `man` in a pipeline
- [x] `test-particleman-pipe`; a pipeline in `test-particleman-hdl-shell`
- [ ] The tests on the Mac
- [ ] The board: `make particleman-pano-tree` (no board build)
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-abi test-particleman-kill test-particleman-tasks test-particleman-shell test-particleman-prog-run test-particleman-window test-particleman-monitor test-particleman-pipe test-particleman-hdl-shell
```

## Current State / Blockers
- 12.1 done (22 Dec 2026): monitors, the log monitor and sleep, tested on the board.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Fixed on the way: the kernel could stop reading the keys for good when a message from the I/O core was read before its notify was counted (`HwGotMessage` and `HwStream` in kernel_hw.asm). It was there before 12.2 and depended on timing only; found by `test-particleman-hdl-shell`.
- Blockers: none; the tests on the Mac and the board come next.
