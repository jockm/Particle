# Active Step: 12.3 - Shell scripting

## Goal
A shell script, a `.do` file, does what is typed at the shell, with choices
(`if`), loops (`while`), variables and arguments (shell.md 12;
devices_and_files.md 9.1). Tested in psim and on the Pano G2.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-732 (PM-713 open).

## Decided
- PM-728: `if` and `while` test a command (true when it ends with 0), two values compared, or `exists`; `not` turns it around.
- PM-729: `$name`, `$1` to `$9`, `$status`, `"..."`, `'...'`, `set n = $n + 1`, at the prompt too.
- PM-730: a script runs in the shell itself, by its name; no pipelines or background yet.
- PM-731: a command that fails is reported with its line, and the script goes on; `exit` ends it.
- The design, as built: shell.md 12.

## Tasks
- [x] Agree PM-728 to PM-731; write the design in shell.md
- [x] Quotes and variables
- [x] Scripts by name, with arguments; `if`, `while`, `exit`
- [x] `test-particleman-script`; man shell; `prog/count.do`
- [ ] The tests on the Mac
- [ ] The board: `make particleman-pano-tree` (no board build)
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest compiler-tests llvm-tests bench-action test-particleman-abi test-particleman-modules test-particleman-libraries test-particleman-tasks test-particleman-shell test-particleman-prog-run test-particleman-window test-particleman-monitor test-particleman-pipe test-particleman-script test-particleman-hdl-shell
```

## Current State / Blockers
- 12.2 done (22 Dec 2026): pipelines, tested on the board.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Fixed on the way, in the Action compiler: `destroyArray()` on a global array gave the allocator an address 4 bytes too far when another function made the array (`test_heap_global_array_free.act`); `more` and `edit` did it. And a big module's data now goes in the middle of its code (modules.md 7.3).
- Blockers: none; the tests on the Mac and the board come next.
