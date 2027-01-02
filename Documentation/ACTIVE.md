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
- [x] Add trap handlers: `trap(N) name() { ... }` in `ast.act`, `parser.act` and `checker.act` (`SymKind.HANDLER`); the bare program's vector table at 0x100, a program's `_PmHandlers` table and the zero page write, and the `XCHGMOST` exit a handler returns with
- [x] Add `--type os` to `codegen_particle.act`: the boot-point header, `CPUINFO R15` for the stack, the start work, main between keeping StubOS's vectors and putting them back, and `_PmOsVectors`/`_PmLoaderVectors`
- [x] Add CSP channels (layer 1) to `codegen_particle.act`: ends, `c @= v`, `@c` and `@c;`, `count`, `ready`, `trySend`, `tryRecv`, records as several words, and the wait for room or for a message
- [x] Add `select` (layer 2) to `ast.act`, `parser.act`, `checker.act` and `codegen_particle.act`: the cases' operations, guards, `default`, `break` leaving the select and the round robin word
- [ ] CSP layers 3 to 5: `chan.create()`, `process`, `network`, `spawn` (the port refuses them by name for now)
- [x] Add a packages case to `port_test.py`: a module with two packages, an alias, a package `init`, and the internal names in the assembly
- [x] Add modules cases to `port_test.py`: a `path` requirement, the cache with `--fetch`, the higher of two versions chosen, `--vendor`, `--verify`, a changed vendored file, and two major versions refused

## Current State / Blockers
- Packages, modules and `--type bare|program|module|library` are committed and pass on both targets; `--type driver`, trap handlers and `--type os` are in the working tree.
- The `particle` failure of `--type driver` was heap corruption, and it is fixed. `genStringAlloc` in `apps/tools/action/lib/src/particle/particle.dart` allocated `4 + capacity` bytes and then wrote the terminator, so a heap string whose capacity is a multiple of 4 (and `string.create(0)` always) put one zero into the next chunk's header. It now allocates `4 + capacity + 1`. That is why a struct that grows by a reference-sized field broke it: the allocation sizes moved and the stray byte landed on a size word instead of in padding. `lib/alloc.asm` and the port's own logic are not at fault.
- Trap handlers and `--type os` are in the working tree and pass both targets: 50/50 on `particle` and on `llvm`, and `test-port-action` passes with its new cases (`trap_handler`, `trap_handler_skip`, `type_os`, `type_os_handler`, `type_bare_handler`, `type_program_handler` and the refusals).
- A trap handler is entered by a jump from its vector, so it keeps no return address: `genFunc` pushes R10 alone and ends with `XCHGMOST` and `JMP R14, R0`, as the Dart does. `trap(N)` in a statement is the `TRAP` instruction, which `checker.act` accepts by name.
- `_PmOsUnexpected` reads the trap's return PC with `XCHG R14` before it stores it at 0xF4, in the Dart and in the port: `LOAD_R14_32` has already put the routine's own address in R14, so the trap's PC is the one in the shadow, which is what `lib/vectors.inc`'s `UNEXPECTED_TRAP_ROUTINE` fetches.
- `--type os` in the port is the same shape as the Dart's, without the three things the port has no form of: there is no `mbox(N)` handler, no `fast` global and no BSS (the globals are in the image, so `BssBytes` is 0 and no clear is emitted). The Dart also refuses a `--type os` with dynamic imports; the port ignores `dynamic import` for every kind, so it cannot say that yet.
- `codegen_test.act` holds full compiles: the package's test program needs more than psim's 2 MB, so `test-port-action` gives it `--stack-top 0x400000`.
- Not taken from the Dart yet, kept here so they are not lost: the "import '...' is not used" warning (the port's Diagnostics carries errors only), the check that a `pub` declaration uses no name that is not `pub`, overloads in a `.exports` file (a line with `(` is refused by name), and telling the library's own source from its imported files (the port's `Loc` has no file name).
- Only `path` and `version` requirements are checked end-to-end; `git` and `commit` requirements need the network, so they are unverified.
- CSP layer 1 and layer 2 are in the working tree and pass both targets and `test-port-action`: 19 new cases in `port_test.py` (`chan_*`, `select_*`) and 10 refusals, 7 new tests in `checker_test.act` and `codegen_test.act`.
- A channel is 256 words deep (`FIFO.STAT` bit 1 is full, bits 16:8 the count). `count()` is the words held divided by the message's words, so a record channel counts messages. `ready()` asks for room for the whole message on a sending end, and a message on a receiving end. Nothing else is on the FIFO: the try operations read `FIFO.STAT` and then do the read or the write.
- A `select` evaluates its guards once, then polls its cases from its round robin word, `g___selnext_N`, so the case after the one chosen goes first next time. `break` in a case leaves the select (`checker.act` refuses `continue` there, as the Dart does). `L_lbrk_` is the name the label is given, because that is the name `break` jumps to.
- Not taken yet: the port has no `writeFifo`, `readFifo`, `poke8`, `peek8` or `osCall`, so `apps/act/csp/l1_boss.act` cannot be built end to end here, and there is nothing that runs two cores at once to show a blocking send and a blocking receive meeting.
- The merge of AT 10.14, AT 10.15, the `--type` work and the CSP work into `main` comes after the tests (the user's step).
