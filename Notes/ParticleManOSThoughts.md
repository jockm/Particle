# ParticleMan the OS

## Background
ParticleMan is the name of a "molecule" of Particle cores, the organization is very similar to the MicroRISC4 Node->Cluster->MegaCluster structure (see Road To Pocket Supercomputer in the MicroRISC4 project).  

It is also the name of the operating system that runs on groups of Particle Cores that aren't a part of a Parcore Molecule.

## Architecture

Core 0 has a small bootloader allowing the core to boot from SD Card, Ethernet (see Thin Server), etc. Every other core is loaded with a stub program that can send and recieve ParticleMan syscalls over fifos, and load code into memory and trigger it's execution.

### Bootloader/StubOS

The bootloader (aka StubOS) contains the minimum it takes to boot.  It can be compiled with support for SDCard, ThinServer, or other storage devices. It will boot to a prompt that allows entering configuration information, or the device to boot from.  This prompt has a brief timeout (1-2 seconds) unless the user interrupts the boot process by pressing enter when the prompt appears, at which point operation pauses until the boot command is given.  This prompt can respond to a small number of commands:

- `help` or `?` which will print a brief help message and command list
- `set` followed by a {key}={value} couplet
- `env` followed by {key} which will show the value of the key, if no {key} is present then it will list all available keys
- `list` which lists all devices names the StubOS knows of (discoverable, if StubOS supports discovery; hardcoded otherwise)
- `boot` followed by {device name}, which will attempt to boot off of that device.  If no {device name} is present then it will attempt to boot from the default device

#### variables

- `bootdev` -- the default boot device
- `ip` -- the IP address of the thin server

#### Post Stub OS boot sequence

StubOS will attempt to load the file `PARTICLE.OS` from the device.  If it is not present, then an error is printed and StubOS returns to the user prompt.  If it is then it loads it into memory (starting at `BOOTPOINT`), checks that it starts with the FOURCC of "PART" and then transfers control to `BOOTPOINT + 4` 

At this point it could be any OS, ParticleMan, Minix, etc; but the rest of this document will assume it is ParticleMan.

## Memory Map
TBD

## ParticleMan


### Filestructure

*NOTE: SD Filesystems will be FAT32 for the moment and is case insensative, Thin Server supports longer filenames and is case sensative.  I have tried to be consistant with lowercase names, but may have missed some*

- `boot` — the filesystem we booted from
    - `work` - The user directory, and default files from the OS
    - `prog` — The default search location for user programs
    - `os` — OS related files, logs, config files, etc
        - `boot.do` — If present at boot time, the shell executes this script when it loads
        - `boot.cfg` — If present this file describes what shell to use, what drivers to load, etc
    - `temp` — Temporary files, deleted at boot time
- `device` — Loaded decice drivers are listed here.  The following are a standard set to assume
    - `thinsrv` — Thin Server
        - `clock` — Time serives
        - `files` - File Server
        - `ui` — UI
        - `net` — Network proxy
    - `sd` — The SD Card if presnet


Search rules:
    - The default search location for user programs is /boot/prog
		- files that end with .prg are binary programs
		- files that end with .do are scripts executed by the shell
		
Programs in /boot/Prog can be invoked without the extension, programs located anywhere else need to be fully qualified.  

### boot.do

A shell script that (much like `AUTOEXEC.BAT` in MS-DOS) is run at boot time, just after the shell is loaded, the scripting language is dependant on the shell in question.  It is suggested that this file follow the least common denominator of features in all shells available, or care is made that is is always updated when the shell is changed.

### boot.cfg

The configuation file is a [TOML](https://toml.io/en/) file that describes the drivers to be loaded, what environment variable must be set, and what the default shell is.  If it is missing the assumed defaults mimic this example:

```toml
shell = os/shell.mod
drivers = [
    os/thinsrv.drv
]

[env]
# whatever environment variables you want to set
```
***NOTE** The ip address of the server will either be the default baked in to the os, or set at the boot prompt.  In the fullness of time the bootloader will do a broadcast ping to discover it's ip.*

#### Autodiscovery

We don't have it.  It would be nice if we did, maybe one day we will.  In the meantime this file must enumerate what the shell is, what drivers to load, etc



### Modules

Unlike Mr OS where the shell is built in to the OS, we want to to use our newly acquired position independent code and data features to introduce a new feature: Modules.  Modules are self relocatable code block that the OS can load as pseudo processes and extend functionality, or provide user replaceable features without recompiling the core OS.  Modules have the extension `.mod` and live in the `prog/mod` folder.  In the case of the default shell it will be called `shell.mod`

Modules will fit a few niches in the ParticleMan OS: "Mini Programs", Monitors, and Drivers, and more broadly as something akin to DLLs.

#### Mini Programs

The OS shell is a prime example of a mini program.  It needs to run tightly coupled with the OS, and not just put in another core, but we don't want to recompile the core OS every time we want to modify the shell, or use a different shell.  In fact the OS should look at a configuration file to see what shell module to load.

Mini programs have a fixed entry point to a "mini main" function and it runs like an autonomous program inside the OS.  While the shell would normally never quit, mini programs can simply do a return to signal they have completed.  Thus a miniprogram could exist to run periodic tasks — cleaning temp files as an example — in an internal `cron` like facility.

The OS can then implement cooperative or preemptive task switching to multitask mini programs inside the OS.


#### Monotors

Monitors are akin to *nix daemons Window's services (background process that runs without direct user control).  They are limited in size and run inside they OS, so they would be reserved for the most essential tasks, and larger tasks that require isolation would run on a separate core, potentially communicating with a monitor inside the OS.

#### Dynamic Libraries
Eventually the system needs it's own MMU and linking loader, but in the short to medium term modules will fall into the role of Dynamic Libraries.  Written like normal code, they begin with a hidden dispatch stub and function table.  So a call to `MyFunc` in a library, would translate to a call to the library's dispatch function, with the first parameter being the index of `MyFunc` and the arguments as normal. The dispatch function will perform sanity checks to make sure the index is in range, and then most likely use a table jump to the code in question. The compiler would do as much as possible to make this process transparent and unlikely to break.

#### Drivers 

Drivers modules designed for interfacing with hardware new storage types, etc, or higher level functions like filesystems.  Drivers are a subset of DLL (see above) that respond to a fixed set of entry points:

| Call        | Args                                             | Returns                       | Description                       |
| ----------- | ------------------------------------------------ | ----------------------------- | --------------------------------- |
| `describe`  | None                                             | DeviceDescription, DeviceErr` | Get information about this device |
| `open`      | `string name, bool create, DeviceEntryType type` | `DeviceHandle, DeviceErr`     | Open the device/entry on device.  |
| `close`     | `DeviceHandle`                                   | `DeviceErr`                   | Closes session with device/entry  |
| `read`      | `DeviceHandle, u8 Buffer[], Len`                 | `bytes read, DeviceErr`       | Reads data from device/entry      |
| `write`     | `DeviceHandle, u8 Buffer[]`                      | `bytes written, DeviceErr`    | Writes data to device/entry       |
| `position`  | `DeviceHandle handle`                            | `u32 pos, DeviceErr`          | Gets position in device/entry     |
| `relocate`  | `DeviceHandle handle, u32 position`              | `u32 pos, DeviceErr`          | Changles position in entry        |
| `readentry` | `DeviceHandle, ContainerEntry entry`             | `bytes read, DeviceErr`       | Reads entry info from container   |
| `delete`    | `string name`                                    | `DeviceErr`                   | Deletes device entry              |
| `rename`    | `string name, string newName`                    | `DeviceErr`                   | Renames device entry              |
| `meta`      | `string name`                                    | `DeviceMetadata, DeviceErr`   | Get metadata.                     |
| `meta`      | `DeviceHandle handle`                            | `DeviceMetadata, DeviceErr`   | Get metadata for handle           |
| `setmeta`   | `string name, DeviceMetadata`                    | `DeviceErr`                   | Set metadata                      |
| `special`   | `DeviceSpecialArgs args`                         | `Len, DeviceErr`              | Device Specific Action            |

##### Data Structures
```c
enum DeviceEntryType {
    DeviceEntryRegular,
    DeviceEntryContinaer,
    DeviceEntryOther1,
    DeviceEntryOther2,
    DeviceEntryOther3,
    DeviceEntryOther4,
    DeviceEntryOther5,
    DeviceEntryOther6,
    DeviceEntryOther7,
    DeviceEntryOther8,
    DeviceEntryOther9,
    DeviceEntryOther10,
}

enum DeviceErr {
    DeviceErrNone,
    DeviceErrExists,
    DeviceErrContainer,
    DeviceErrReadOnly,
    DeviceErrForbidden,
    DeviceErrorFailed,
    DeviceErrHWError,
    DeviceErrIntError,
    DeviceErrOther,
}
```

**Open**
```c
type DeviceHandle {
    u32 handleId;

}

type DeviceDescription {
    string name;
    string description;
    bool isPublic;
    bool isBlocking;
    bool canCreate;
    bool canCreateContainers;
    bool canDelete
    bool canDeleteContainers;
    bool canRename;
    bool canRenameContainers;
    bool canGetMeta;
    bool canSetMeta;
}

type DeviceSpecialArgs {
    u32          action;
    DeviceHandle handle;
    string       name;
    u32          arg;
    u8           data[];
    u8           result[]
}

type DeviceMetadata {
    u32 size; // Read only
    bool canRead; // Read/Write
    bool canWrite; // Read/Write
}

type DeviceContainerEntry {
    string name;


```

Drivers can be proxies for other drivers.  For example [ThinServer](https://github.com/jockm/ThinServer) handles UI, Filesystem, Clock, and Network proxy; which is a lot of jobs. The driver might choose to make the pseudo entries `fileserver`, `ui`, `clock`, and `net`, or the ThinService device could choose not to be public (and show up in the device tree), and have four proxy drivers instead.



#### The Shell
`shell.mod` will be a small unix/dos like shell that supports a handful of built in commands, as well as features that facilitate shell scripts.

At minimum the shell needs to support:
- launching programs
- launching scripts
- IO redirection

In the fullness of time it needs to support
- Sequential pipelines
- Parallel pipelines (one per core)
- Scripting constructs (expressions, if/else/endif, while/loop)

The shell supports the following built in commands (see Mr OS for precident on how they work):

| Command | Description|
| -----------------------  | --------------------------------------------------------------------------------------------- |
| `{program name} [args]`  | launches the program or script with the command line args supplied in the foreground          |
| `&{program name} [args]` | launches the program or script with the command line args supplied in the background          |
| `help`                   | Print the built-in command summary                                                            |
| `?`                      | Same as `help`                                                                                |
| `ps`                     | List all core slots (`PID`, `STATE`, `NAME`, plus `[FG]` / `[OUT]` badges)                    |
| `fg <pid>`               | Attach running worker `pid` to foreground (exclusive output + keyboard input)                 |
| `fg --fgoutput <pid>`    | Enable console output for `pid` without taking shell keyboard input or muting other cores     |
| `bg <pid>`               | Mute console output for `pid` (and release foreground input if attached)                      |
| `kill <pid>`             | Terminate worker `pid` via Trap 14, close its FDs, and free its core                          |
| `pwd`                    | Print Core 0's current working directory path                                                 |
| `ls [dir]`               | List directory entries (`<DIR>` tag + filenames)                                              |
| `pwd`                    | Print Core 0's current working directory path                                                 |
| `cd [dir]`               | Change Core 0's CWD (absolute, relative, `.`, `..`; no arg returns to `/`)                    |
| `mkdir <dir>`            | Create a new subdirectory (supports nested paths)                                             |
| `rmdir <dir>`            | Remove an empty subdirectory (fails if non-empty or in use as any core's CWD)                 |
| `cat <file>`             | Stream file contents to console (normalizing `\n` to `\r\n`)                                  |
| `stat <path>`            | Show entry name, byte size, attributes, etc                                                   |
| `write <file> <text>`    | Create or overwrite `<file>` with `<text>` followed by `\n`                                   |
| `append <file> <text>`   | Append `<text>\n` to `<file>` (creating it if it does not exist)                              |
| `cp <src> <dst>`         | Copy file `<src>` to `<dst>` across directories or cluster chains                             |
| `mv <src> <dst>`         | Rename or move file/directory `<src>` to `<dst>` (updates `..` on dir move)                   |
| `rm <file>`              | Delete a file                                                                                 |
| `echo <text>`            | Print `<text>` to console                                                                     |
| `set <name> <value>      | Set's environment variable {name} to {value}                                                  |
| `env [name]              | Prints the value of environement variable {name} if present, all environment variables if not |
| `clear`                  | Clear terminal screen and home cursor (`ESC[2J ESC[H`)                                        |



	

	