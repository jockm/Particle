# Active Step: AT 8.5, ParticleMan's `debug` on `lib/tools/inspect`

Phase 8 of the Road to Action Tools (its section 7.3), the last of five steps.
The other steps are in ROADMAP.md.

## Goal
ParticleMan's `debug` and p4db read a program's debug information, and show its lines, calls and variables, with the same code. `debug` says what it says now.

## Constraints
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- `action file.act`, `--fetch`, `--vendor` and `--verify`, and `pasm`, `pasm_lint`, `psim`, `pbuild` and `llbuild`, keep working as they do.
- Pure ASCII, but for the guide's own signs.
- Never run anything on the user's machines: give commands.
- A test on bare Particle stops with `trap(15)`: psim goes on after `trap(1)` to `trap(14)`.
- Questions: the Road to Action Tools' continue at AT-790, ParticleMan's at PM-767 (PM-713 open; decisions.md).

## Tasks
- [ ] `apps/particleman/prog/debug` (`debug.act`, `info.act`, `view.act`, `values.act`) uses `lib/tools/inspect`: the stopped worker is its `Target`
- [ ] What it had of its own for that is removed; its size and its speed are compared with before
- [ ] `make test-particleman-debug test-particleman-debugger` give the same answers
- [ ] The documents' check at the end of phase 8 (PM-761)
- [ ] The tests on the Mac

Then phase 9: `pbuild` and `action build` in Action, and dynamic libraries in `action_llvm`.

## Current State / Blockers
- The proposal to the ThinServer team (PM-764; Proposals/Completed/ThinServerWindowLayout.md) is done in ThinServer 0.2.0.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- To watch: on Particle, a `regex` match with groups takes about 4,500 cycles a character (`matches` 600). The compiler's port uses 31 of them.
- To do some time: on bare Particle, a heap that grows into the stack isn't noticed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- In `main`, `os_windows.act` needs `consoleMode` and `readWithin`, for psim on Windows (AT 8.3).
- The Dart psim writes a console byte from 128 on as UTF-8, in two bytes (found in AT 8.1; not changed).
- Once the Action version of a tool is proven, the Dart one goes, when it is asked for (road_to_action_tools.md, 7.3).
- To do with the next board build: StubOS's `_ReadFile` (thinsrv_client.inc) drops a late answer to an earlier try, so it can't load a kernel when every answer takes more than its time limit. The kernel did the same, and now accepts it (thinsrv.act, `read` and `readTo`; 31 Dec 2026).
- Blockers: none.
