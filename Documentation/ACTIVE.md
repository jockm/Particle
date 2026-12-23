# Active Step: 12.3 - Shell scripting

## Goal
A shell script, a `.do` file, does what is typed at the shell, with choices
(`if`), loops (`while`), variables and arguments (shell.md 12;
devices_and_files.md 9.1). Tested in psim and on the Pano G2.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-732 (PM-713 open).

## What exists
- Settled already: scripts end in `.do` (devices_and_files.md 9.1); the words are `if`, `else`, `endif`, `while`, `loop` (shell.md 12).
- `boot.do` runs once a boot, one command a line, `#` for comments; a line that fails is reported with its number, and the next one runs (PM-654).
- `set` and `env` keep variables for the whole system, 512 bytes in all. The shell doesn't put them into a line.
- Programs end with an exit status (`grep`: 0 found, 1 not found, 2 wrong use). The shell doesn't look at it.
- There are no quotes: the kernel splits a program's line at spaces.

## Questions
- PM-728: what `if` and `while` test.
- PM-729: variables in a line, and quotes.
- PM-730: where a script runs, and how it is started.
- PM-731: what a script does when a command fails.

## Tasks
- [ ] Agree PM-728 to PM-731; write the design in shell.md
- [ ] Quotes and variables
- [ ] Scripts by name, with arguments; `if`, `while`
- [ ] Tests in psim, then on the board; a manual page
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-tasks test-particleman-shell test-particleman-prog-run test-particleman-window test-particleman-monitor test-particleman-pipe
```

## Current State / Blockers
- 12.2 done (22 Dec 2026): pipelines, tested on the board.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-728 to PM-731.
