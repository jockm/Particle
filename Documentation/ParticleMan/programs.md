# ParticleMan: Standard Programs

The programs that come with ParticleMan, and how to add one (PM-661, PM-662). The OS's own parts (the kernel, the shell, drivers, `boot.cfg`, `boot.do`) are not programs in this sense: they live in `firmware/particleman` and go to `/boot/os`.

## Where they live

| Source | Built with | Becomes | Runs |
|---|---|---|---|
| `apps/particleman/prog/<name>/` | `--type program` | `/boot/prog/<name>.prg` | On a worker, by its name at the shell: `hello one two` |
| `apps/particleman/prog/mod/<name>/` | `--type module` | `/boot/prog/mod/<name>.mod` | As a task in core 0, by its path: `prog/mod/greet.mod Ada` |

A folder holds `<name>.act`, the file with `main` (a program) or `ModuleMain` (a mini program), and any other `.act` files it needs; they are all built together. Choose a program unless there is a reason for a mini program: a mini program takes no worker, but it shares core 0 with the kernel, and one that loops without an OS call stops the whole system until it makes one (modules.md, 7.6).

The two examples:

* `hello` (a program): says hello from a worker and prints its arguments, one a line; it ends with how many there were.
* `greet` (a mini program): greets the name it is given, or the world.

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
| `os/` | `boot.cfg`, `boot.do`, `shell.mod`, `ram.mod` |
| `prog/`, `prog/mod/` | The standard programs, only (PM-662) |
| `test/` | The test programs (`prog_kill`, `prog_child`, `prog_cat`, `mod_task`, `mod_child`), to run by path in the sim: `/boot/test/prog_child.prg a b` |

Each automated test still makes a folder of its own, with the programs it needs.
