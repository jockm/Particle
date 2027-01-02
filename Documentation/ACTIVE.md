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
- [ ] Add `--type driver` and `os`: `driver` needs the `reference` package loading (the driver interface, `PmDrvCount` and the signature keys) that the port's loader does not have yet
- [ ] Add CSP channels to `codegen_particle.act`: sending, receiving and waiting
- [x] Add a packages case to `port_test.py`: a module with two packages, an alias, a package `init`, and the internal names in the assembly
- [x] Add modules cases to `port_test.py`: a `path` requirement, the cache with `--fetch`, the higher of two versions chosen, `--vendor`, `--verify`, a changed vendored file, and two major versions refused

## Current State / Blockers
- Packages, modules and `--type bare|program|module|library` work: `./runtest test-port-action` PASS (39/39 unit tests on both targets, 90/90 end-to-end checks).
- `--type driver` and `os` are refused by name (`--type driver: the port makes bare, program, module and library images so far`). A driver's checks are in the driver interface, which comes in as a `reference` package: the loader does not read those yet. `os` needs the import table and the host exports.
- `codegen_test.act` holds full compiles: the package's test program needs more than psim's 2 MB, so `test-port-action` gives it `--stack-top 0x400000`.
- Not taken from the Dart yet, kept here so they are not lost: the "import '...' is not used" warning (the port's Diagnostics carries errors only), the check that a `pub` declaration uses no name that is not `pub`, overloads in a `.exports` file (a line with `(` is refused by name), and telling the library's own source from its imported files (the port's `Loc` has no file name).
- Only `path` and `version` requirements are checked end-to-end; `git` and `commit` requirements need the network, so they are unverified.
- The merge of AT 10.14, AT 10.15 and the `--type` work into `main` comes after the tests (the user's step).
- Blockers: none.
