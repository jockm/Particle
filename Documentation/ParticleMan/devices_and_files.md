# ParticleMan: Drivers, Devices and Files

Part of [Road to ParticleMan](../road_to_particleman.md). The driver table, its data structures, the device tree, the file namespace, and the boot configuration.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 8. Drivers and the device tree

### 8.1 The driver table

A driver is a library that exports this table, at these indices, in this order (from the notes):

| Index | Call | Arguments | Returns |
|---|---|---|---|
| 0 | `describe` | — | `DeviceDescription, DeviceErr` |
| 1 | `open` | `string name, bool create, DeviceEntryType type` | `DeviceHandle, DeviceErr` |
| 2 | `close` | `DeviceHandle` | `DeviceErr` |
| 3 | `read` | `DeviceHandle, u8 buffer[]` | `u32 read, DeviceErr` |
| 4 | `write` | `DeviceHandle, u8 buffer[]` | `u32 written, DeviceErr` |
| 5 | `position` | `DeviceHandle` | `u32 pos, DeviceErr` |
| 6 | `relocate` | `DeviceHandle, u32 position` | `u32 pos, DeviceErr` |
| 7 | `readEntry` | `DeviceHandle, DeviceContainerEntry entry` | `u32 read, DeviceErr` |
| 8 | `delete` | `string name` | `DeviceErr` |
| 9 | `rename` | `string name, string newName` | `DeviceErr` |
| 10 | `meta` | `string name` | `DeviceMetadata, DeviceErr` |
| 11 | `meta` | `DeviceHandle` | `DeviceMetadata, DeviceErr` |
| 12 | `setMeta` | `string name, DeviceMetadata` | `DeviceErr` |
| 13 | `special` | `DeviceSpecialArgs` | `u32 len, DeviceErr` |

Changes from the notes (607, agreed):

* `readentry` and `setmeta` are spelled `readEntry` and `setMeta`, so every name is camelCase (section [13.1](toolchain.md#131-names)).
* `read` takes no separate length: an Action array (slice) carries its own, so the length is the slice's.
* The two `meta` are an Action overload, so they need two indices (10 and 11).
* `mkdir` is `open` with `create` and a container type; `rmdir` is `delete` on a container.
* A call the device can't do returns `DeviceErrUnsupported` (new), so the table is always full; `describe`'s `can...` flags say in advance.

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

type DeviceHandle { u32 handleId; };

type DeviceDescription {
    string name;
    string description;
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
};

type DeviceSpecialArgs {
    u32          action;
    DeviceHandle handle;
    string       name;
    u32          arg;
    u8           data[];
    u8           result[];
};
```

`DeviceMetadata` starts small and grows as better filesystems are supported:

```c
type DeviceMetadata {
    u32  size;      // read only
    bool canRead;   // read and write (setMeta)
    bool canWrite;  // read and write (setMeta)
};

type DeviceContainerEntry {
    string          name;
    DeviceEntryType entryType;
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

A driver can stand in front of another. ThinServer does four jobs; its driver can either show four entries itself, or be private (not in `/device`) behind four public proxy drivers. The notes leave both open; the first is less code, the second lets each job be replaced on its own (for example, time from NTP later).

---

## 9. Files, names and configuration

### 9.1 The namespace

| Path | What it is |
|---|---|
| `/boot` | The filesystem booted from (a mount of one of the devices below) |
| `/boot/work` | The user's directory, and default files from the OS |
| `/boot/PARTICLE.OS` | The OS image, at the root of the boot device |
| `/boot/prog` | Where user programs are searched for |
| `/boot/prog/mod` | User modules and libraries |
| `/boot/os` | OS files: OS modules (the shell, drivers, monitors), logs, configuration, `boot.cfg`, `boot.do` |
| `/boot/temp` | Temporary files, deleted at boot |
| `/device` | Loaded public drivers |
| `/device/thinsrv/files`, `/clock`, `/ui`, `/net` | ThinServer's four jobs |
| `/device/sd` | The SD card, if present |
| `/device/serial` | The board's serial port: the console (section [6.5](kernel.md#65-the-console)) |
| `/device/thinsrv/console` | ThinServer's console, once ThinServer has one |

Names: FAT32 is case-insensitive; ThinServer is case-sensitive. Everything ParticleMan ships is lower case. ThinServer lists names of up to 255 bytes when asked for long names (`THINS_LIST_FLAG_LONG_NAMES`, section [10.4](network.md#104-what-particleman-asked-thinserver-for)); `thinsrv.mod` always asks.

Search rules: a program in `/boot/prog` is run by its name without an extension; anywhere else it needs its path. `.prg` is a program, `.do` a shell script.

### 9.2 `boot.cfg`

TOML, as the notes say. The notes' example isn't valid TOML (strings need quotes); it should read:

```toml
shell = "os/shell.mod"
drivers = [
    "os/thinsrv.mod",
]

[env]
# environment variables to set
```

If the file is missing, those are the defaults. The kernel needs a TOML subset only: strings, integers, booleans, arrays of strings, and tables. There's no autodiscovery of drivers; the file lists them.

Paths are relative to `/boot`. Every module is `.mod` (604), so the notes' `thinsrv.drv` is `thinsrv.mod`; OS modules are in `os/` and user modules in `prog/mod/` (605).

### 9.3 `boot.do`

A script the shell runs once it has loaded, like `AUTOEXEC.BAT`. Its language is the shell's, so it should keep to what every shell understands.
