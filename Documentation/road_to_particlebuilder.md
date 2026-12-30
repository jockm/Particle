# Road to ParticleBuilder

ParticleBuilder is a simple IDE for Action and Particle assembly. It edits code with syntax highlighting, manages a project's files, builds, runs, debugs, and does source control. Its window is drawn by [ThinServer](https://github.com/jockm/ThinServer).

It runs in two places, from one source:

* **On a computer** (macOS, Linux and Windows): it builds and debugs programs for that computer through LLVM, and cross-compiles for Particle and ParticleMan.
* **On ParticleMan** itself ("resident"): it builds, runs and debugs ParticleMan and Particle programs with no development tools on another computer.

**Status: a plan only (28 December 2026).** This road isn't scheduled. It isn't in `ACTIVE.md` or `ROADMAP.md`, and nothing in it starts, until the user says so. Statuses of other work given here are as of that date.

It belongs to the ParticleMan line of work ([working_rules.md](working_rules.md), "Two lines of work"). Its questions are numbered `PB-`, from PB-1. The next free one is PB-9.

---

## 1. Summary

* **It depends on the [Road to Action Tools](road_to_action_tools.md).** The version for computers needs that road's phases 2 to 5. Building on ParticleMan needs its phases 7, 9 and 10. Section [6](#6-what-it-needs-from-the-current-roadmap) lists each one.
* **It depends on ThinServer.** ThinServer has no code editor, no list of files, no context menus, and no views side by side. Section [5](#5-what-it-needs-from-thinserver) lists what to propose to the ThinServer team.
* **It needs some things no roadmap has yet.** Section [7](#7-what-no-roadmap-has-yet) lists them. The largest are the Windows version of the `os` package, and a ThinServer client in Action for computers.
* **Computers come first, ParticleMan second.** The editor, the project and the views are the same source in both. Resident editing can come well before resident building, because it doesn't need the compiler.

---

## 2. What it does

### 2.1 The targets

| Target | Built on a computer | Built on ParticleMan | Runs in | Debugged with |
|---|---|---|---|---|
| **This computer**, through LLVM | Yes: `action_llvm`, then `clang` | No: `clang` and LLDB don't run on ParticleMan | The computer | LLDB |
| **Particle**, a bare program | Yes | Yes | psim | psim's debugger (p4db) |
| **ParticleMan**: a program | Yes | Yes | psim's ParticleMan cluster, or a board | psim's debugger, or ParticleMan's own (`debug`) |
| **ParticleMan**: a mini program, monitor, library or driver | Yes | Yes | The same | psim's debugger only, as it runs in core 0 (AT-743). A library in a worker isn't covered by that decision yet |

An LLVM project is Action, with C files linked in, as `llbuild` does today (PB-4). C and C++ projects with no Action aren't planned.

### 2.2 The first complete version

| Job | What it has |
|---|---|
| **Layout** | Views at the left, right and bottom, and files side by side; moved by dragging or from a context menu; remembered for each project (4.5) |
| **Editing** | Several files open in tabs; undo and redo; cut, copy and paste; find and replace; go to a line; automatic indent; line numbers; a mark on files that aren't saved |
| **Highlighting** | Action, Particle assembly, C, JSON, TOML and Markdown |
| **Files** | The project as a tree; new, rename, move and delete, for files and folders; find in all files |
| **Building** | Build, and stop a build; the target and its options; the output; a list of problems, where a click goes to the line |
| **Running** | Run and stop, with arguments; the program's output; what is typed goes to the program |
| **Source control** (git) | What has changed; the differences in a file; stage and unstage; commit; the history; switch and make branches; pull and push |
| **Debugging** | Breakpoints by line; continue, pause, step into, over and out; the call stack; variables; memory and registers on Particle |

**Later, not in the first version:** errors as you type, completion, go to definition and hover (4.7, phase 11); refactoring (4.6, phase 12); merging conflicts in a view of its own; views in windows of their own; plugins.

### 2.3 The project

A project is a folder with an `action.json`, as today ([2.9 in the language guide](action-language-guide.md#the-project-file-actionjson)). It already says which files form a program, the include folders, the defines and the targets, and the compiler and the language server read it.

ParticleBuilder keeps its own settings beside it, in `particlebuilder.json`: the things to build and run, each with a name, a target, the kind of image (`--type`), C files, options and arguments. A file of its own means the compiler doesn't change. The layout is the person's, not the project's, so it goes in `particlebuilder.layout.json`, which git should ignore. The same project opens on a computer and on ParticleMan.

---

## 3. What there is today

| Job | What can be used | What is missing |
|---|---|---|
| **Editing** | `xi`'s gap buffer, undo and search (1,264 lines of Action) | An editor in a window |
| **Highlighting** | The two VS Code grammars (`action.tmLanguage.json`, `pasm.tmLanguage.json`) as a reference | Highlighting in Action |
| **The window** | `lib/particleman/ui`, for programs on ParticleMan | The same for programs on a computer; a code editor in ThinServer |
| **Building** | `action`, `pasm`, `pasm_lint`, `pbuild`; `action_llvm`, `llbuild` | The tools on ParticleMan. All are Dart or bash today |
| **Errors as you type** | `action_lsp` and `pasm_lsp`, on a computer | The same on ParticleMan |
| **Running** | psim; `PmCallRun` with pipes for a program's input and output | Starting a program on a board from a computer |
| **Source control** | The installed git, on a computer | Any way to use git from ParticleMan |
| **Debugging** | LLDB on `action_llvm` programs; p4db by address | Action lines and variables on Particle; any debugger on ParticleMan |

---

## 4. How it is built

### 4.1 One source

ParticleBuilder is written in Action (PB-2). Build directives choose the few files that differ, as the Road to Action Tools does for `os` ([5.3](road_to_action_tools.md#53-the-two-implementations)).

```text
          +-----------------------------------------------------+
          |  views: files, editor, problems, output,            |
          |         changes, debugger                           |
          +-----------------------------------------------------+
          |  project | editor | highlight | build | git | debug |  the same
          +-----------------------------------------------------+  everywhere
          |  ui          |  os, io       |  tools               |  differs by
          +--------------+---------------+----------------------+  platform
```

| Part | On a computer | On ParticleMan |
|---|---|---|
| `ui` (the window) | Talks to ThinServer over UDP itself | Through the kernel: `PmCallUi`, `PmCallUiEvent` |
| `os` (files, programs) | The computer's own files | ThinServer's files, through the kernel |
| Build | Runs `action build` as another program | The same, on another worker |
| `git` | Runs the installed git | Asks ThinServer's computer to run it (section 5.3) |
| `debug` | Debug adapters: LLDB's, and ours for Particle (4.4) | The kernel's debugging calls |

`build`, `git` and `debug` are each an interface (Action's phase 3) with one implementation for each row, so the views never ask which platform they are on.

**Where the source goes:** the packages in `apps/particlebuilder/`, and a small `main` in `apps/particleman/prog/particlebuilder/`, where the make rule for standard programs finds it.

### 4.2 The editor

ThinServer draws the text and the cursor, and takes the keys (PB-1). Typing shows at once, without waiting for a round trip to ParticleBuilder.

* **Two copies.** ThinServer has the text of the file being shown. ParticleBuilder has the text of every open file, and is the one that saves.
* **Edits go both ways**, in order and numbered: what the person typed comes to ParticleBuilder; what ParticleBuilder changes (replace all, an undo) goes to ThinServer.
* **Colours follow the text.** ParticleBuilder works them out a line at a time and sends them, so ThinServer needs to know no languages. A colour may arrive a moment after its letter.
* **Nothing is lost when ThinServer goes away.** ParticleBuilder keeps the text, and sends it again when a session is open again. Edits ThinServer hadn't delivered yet are lost.
* **A save** goes through a second file and a rename, as `xi`'s does, so a failed save doesn't destroy the file.

The test file is `firmware/particleman/kernel/kernel.act`, the largest source here worth editing: 6,567 lines and 232 KB, about 230 of ThinServer's 1,024-byte messages.

### 4.3 Building and running

Every build is `action build`, run as another program, with its messages read through a pipe. ParticleBuilder has no build rules of its own, so a build in ParticleBuilder and one at the command line give the same files.

* On a computer this can use the Dart `action` as soon as it has its subcommands (Action Tools phase 4). It doesn't wait for the ports.
* The compiler stops at its first error, so the problems list has one compiler error at a time.
* To run on a board from a computer, ParticleBuilder puts the program in the folder ThinServer serves to the board, and asks the board to start it (section [7](#7-what-no-roadmap-has-yet), row 8).
* `make particleman-sim` copies its boot tree afresh at each run, so changes made in the sim are lost. A project must be in a folder that is served directly, and never in that copy.

### 4.4 Debugging

One view, with three debuggers behind it:

| Debugging | On a computer | On ParticleMan |
|---|---|---|
| A program for this computer | `lldb-dap`, LLDB's own adapter for the Debug Adapter Protocol (DAP) | - |
| A Particle program in psim | An adapter of ours, which speaks DAP and runs psim | psim on another worker, later |
| A ParticleMan program on a worker | The same adapter, talking to the board | The kernel's debugging calls, directly |

* **DAP** is the protocol VS Code uses. Decision AT-743 already wants VS Code to debug on Particle, and that needs an adapter. Written once, the adapter serves VS Code and ParticleBuilder.
* **[`lldb-dap`](https://lldb.llvm.org/use/lldbdap.html)** comes with LLVM, and with Xcode from version 16. It should be tried on Windows early: whether LLVM-MinGW, which [Getting Started](../GettingStarted.md) installs, brings it isn't checked, and there is [a report](https://discourse.llvm.org/t/lldb-dap-frozen-on-windows/83652) of it hanging there.
* **On ParticleMan**, `debug` (Action Tools phase 6b) should be a package with a small program on it. ParticleBuilder then uses the package, and its debugger takes no worker of its own.
* **From a computer to a board**, the board makes the connection. ThinServer's network proxy already lets a ParticleMan program open a TCP connection to the computer, so nothing on ParticleMan has to listen.

### 4.5 The layout

The person decides where things go (PB-8). ParticleBuilder only gives a layout to start from:

```text
+-----------+-----------------------------+-----------+
| Files     |  main.act | util.act        | Debugger  |
| Changes   |                             |           |
| (stacked) |  the editor                 |           |
|           +-----------------------------+           |
|           |  Problems | Output          |           |
+-----------+-----------------------------+-----------+
```

**Views and places.** Every view (files, changes, problems, output, debugger) and every open file is a tab. A place holds one tab or a stack of them, of which one is shown. The layout is places inside splits, side by side or one above another.

| Level | What the person can do | Like | When |
|---|---|---|---|
| **1, the minimum** | Move any view to the left, right or bottom; stack views in a place; split the editor to the right or down; drag tabs between places; drag the edges; hide and show a place | VS Code, Zed | Phase 2 can't start without it |
| **2, the goal** | Drop any tab on any edge of any place, which splits it there, or on its middle, which stacks it. Files and views can be mixed | JetBrains, Eclipse | In phase 1 if the library below fits; otherwise later |
| **3, later** | Pull a tab out into a window of its own | JetBrains, Eclipse | Phase 13 |

ParticleBuilder describes the layout as splits and stacks from the start. So going from level 1 to level 2 changes ThinServer, and not ParticleBuilder.

**Who does what:**

* **ThinServer moves things.** Dragging a tab or an edge, and showing where it will land, need no round trip.
* **ParticleBuilder keeps the layout.** It sends one when it opens a project; ThinServer tells it when the person has changed it, and it saves that.
* **Nothing can be lost.** A View menu brings back a closed view, and "Reset layout" goes back to the first one.

**Context menus** (a right click). Whatever dragging does, a menu does too:

| On | The menu |
|---|---|
| **A view's tab** | Move to: left, right, bottom, or a stack with another view; split: left, right, up, down; close; reset layout |
| **A file's tab** | Split right, split down; move to the other editor; close, close others, close all; show in Files |
| **The editor** | Cut, copy, paste; find; go to line; set or clear a breakpoint; run to here while debugging |
| **Files** | New file, new folder; rename; delete; find in this folder; open to the side |
| **Changes** | Show the differences; stage, unstage; throw the change away, after asking |

The entries that move and split are the same for every program, so ThinServer has them itself. The others are ParticleBuilder's: it gives each element its menu, and gets an event with the entry chosen.

**It looks feasible.** ThinServer uses egui 0.29, and egui has context menus. Two libraries do docking for it: [`egui_dock`](https://docs.rs/egui_dock/) (tabs moved between places, splits, resizing, tabs pulled out into egui windows, and the layout changed from code) and [`egui_tiles`](https://github.com/rerun-io/egui_tiles) (splits, grids, tabs, and docking by dragging). Each release of either goes with one egui version. Which to use, or neither, is for the ThinServer team to choose; not tried yet.

### 4.6 Refactoring

This comes after the first complete version, as phase 12. A refactoring changes how the code is written, and not what the program does.

**What there is today.** The Action language server, which VS Code uses, can find all references, rename, extract or inline a constant, organize the imports, and fix some of the compiler's errors. The assembly language server has no refactorings. On a computer, ParticleBuilder runs the language server as another program, so each refactoring is written once and works in both editors.

**Rename must be fixed first.** From reading its source (29 December 2026), it has three gaps:

* **It looks at one program,** and the packages that program imports. When a `pub` function in `lib/` is renamed, other programs that use it aren't changed.
* **It looks at one target,** the first in `action.json`. A use in a file that is built only for another target can be missed.
* **It doesn't check for clashes.** A name can be changed to one that is already used.

**What to add:**

| Group | Refactoring | What it does | Size |
|---|---|---|---|
| **A** | Rename | The three gaps closed | Small to medium |
| **B** | Safe delete | Deletes a declaration only when nothing uses it, in any program or target | Small |
| **B** | Extract or inline a variable | Keeps the order of evaluation, which Action defines from left to right | Small |
| **B** | Add the missing `switch` cases | For a `switch` on an enum. The compiler already warns about them | Small |
| **C** | Change the parameters | Adds, removes or reorders them, and changes every call | Medium |
| **C** | Extract a function | The selected lines become a function. The way to break up a large file, such as `kernel.act` | Large |
| **D** | Move to another file or package | Changes the imports and `pub` as well | Large |
| **D** | Return an `Err` | For a function that returns a number when it fails, and its callers | Large |
| **D** | `destroy` to `defer` | One `defer` in place of a `destroy` before each `return` | Medium |
| **D** | Make generic | A type or function written for one type becomes one for any `T` (Action Tools phase 3) | Large |
| **D** | Rename in assembly | Labels, constants and register aliases, in the assembly language server | Medium |

**Ownership.** A heap value has one owner, and a parameter is only borrowed. So extracting a function must know who destroys each value that goes in or comes out. When that isn't clear, it refuses and says why. The same for a selection with a `return`, `break`, `yield` or `defer` that would come to mean something else.

**"Same program".** After a refactoring that shouldn't change the machine code, ParticleBuilder builds the program before and after, for each of its targets, and compares the two without their debug information. When they are equal, byte for byte, it says "Same program".

* **It fits** rename, organize imports, and extracting or inlining a constant.
* **It doesn't fit** the others. A new function, another order of the functions, or a `defer` can give different code that does the same. For those, the program's tests are run.
* **One exception:** `Mode.name(v)` gives an enum member's name as text. So renaming a member can change the program, and ParticleBuilder says so.

It hasn't been tried yet. The first test is whether a rename leaves the output of `action`, `pasm` and `action_llvm` the same.

**How it is used:**

* From the editor's context menu, and with a shortcut. Only what can be done at that place is shown.
* A change in more than one file is shown first, file by file, and any part can be left out. ThinServer's code editor can already show text that is read only, with colours and marks, so nothing new is needed from ThinServer.
* One undo takes back the whole refactoring, in every file.
* Files of a fetched module are never changed.

### 4.7 Help while typing

This comes right after the first complete version, on computers, as phase 11. The Action language server already does all four for VS Code, and ParticleBuilder runs the same one as another program. In this order:

| | What it does | What the language server gives today |
|---|---|---|
| 1. **Errors as you type** | A line under the error in the text, a mark in the margin, and an entry in Problems | The compiler's first error and its warnings, 300 ms after typing pauses |
| 2. **Completion** | A list at the cursor, after a `.` or a shortcut. Typing narrows it, the arrow keys move in it, Enter or Tab picks, Escape closes it | Fields, methods, names in scope, keywords, types and built-ins |
| 3. **Go to definition** | From the editor's menu, or a shortcut; and back again | Everything a program declares, and the file of an `import` |
| 4. **Hover** | A small box when the mouse rests on a name. For a call, its parameters | Types, function signatures, values, and the comment above a declaration |

* **The list must not slow typing down.** Letters go into the text at once, as they do now. The list follows when the answer comes, and an answer for an older text isn't shown.
* **ThinServer needs three new things** (gap 12): the list at the cursor, the small box, and the line under an error. Go to definition needs nothing new. The proposal to the ThinServer team is written when phase 11 comes near.
* **On ParticleMan,** this waits for the language server in Action (AT 11), in phase 13.
* **Assembly** has a language server too. What it can do is looked at when phase 11 starts.

---

## 5. What it needs from ThinServer

ThinServer is another team's work, so each of these is a proposal to them, not a change we make.

**The document for them** is [ThinServer Additions for ParticleBuilder](Proposals/Completed/ThinServerForParticleBuilder.md): steps 20 to 29, with the messages, the rules and the tests. It goes with [ThinServer Window Layout](Proposals/Completed/ThinServerWindowLayout.md). This section says why each thing is needed.

**Where it stands (29 December 2026):** Phase 1 is done. ThinServer 0.2.0 (`4877aac`) has steps 11 to 57. On Linux, the hour of typing over a bad network passes. On macOS, the window test (`apps/tools/particlebuilder/window_test.py`) passes, 19 of 19 steps. Windows comes with phase 7 (PB-7). What was checked is in the proposals: [steps 35 to 47](Proposals/Completed/ThinServerFixesForParticleBuilder.md), [steps 48 to 53](Proposals/Completed/ThinServerWindowForParticleBuilder.md), [steps 54 and 55](Proposals/Completed/ThinServerSessionsForParticleBuilder.md), and [steps 56 and 57](Proposals/Completed/ThinServerSelectingForParticleBuilder.md). The "Today" columns below are from before 0.2.0.

### 5.1 The earlier proposal

[ThinServer Window Layout](Proposals/Completed/ThinServerWindowLayout.md) (PM-764), done in ThinServer 0.2.0:

| Step | Needed for |
|---|---|
| 15, elements in the order they are sent | Every view |
| 16 and 17, layout and groups | A toolbar: buttons in a row |
| 19, the read-only flag | A file that can't be changed, and source shown while debugging |
| 11, an error in place of an acknowledgement | Knowing that an edit was refused |

### 5.2 The window (steps 20 to 27)

| Addition | Why | Today |
|---|---|---|
| **A code editor element** | PB-1. It holds a whole file; sends and takes numbered edits; shows colours, line numbers, a mark in the margin (a breakpoint, an error, where the program stopped) and a highlighted line; selects, copies and pastes | An input is one line. A text is at most 128 bytes |
| **A list element**, with levels that open and close | The files, the problems, the changes, the call stack, the variables | A row would be a button. 32 elements a message, 128 a tab |
| **Docking** (4.5): several tabs shown at once, in splits and stacks. A client sends a layout, and is told when the person changes it. Level 1 at least, level 2 if possible | PB-8. A flexible layout | One tab is shown at a time, as one column. At most 16 tabs a session by default, too few when every open file is one |
| **Context menus** (4.5): ThinServer's own on a tab, to move and split; a client's on an element or a row of a list, with an event for the entry chosen | PB-8. Placing views, and the actions on files, text and changes | None |
| **Keys as events** | Save, build, run and step from the keyboard, whatever is selected | Only an input's text and Enter |
| **A window that fills ThinServer's** | An IDE needs the space | Every session is a small window inside ThinServer's own |

The code editor's events must never be dropped or reordered: one lost edit makes the two copies differ. The proposal has to say how a difference is noticed and put right, for example with a checksum and by sending the text again.

### 5.3 Git (steps 28 and 29)

On ParticleMan, ThinServer's computer runs git on the project (PB-3). The files are there already, and so are the person's git settings, keys and passwords, which never go to the board.

**What is asked for:** a small group of messages with a fixed list of operations: status, difference, stage, unstage, commit, history, branches, switch, pull and push. Each one starts a job, whose output is read in pieces. A push can take many seconds, so jobs run outside ThinServer's network thread.

**Not a general "run this command".** A board would then control the computer. ThinServer's 9P server can already run commands, but it doesn't fit: each command and its arguments are fixed in the configuration, it stops after 5 seconds unless told otherwise, and ParticleMan has no 9P client.

**The safety rules the proposal must have:**

1. It is off until the person turns it on, for one client and one project folder at a time, in ThinServer's configuration.
2. **A client can't write, rename or delete anything named `.git`,** in capitals or not. Git runs programs named in a repository's `.git/config` and `.git/hooks` ([git's own warning](https://man7.org/linux/man-pages/man7/gitsecurityboundary.7.html)). ThinServer has no such rule today, so a board that could write there and ask for a commit could run anything on the computer.
3. ThinServer runs git with hooks and `core.fsmonitor` turned off, and never lets git ask for a password.
4. File names, branch names and commit messages are passed to git as data, never through a shell, and a name can't be taken for an option.

A computer's ParticleBuilder doesn't need any of this: it runs git itself.

### 5.4 Starting ThinServer, and session numbers

On a computer, ParticleBuilder looks for a running ThinServer and uses it. If there is none, it starts one (PB-5).

ThinServer keeps its sessions by number alone, for all clients together. ParticleMan uses 1 for the kernel, and 1 plus the process number for each window. So ParticleBuilder on a computer must use other numbers, from `0x4000` up, or it could clash with a board or with ParticleMan in psim. That needs no change in ThinServer.

---

## 6. What it needs from the current roadmap

These are in [ROADMAP.md](ROADMAP.md) already. ParticleBuilder adds nothing to them, but can't be finished without them. "PB phase" is the phase in section [8](#8-plan-of-action) that needs it first.

### 6.1 Not done yet

| Roadmap item | What ParticleBuilder uses it for | PB phase |
|---|---|---|
| **Action Tools phase 2** (current): AT 2.1 order of evaluation, AT 2.2 tuples, AT 2.3 `Err`, AT 2.4 `onerror` | Every call that can fail. `os` and `io` return `Err` | 2 |
| **Phase 2b**: LLDB, everything it needs from `action_llvm` (AT-742) | Debugging on a computer: heap arrays, enum names and results are shown wrongly or not at all today | 6 |
| **Phase 3**: generics, interfaces, the type switch | `List` and `Map`; one interface for each of `build`, `git` and `debug` (4.1) | 2 |
| **Phase 4**: `action`'s subcommands; `action test` | `action build` is how it builds. Its own tests | 2 (tests), 4 (builds) |
| **Phase 5**: the libraries, on POSIX: `os`, `io`, `strings`, `fmt`, `collections`, `path`, `json`, `regex` | Files, running programs, settings, DAP's messages, searching | 2 |
| **Phase 6**: the libraries, on ParticleMan, with file times, truncation and standard error | The same source running there. File times also tell it that a file was changed outside | 8 |
| **Phase 6b, part 2**: Action lines and variables in p4db | Debugging Particle programs by line | 6 |
| **Phase 6b, part 3**: `debug` and the kernel's debugging calls (AT-743) | Debugging on a board, and on ParticleMan | 10 |
| **Phase 7**: `pasm_lint` and `pasm` in Action | Building on ParticleMan: assembly | 9 |
| **Phase 8**: `psim` in Action | Running a bare Particle program on ParticleMan. Not needed for ParticleMan's own programs | 13 |
| **Phase 9**: `pbuild` and `action build` in Action | Building on ParticleMan | 9 |
| **Phase 10**: the compiler in Action | Building on ParticleMan: Action | 9 |
| **Phase 11**: the language servers in Action (optional there) | Completion, hover and errors as you type, on ParticleMan | 13 |
| **`NI_RESET` on the boards** (PM-715, a hardware task) | Stopping a program that ignores the stop. Without it the worker is lost until the board is reset, which will happen often in an IDE | 10 |

Not needed: the LLVM back end in Action (phase 11), as ParticleMan can't link or run its output; preemption; and `action fmt`, though it would be a useful button.

### 6.2 Done already, and relied on

| Item | Used for |
|---|---|
| Widgets and events (phase 8, step 5) | The window on ParticleMan |
| 8 MB for each worker on the Pano G2 (phase 10) | Holding the open files. A worker with 64 KiB isn't supported |
| Pipes, and a program's input and output (12.2) | Build messages and a program's output |
| The network proxy (12.6) | A board connecting to the computer |
| Names in program files (12.8) | Its table of sections is where debug information goes |
| Reads with a time limit (12.11), and calls that don't stop other programs (12.12) | Staying quick to answer while a build writes files |

---

## 7. What no roadmap has yet

Found while writing this. Each needs a place in a roadmap when this road starts. Some would be cheaper to add to the Road to Action Tools while the part they belong to is being built.

| # | Gap | Why it matters | Where it belongs |
|---|---|---|---|
| 1 | **`os` for Windows.** Action Tools 5.3 says "later", with no phase | ParticleBuilder must run on Windows | PB phase 7 (PB-7) |
| 2 | **Starting a program without waiting.** `os.run` runs a program and waits for its end | Starting ThinServer (PB-5); a build that can be stopped; a program being debugged. It needs a start, pipes both ways, an "is it done", and a stop | Action Tools phases 5 and 6 |
| 3 | **UDP and TCP sockets on a computer** | Talking to ThinServer (UDP) and to a board (TCP). The psim port needs UDP too (7.3 there) | Action Tools phase 5 |
| 4 | **A ThinServer client for computers, in Action.** The one there is, `lib/particleman/thinsrv`, is part of the kernel | The `ui` package on a computer | PB phase 2 |
| 5 | **Waiting for several things at once.** `ui.next` waits only for the window, with no time limit; `ui.poll` with a sleep answers up to 100 ms late, or more | Keys, build output and the debugger all at once | The kernel, PB phase 8 |
| 6 | **The kernel keeps 4 window events and drops the oldest.** It also passes on only message types `0x18` to `0x24` | One dropped edit damages the text (5.2); the code editor, the layout and the menus need new messages | The kernel, PB phase 8 |
| 7 | **A debug adapter for Particle** (DAP). AT-743 implies one for VS Code, but no phase names it | Debugging Particle programs from a computer | Action Tools phase 6b, or PB phase 6 |
| 8 | **Starting and debugging a program on a board from a computer** | Today a program is started at the board's own shell | PB phase 10: a small program on the board that connects to the computer (4.4) |
| 9 | **Git for ParticleMan** | Section 5.3 | ThinServer, then the kernel, PB phase 8 |
| 10 | **Rename misses places, and doesn't check for clashes** | A rename can break another program or target (4.6) | Today's language server, `apps/tools/action_lsp`, or PB phase 12 |
| 11 | **The compiler doesn't record where a piece of code ends, and leaves out comments** | Extracting and moving code need both (4.6) | Action Tools phase 10, when the front end is ported |
| 12 | **ThinServer's code editor can't show a list at the cursor, a small box over the text, or a line under an error** | Completion, hover, and errors as you type (4.7) | A proposal to the ThinServer team, before PB phase 11 |

Two limits to watch, not to change yet:

* **Workers.** ParticleBuilder takes one, a build at least one more, and the program being run one. The Pano G2 has 8. psim's ParticleMan cluster has 3, which is just enough.
* **8 open files a process.** Enough while each file is read whole and closed at once.

---

## 8. Plan of action

Each phase ends with something that runs and is tested. "AT" is the Road to Action Tools.

| Phase | Work | Needs first | Done when |
|---|---|---|---|
| 0 | **Agree.** **Done** (28 December 2026): PB-1 to PB-8 are answered, and the ThinServer team has taken the proposal (section 5) | Nothing | The ThinServer team has agreed to the editor, the docking and the context menus |
| 1 | **ThinServer's additions** (5.1, 5.2), by the ThinServer team. **Done** (29 December 2026, section 5) | Phase 0 | A small test client edits `kernel.act` in the code editor, with no difference between the two copies after a scripted hour of typing and lost messages. In the same client, views are moved, stacked and split, by dragging and from the menu, and the layout comes back after a restart |
| 2 | **The window, files and editing**, on macOS and Linux: the ThinServer client, the project, the file tree, tabs, editing, saving; the layout and its menus (4.5, level 1) | AT 2, 3, 4 and 5; phase 1; gaps 2 and 3 | ParticleBuilder is used to change a file of its own source, and opens again with the layout it was left in |
| 3 | **Highlighting and finding:** the six languages; find, replace and find in files | Phase 2 | Every source in the repository is coloured without an error, and typing in `kernel.act` stays smooth |
| 4 | **Building and running** for all targets: `action build`, the problems list, the output, psim | AT 4; gap 2; phase 2 | A program for each target of 2.1 is built and run from ParticleBuilder, and its files equal the command line's |
| 5 | **Source control** on computers, with the installed git | Phase 4 | ParticleBuilder's own changes are committed and pushed with it |
| 6 | **Debugging** on computers: LLDB first, then Particle programs in psim | AT 2b, then AT 6b part 2; gap 7 | One program is stopped at a line, stepped and its variables shown, on the computer and in psim, in the same view |
| 7 | **Windows** | Gap 1 | Phases 2 to 6's tests pass on Windows |
| 8 | **Resident: editing.** ParticleBuilder on ParticleMan: files, editing, highlighting, running programs, git through ThinServer | AT 6; gaps 5, 6 and 9; phases 3 and 5 | A file is edited, saved and committed from ParticleMan, in psim and on the Pano |
| 9 | **Resident: building.** Assembly first (AT 7 and 9), then Action (AT 10) | AT 7, 9 and 10; phases 4 and 8 | A program is written, built and run on the Pano, with no development tools on another computer |
| 10 | **Resident: debugging**, and debugging on a board from a computer | AT 6b part 3; gap 8; phases 6 and 9; `NI_RESET` wanted | The program of phase 9 is stopped at a line and stepped, from ParticleMan and from the Mac |
| 11 | **Help while typing** (4.7), on computers: errors as you type, completion, go to definition, hover | Phases 3 and 4; gaps 2 and 12 | All four are used to change ParticleBuilder's own source, and typing in `kernel.act` stays smooth with them on |
| 12 | **Refactoring** (4.6): rename and "Same program" first (group A), then groups B, C and D | Phases 3, 4 and 5; phase 11; gaps 10 and 11, the second for groups C and D | A `pub` name in `lib/` is renamed in every program and target that uses it, and each is the "Same program". A part of `kernel.act` is extracted to a function, and the ParticleMan tests pass |
| 13 | **Later, one at a time:** help while typing and refactoring on ParticleMan; psim on ParticleMan; views in windows of their own (4.5, level 3) | AT 8, AT 11 | By need |

* **Phase 1 doesn't wait for Action.** It can start as soon as the ThinServer team agrees, so it is the best thing to start early.
* **From phase 2 on, every change is also compiled for ParticleMan,** even before it can run there. Otherwise "one source" would be found not to be true in phase 8, when it is expensive.
* **Phases 11 and 12 don't wait for phases 7 to 10.** They can come right after phase 6, on computers.
* **Part of phase 12 can come early.** Groups A and B can also be added to today's language server at any time, and would then work in VS Code before ParticleBuilder exists. On ParticleMan, refactoring waits for the language server in Action (AT 11), in phase 13.
* **Phase 8 doesn't wait for the compiler** (AT 10). Until phase 9, a project edited on ParticleMan is built on the computer that holds its files.

### 8.1 The largest risks

| Risk | What to do about it |
|---|---|
| The ThinServer team doesn't want a code editor element, or it comes late | Ask in phase 0, before anything is built. The terminal is the other way (PB-1), but it is fixed at 80 by 25 today |
| Docking doesn't fit ThinServer's design, or its egui version | Level 1 is the minimum and level 2 the goal, with the same messages for both. A trial of the two libraries in ThinServer, before the proposal is agreed |
| The compiler needs more than 8 MB on a worker, or is too slow | Not known until AT 10. Phase 8 is useful without it, and assembly builds don't need it |
| The two copies of a text come to differ | Phase 1's test is made for this. Checksums, and sending the text again |
| Git lets a board run programs on the computer | The rules of 5.3, agreed before any code, with tests that try to break them |

---

## 9. How the working rules apply

* **Branches.** Code goes on the `particleman` branch, and is merged into `main` when its tests pass. This document and its changes go on `main`.
* **Make targets** go in `make/particleman.mk`.
* **ThinServer** changes are proposals, in `Documentation/Proposals/InProgress/` until they are built, then in `Documentation/Proposals/Completed/`.
* **Kernel and ABI changes** (gaps 5, 6 and 9) are additive: programs already built go on working.
* **The compiler, pasm and psim** don't change for this road, apart from what the Road to Action Tools already plans, and gap 11.

---

## 10. Decisions and open questions

### Decided (28 December 2026)

| # | Decision |
|---|---|
| PB-1 | The editor is a new code editor element in ThinServer, which draws the text, the cursor and the colours. Not the terminal |
| PB-2 | Written in Action, one source for macOS, Linux, Windows and ParticleMan |
| PB-3 | On ParticleMan, git runs on ThinServer's computer. A small git written in Action isn't planned |
| PB-4 | With LLVM: Action programs, with C files linked in. Not C and C++ projects of their own |
| PB-5 | On a computer, ParticleBuilder uses a running ThinServer, or starts one |
| PB-6 | The editor's keys work as in most editors: typing goes in, Shift selects, Ctrl or Cmd with a letter does a command. No vi mode |
| PB-7 | Windows comes after macOS and Linux work, as phase 7. `lldb-dap` is tried there early (4.4) |
| PB-8 | The layout is the person's to change. At minimum as in VS Code or Zed; the goal is JetBrains or Eclipse: views stacked on each other and dragged from edge to edge. Context menus say where things go, so ThinServer gains them (4.5) |

No questions are open.
