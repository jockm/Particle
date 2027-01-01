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
- [ ] Read how the Dart compiler does packages, modules, `--type` builds and channels, and list what AT 10.16 takes from each (road_to_action_tools.md, 7.5)
- [ ] Add packages to `parser.act` and `checker.act`: a package's declarations, and the files that use them
- [ ] Add packages and `init` order to `codegen_particle.act`
- [ ] Add modules to `apps/action_tools/action/action.act`: `action.json`, `action.sum`, the cache, `vendor/` and `verify`
- [ ] Add `--type program`, `module`, `library` and `driver` for the `particleman` build OS to `codegen_particle.act` (SPEC.md, section 5)
- [ ] Add CSP channels to `codegen_particle.act`: sending, receiving and waiting
- [ ] Add tests for each part to `port_test.py` and run `./runtest test-port-action` after each part

## Current State / Blockers
- AT 10.1–10.15 are done (1 Jan 2027; `test-port-action` PASS, 16/16 unit tests on both targets, 57/57 end-to-end programs).
- The merge of AT 10.14 and AT 10.15 into `main` comes after the tests (the user's step).
- Blockers: none.
