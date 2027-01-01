# Active Step: Phase 9, `pbuild`, `action build`, and dynamic libraries in `action_llvm`

Phase 9 of the Road to Action Tools (sections 7.4 and 9; road_to_build.md).
The other steps are in ROADMAP.md.

## Goal
1. Port `pbuild` and `action build` to a shared Action package (`build`), with `pbuild` as an Action program on it and `llbuild` calling `action build --target llvm`.
2. Add dynamic libraries in `action_llvm` (`import "path" dynamic;` on macOS and Linux), with the start and end of section 4.6.

## Constraints
- Agree on any real design questions with the user before writing code (next free: AT-791; ParticleMan: PM-767, PM-713 open).
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII, but for the guide's own signs.
- A compiler change must pass `compiler-tests`, `llvm-tests`, `bench-action` (and `lldb-tests` when touching LLVM or debug info).

## Tasks
- [ ] Read `road_to_action_tools.md` section 7.4 and `Documentation/Roadmaps/road_to_build.md`
- [ ] Agree on Phase 9 questions with the user (before any code)
- [ ] Build the `build` package, Action `pbuild`, and `action build`
- [ ] Add dynamic libraries in `action_llvm` (macOS and Linux) with start/end (4.6)

## Current State / Blockers
- Phase 8 is done and merged (1 Jan 2027), including the PM-761 documents' check.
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
