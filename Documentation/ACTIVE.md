# Active Step: AT 10.16, packages, modules, `--type` builds and channels in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Add packages, modules, ParticleMan's `--type` builds and CSP channels to `lib/tools/action`, each checked against the Dart compiler, verified by `test-port-action`.

## Remaining Phase 10 stages (estimate)
- AT 10.16: Packages, modules, `--type` builds, CSP channels/networks
- AT 10.17: Debug info, CLI subcommands, optimisation passes
- AT 10.18: Full corpus check and self-hosting bootstrap

## Tasks
- [x] Read how the Dart compiler does packages, modules, `--type` builds and channels, and list what AT 10.16 takes from each (road_to_action_tools.md, 7.5)
- [x] Add packages: `packages.act` (the module root, `package` and `import` scanning, the token rewrite) and `loader.act` (a unit's files, the two passes, the `init` order); `action.act` loads with them
- [x] Add packages to `checker.act` and `codegen_particle.act`: a package's `init` and `teardown` are found by their plain name (`baseName`), and numbered labels keep them apart; `main` and a `pub init` in a package are errors
- [x] Add modules to `action.act`: `action.json` (`requires`), `action.sum`, the cache, `vendor/`, `--fetch`, `--vendor`, `--verify`
- [x] Add `--type program`, `module` and `library` for the `particleman` build OS to `codegen_particle.act` (SPEC.md, section 5): the image headers, the program's heap start and startup, the module's refusals, the library's dispatcher, export table and `.exports` file
- [x] Add `--type driver`: the driver interface loaded as a `reference` package, `PmDrvCount`, the signature keys, the kind, the export table and the `.exports` file
- [ ] Add `--type os`: not started. It needs the import table and the host exports, and it is still refused by name
- [ ] Add CSP channels to `codegen_particle.act`: sending, receiving and waiting
- [x] Add a packages case to `port_test.py`: a module with two packages, an alias, a package `init`, and the internal names in the assembly
- [x] Add modules cases to `port_test.py`: a `path` requirement, the cache with `--fetch`, the higher of two versions chosen, `--vendor`, `--verify`, a changed vendored file, and two major versions refused

## Current State / Blockers
- Packages, modules and `--type bare|program|module|library` are committed and pass on both targets; `--type driver` is in the working tree and passes both targets: 46/46 on `particle` (`--stack-top 0x400000`), 46/46 on `llvm`, and `test-port-action` and `test-std` pass.
- The `particle` failure of `--type driver` was heap corruption, and it is fixed. `genStringAlloc` in `apps/tools/action/lib/src/particle/particle.dart` allocated `4 + capacity` bytes and then wrote the terminator, so a heap string whose capacity is a multiple of 4 (and `string.create(0)` always) put one zero into the next chunk's header. It now allocates `4 + capacity + 1`. That is why a struct that grows by a reference-sized field broke it: the allocation sizes moved and the stray byte landed on a size word instead of in padding. `lib/alloc.asm` and the port's own logic are not at fault.
- `--type os` is still refused by name. It needs the import table and the host exports.
- `codegen_test.act` holds full compiles: the package's test program needs more than psim's 2 MB, so `test-port-action` gives it `--stack-top 0x400000`.
- Not taken from the Dart yet, kept here so they are not lost: the "import '...' is not used" warning (the port's Diagnostics carries errors only), the check that a `pub` declaration uses no name that is not `pub`, overloads in a `.exports` file (a line with `(` is refused by name), and telling the library's own source from its imported files (the port's `Loc` has no file name).
- Only `path` and `version` requirements are checked end-to-end; `git` and `commit` requirements need the network, so they are unverified.
- The merge of AT 10.14, AT 10.15 and the `--type` work into `main` comes after the tests (the user's step).
