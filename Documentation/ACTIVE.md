# Active Step: AT 9.3, Dynamic libraries in `action_llvm`

Phase 9 of the Road to Action Tools (sections 4.6 and 9).
The other steps are in ROADMAP.md.

## Goal
Support dynamic libraries in `action_llvm` (`import "path" dynamic;` on macOS `.dylib` and Linux `.so`), with the start code (global strings + package `init`) running at the first call of any export (AT-733) and the end code (`teardown` + destroying global strings) running before unloading (AT-734).

## Constraints
- Compiler changes must pass `compiler-tests`, `llvm-tests`, `lldb-tests`, and `bench-action`.
- Existing programs that do not use dynamic libraries compile byte for byte as before.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Questions: AT-794 next free (PM-767, PM-713 open).

## Tasks
- [ ] Inspect how `action_llvm` handles `isLibrary`, `import ... dynamic`, and library start/end
- [ ] Emit library start-on-first-call guard (AT-733) and `llvm.global_dtors` end hook (AT-734) in `action_llvm`
- [ ] Emit exported symbol wrappers / dynamic library linking (`.dylib` / `.so`) in `llbuild` or `commands.dart`
- [ ] Add a macOS/Linux test verifying library start on first call, export calls, and end on unload
- [ ] Run `compiler-tests`, `llvm-tests`, `lldb-tests`, `bench-action`

## Current State / Blockers
- AT 9.1 and AT 9.2 are done and merged (1 Jan 2027).
- Blockers: none.
