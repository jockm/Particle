# ParticleMan: The Shell

Part of [Road to ParticleMan](../road_to_particleman.md). The shell module and its built-in commands.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 12. The shell

`shell.mod` is a small Unix- or DOS-like shell. It launches programs and scripts, redirects input and output, and runs pipelines (one program per core, joined by buffers in the kernel; PM-725); later, scripting (expressions, `if`/`else`/`endif`, `while`/`loop`).

Built-in commands (from the notes; Mr4OS is the precedent for how they behave):

| Command | What it does |
|---|---|
| `program [args]` | Runs the program or script in the foreground |
| `&program [args]` | Runs it in the background |
| `help`, `?` | The built-in commands |
| `ps` | Every core slot: PID, state, name, `[FG]` and `[OUT]` |
| `fg <pid>` | Gives `pid` the foreground: exclusive output and keyboard input |
| `fg --fgoutput <pid>` | Lets `pid` print, without taking the keyboard or muting others |
| `bg <pid>` | Mutes `pid`, and takes the keyboard back if it had it |
| `kill [--force] <pid>` | Stops `pid` cooperatively, or resets it (decision C); its handles are closed and its core freed |
| `pwd`, `cd [dir]` | The current directory |
| `ls [dir]`, `stat <path>` | Lists a directory; one entry's details |
| `mkdir <dir>`, `rmdir <dir>` | A directory (`rmdir` refuses one that is any process's current directory) |
| `cat <file>` | Prints a file |
| `write <file> <text>`, `append <file> <text>` | Writes or appends a line |
| `cp <src> <dst>`, `mv <src> <dst>`, `rm <file>` | Copies, moves, deletes, across devices too |
| `echo <text>` | Prints the text |
| `set <name> <value>`, `env [name]` | Environment variables |
| `clear` | Clears the terminal |
| `console [device]` | Shows the primary console, or switches it (section [6.5](kernel.md#65-the-console)) |

**The keys:** the shell runs its console in raw mode (PM-640; [kernel.md, 6.5](kernel.md#65-the-console)), so at its prompt Ctrl-C reaches it and clears the line being typed. A program it runs in the foreground starts in normal mode: Ctrl-C stops it, a second press resets its core, and Ctrl-\ does the same in either mode.

(The notes list `pwd` twice; once is meant.) Unlike Mr4OS, naming a program runs it, since the search rules ([9.1](devices_and_files.md#91-the-namespace)) say where programs are. Quoting rules for arguments and paths are still open, as in the Particle Computer proposal.

As built (phase 7, step 3): `firmware/particleman/shell/shell.act`, built as a module (`shell.mod`, about 14 KB). The kernel starts it from `boot.cfg` and starts it again if it ends (kernel.md, 6.3). It talks to the OS only through the `particleman` package. Its prompt is `> `. It keeps its console in raw mode and edits the line itself: Backspace, Ctrl-U (the whole line), Ctrl-C (a new line); keys typed ahead are kept for the next line. Arguments are split at spaces; quoting comes later. Its commands now:

| Command | As built |
|---|---|
| `program [args]` | Runs it in the foreground and waits for it: a name with no `/` is `/boot/prog/<name>.prg`; a path can name a program or a mini program (`prog/mod/x.mod`). The console comes back when it ends |
| `&program [args]` | Runs it in the background and says `[pid]` |
| `run [--window] program [args]` | Runs it, as typing its name does; with `--window` (phase 8, step 4; PM-664), in a window of its own on ThinServer, beside the shell, as `&` does: `[pid]` and the prompt come back at once, and its lines and keys are in its window ([network.md, 10.3](network.md#103-sessions)) |
| `help`, `?` | The commands |
| `ps` | The cores first (`5 cores: 0 the kernel, 1 the I/O core, workers 2-4; 4 task slots in core 0`, from `PmCallSystem`), then PID, state, name, and `[FG]`, `[OUT]`, `[WIN]`, `[STOPPING]`: workers first, then core 0's tasks |
| `fg <pid>` | Gives `pid` the console, and waits for it to end, as for a foreground program |
| `fg --fgoutput <pid>` | Lets `pid` print too |
| `bg <pid>` | Mutes `pid`, and takes the console back if it had it |
| `kill [--force] <pid>` | Stops it, or at once |
| `echo <text>` | Prints the text as typed |
| `set <name> [value]`, `set <name>=<value>` | Sets a variable for the whole system; without a value, removes it |
| `env [name]` | Every variable, or one |
| `clear` | `ESC [2J ESC [H` |

At boot (not when the kernel starts it again, `--restart`) the shell first runs `/boot/os/boot.do` ([devices_and_files.md, 9.3](devices_and_files.md#93-bootdo); phase 7, step 4). `make particleman-sim THINSRV=...` boots psim to the shell from the boot tree (`make particleman-boot-tree`), your terminal as its console: keys go as they are pressed, Ctrl-C and Ctrl-\ to the kernel, and Ctrl-] stops psim; `STUBOS="set console=thinsrv"` types that at StubOS's prompt before the boot.

As built (phase 8, step 2), the file commands, on any path the kernel resolves ([devices_and_files.md, 9.1](devices_and_files.md#91-the-namespace)):

| Command | As built |
|---|---|
| `pwd`, `cd [dir]` | The current directory; `cd` alone goes to `/boot`. A program the shell runs starts in it |
| `ls [dir]` | Each entry: its size, `<dir>` or `<dev>`, then its name (a directory's ends in `/`); on a file, that file |
| `stat <path>` | `file, N bytes`, `directory` or `device`, and `read-write` or `read-only` |
| `mkdir <dir>`, `rmdir <dir>` | `rmdir` removes only an empty directory that is no process's current directory |
| `rm <file>` | Not a directory: `rmdir` is for those |
| `cat <file>` | Its bytes, as they are, 1 KiB at a time |
| `write <file> <text>`, `append <file> <text>` | The text as typed and a newline; `write` replaces the file |
| `cp <from> <to>`, `mv <from> <to>` | A file onto a file, or into a directory under its own name. `mv` renames; across devices it copies, then removes |
| `console [device]` | The primary console's device, or moves it: `serial` or `thinsrv/console` (or `/device/serial`, `/device/thinsrv/console`); the old console gets a line saying where it went |

As built (phase 12, step 2; PM-725 to PM-727), pipelines and files:

| Typed | What it does |
|---|---|
| `a \| b \| c` | Each program reads what the one before it prints. They run at once, each on its own worker (a mini program as a task), at most 8 |
| `a > file`, `a >> file` | What `a` prints goes into the file: replacing it, or added to its end. In a pipeline, for the last command |
| `a < file` | `a` reads the file instead of the keys. In a pipeline, for the first command |
| `&a \| b > file` | The whole pipeline in the background: `[2] [3]` |

* **Spaces** around `|`, `<`, `>` and `>>` aren't needed. There are no quotes yet, so an argument can't hold one of them; `write` and `append` take their text as typed, whatever is in it. A line is at most 256 bytes, and each program with its arguments 128.
* **The shell's own commands** (`ls`, `cat`, `ps` and the rest) can be the first command only, and not in the background. Their error messages go to the console, not into the pipe. A program has no such second output: its messages go where its lines go.
* **Too few workers:** nothing is started (`pipeline: it needs 4 workers, and 3 are free`). A program that isn't there stops the ones already started.
* **The keys** go to the program that reads them: the first, usually, but in `cat file | more` it is `more`. Ctrl-C stops every program of the pipeline.
* **A program whose reader has ended** is stopped the next time it prints (`exit 0x0000FF03`): `grep x big.txt | more`, then `q`.
* **The exit lines** of a pipeline's programs come when the last of them has ended.
* `wc`, `grep`, `roff`, `tail` and `more` read their input when they are given no file; `more` and `man` print plainly when their output isn't the console.

The kernel's side is in [contracts.md](contracts.md#the-process-calls) (`PmCallPipe`, `PmCallRun`). `make test-particleman-pipe THINSRV=...` types about 60 of them.

The test types them in a directory it makes, and checks each one's lines and errors. The file commands are built in, as this section lists them; the shell is about 28 KB now. `make test-particleman-shell THINSRV=...` boots a kernel without compiled-in programs, which reads a test `boot.cfg` (`apps/particleman/shell/boot.cfg`) and starts the shell, runs a test `boot.do` (a line of it fails), then types 91 commands at its prompt (the last 27 on the RAM disk, `/device/ram`, phase 8, step 3), and checks that `boot.do` ran once although the shell was started twice.
