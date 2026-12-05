# Proposal: ThinServer Additions for ParticleMan

**Status:** Steps 1–8 implemented in ThinServer `8fe939b` (4 December 2026), with tests passing. Then, from the Particle side at that team's request: three reliability fixes (retries answered with the cached reply, `SESSION_OPEN` starting a new sequence space, reopening a session closing its old files), 11 tests of the error paths, and the protocol document updated to match (`d45e3e9`); then a network thread of its own, so requests are answered as they arrive rather than once per window frame, with a loopback test. Steps 9 and 10 have their message numbers reserved (`0x70`–`0x76`, `0x80`–`0x83`); their design is still to come. Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer), as described in its `docs/ARCHITECTURE_AND_PROTOCOL.md` (protocol version 1).
**Needed by:** ParticleMan, the OS for groups of Particle cores ([Road to ParticleMan](../../road_to_particleman.md)).

## 1. Summary

ParticleMan reaches files through a driver with a fixed table of calls: open, close, read, write, delete, rename, directory listing, metadata and so on. On the Pano G2, which has no storage of its own, that driver is ThinServer. ThinServer's file messages today cover open, close, stat, read, write and listing. ParticleMan also needs to delete, rename and create directories, to get the time of day, to list long names, and later to find the server, proxy network connections, and show a serial console.

This proposal adds them in the same style as the existing protocol: unsigned little-endian fields, 16-bit aligned, every number a named constant, and nothing that breaks an existing client.

## 2. Order of work

| Step | Addition | Section |
|---|---|---|
| 1 | Capability bits in `SESSION_OPEN_RESP`, and the new error codes | 3, 4 |
| 2 | `FILE_DELETE` | 5.1 |
| 3 | `FILE_RENAME` | 5.2 |
| 4 | `DIR_CREATE` | 5.3 |
| 5 | `TIME_GET` | 6 |
| 6 | Long names in `FILE_LIST` | 5.4 |
| 7 | `FILE_SETMETA`, and modification times in `FILE_STAT_RESP` | 5.5 |
| 8 | `SERVER_HELLO` (discovery) | 7 |
| 9 | Network proxy (requirements only) | 8 |
| 10 | Serial console (requirements only) | 9 |

Steps 2–4 are what ParticleMan's shell needs first (`rm`, `rmdir`, `mv`, `mkdir`). Time comes before long names and metadata because ParticleMan's clock device depends on it, and the other two are refinements. Steps 9 and 10 are listed so their opcode ranges are kept free; their design comes later.

## 3. Finding out what a server supports

A client must work with a server that has none of this. Two things make that possible:

* **Today's behaviour, kept.** An unknown message type is answered with `THINS_ERR_UNSUPPORTED_MSG`, and an unknown `FILE_LIST` flag is rejected. A client that gets either falls back.
* **Capability bits, new.** `THINS_MSG_SESSION_OPEN_RESP` has a `reserved (u16)` field, sent as 0 today. It becomes `capabilities (u16)`. A server that sends 0 supports none of this proposal, so old servers already give the right answer.

| Bit | Constant | Means the server supports |
|---|---|---|
| 0 | `THINS_CAP_FILE_OPS` | `FILE_DELETE`, `FILE_RENAME`, `DIR_CREATE` |
| 1 | `THINS_CAP_TIME` | `TIME_GET` |
| 2 | `THINS_CAP_LONG_NAMES` | The `LONG_NAMES` listing flag |
| 3 | `THINS_CAP_META` | `FILE_SETMETA`, and modification times in `FILE_STAT_RESP` |
| 4 | `THINS_CAP_HELLO` | `SERVER_HELLO` |
| 5 | `THINS_CAP_NET_PROXY` | The network proxy (section 8) |
| 6 | `THINS_CAP_CONSOLE` | The serial console (section 9) |
| 7–15 | | Reserved, 0 |

## 4. New error codes

The existing codes end at `THINS_ERR_IO_ERROR` (12).

| Code | Constant | Meaning |
|---|---|---|
| 13 | `THINS_ERR_EXISTS` | The target already exists |
| 14 | `THINS_ERR_NOT_EMPTY` | A directory to delete is not empty |
| 15 | `THINS_ERR_IN_USE` | A file to delete or rename is open in some session |
| 16 | `THINS_ERR_WRONG_TYPE` | A file was given where a directory is needed, or the other way round |

A read-only server (`read_only` in its policy) answers every changing request with `THINS_ERR_ACCESS_DENIED`, as `open` for writing and `write` do today.

## 5. File operations

All paths follow the existing rules: relative to the sandbox root, at most `THINS_MAX_PATH_BYTES` (256), with absolute paths and `..` rejected as `THINS_ERR_ACCESS_DENIED`. The sandbox root itself can't be deleted, renamed or created.

The three operations below have no data to return, so each is answered with `THINS_MSG_ACK` (`0x15`) with `IS_REPLY` set and `status` `THINS_OK`, or with `THINS_MSG_ERROR` (`0x16`) and the error code, echoing the request's `session_id` and `seq`. That is how `FILE_CLOSE` is answered today, so it needs no new reply types and leaves the rest of `0x4B`–`0x4F` free.

All three are idempotent under retry in the way that matters: a retried `FILE_DELETE` that finds nothing answers `THINS_ERR_NOT_FOUND`, and the client treats `NOT_FOUND` after a retry of its own delete as success. The server's existing duplicate suppression per `(ip, session_id)` and `seq` already covers most retries.

### 5.1 `THINS_MSG_FILE_DELETE` (`0x4B`)

Payload: `delete_flags (u16)`, `path_len (u16)`, `path[align2(path_len)]`.

| Flag | Constant | Meaning |
|---|---|---|
| `1 << 0` | `THINS_DELETE_DIR` | The path must be a directory (else `WRONG_TYPE`). Without it, it must be a file (else `WRONG_TYPE`) |

* A directory is deleted only if empty (else `NOT_EMPTY`).
* A file open in any session is not deleted (`IN_USE`). Unix hosts would allow it, but FAT32 and ParticleMan's own rules don't, and the same answer on every host keeps clients simple.

### 5.2 `THINS_MSG_FILE_RENAME` (`0x4C`)

Payload: `rename_flags (u16)`, `from_len (u16)`, `to_len (u16)`, `reserved (u16)`, `from[align2(from_len)]`, `to[align2(to_len)]`.

| Flag | Constant | Meaning |
|---|---|---|
| `1 << 0` | `THINS_RENAME_REPLACE` | If `to` is an existing file, replace it. Without it, an existing `to` gives `EXISTS`. A directory is never replaced |

* Renames files and directories, within a directory or into another one (a move). The new parent must exist (`NOT_FOUND`).
* A file open in any session isn't renamed (`IN_USE`), for the same reason as delete.
* A directory can't be moved into itself or below itself (`ACCESS_DENIED`).

### 5.3 `THINS_MSG_DIR_CREATE` (`0x4D`)

Payload: `dir_flags (u16)`, `path_len (u16)`, `path[align2(path_len)]`.

| Flag | Constant | Meaning |
|---|---|---|
| `1 << 0` | `THINS_DIR_PARENTS` | Create missing parent directories too (as `mkdir -p`) |

* An existing directory gives `EXISTS`; with `PARENTS`, an existing directory is success. An existing file of that name is `WRONG_TYPE`.

### 5.4 Long names in `FILE_LIST` (a flag, not a message)

Today a listing entry is a fixed 40 bytes with a 32-byte name, so longer names are cut. A new listing flag asks for entries that carry the whole name:

| Flag | Constant | Meaning |
|---|---|---|
| `1 << 2` | `THINS_LIST_FLAG_LONG_NAMES` | Entries in the reply are variable length |

With the flag, each entry in `FILE_LIST_RESP` is: `entry_type (u16)`, `attr_flags (u16)`, `size_lo (u16)`, `size_hi (u16)`, `name_len (u16)`, `name[align2(name_len)]`, with names up to `THINS_MAX_NAME_BYTES` (255). The server puts as many entries as fit in `THINS_MAX_PAYLOAD_BYTES` (and no more than `max_entries`), and `next_idx` and `HAS_MORE` work as today. Without the flag, nothing changes.

### 5.5 `THINS_MSG_FILE_SETMETA` (`0x4E`) and times

Payload: `meta_mask (u16)`, `attr_flags (u16)`, `mtime_lo (u16)`, `mtime_hi (u16)`, `path_len (u16)`, `path[align2(path_len)]`.

| `meta_mask` bit | Sets |
|---|---|
| `1 << 0` | `attr_flags` (today only bit 0, read-only) |
| `1 << 1` | The modification time, in seconds since 1970-01-01 UTC |

Answered with `ACK` or `ERROR`. A host that can't set a field answers `ACCESS_DENIED` and changes nothing.

When `THINS_CAP_META` is set, `FILE_STAT_RESP` gains two fields after its existing four: `mtime_lo (u16)`, `mtime_hi (u16)`. Clients must accept a payload longer than the fields they know, which is the rule this relies on; it should be written into the protocol document.

`0x4F` stays free.

## 6. Time: `THINS_MSG_TIME_GET` (`0x50`) and `THINS_MSG_TIME_GET_RESP` (`0x51`)

A new group, `0x50`–`0x5F`, for time.

`TIME_GET` has an empty payload. It is answered without an open session (any `session_id`, including 0), since a boot loader may want the time before it opens one; the IP allowlist still applies.

`TIME_GET_RESP` payload:

| Field | Type | Meaning |
|---|---|---|
| `secs_lo`, `secs_hi` | `u16`, `u16` | Seconds since 1970-01-01 00:00:00 UTC (unsigned 32-bit: good until 2106) |
| `millis` | `u16` | Milliseconds, 0–999 |
| `tz_west` | `u16` | 1 if the host's zone is west of UTC, 0 if east or UTC |
| `tz_minutes` | `u16` | The size of the host's offset from UTC, in minutes |
| `dst` | `u16` | 1 if the offset includes daylight saving time |

The offset is split into a direction and a size because every field in the protocol is unsigned. A client that wants better than round-trip accuracy can take half the round trip as the delay.

## 7. Discovery: `THINS_MSG_SERVER_HELLO` (`0x01`) and `THINS_MSG_SERVER_HELLO_RESP` (`0x02`)

A new group, `0x00`–`0x0F`, for messages that aren't about a session.

A client that doesn't know the server's address broadcasts `SERVER_HELLO` to `255.255.255.255` on the server's port (9000 by default), with `session_id` 0 and an empty payload. A server answers only if the sender's address is on its allowlist (anything else is dropped silently, as today), straight to the sender:

| Field | Type | Meaning |
|---|---|---|
| `proto_ver` | `u16` | `THINS_PROTO_VER` |
| `capabilities` | `u16` | As in section 3 |
| `port` | `u16` | The port to use for sessions (usually the same) |
| `name_len` | `u16` | Then `name[align2(name_len)]`: a human-readable server name, up to 64 bytes |

More than one server may answer; the client takes the first, or lets the user choose by name.

## 8. Network proxy (requirements only)

Group `0x70`–`0x7F`, kept for this. ParticleMan wants a board without a full TCP stack to open connections through the host. Requirements for the design:

* TCP and UDP connections, opened by host name or address and port, as handles owned by a session and closed with it.
* Byte streams with explicit offsets (as file reads and writes have), so retries over UDP stay safe and ordered.
* Policy: which destinations a session may reach, in the server's configuration; nothing allowed by default.
* Flow control within one datagram's payload per message.

## 9. Serial console (requirements only)

A group is to be chosen (`0x80`–`0x8F` is free). ParticleMan's console is the board's serial port today. Later its kernel wants a console on ThinServer too, owned by the kernel's session, so the user can switch the primary console between the serial port and ThinServer. Requirements for the design:

* A terminal: a byte stream each way, with ANSI escape sequences for cursor movement, clearing and colour (the subset ParticleMan's shell uses).
* Keyboard input sent as bytes, in order, including control keys (Ctrl-C, Ctrl-Z) and arrow keys as escape sequences.
* Reliable and ordered in both directions (sequence numbers and `ACK_REQ`, as the rest of the protocol).
* At most one console per session; it can be a tab of the session's window or a window of its own.

## 10. Constants to add

```rust
// Messages
pub const THINS_MSG_SERVER_HELLO: u8 = 0x01;
pub const THINS_MSG_SERVER_HELLO_RESP: u8 = 0x02;
pub const THINS_MSG_FILE_DELETE: u8 = 0x4B;
pub const THINS_MSG_FILE_RENAME: u8 = 0x4C;
pub const THINS_MSG_DIR_CREATE: u8 = 0x4D;
pub const THINS_MSG_FILE_SETMETA: u8 = 0x4E;
pub const THINS_MSG_TIME_GET: u8 = 0x50;
pub const THINS_MSG_TIME_GET_RESP: u8 = 0x51;

// Capabilities (SESSION_OPEN_RESP, SERVER_HELLO_RESP)
pub const THINS_CAP_FILE_OPS: u16 = 1 << 0;
pub const THINS_CAP_TIME: u16 = 1 << 1;
pub const THINS_CAP_LONG_NAMES: u16 = 1 << 2;
pub const THINS_CAP_META: u16 = 1 << 3;
pub const THINS_CAP_HELLO: u16 = 1 << 4;
pub const THINS_CAP_NET_PROXY: u16 = 1 << 5;
pub const THINS_CAP_CONSOLE: u16 = 1 << 6;

// Errors
pub const THINS_ERR_EXISTS: u16 = 13;
pub const THINS_ERR_NOT_EMPTY: u16 = 14;
pub const THINS_ERR_IN_USE: u16 = 15;
pub const THINS_ERR_WRONG_TYPE: u16 = 16;

// Flags
pub const THINS_DELETE_DIR: u16 = 1 << 0;
pub const THINS_RENAME_REPLACE: u16 = 1 << 0;
pub const THINS_DIR_PARENTS: u16 = 1 << 0;
pub const THINS_LIST_FLAG_LONG_NAMES: u16 = 1 << 2;
pub const THINS_META_ATTR: u16 = 1 << 0;
pub const THINS_META_MTIME: u16 = 1 << 1;

// Sizes
pub const THINS_MAX_NAME_BYTES: usize = 255;
pub const THINS_MAX_SERVER_NAME_BYTES: usize = 64;
```

## 11. Tests

In the style of `tests/wire_and_policy.rs`, for each step:

* Encoding and decoding of every new message, including odd-length paths and names (padding).
* Every error code each message can give, and the read-only policy.
* Paths outside the sandbox, and the sandbox root, refused for every new message.
* Delete and rename refused while a file is open in another session; allowed after it is closed.
* A retried delete or rename (same `seq`) suppressed as a duplicate.
* `FILE_LIST` with `LONG_NAMES`: a page full to the payload limit, names of 255 bytes, and paging across `next_idx`; without the flag, byte-for-byte as today.
* `SESSION_OPEN_RESP` capabilities matching what the server supports.
* `TIME_GET` with no session open; `SERVER_HELLO` from an address not on the allowlist gets no answer.

## 12. Questions for the ThinServer team

Answered by the implementation (`8fe939b`):

1. Yes: the new requests are answered with `ACK` and `ERROR`.
2. Yes: a file open in any session blocks delete and rename on every host.
3. Yes: the rule is in the protocol document ("Forward-Compatible Trailing Bytes", section 1), and `FILE_STAT_RESP` now always carries the modification time.
4. Yes: `TIME_GET` and `SERVER_HELLO` are answered with `session_id` 0.

The questions as asked:

1. Is answering the new requests with `ACK` and `ERROR`, as `FILE_CLOSE` is, rather than with new reply types, in keeping with the protocol's design?
2. Should a file open in another session block delete and rename on every host, as proposed, or only where the host requires it?
3. Is the rule that clients accept longer payloads than they know (section 5.5) acceptable as a general rule of the protocol?
4. Should `TIME_GET` and `SERVER_HELLO` really be answered without a session?
