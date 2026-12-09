# ParticleMan: The Shell

Part of [Road to ParticleMan](../road_to_particleman.md). The shell module and its built-in commands.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 12. The shell

`shell.mod` is a small Unix- or DOS-like shell. First it must launch programs and scripts and redirect input and output; later, sequential pipelines, parallel pipelines (one stage per core, joined by channels the kernel routes with `CONFIG`), and scripting (expressions, `if`/`else`/`endif`, `while`/`loop`).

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
