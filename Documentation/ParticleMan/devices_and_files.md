# ParticleMan: Drivers, Devices and Files

Part of [ParticleMan](README.md). The driver table, its data structures, the device tree, the file namespace, and the boot configuration.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 8. Drivers and the device tree

### 8.1 The driver table

A driver is a library that exports this table, at these indices, in this order. The calls are written in Action in the driver interface, `lib/particleman/device/driver/driver.interface.act`, and `--type driver` checks a driver against it: the same calls, in the same order, with the same signatures (622). The types are the `device` package's (`lib/particleman/device`, section 8.2). Each call returns an `abi.DeviceErr` value, last when it returns more than one value; an enum is not a type in Action, so it travels in a `u32` (623).

| Index | Call | Returns |
|---|---|---|
| 0 | `describe(device.DeviceDescription d)`: fills in `d` | `u32` error |
| 1 | `open(string name, u32 flags, u32 entryType, u32 now)`: `flags` are `abi.PmOpen` values, `entryType` is an `abi.DeviceEntryType` value, and `now` is the time | `(device.DeviceHandle, u32)` |
| 2 | `close(device.DeviceHandle h)` | `u32` error |
| 3 | `read(device.DeviceHandle h, u8 buffer[])` | `(u32 read, u32)` |
| 4 | `write(device.DeviceHandle h, u8 buffer[], u32 now)` | `(u32 written, u32)` |
| 5 | `position(device.DeviceHandle h)` | `(u32 pos, u32)` |
| 6 | `relocate(device.DeviceHandle h, u32 to)` | `(u32 pos, u32)` |
| 7 | `readEntry(device.DeviceHandle h, device.DeviceContainerEntry entry)`: fills in `entry` | `(u32 read, u32)` |
| 8 | `delete(string name)` | `u32` error |
| 9 | `rename(string name, string newName, bool replace)`: with `replace`, a file named `newName` is replaced | `u32` error |
| 10 | `meta(string name, device.DeviceMetadata m)`: fills in `m` | `u32` error |
| 11 | `metaOf(device.DeviceHandle h, device.DeviceMetadata m)`: fills in `m` | `u32` error |
| 12 | `setMeta(string name, device.DeviceMetadata m)` | `u32` error |
| 13 | `special(device.DeviceSpecialArgs args)` | `(u32 len, u32)` |
| 14 | `unload()` (phase 12, step 10; PM-751): the driver is about to be unloaded | `u32` error |

**Version 2 of the calls (AT 6.3).** `open` takes flags (`PmOpenCreate`, `PmOpenTruncate`, `PmOpenAppend`) where it had `create`, `rename` can replace a file, and `open` and `write` are given the time, in seconds since 1970, as a driver has no clock: 0 when the kernel doesn't know it. A driver gives `abi.PmDrvVersion` in `DeviceDescription.version`; the kernel doesn't load one that was built for other calls (`it was made for other driver calls: build it again`).

Changes from the notes (607, 623, agreed):

* `readentry` and `setmeta` are spelled `readEntry` and `setMeta`, so every name is camelCase (section [13.1](toolchain.md#131-names)).
* `read` takes no separate length: an Action array (slice) carries its own, so the length is the slice's.
* The second `meta`, on an open handle, is `metaOf`: as an overload its export would be named after its parameter types (623).
* A record a call returns (`describe`, `readEntry`, `meta`, `metaOf`) is passed in by the caller and filled in (623): it needs no heap that way, which a record returned in a tuple would.
* A handle is `device.DeviceHandle`, a type alias, `u32` for now, so its width can change in one place (623).
* `mkdir` is `open` with `PmOpenCreate` and a container type; `rmdir` is `delete` on a container.
* A call the device can't do returns `DeviceErrUnsupported` (new), so the table is always full; `describe`'s `can...` flags say in advance.

**Built in, then replaced (633).** The kernel needs some devices before it can load any module, ThinServer first. Such a driver is written as an ordinary driver package and compiled into the kernel; when a driver module of the same name is loaded later (phase 7), it takes the built-in one's place in the device tree. The ThinServer driver (`lib/particleman/thinsrv`) is the first, from phase 6, step 3. As built: open, close, read (several blocks in flight), write, position, relocate, read entry, meta and metaOf; delete, rename, setMeta, making a container and special answer `DeviceErrUnsupported` for now. Its calls are synchronous (638); while one waits, the kernel serves what doesn't need ThinServer (PM-752). It uses the kernel's session (639). Phase 8, step 1: delete (a container with `THINS_DELETE_DIR`), rename (not replacing), making a container (`DIR_CREATE`), setMeta (the read-only attribute) and the time (`TIME_GET`) too; only special answers `DeviceErrUnsupported`.

**Changed (PM-658):** ThinServer's driver stays built in for now. The kernel uses 26 of its calls (the console, streaming a program to a worker, ticks, the session's ping, the time) where the table has 14, and the driver calls 12 of the kernel's routines, so `thinsrv.mod` can't replace it unchanged. It moves to a module when there is a reason (a second job such as `net`, or a driver that needs the same kernel routines), with a second interface for its other calls.

**Loading a driver (phase 8, step 3, as built).** `boot.cfg`'s `drivers` names each driver's file (section 9.2); the kernel loads them in order once the file is read, only from there at boot (PM-660; `driver load` came later, below). For each, it reads the image from ThinServer, checks it is a driver (`PmKindDriver`) and its checksums, relocations and imports (as a mini program's, modules.md 7.6), takes the image and its BSS from its heap and zeroes the BSS, links its imports (`host`, and since phase 12, step 9 any library, which it shares with the other modules: modules.md 7.5; before that `host` was the only one, PM-659), and asks it to `describe` itself. Its `name` is its place in the tree, `/device/<name>`: 1 to 31 bytes, no `/`, and not a device's already (`serial`, `thinsrv`, an earlier driver), or it is refused. `isPublic` lists it in `/device`. Up to 4 are loaded. Each line says what happened:

```
driver ram: /device/ram, A RAM disk in core 0, 256 KiB, empty at boot
boot.cfg: drivers: os/other.mod: not found, skipped
boot.cfg: drivers: os/shell.mod: not a driver, skipped
boot.cfg: drivers: os/ram.mod: /device/ram is taken, skipped
```

The kernel calls a loaded driver through its dispatcher, as a module calls a library: `kernel_hw.asm`'s `HwDrv<call>` routines put the call's index in R12 and jump to it, so the arguments reach the driver's function as the kernel's Action code left them. A loaded driver's handles are never 0. Its calls are synchronous, as ThinServer's are (638).

**Loading and unloading while the system runs (phase 12, step 10; PM-660).** `driver load <file>` and `driver unload <name>` in the shell ([shell.md](shell.md)), or `PmCallDriver` ([contracts.md](contracts.md)), do what `boot.cfg` does at boot, and undo it. The file must be on ThinServer. The messages are the same, beginning with `driver load:`.

A driver is unloaded only when nothing uses it (PM-750): no program has a file or directory open on its device, or its current directory there. Otherwise it stays, and the shell says how many do. The kernel then calls the driver's `unload` (PM-751): the driver frees what it took from the heap and stops what it started. What it doesn't free is lost until the next boot (but for global heap strings with starting values, which the driver's end destroys: [modules.md](modules.md), 7.4). When `unload` answers an error, nothing has changed and the driver stays loaded. Last, the kernel frees the driver's image, and its libraries if no other module uses them (modules.md 7.5). The kernel also calls `unload` for a driver that has described itself but can't have its name. A driver built before `unload` was added has 14 calls: it is unloaded without being asked.

`serial` and `thinsrv` are built into the kernel and can't be unloaded. Unloading `ram` loses the files on it.

**Errors (PM-659).** A call's error goes back to the program that made it, and the shell says it in words. A driver that can't be loaded is reported, as above. When a loaded driver answers `DeviceErrFailed`, `DeviceErrHWError` or `DeviceErrIntError`, or a value that isn't a `DeviceErr`, the kernel also says so on the console (`device ram: write: an internal error`), so a failure inside a driver is seen even when the program ignores it; a value that isn't a `DeviceErr` reaches the program as `DeviceErrFailed`. A fault in a driver halts core 0, as one in a task does. `DeviceErrFull` (13, new) is for a device with no room left.

**The RAM disk (`firmware/particleman/drivers/ram`, `ram.mod`).** The first loaded driver (PM-658): files and directories in core 0's memory, at `/device/ram`, empty at every boot. It has 64 entries (names of up to 31 bytes), 16 open handles, and 256 KiB of 512-byte blocks chained like a FAT, which it takes from the kernel's heap through `host` when the kernel first asks it to describe itself (a module's code and data are at most 64 KiB, modules.md 7.3). Every call but `special` works: making, reading, writing, listing, renaming (within the disk; `mv` to another device copies, then removes), deleting, the read-only flag, and the time a file was written. Programs and modules are loaded only from ThinServer for now. `make test-particleman-shell THINSRV=...` uses it from the shell, and from a program on a worker (`prog_cat`).

### 8.2 Data structures

As in the notes, with the spellings made consistent (`DeviceEntryContainer`, `DeviceErrFailed`) and four additions (`DeviceErrUnsupported`, `DeviceErrNotFound`, `DeviceErrInUse`, `DeviceErrNotEmpty`, the last two for what ThinServer reports). The enums' values are fixed in [contracts.md](contracts.md) (`abi.DeviceErr`, `abi.DeviceEntryType`):

```c
enum DeviceEntryType {
    DeviceEntryRegular,
    DeviceEntryContainer,
    DeviceEntryOther1, /* ... */ DeviceEntryOther10,
};

enum DeviceErr {
    DeviceErrNone,
    DeviceErrExists,
    DeviceErrNotFound,
    DeviceErrContainer,
    DeviceErrReadOnly,
    DeviceErrForbidden,
    DeviceErrUnsupported,
    DeviceErrFailed,
    DeviceErrHWError,
    DeviceErrIntError,
    DeviceErrOther,
    DeviceErrInUse,       // new: the entry is open (ThinServer's IN_USE)
    DeviceErrNotEmpty,    // new: a container to delete isn't empty
};

type DeviceHandle = u32;   // an alias, so its width can change in one place (623)

type DeviceDescription {
    string name[64];          // strings in records are 64 bytes (623)
    string description[64];
    bool isPublic;            // listed in /device
    bool isBlocking;
    bool isCaseSensitive;     // new: FAT32 isn't, ThinServer is
    bool canCreate;
    bool canCreateContainers;
    bool canDelete;
    bool canDeleteContainers;
    bool canRename;
    bool canRenameContainers;
    bool canGetMeta;
    bool canSetMeta;
    u32  version;             // abi.PmDrvVersion (AT 6.3)
};

type DeviceSpecialArgs {
    u32          action;
    DeviceHandle handle;
    string       name[64];
    u32          arg;
    u8           data[];
    u8           result[];
};
```

`DeviceMetadata` starts small and grows as better filesystems are supported (phase 8, step 1 added `entryType` at its end, so `meta` says whether a name is a container; AT 6.3 `modified`):

```c
type DeviceMetadata {
    u32  size;      // read only
    bool canRead;   // read and write (setMeta)
    bool canWrite;  // read and write (setMeta)
    u32  entryType; // read only: an abi.DeviceEntryType value
    u32  modified;  // read only: when it was last written, in seconds since 1970 (0: not known)
};

type DeviceContainerEntry {
    string          name[64];
    u32             entryType;   // an abi.DeviceEntryType value
    DeviceMetadata  meta;
};
```

Putting `DeviceMetadata` in each `DeviceContainerEntry` is practical: both devices planned already have it in their directory entries, so `ls` needs no extra call per entry.

| Field | ThinServer (`FILE_LIST_RESP`, `FILE_STAT_RESP`) | FAT32 (a directory entry) |
|---|---|---|
| `name` | `name` (32 bytes until long names, 10.4) | The short name, or the long name if the driver reads them |
| `entryType` | `entry_type`: `FILE` is `DeviceEntryRegular`, `DIR` is `DeviceEntryContainer` | The directory attribute |
| `size` | `size_lo`, `size_hi`; 0 for a directory | The size field; 0 for a directory |
| `canRead` | Always true (the server only lists what it can read) | Always true |
| `canWrite` | `attr_flags` bit 0 (read-only) clear | The read-only attribute clear |

`setMeta` changes `canWrite` through ThinServer's `FILE_SETMETA` (step 7 of [10.4](network.md#104-what-particleman-asked-thinserver-for)) or the FAT32 read-only attribute; `canRead` can't be cleared on either device, so asking to clear it answers `DeviceErrUnsupported`. `size` is ignored by `setMeta`. Fields added later (times, first) go at the end, so a driver built against an older `DeviceMetadata` still fills in the fields it knows.

### 8.3 Proxy drivers

A driver can stand in front of another. ThinServer does four jobs; its driver can either show four entries itself, or be private (not in `/device`) behind four public proxy drivers. The notes leave both open; the first is less code, the second lets each job be replaced on its own (for example, time from NTP later). **Decided (PM-657):** the first: `thinsrv` shows its jobs as its top-level names (`files`, `clock`, `console`, later `net`); a proxy can still stand in front of one job when something needs to replace it.

---

## 9. Files, names and configuration

### 9.1 The namespace

| Path | What it is |
|---|---|
| `/boot` | The filesystem booted from (a mount of one of the devices below) |
| `/boot/work` | The user's directory, and default files from the OS |
| `/boot/PARTICLE.OS` | The OS image, at the root of the boot device |
| `/boot/prog` | Where user programs are searched for |
| `/boot/prog/mod` | User modules (mini programs) |
| `/boot/lib` | Libraries, found by the name a program imports (phase 9, PM-672); a program's own folder is searched first |
| `/boot/os` | OS files: OS modules (the shell, drivers, monitors), logs, configuration, `boot.cfg`, `boot.do` |
| `/boot/temp` | Temporary files, deleted at boot |
| `/boot/test` | The test programs, in the sim's boot tree only (PM-662) |
| `/boot/...`, anything else | Files from `firmware/particleman/boot/files` and your own `PM_BOOT_FILES` folder, in the sim's boot tree ([programs.md](programs.md#adding-files-to-the-boot-tree)) |
| `/device` | Loaded public drivers |
| `/device/thinsrv/files`, `/clock`, `/ui`, `/net` | ThinServer's four jobs |
| `/device/sd` | The SD card, if present |
| `/device/serial` | The board's serial port: the console (section [6.5](kernel.md#65-the-console)) |
| `/device/thinsrv/console` | ThinServer's console, once ThinServer has one |

Names: FAT32 is case-insensitive; ThinServer is case-sensitive. Everything ParticleMan ships is lower case. ThinServer lists names of up to 255 bytes when asked for long names (`THINS_LIST_FLAG_LONG_NAMES`, section [10.4](network.md#104-what-particleman-asked-thinserver-for)); `thinsrv.mod` always asks.

Search rules: a program in `/boot/prog` is run by its name without an extension; anywhere else it needs its path. `.prg` is a program, `.do` a shell script; of the same name, the program goes first ([shell.md](shell.md); phase 12, step 3).

As built (phase 8, step 1): the kernel resolves every path against the process's **current directory** into an absolute one, with no `.`, `..` or doubled `/`. A process starts in its parent's current directory; the kernel's, and so the shell's, is `/boot`. `PmCallChangeDir` and `PmCallGetDir` change and give it. The tree today:

| Path | What it is | Type |
|---|---|---|
| `/` | `boot`, `device` | container |
| `/boot/...` | ThinServer's files (the boot device) | as on the server |
| `/device` | `serial`, `thinsrv`, then each public driver loaded from `boot.cfg` (step 3) | container |
| `/device/serial` | The serial port: the console's device | a device (`DeviceEntryOther1`) |
| `/device/thinsrv` | `files`, `clock`, and `console` and `net` when the server has them (PM-657) | container |
| `/device/thinsrv/files/...` | ThinServer's files, as `/boot` | as on the server |
| `/device/thinsrv/clock` | The time, read as text: seconds since 1970 (UTC), a dot, milliseconds, a newline | regular |
| `/device/thinsrv/console` | ThinServer's console | a device |
| `/device/thinsrv/net` | `tcp` and `udp` (phase 12, step 6; PM-736) | container |
| `/device/thinsrv/net/tcp/HOST/PORT`, `/udp/HOST/PORT` | A connection to `HOST` (a name or an address), made by ThinServer's machine when it is opened | a device |
| `/device/<name>/...` | A loaded driver's files, `/device/ram` the RAM disk's (step 3) | as on the device |

The tree's own containers can be listed (`ls /device`), not changed. The serial port and ThinServer's console can't be opened yet: they are the kernel's console, which the shell's `console` command switches (step 2, `PmCallConsole`). `/device/thinsrv/ui` and `/net` come later, as does `/boot/temp`'s cleaning. `rmdir` refuses a directory that is any process's current directory (`DeviceErrInUse`), and the root of a device (`DeviceErrForbidden`). `make test-particleman-tree THINSRV=...` runs `prog_tree`, which lists the tree, reads the clock, and makes, renames, protects and deletes things on ThinServer.

### 9.2 `boot.cfg`

TOML, as the notes say. The notes' example isn't valid TOML (strings need quotes); it should read:

```toml
shell = "os/shell.mod"
drivers = [
    "os/thinsrv.mod",
    "os/ram.mod",
]

[env]
# environment variables to set
```

If the file is missing, those are the defaults. The kernel needs a TOML subset only: strings, integers, booleans, arrays of strings, and tables. There's no autodiscovery of drivers; the file lists them.

Paths are relative to `/boot`. Every module is `.mod` (604), so the notes' `thinsrv.drv` is `thinsrv.mod`; OS modules are in `os/` and user modules in `prog/mod/` (605).

As built (phase 7, step 3; `firmware/particleman/boot/boot.cfg` is the default file, with comments): the kernel reads up to 2,048 bytes of it. Its keys: `shell` (a path in quotes), `drivers` (an array of paths), `shell_restarts` (a number: how many times in a row the shell may end within 5 s of starting before the kernel gives up; 3 by default, 0 for never; PM-649), and the table `[env]`, whose keys are set in the environment (PM-648), a string as its text, a number or a boolean as written. `os/thinsrv.mod` in `drivers` is the driver built into the kernel; every other path is loaded once the file is read, in order (phase 8, step 3; section 8.1). The default file lists `os/ram.mod` too. `monitors` (an array of paths, at most 3; phase 12, step 1; PM-722) lists the monitors, started after the drivers and before the shell (modules.md, 7.6); the default file lists `os/log.mod`, and without the key, or without the file, there are none. Basic strings take `\n`, `\t`, `\\` and `\"`; comments start with `#`. A line the kernel can't use is reported with its number and skipped (`boot.cfg: line 11: bogus: not a key the kernel knows, ignored`), and the rest is still read. `[env]` sets its variables at each boot, over any of the same name.

### 9.3 `boot.do`

A script the shell runs once it has loaded, like `AUTOEXEC.BAT`. Its language is the shell's, so it should keep to what every shell understands.

As built (phase 7, step 4; `firmware/particleman/boot/boot.do` is the default): an OS-level initialization script, run once a boot: when the kernel starts the shell again it gives it `--restart`, and the shell skips it (PM-653). One command a line, as typed at the prompt; blank lines and lines starting with `#` are skipped, and tabs count as spaces. A program runs in the foreground and the script waits for it, unless the line starts with `&`. A line that fails (a program not found, a command's usage) is reported with its number, `boot.do: line 4: nosuch: not found`, and the next line runs (PM-654); a program's exit status isn't a failure. Up to 4,096 bytes are read. If the file is missing, the shell goes to its prompt. A per-user script, like `.profile`, may come later.
