# What ParticleMan is Missing

What the operating system can't do yet, or does poorly, as found while building on it. It is a list to add to, not a plan. At the end of the Road to Action Tools we go through it together and make a roadmap from it (asked for on 30 December 2026).

Each row says what is missing, who met it, and whether a step already covers it.

## Files

| Missing | Met in | Covered by |
|---|---|---|
| Two programs that write at the end of one file at once: each finds the end when it opens the file, so they can write over each other. | `>>`, `os.Append` (AT 6.3) | - |
| Times in a directory's listing: ThinServer's has none, so `ls` shows none, and a tool asks for each file. | `stat` (AT 6.3) | - |
| Setting the time a file was written, as a copy that keeps it needs. ThinServer can. | `cp` (AT 6.3) | - |
| Giving a file a name that differs only in upper and lower case, on a server that takes the two for the same: it is refused. | `os.rename` (AT 6.3) | - |
| Room left on a device: nothing tells how much there is. | `os` (AT 6.1) | - |
| `/boot/temp` isn't emptied at boot, and nothing gives a program a file name of its own there. | Road to Action Tools, section 6 | - |
| At most 8 open files a process. | Road to Action Tools, section 6 | - |
| General mount points in the file tree: files live only under `/device/<name>`. | missing.md (9P2000) | - |

## Programs

| Missing | Met in | Covered by |
|---|---|---|
| The keys in a program's window reach only that program. One that it runs prints in the window, but reads the console's keys. | `os.run` (AT 6.3) | - |
| The shell's prompt again, when a program that was left behind gives the console back: it needs an Enter. | AT 6.3 | - |
| A second handle for the same file. A file given to a child is gone for the parent, so `os.runWith` closes it. | `os.runWith` (AT 6.1) | - |
| A command of more than 128 bytes with its arguments. `pasm` with a few options is longer than that. | `os.run` (AT 6.1), `pasm` (AT 7.2) | - |
| An environment for each program. There is one for the whole system, of 512 bytes. | `os.getEnv` (AT 6.1) | - |
| Flags for `os.run`: to run in the background, or in a window. | the user (29 December 2026) | the end of the Road to Action Tools |
| More programs than workers: each needs a core of its own. | the tests of `os.run` (AT 6.1) | - |
| A check that a program made with `--float hard` runs on a core with an FPU. Without one it stops with a fault. | `f32` (AT 6.2b) | - |
| A program finds the FPU's flags and rounding (`FPCSR`) as the last program on the worker left them. The compiler's own code doesn't depend on the flags. | `f32` (AT 6.2b) | - |
| Protection between programs, and preemption. | boot_and_memory.md 5.4 | ROADMAP, the phase 12 backlog |
| Scripts (`.do` files) in pipelines, in the background, or with `<` / `>` redirection. | shell.md | - |
| Shell line and script limits: 256-byte line, 32 KiB script, max 8 nested scripts, max 8 nested `if`/`while` blocks. | shell.md | - |
| In `cat <connection> \| wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one. | ACTIVE.md | - |
| Terminal size reporting: the console can't report its rows and columns, so `term.size()` falls back to `LINES`/`COLUMNS` or 24x80. | programs.md | - |
| Core 0 cooperative blocking: a mini program or driver that loops without an OS call freezes the whole system. | programs.md, modules.md | - |
| At most 4 loadable drivers. | devices_and_files.md | - |
| ThinServer's driver is still built into the kernel (26 calls vs. 14 in the driver table; calls 12 kernel routines), so it can't be loaded, replaced, or unloaded as a module. | devices_and_files.md | - |
| Per-driver memory tracking: what a driver forgets to free during `unload` is lost until the next boot. | devices_and_files.md | - |
| `NI_RESET` missing on the boards: `kill --force`, `reboot -f` on a program that ignores stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's reset button is pressed. | ACTIVE.md | - |
| Heap-into-stack check on bare Particle: a growing heap can collide with the stack silently. | ACTIVE.md | - |
| `regex` with capture groups is slow on Particle (~4,500 cycles/char; `matches` ~600 cycles/char). | ACTIVE.md | - |
| Unexplained occasional dropped rows in `mandel` over `make pano-term` (seen once, 23 Dec 2026). | ACTIVE.md | - |
| A program asking whether its input or output is the console, a file or a pipe. `psim` with its debugger's commands from a file shows each line as if it was typed. | AT 8.4 | - |

## Multiuser and security

| Missing | Met in | Covered by |
|---|---|---|
| Multiuser support: user/group identity, login flow, OS-only `/os/config/accounts` and `/os/config/groups` with PHC password hashes, file ownership/permissions, and clearing terminal buffers on logout. | road_to_multiuser.md | - |

## UI and windows

ThinServer serves both 32-bit ParticleMan and 16-bit MicroRISC4, so any ThinServer UI additions stay opt-in (proposals only; ThinServer belongs to its own team).

| Missing | Notes | Covered by |
|---|---|---|
| **Advanced UI mode in ThinServer** (first): more controls, relaxed limits (above 32 elements / 1,024 bytes, 128-byte text, 4 queued events, and 65,535 slider/gauge cap), `ReadOnly`/`Highlight` states, boxes around `groupBegin`/`groupEnd`, and errors for bad element IDs or wrong active tab. | Gated behind a capability flag so 16-bit MicroRISC4 stays unaffected. | - |
| **ParticleMan graphics + immediate-mode UI library** (next phase): egui-style Action library targeting ThinServer's framebuffer (with dirty-rect updates) and local FPGA display outputs. | Keeps one UI codebase across ThinServer windows and FPGA displays; immediate mode fits Action's single ownership. Optional 9P2000-mounted host services can handle clipboard or native dialogs later. | - |

## Time and the network

| Missing | Met in | Covered by |
|---|---|---|
| A clock without ThinServer: `os.now` gives 0, and `sleep` fails. | `os` (AT 6.1) | - |
| Short waits: a wait can take up to 100 ms longer than asked. | contracts.md, `PmCallSleep` | ROADMAP, the per-core timer (410) |
| `https`. | `fetch` (programs.md) | - |

## Networking

Asked for by the user on 31 December 2026. Today a program reaches the network only through ThinServer's proxy, as files under `/device/thinsrv/net` ([network.md, 10.4](network.md#network-proxy)). The I/O core has Ethernet, ARP, IPv4, ICMP echo, UDP and DHCP, but core 0 uses its UDP for ThinServer alone.

| Missing | Notes | Covered by |
|---|---|---|
| **A networking library for Action**: one API for TCP and UDP, for programs on ParticleMan and on the computer. | On ParticleMan it uses ThinServer's proxy, or the board's own network. On the computer it is for macOS, Linux and Windows. `os` is written for macOS and Linux only (`os_posix.act`), so Windows needs that too. | - |
| **UDP and TCP of ParticleMan's own**, without ThinServer in between, on boards with a network: the Pano G2, and the Colorlight. | There is no TCP yet, and no way for a program to use the I/O core's UDP. ParticleMan doesn't run on the Colorlight yet. | - |
| **A SLIP driver**, to reach ThinServer over a serial port, for boards without Ethernet. | ThinServer has its side: `[[serial_links]]` in its TOML. A frame is one ThinServer packet and its CRC-16, with no IP. So files, windows and the proxy work over it, but nothing else does. StubOS needs it too, to boot such a board. ThinServer takes a port for a link or for a console window, not both. So a board with one port has its console on ThinServer (`console=thinsrv`). | - |
| **9P2000 in StubOS and ParticleMan**: booting from a 9P server, serving files, and mounting services in the tree. | ThinServer has a 9P2000 server, over TCP, turned off by default. So TCP comes first, unless 9P gets another way to travel. Mounting needs a place in the tree for a server's files; today a device's driver gives them. | - |

## Debugging

| Missing | Met in | Covered by |
|---|---|---|
| Stopping a program at once, wherever it is: Ctrl-C in `debug` stops it at its next line. An instruction that reads `EPC` would do it. | AT 6b.3 | - |
| A breakpoint at any address (`break 0xADDRESS`): only where a line starts, as it changes R14. | AT 6b.3 | - |
| Debugging a program of more than 64 KiB of code, an `mbox` handler, or code with `DI`. | AT 6b.3 | - |
| Debugging mini programs, drivers and the kernel: they run on core 0. | Road to Action Tools, 8.3 | - |
| Looking at a program after it had a fault, without running it again. A fault that comes only now and then can't be caught. | AT-780 (AT 6b.4) | - |
| Debugging the processes that a debugged program spawns, and a program that runs already. | AT 6b.4 | - |
| VS Code debugging a program on the board, through the same kernel calls. | Road to Action Tools, 8.3 | - |
