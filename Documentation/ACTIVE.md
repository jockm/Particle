# Active Step: AT 10.17, the subcommands, the debug information and the optimisation passes

Phase 10 of the Road to Action Tools (section 9).
The other steps are in ROADMAP.md.

## Goal
Give `apps/action_tools/action` the Dart command's subcommands, its debug information (`--debug`) and the optimisations it makes, so the port can stand in for `build/tools/action`.

## The step, in the order it is taken
- AT 10.17a: the subcommands `build`, `run`, `test`, `fetch`, `vendor`, `verify`, `asm`, `lint` and `sim`, with `version` and `help`, and the options the port lacks
- AT 10.17b: `--debug`: the `.debug` directives, the file a `Loc` belongs to, and the type table
- AT 10.17c: the optimisation passes (their scope waits on AT-794)

10.17a comes first because it is small and it gives `action test`, which the self-host check needs. 10.17b comes second because the file a `Loc` belongs to must be there before any but the line directives can be made. 10.17c comes last because it changes the code the port makes, so the whole corpus has to be green and stay green.

## Tasks
- [x] AT 10.17a: a command word in `apps/action_tools/action/action.act`, as the Dart's `commands.dart` has it: `build` (what the port does today), `run` (build, then `psim`), `fetch`, `vendor`, `verify`, `asm`, `lint` and `sim` (start the program beside it), `version`, `help` and `help <command>`, in the Dart's wording
- [x] AT 10.17a: `action test` itself, as `tests.dart` and `test_report.dart` have it: a package's `_test.act` functions, and their report
- [x] AT 10.17a: refuse `lsp` by name until the port of `apps/tools/action_lsp` is taken (ROADMAP.md, phase 11; road_to_action_tools.md, 7.6), as there is no `action_lsp` in `apps/action_tools/` to start
- [x] AT 10.17a: the options the port lacks: `--stack-top`, `--` for the end of the options, `-oFILE` and `--opt=FILE`; refuse `--core`, `--cluster` and `--process` by name, as `chan.create()` is refused, until the port has what they ask for
- [x] AT 10.17a: the refusals that pair two options, as the Dart's `cli.dart` has them
- [x] AT 10.17a: a case in `port_test.py` for each command and each refusal
- [ ] AT 10.17b: the file on `Loc` (`ast.act`), set from the loader's file number and written at the 169 `{line: ..., col: ...}` literals in `parser.act` and the one in `checker.act`; `.debug file N "path"` numbers a file the first time it is used, as `debug_lines.dart` does
- [ ] AT 10.17b: `.debug function`, `body`, `line`, `again`, `inline`, `open`, `close`, `leave` and `end` behind `--debug`, following `debug_lines.dart`
- [ ] AT 10.17b: `.debug file`, `type`, `field`, `global` and `kind` after the program, following `debug_vars.dart`
- [ ] AT 10.17b: `--debug` turns the optimisations off, as `driver.dart` does (`optimize && !debug`)
- [ ] AT 10.17b: cases in `port_test.py`: a `--debug` build's `.asm` holds the `.debug` directives, and `pasm`'s `--debug-info` writes the `.dbg` that psim's debugger reads (`lib/tools/pasm/debug.act` and `lib/tools/inspect` already read the section)
- [ ] AT 10.17c: the passes AT-794 chooses

## Current State / Blockers
- AT 10.16 is finished and merged (`cb70ebf`): packages, modules, `--type bare|program|module|library|driver|os`, trap handlers, and CSP layer 1 and layer 2. CSP layers 3 to 5 are a ROADMAP item; the port refuses them by name for now.
- The port has no `writeFifo`, `readFifo`, `poke8`, `peek8` or `osCall`, so `apps/act/csp/l1_boss.act` cannot be built end to end here.
- A channel is 256 words deep. `count()` is the words held divided by the message's words. `ready()` asks for room for the whole message on a sending end, and a message on a receiving end.
- A `select` evaluates its guards once, then polls from its round robin word `g___selnext_N`. `break` leaves the select, and its label is named `L_lbrk_` because that is the name `break` jumps to.
- The port's `Loc` is a line and a column only, so `.debug file` and the file of a `.debug line` wait on AT 10.17b. The same gap keeps a library's own source apart from the files it imports.
- AT 10.17a is in and merged (`15ab6a2`), but for `action test`: the five commands that build or start a program (`build`, `run`, `asm`, `lint`, `sim`), the three module ones (`fetch`, `vendor`, `verify`), `version` and `help`, and the options `--stack-top`, `--`, `-oFILE` and `--opt=FILE` all work; `test`, `lsp`, `--core`, `--cluster`, `--process`, `--debug`, `--format` and `--target llvm` are refused by name.
- AT 10.17a's `action test` is in, and `./runtest test-port-action` passes: the command, its options and help, the folders and `FOLDER/...`, the tests read from the `_test.act` files, the program that runs them (a loader overlay, `action_test_main.act`), psim, and the report. No package's tests can be built yet: three features the port lacks are in the way (AT-795).
- The port's parser has no `for (x : array)` over a bare array, so `lib/std/os/os_bare.act` (:59) and every program that imports `lib/std/*` cannot be built by the port. Found in AT 10.17a; not fixed.
- The port's parser has no `type X = [T = u32] List;` (`lib/std/collections/lists_test.act`:11), and its checker has no overloads by parameter type (`lib/std/testing/testing.act`:32 on: `T.equal` has eight versions). Found in AT 10.17a; not fixed. AT-795 asks which comes first.
- `Loader.startDir` is `path.dir(inputs[0])`, which is `""` for a bare file name, so packages do not resolve unless the file is named as `./x.act`. Found in AT 10.17a; not fixed.
