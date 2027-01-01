# ParticleMan: Standard Programs

The programs that come with ParticleMan, and how to add one (PM-661, PM-662). The OS's own parts (the kernel, the shell, drivers, `boot.cfg`, `boot.do`) are not programs in this sense: they live in `firmware/particleman` and go to `/boot/os`.

## Where they live

| Source | Built with | Becomes | Runs |
|---|---|---|---|
| `apps/particleman/prog/<name>/` | `--type program` | `/boot/prog/<name>.prg` | On a worker, by its name at the shell: `hello one two` |
| `apps/particleman/prog/mod/<name>/` | `--type module` | `/boot/prog/mod/<name>.mod` | As a task in core 0, by its path: `prog/mod/greet.mod Ada` |
| `apps/particleman/lib/<name>/` | `--type library` (a package), first | `/boot/lib/<name>.mod` | Loaded into a program's worker, after it, when the program imports it (phase 9, step 1) |

A folder holds `<name>.act`, the file with `main` (a program) or `ModuleMain` (a mini program), and any other `.act` files it needs; they are all built together. Choose a program unless there is a reason for a mini program: a mini program takes no worker, but it shares core 0 with the kernel, and one that loops without an OS call stops the whole system until it makes one (modules.md, 7.6).

The two examples:

* `hello` (a program): says hello from a worker and prints its arguments, one a line; it ends with how many there were. `hello --window ...` asks for a window of its own first (`particleman.window`), as a program that wants one does.
* `greet` (a mini program): greets the name it is given, or the world.

* `sum` (a program that uses a library): adds its arguments with the `numbers` library and prints the sum, and how many calls the library had.
* `numbers` (a library): `parse`, `format`, `text` (a heap string, on the program's heap) and `used`.
* `sleep` (a program): waits a number of milliseconds (phase 12, step 1): `sleep 500`.
* `counter` (a program with widgets): a count, a gauge and a slider that follow it, buttons, a toggle, a name to type in and a log; Quit ends it with the count.

## Libraries

A library is a package in `apps/particleman/lib/<name>/<name>.act`; its `pub` functions are its exports. The make rule builds the libraries before the programs, keeping `<name>.exports` (each export's index, and the version) and `<name>.interface.act` beside it: check both in. A program imports it with `dynamic`:

```
import "github.com/jockm/Particle/apps/particleman/lib/numbers" dynamic;
```

and is built against its interface. A mini program, a monitor or a driver imports one the same way, but core 0 has a single copy, which its modules share, variables included ([modules.md, 7.5](modules.md#75-imports-and-loading)). When the program runs, the kernel loads the library into the program's worker after it ([modules.md, 7.5](modules.md#75-imports-and-loading)): from the program's own folder if it is there, else from `/boot/lib`. A library allocates on the program's heap, so the program frees what it is given. To change a library without breaking the programs built against it, add exports at the end (the minor version goes up); taking one out or changing one needs the major version raised in `<name>.exports`, and the programs rebuilt.

## Widgets

A program puts widgets (labels, buttons, sliders and more) in its window with the `ui` package (`lib/particleman/ui`; phase 8, step 5; PM-667 to 670). The window opens with the first call, its terminal behind its console button, so `print` and `read` still work. [Writing UI Programs](ui_programs.md) is the guide: a first program, every element, events, and the limits. `counter`, `uimon` and `uimand` are the programs to look at.

## The terminal and text packages (phase 11)

Two packages that programs build into themselves, as they do `ui` (PM-702):

* **Reads with a time limit** in `particleman`: `readWithin(buf, ms)`, `readKeysWithin(buf, ms)`, and `readFileWithin(h, buf, ms)` for a pipe or a connection. The error is an `os.TimedOut` when nothing came in time.
* **Errors:** every call of `particleman` that can fail gives an `Err` (AT-770), of the kinds of the `os` package: `if (e.is(os.NotFound))`. `os.codeOf(e)` is the kernel's number.
* **Messages:** what is for the person rather than the program's output, such as an error or a usage line, goes out with `particleman.message(s)`, not `print` (AT-768). With `term`, call `term.message()` first: what is put from there to the end of the line is a message; `term.fail` does it itself. So `prog > file` still shows the error, and `err>` at the shell can keep it.
* **`term`** (`lib/particleman/term`): what a program that treats the console as a terminal needs. Output is buffered: `put`, `puts`, `putBytes`, `putNum(v)` and `putNum(v, width)`, `putSigned`, `putHex`, `newline`, then `flush()`, which sends it in one OS call (reading a key flushes first). `putError(e)` says what a file call's error means, as the shell does, and `fail(program, what, e)` prints `program: what: why`. The screen, with ANSI (VT100) sequences: `clear`, `moveTo(row, col)` (from 0), `clearToEnd`, `showCursor`, `altScreen` (a full-screen program draws there, and the shell's lines come back when it ends), `color(fg, bg)` with `Color`, `Bright` and `Default`, `bold`, `reverse`, `plain`, `bell`. `size()` is the screen's rows and columns: `LINES` and `COLUMNS` from the environment, 24 and 80 when they aren't set, since the console can't report its size. Keys: `raw()` and `cooked()` switch the console's mode (PM-640), and `key()` gives the next key: a character as itself, a Ctrl key as its control character (`ctrl('c')` is 3), `KeyEnter`, `KeyBackspace`, `KeyEscape`, and the arrows, Home, End, Page Up and Down, Insert and Delete decoded from their sequences (`KeyUp` and so on). `keyWithin(ms)` waits at most that long, and gives `KeyNone` when no key came; with 0 it doesn't wait at all (phase 12, step 11). An Escape is a key of its own when nothing came with it in the same read: a key's sequence arrives all at once.
* **`text`** (`lib/particleman/text`): what the text tools share. `args(out)` puts the program's arguments into an array of strings (`string args[16][128]`), the program's name first; `isOption` and `number` help read them. A `Reader` gives a file (`open(path)`) or what is typed at the console up to Ctrl-D (`console()`) a byte at a time (`byte()`, 256 at the end) or a line at a time (`line(s)`). `matches(pattern, s, caseless)` matches the whole of `s` with `*` and `?`, and `find(s, needle, from, caseless)` finds a string in another.

The programs aren't held to Mr OS's sizes: they keep what they need on the heap and grow it, so they take what the worker has, 64 KiB of block RAM today and megabytes once the cores have DDR2 (phase 10, step 3). Their fixed buffers are generous (a line of 4 KiB, 64 arguments).

A tool given no file reads its input: what is typed, or the pipe or the file the shell gives it (phase 12, step 2; [shell.md](shell.md)). A `Reader` made with `console()` reads any of them; `particleman.inputGiven()` and `outputGiven()` say which it is, and `term.key()` always reads the keys. At the shell, quotes keep an argument with spaces together ([shell.md](shell.md)); a command line given to `particleman.run` is split at spaces.

## The text tools (phase 11)

| Program | Use | Notes |
|---|---|---|
| `wc` | `wc [-l] [-w] [-c] [file ...]` | Lines, words and bytes, and a total for more than one file |
| `grep` | `grep [-i] [-v] [-n] [-c] [-l] pattern [file ...]` | The lines that hold `pattern`; with `*` or `?` in it, the lines it matches whole. Ends with 0 when a line matched, 1 when none did |
| `pasm_lint` | `pasm_lint [-I folder] file.asm` | The mistakes in an assembly file, as messages. Ends with 1 when there is an error. It is the same tool as on the Mac, in Action; its source is in `apps/action_tools/pasm_lint` ([Road to Action Tools, 7.1](../road_to_action_tools.md)) |
| `pasm` | `pasm [-I folder] [-D name=value] [-o file] file.asm ...` | Assembles a program, and writes a listing beside it, as on the Mac ([pasm_assembler.md](../pasm_assembler.md) has all the options). A command takes at most 128 bytes with its arguments, so long names and many options may not fit. Its source is in `apps/action_tools/pasm` ([Road to Action Tools, 7.2](../road_to_action_tools.md)) |
| `tail` | `tail [-n count] [file ...]` | The last lines (10); reads a file twice, so it keeps nothing; without a file, its input (`ls \| tail`) |
| `find` | `find [dir] [-name pattern] [-type f\|d]` | Walks the tree; reads each directory and closes it before going into its subdirectories, as a process has 8 handles |
| `diff` | `diff file1 file2` | The classic format (`2c2`, `3a4`, `12d13`). Keeps a hash and an offset a line (as many as memory holds), finds the longest common subsequence with Hirschberg's method in two rows of scores, and reads the changed lines again to print them |
| `fetch` | `fetch URL [FILE]` | Gets a file from a web server (HTTP/1.0, through `/device/thinsrv/net`) and prints it, or saves it; follows up to 5 redirects; `http` only, as ThinServer's proxy has no encryption (phase 12, step 6; PM-738) |
| `more` | `more [file ...]` | Without a file, its input (`ls \| more`). A file that fits is printed; a longer one is shown on the alternate screen: Space, `b`, Enter, `k`, the arrows, Page Up and Down, `g`, `G`, Home, End, `n` (the next file), `q` |

| `roff` | `roff [-w width] [-n] [file ...]` | Formats runoff source with the `roff` package: Mr OS's directives (`.fi`, `.nf`, `.br`, `.sp`, `.bp`, `.in`, `.ti`, `.ce`, `.rm`, `.bo`, `.ul`, `.sh`, `.\"`); bold and underline are ANSI sequences, which `-n` leaves out |
| `man` | `man [topic ...]` | Formats `/boot/doc/<topic>.rof` with the `roff` package and shows it with the `pager` package; `man` alone lists the pages |

| `xi` | `xi [file]` | A small vi: normal and insert modes, counts, `h j k l w b e 0 ^ $ gg G`, `i a I A o O`, `x X r J`, `dd dw d$ D`, `cc cw C`, `yy p P`, `u` (again: redo), `/ n N`, `:w :q :q! :wq :x :n`, `ZZ ZQ`. The text is one gap buffer on the heap; only the screen rows that changed are sent; a save goes through `name~`, which then replaces the file |

| `g2048` | `g2048 [seed]` | 2048 in colour: the arrows, WASD or hjkl slide; `r` starts again |
| `checkers` | `checkers [depth]` | Against the computer (alpha-beta, 4 moves ahead, or as many as given): mandatory captures, multiple jumps, kings; pick with the cursor |
| `rogue` | `rogue [seed]` | Rooms and corridors with fog of war, monsters by depth, gold, potions and weapons; the Amulet on depth 8 |

| `uimand` | `uimand` | The Mandelbrot set in a window of its own: 16 rows of shaded text in labels, buttons to zoom and pan, a slider for the iterations; 8.24 fixed point |
| `uimon` | `uimon` | The system in a window of its own: a row for each worker and task (state, program, [FG], [WIN]), a gauge of the workers in use, the time; Refresh, or Auto once a second |

| `mandel` | `mandel [-w workers] [iterations]` | The Mandelbrot set, 72 by 22, its rows shared out: a `rows` process on each of two other workers, each talked to both ways, gets a row at a time, and the program computes a row whenever both are busy (`select` with a `default`). Rows are printed in order as they are done; the last line gives the rows each did and the time. `-w 1` and `-w 2` use fewer workers; the picture is the same |
| `heat` | `heat [-w workers] [steps]` | Heat spreading along a bar of 60 cells, cut into a chain of parts: the program spawns the second part, which spawns the third, and each step every part passes its end cells to its neighbours both ways. Ten bars along the way, shaded, with the middle's temperature. Whole numbers (hundredths of a degree), so the bar is the same on one worker or three |
| `reboot` | `reboot [-f] [-t seconds]` | Starts the whole system again (PM-704, `PmCallReboot`): every other program is asked to stop; once they have ended the kernel ends its tasks, resets the workers, closes the windows and its ThinServer session, and goes back to StubOS, which boots as at power on. It waits 5 s (`-t`); programs still running then are listed, and nothing restarts, unless `-f`, which resets them |

`uimand` and `mandel` share the **`fractal`** package (`lib/particleman/fractal`): `mul` in 8.24 fixed point, `escape(cx, cy, maxIter)` and `shade(it, maxIter)`.

The time `mandel` and `heat` give is ThinServer's clock: in psim, which steps every busy core in turn, more workers each run slower, so the gain looks smaller than on the board.

The games seed the **`random`** package (`lib/particleman/random`, xorshift32) from the clock, or from the seed they are given, which they show.

`more` and `man` share the **`pager`** package (`lib/particleman/pager`): `open()` takes the screen (raw keys, the alternate screen), `run(count, draw, title, part, parts)` pages through `count` rows, each put on the screen by the program's `draw(row)`, and gives `Next` or `Quit`; `close()` gives the screen back. The **`roff`** package (`lib/particleman/roff`) is the formatting engine: a `Formatter`, started with a width, whether to use ANSI, and a function that takes each finished line; `feed` takes the source a line at a time, `finish` ends it.

**The manual** (PM-703) is `apps/particleman/doc/<topic>.rof`, copied into the boot tree's `doc/`, which is `/boot/doc`: a page for the shell, one for each program, and `intro`. A new program gets a page there too.

`make test-particleman-prog-run THINSRV=...` boots the boot tree in psim, runs each at the shell on files it makes, and checks what they print and how they end.

## The debugger

`debug` runs a program on another worker, stopped, and has the commands of psim's p4db (AT 6b.4; AT-743, AT-774). Both read a program's debug information, calls, source and variables with `lib/tools/inspect` (AT 8.5, AT-790). `man debug` lists the commands.

```
> debug wc work/poem.txt
(debug) break count
(debug) continue
(debug) locals
(debug) next
(debug) quit
```

* **A program with lines and variables** is built with `--debug` (AT-773). For the standard programs, name them in `PM_DEBUG_PROGRAMS`, in `local.mk` or on the command line; `all` is every one. Their source goes into the boot tree too:

  ```sh
  make particleman-sim PM_DEBUG_PROGRAMS="wc grep"
  ```

  Without debug information, `debug` has `stepi`, `r`, `m`, `w` and `continue`.
* **The source** is looked for in the folder given with `--source`, beside the program, and in `/boot/source`: with its whole path, and by its name alone.
* **The console** (AT-775): the program prints and reads its keys in a window of its own when ThinServer has one. Else, and with `debug --console`, it has the console while it runs, and `debug` has it while the program is stopped.
* **Ctrl-C**, at the console or in the program's window, stops the program at its next line. While it waits for a key, that is after the key came. A second Ctrl-C ends it.
* **A program that had a fault** is run again under `debug` (AT-780). It stops at the fault: a failed check of the compiler's (`trap 15`), a misaligned access, or an undefined instruction. It can be looked at there, but not go on.
* **What it can't do** is in [kernel.md, 6.7](kernel.md#67-debugging-a-program) and [missing.md](missing.md#debugging).
* **Tests:** `make test-particleman-debugger` runs the sessions in `apps/particleman/shell/debugger`, most with p4db's own commands on the same programs.

## Processes

A program can start its own `process`es on other workers with `spawn` (phase 9, step 5; the language guide's 3.16). Each process is its own image, `<name>.<process>.prg`, beside the program's: the make rule builds one for each `process` declared in the program's folder (`pbuild --type program --process <process>`), and the boot tree takes them with the program. `prog/farm` is the example; `prog/mandel` talks both ways with two processes at once, and `prog/heat` makes a chain, each process spawning the next with the program's own processes.

A worker has two channels for spawned processes, 2 and 3, and each carries a link each way, to different processes (PM-708): a channel's output and its input are routed apart. `chan.create()` tells ParticleMan which end the program keeps when the other goes to a `spawn` in the same function, so it takes only that half. A spawned process's own ends are halves of its channels 2 and 3, so the other halves are its to give: a process with an end each way can still talk both ways with one child of its own.

## Programs to come (phase 11)

Phase 11 of [Road to ParticleMan](../Archived/road_to_particleman.md) gives ParticleMan the programs that make Mr OS, MicroRISC4's OS (`mr4src/act4/apps` in the MicroRISC4 repository), feel complete: programs with the same names that do the same jobs, written as idiomatic Action for ParticleMan, not ports line by line. Where the shell already does a job (`ls`, `cat`, `ps`, `cp`, `mv`, `rm`), there is no program. The list was settled by PM-701 to PM-705: the terminal code is a package, `lib/particleman/term` (702); `man`'s pages are `roff` sources in `/boot/doc` (703); `reboot` is an OS call that fails with a status if the system doesn't stop in time (704).

| Program | What it does | Mr OS's | What it uses |
|---|---|---|---|
| **Text tools** | | | |
| `wc` | Lines, words and bytes of files, or of the console's input | `wc.a4` | Files |
| `grep` | The lines of files that hold a string, or match a pattern with `*` and `?`; `-i`, `-v`, `-n`, `-c` | `grep.a4` | Files |
| `find` | Walks a directory tree, printing the paths whose names match | `find.a4` | Directories |
| `more` | Shows a file a screen at a time | `more.a4` | Raw console keys, the terminal |
| `tail` | The last lines of a file (`-n`) | `tail.a4` | Files, seeking |
| `diff` | Compares two files line by line | `diff.a4` | Files |
| `roff` | Formats text with a few `runoff` commands (fill, centre, indent, page) | `roff.a4`, `roff_inc.a4` | Files |
| `man` | Shows a topic's page from `/boot/doc`, formatted as `roff` does, a screen at a time | `man.a4` | `roff`'s engine, `more`'s paging |
| **The editor** | | | |
| `xi` | A small vi-like editor: modes, motion, insert, delete, yank and put, search, `:w`, `:q` | `xi.a4` | Raw console keys, the terminal |
| **Games** | | | |
| `g2048` | 2048, in colour | `g2048.a4` | The terminal |
| `checkers` | Checkers against the machine (mandatory jumps, alpha-beta) | `checkers.a4` | The terminal |
| `rogue` | A small rogue-like: rooms, fog of war, loot, monsters | `rogue.a4` | The terminal |
| **Windows on ThinServer** | | | |
| `uimand` | A Mandelbrot set to zoom and pan, in fixed point | `ui_mand.a4` | `ui` |
| `uimon` | The cores and processes, live | `ui_mon.a4` | `ui`, the process list |
| **Several cores** | | | |
| `mandel` | The Mandelbrot set in text, its rows computed by `spawn`ed processes | `mandel_f16.a4` | `spawn`, channels |
| `heat` | Heat spreading along a bar, its parts on `spawn`ed processes passing their edges | `mesh_heat.a4` | `spawn`, channels |
| **The system** | | | |
| `reboot` | Stops every program and starts the whole system again, from StubOS | `reboot.a4` | A new OS call, with a timeout (PM-704) |

Left out (PM-701): `fetch` (it needed ThinServer's network proxy; made in phase 12, step 6, above); `act4c`, `act4c_sh`, `asm`, `mbuild` (ParticleMan's toolchain is the Action compiler on the host; one on the board is a project of its own); `mul` (an interpreter: shell scripting is in phase 12); `gemm_fp4`, `mlp_fp4`, `dot_f16` (MicroRISC4's FP4 and FP16 hardware; ParticleMan's cores have none); `csp_farm`, `csp_sq` (`farm` already does that), `fibers`, `ui_demo` (`counter` already does that).

## Adding one

1. Make the folder, `apps/particleman/prog/<name>/` (or `prog/mod/<name>/`), with `<name>.act` in it. A program imports `lib/particleman/particleman` for the OS calls (its arguments, the console, files, running other programs).
2. `make test-particleman-programs` builds every standard program and checks each image. Nothing in the Makefile names a program: the rule (`particleman-programs`) finds every folder.
3. `make particleman-sim` puts it in the boot tree and boots to the shell, where it can be run.
4. If it is worth checking each time, add a step to `make test-particleman-shell` (`apps/particleman/shell/shell_test.py`), which runs `hello` and `greet` this way.

## The boot tree

`make particleman-boot-tree` writes what ThinServer serves to the sim, `build/particleman/boot_tree`:

| Path | What |
|---|---|
| `PARTICLE.OS` | The kernel |
| `os/` | `boot.cfg`, `boot.do`, `shell.mod`, `ram.mod`, `log.mod` (the log monitor; it writes `kernel.log` here) |
| `prog/`, `prog/mod/` | The standard programs, only (PM-662) |
| `test/` | The test programs (`prog_kill`, `prog_child`, `prog_cat`, `mod_task`, `mod_child`; and `prog_tally`, `mod_tally` and the driver `drvTally`, which import the library `tally` beside them), to run by path in the sim: `/boot/test/prog_child.prg a b` |

Each automated test still makes a folder of its own, with the programs it needs.

## Adding files to the boot tree

The boot tree is made again from nothing by each `make particleman-boot-tree`, and `make particleman-sim` runs that first. So a file is added by putting it where the make rule copies from, not into `build/`. There are three places, copied in this order, a later one replacing a file of the same path:

1. **The built parts**, as in the table above: the kernel, `os/`, the standard programs, `test/`.
2. **Files that ship**, checked in: `firmware/particleman/boot/files/`. Its files and folders are copied as they are: `firmware/particleman/boot/files/work/readme.txt` becomes `/boot/work/readme.txt`. Use it for data, documents and folders that are part of ParticleMan.
3. **Your own files**, not checked in: the folder `PM_BOOT_FILES` names. Set it in `local.mk` (see `local.mk.example`):

   ```make
   PM_BOOT_FILES = ../my_boot
   ```

   or on the command line, `make particleman-sim PM_BOOT_FILES=../my_boot`. Its files and folders are copied the same way: `../my_boot/notes/n.txt` becomes `/boot/notes/n.txt`, and `../my_boot/prog/x.prg` becomes `/boot/prog/x.prg` (run as `x`). A file there replaces the built one of the same path, so `../my_boot/os/boot.do` or `../my_boot/os/boot.cfg` is a way to try your own without changing the checked-in ones. Keep the folder outside the checkout (or in a folder git ignores).

A program you are writing is better as a standard program (above): it is built for you, each time. A program built some other way (a `.prg` from `pbuild --type program` and `pm_image.py extract` and `seal`, as the rule does) can go in your own folder. With `pbuild --symbols FILE` and `pm_image.py seal --symbols FILE`, a fault report names the function. For `debug`, build it with `--debug` too, seal it with `--debug NAME.dbg`, and copy its source with `pm_image.py sources NAME.prg ../my_boot/source`.

**What doesn't last.** `make particleman-sim` copies the boot tree to `build/particleman/sim_thinsrv/root` and serves that, starting afresh each run: what the shell writes there (`write`, `cp`, `mkdir`) is gone at the next run, and so is everything on the RAM disk. To keep a file, put it in one of the folders above.

To check what the tree holds without booting, `make particleman-boot-tree`, then look in `build/particleman/boot_tree`.
