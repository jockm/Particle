# ParticleMan: ThinServer and the I/O Core

Part of [ParticleMan](README.md). What ThinServer provides, how ParticleMan uses it, and the I/O core that carries its datagrams.

Sections are numbered across all the ParticleMan documents, so a number such as 6.5 names one place. A number in brackets such as (601) is a decision, listed in the overview.

---

## 10. ThinServer

### 10.1 What it gives today

* IPv4 UDP, port 9000 by default; datagrams of at most 1,024 bytes of payload, with a 12-byte header (version, message type, flags, `session_id`, `seq`, payload length, status).
* An IP allowlist; sessions with idle leases (`SESSION_PING` refreshes one).
* Reliability: `ACK_REQ` makes the receiver send `ACK`; the sender retries; duplicates are suppressed per IP and session.
* Discovery (`0x01`, `0x02`): a broadcast `SERVER_HELLO`, answered only to allowed addresses, with the server's name, port and capabilities.
* Files (`0x40`–`0x4E`): open, close, stat (with the modification time), read and write at an explicit offset (so retries are safe), a paginated directory list (with long names on request), delete, rename, make a directory, and set attributes and times. Paths are relative to a sandbox root. A file open in any session can't be deleted or renamed (`THINS_ERR_IN_USE`).
* Time (`0x50`, `0x51`): seconds since 1970 (UTC), milliseconds, and the host's time zone; answered without a session.
* Capability bits in `SESSION_OPEN_RESP` and `SERVER_HELLO_RESP` say which of these a server has.
* UI (`0x10`–`0x3F`): one window per session, tabs, display lists of neutral elements (label, button, toggle, choice, gauge, slider, input, divider, group, log), and events back to the session.
* Every field is unsigned, little-endian, and 16-bit aligned, which suits Particle as well as a 16-bit core.

### 10.2 Who does what

| Layer | Runs on | Does |
|---|---|---|
| Ethernet, ARP, IPv4, UDP | The I/O core | Frames in and out, checksums, ARP, one UDP endpoint per user (core 0, later workers) |
| ThinServer protocol | Core 0, in `thinsrv.mod` | Sessions, sequence numbers, `ACK` and retries, handles, the mapping to the driver table |
| UI elements | The process, through the OS | Display lists built by the program, sent through core 0 |

The ThinServer protocol runs in core 0 (598), keeping the I/O core a plain datagram service that the SD card's build doesn't need at all.

### 10.3 Sessions

A session is a window and a set of file handles. Session `1 + core number`: the kernel is session 1, for its own files and any windows its modules show; worker *n* is session *n* + 1, with its own window. The kernel's session is not the console: the console is the serial port (609, section [6.5](kernel.md#65-the-console)). When a process ends, the kernel closes its session, which closes its window and files on the server too.

**As decided (639):** every program's files go through the kernel's session, 1, and the kernel closes a program's files when it ends. A program gets a session of its own, and its window, only when it shows a window (phase 8), so a program that only reads files opens none.

**As built (phase 8, step 4; PM-663 to 666).** A process's window is a terminal (ThinServer's console, `THINS_CAP_CONSOLE`) on session 1 + its process id: worker 2's is session 3, task 17's session 18. The kernel opens it (`SESSION_OPEN`, titled by the program's name, then `CONSOLE_ATTACH` with a reset) when the program asks (`PmCallWindow`, `particleman.window(title)`) or the shell runs it with `run --window` (`PmRunWindow`, PM-664); workers have no network of their own, so the kernel talks to ThinServer for every window, through the same driver. Files still go through the kernel's session (639). The kernel pings each window it keeps, with its own. In ThinServer's own window, a session's terminal opens with its "80x25 Console" button.

* **Its writes and reads** go to the window and never to the console, each newline as CR LF; its reads are echoed there unless it is in raw mode. It is never the console's foreground (PM-666), and nothing mutes it. Ctrl-C at the console stops it too while the console's owner, such as the shell, waits for it (PM-763).
* **Keys typed in it** are its own: Ctrl-C and Ctrl-\ there stop it, as at the console (PM-666). Each `CONSOLE_RX` is acknowledged, and one sent again dropped, per session.
* **When it ends** (PM-665) the window says `[ended: exit 0x...]` and stays open, so its output can still be read: until the person closes it, or the next program with a window on the same process id reuses the session (`SESSION_OPEN` starts it afresh). A program may close its window itself first (`PmCallWindowClose`, `ui.close()`; PM-707): `uimand`, `uimon` and `counter` do at their Quit, so a window of widgets doesn't outlast its program. For the same reason, a window with widgets closes when its program is stopped by Ctrl-C or `kill` (PM-765); a window with only text stays.
* **Closing it** (ThinServer's `UI_EVT` `WINDOW_CLOSE`, acknowledged) closes the session. If its program still runs, the kernel asks it to stop, as a terminal that goes away stops what runs in it, and says so on the console (`worker 2: its window was closed, so it is asked to stop`). A window whose ping goes unanswered is taken as closed too.
* Without a terminal on the server, `PmCallWindow` answers `DeviceErrUnsupported`, and `run --window` runs the program on the console, saying why.

`make test-particleman-window THINSRV=...` checks all of it through a relay that plays the person at the windows (`apps/particleman/shell/window_test.py`); it is skipped with a thinsrv that has no terminal.

**Widgets (phase 8, step 5; PM-667 to 670).** A program puts widgets in its window's tabs with the `ui` package (`lib/particleman/ui`; [programs.md](programs.md#widgets)), which builds ThinServer's tab, display-list and element messages itself (PM-670). Each goes through one OS call, `PmCallUi` (R2 the message type): the kernel checks it is one of those (`0x18` to `0x24`) and fits in 1,024 bytes, opens the caller's window if it has none (PM-669; its terminal too), and sends it on the caller's session with `ACK_REQ`. The window's events (`UI_EVT`: click, change, submit, tab select) are acknowledged and kept for it, four at most, the oldest dropped; `PmCallUiEvent` gives the oldest as ThinServer sent it, waiting for one with `PmUiWait` (PM-668; Ctrl-C ends the wait). `WINDOW_CLOSE` is the kernel's, as above. ThinServer acknowledges a message before applying it, so an error in applying it isn't seen: the package checks what the server would refuse (proposal 11, [10.4](#104-what-particleman-asked-thinserver-for)). The window test runs `counter` and plays the person at its widgets.

**When the server forgets the kernel's session (phase 9).** The kernel pings its session every 40 ticks (2 s; it was 200, 10 s). In psim a tick is simulated time, which runs several times slower than the server's clock, so a sim left at its prompt for a minute or more could outlast the server's 60 s lease: the server forgot the session, and every file call then failed (`error 7`, then "the device didn't answer"), which is what was seen twice in `make particleman-sim`. Now, when a request on the kernel's session is answered `NO_SESSION`, the driver opens the session again (and the console on it, if it was there) and sends the request again, once, and the kernel says so on the console (`thinsrv: the server had forgotten the kernel's session; it is open again (files open before are closed)`). The files open before are gone on the server, so the driver refuses their handles from then on: a handle carries the session's generation. `NO_SESSION` is now `DeviceErrHWError` and `QUOTA_EXCEEDED` `DeviceErrFull`; any other status the driver doesn't know is named on the console (`thinsrv: the server answered status N, which the driver doesn't know; taken as failed`). The window test checks it: its relay makes the server forget the session, and `ls` still works.

**Keeping windows open (PM-637).** thinsrv closes a session that has been idle for `session_idle_timeout_ms` (60 seconds by default). Each window keeps itself alive: the kernel pings its own session (the console's) on the I/O core's tick (`PmNotifyKindTick`, until the per-core timer, 410); a program with a window of its own keeps that one alive itself.

### 10.4 What ParticleMan asked ThinServer for

ThinServer belongs to another team, so what ParticleMan needed was written as a proposal for them: [ThinServer Additions for ParticleMan](../Proposals/Completed/ThinServerForParticleMan.md). They built steps 1–8 (ThinServer `8fe939b`, 4 December 2026). At their request, the Particle side then made three further changes in ThinServer:

* **Reliability fixes** (`d45e3e9`): a retried request gets its original reply again; `SESSION_OPEN` starts a new sequence space, so a board that resets isn't taken for a retransmit; reopening a session closes the files it had open. The kernel asks for a lost file block as a new request, and accepts a late answer to any of its tries.
* **A network thread** (PM-612): datagrams are answered as they arrive, not once per window frame ([10.5](#105-limits-to-remember)).
* **Tests** of the error paths, read-only mode, long-name paging, duplicates, and the network thread over loopback.

| Step | Addition | For | Status |
|---|---|---|---|
| 1 | Capability bits in `SESSION_OPEN_RESP`, and new error codes | Knowing what a server supports; old servers send 0 | Done |
| 2 | `FILE_DELETE` (`0x4B`) | The driver's `delete`; `rm`, `rmdir`, cleaning `/boot/temp` | Done |
| 3 | `FILE_RENAME` (`0x4C`) | The driver's `rename`; `mv` | Done |
| 4 | `DIR_CREATE` (`0x4D`) | `open` with a container type; `mkdir` | Done |
| 5 | `TIME_GET` (`0x50`, reply `0x51`) | `/device/thinsrv/clock` | Done |
| 6 | Long names in `FILE_LIST` (a flag) | Names longer than 32 bytes | Done |
| 7 | `FILE_SETMETA` (`0x4E`); the modification time in `FILE_STAT_RESP` (always sent) | The driver's `setMeta` and `meta` | Done |
| 8 | `SERVER_HELLO` (`0x01`, reply `0x02`) | StubOS finding the server when `ip` isn't set | Done |
| 9 | A network proxy | `/device/thinsrv/net` | Done in thinsrv (`NET_OPEN` to `NET_WRITE_RESP`, `0x70`–`0x76`, `THINS_CAP_NET_PROXY`: TCP and UDP sockets, opened from thinsrv's machine). ParticleMan: phase 12, step 6, done: [below](#network-proxy) |
| 10 | A serial console | `/device/thinsrv/console` (section [6.5](kernel.md#65-the-console)) | Done in thinsrv (`THINS_CAP_CONSOLE`; its protocol document still lists it as reserved): `CONSOLE_ATTACH` (a flags word, bit 0 a terminal reset), `DETACH`, `TX` (a length, a reserved word, the bytes); `RX` comes from the server with `ACK_REQ`, sent again every 150 ms until acknowledged. ParticleMan: phase 6, step 3b, done: `console=thinsrv` (PM-635) |

<a id="network-proxy"></a>**The network proxy, as built (phase 12, step 6; PM-736 to PM-738).** A program opens `/device/thinsrv/net/tcp/HOST/PORT` or `.../udp/HOST/PORT` and reads and writes it as a file, so pipes, `<`, `>`, `cat` and `cp` work on it. ThinServer makes the connection from its machine; the kernel and its driver (`net...` in `thinsrv.act`) know nothing of TCP.

* **Opening** connects, and fails with `PmErrNoConnection` when it can't. ThinServer answers nobody meanwhile, so the kernel waits up to 12 seconds for this one answer, not 3, before it takes the server for lost; the kernel serves no other call in that time, though programs that make none go on.
* **Reading** waits until something has come (PM-737): at most 1,008 bytes a call, 0 when the other side has closed it. ThinServer never waits, so the kernel asks again on every tick (50 ms) for each process that waits, and serves the others in between. For UDP a read is one datagram, and there is no end.
* **Writing** waits while the connection can't take more; what is left is kept in core 0's heap until it is sent. For UDP a write of up to 1,008 bytes is one datagram.
* **Ctrl-C, or another stop,** ends a wait with `PmErrInterrupted`. Position, relocate and delete aren't supported.
* A process's connections close when it ends, and all of them when the session does (a lost server, `reboot`). There can be 16 at once.

`fetch` gets a file from a web server with them ([programs.md](programs.md)). `make test-particleman-net` tests all this against servers of its own.

Proposed (phase 8, step 5, phase 12, steps 1 and 6, and PM-764), in one document for the ThinServer team: [ThinServer Window Layout, and Four Smaller Additions](../Proposals/Completed/ThinServerWindowLayout.md). All of it is done in ThinServer 0.2.0 (29 December 2026); "today" below means before that:

| Step | Addition | For | Status |
|---|---|---|---|
| 11 | With `ACK_REQ`, send `ERROR` instead of `ACK` when a message fails (today the `ACK` goes first, then the `ERROR`), or apply it before acknowledging | A program learning that ThinServer refused a widget message (an unknown element id, a full tab) | Done in ThinServer 0.2.0 |
| 13 | In `NET_OPEN`, try each of the host's addresses, not only the first (`localhost` is often `::1` first, where few servers listen), and tell a name that isn't known from a connection refused (both are `IO_ERROR` today) | Connecting to a host by its name; saying what is wrong | Done in ThinServer 0.2.0 |
| 14 | Look names up and connect outside the network thread: until `NET_OPEN` is answered (up to 2 s, longer for a slow name lookup), no other request is, from any board | A board that isn't held up by another's connection | Done in ThinServer 0.2.0 |
| 12 | Send the host's real time zone in `TIME_GET`'s reply (today `tz_west` and `tz_minutes` are always 0) | Local times in `/boot/os/kernel.log`, which are UTC until then | Done in ThinServer 0.2.0 |
| 15 to 19 | A window's elements in the order they were sent; the layout hints and modes; groups that enclose their elements; one option of a choice marked at a time; the read-only and highlight flags, and a log's height | Windows that look as the program describes them ([ui_programs.md](ui_programs.md)) | Done in ThinServer 0.2.0 (PM-764) |

`thinsrv.mod` reads the capability bits when it opens a session, and answers a call the server can't make (an older server, or steps 9 and 10 for now) with `DeviceErrUnsupported`, as `describe` says. StubOS sends `SERVER_HELLO` when its `ip` variable isn't set.

### 10.5 Limits to remember

* A read is at most about 1,000 bytes a round trip, so loading a 32 KiB program takes about 33 round trips; hence several reads in flight ([6.6](kernel.md#66-throughput-not-repeating-mr4oss-slow-loads)).
* The server answers on a network thread of its own (PM-612), as each request arrives, not once per frame of its window. On loopback a round trip takes well under a millisecond, so on a LAN the network and the board, not the server, set the speed.
* The board's IP address must be on the server's allowlist, unless the server has `enforce_allowlist = false`: then every address is served, in `default_root_dir` (`thinsrv_lan.toml` does this, as DHCP may give the board any address). A server that doesn't allow an address doesn't answer its `SERVER_HELLO` at all.
* Sessions expire when idle: the kernel pings each open session.
* Retries are safe: a retried request with the same `seq` gets the original reply again, and isn't acted on twice.
* After a reset, the kernel and StubOS reopen their sessions before anything else. Reopening starts a new sequence space (so `seq` can start again from 1) and closes the files the session had open before the reset.

---

## 11. The I/O core

### 11.1 What it does

* **Owns** the Ethernet MAC: on the Pano G2, the Marvell PHY on the board, at 100 Mbit/s (its reset pin is still unknown, [panog2.md](../panog2.md)); in psim, a datagram device ([11.2](#112-in-psim)).
* **Is as small as it can be** (616): 8 KiB of block RAM, no DRAM, and only the features its firmware uses ([boot_and_memory.md, 5.3](boot_and_memory.md#53-the-io-core)).
* **Passes frames through.** It reads a frame's headers, checks them, and copies the payload a word at a time to core 0, as it arrives; the other way, it writes the headers and copies the payload to the MAC. It stores no whole frame: the IP header's checksum covers only the header, and the UDP checksum is optional in IPv4 (it sends 0).
* **Runs** ARP (answering, and a small cache), IPv4 (no fragments: ThinServer keeps datagrams under the MTU), ICMP echo (for `ping`), UDP, and DHCP.
* **Talks** to core 0 over a pair of channels. A message is a UDP datagram with its addresses and ports: a header with the length, the endpoint, and a destination (the channel the payload goes to: core 0's for now, a worker's later, 6.6), then the payload. It raises `MBOX` vector 2 on core 0 when a datagram arrives.
* **Later**, other workers get their own endpoint (599): core 0 routes a channel pair from the worker to the I/O core with `CONFIG`, and the worker's UI traffic goes straight to ThinServer. File traffic stays with core 0, which keeps the handles and the policy.

As built (phase 5, step 1): `firmware/particleman/io/io_core.asm` is the datagram service, before ARP and IP: in psim the device already speaks datagrams. It polls its two channels, the device's (`PmChanIoDevice`, channel 0: the MAC, [boot_and_memory.md, 5.3](boot_and_memory.md#53-the-io-core)) and core 0's (`PmChanIoCore0`), and handles one message at a time:

* a datagram from the device goes to core 0, after an `MBOX` with `PmNotifyKindDatagram` on vector 2 (`MBOX Rr, Rl`, naming core 0, so the cluster's default target doesn't matter). The notify comes first (phase 6, step 3), so core 0 is reading while the words come: a datagram is longer than a channel holds, and core 0 may be asleep in `WAIT`. The kernel counts the messages notified and not yet read, and polls only while that count is above 0 and the channel empty (step 3c);
* a datagram from core 0 goes to the device;
* a Config from core 0 sets the board's addresses, and the I/O core answers with a Status (link up, the address in use, the messages dropped since the last Status), notified the same way;
* anything else is dropped and counted, and so is a datagram from the device before the first Config: until then the board has no address.
* every `TickMs` milliseconds (a field of the Config; 0, StubOS's, for none) it sends core 0 `PmNotifyKindTick` (PM-637), until the per-core timer (410). With no timer of its own, it counts the cycles of its idle polls (`IdleCycles`: 10 in psim and 15 in the hardware, whose build of the firmware is given it; PM-754), so a tick comes late by the time it spends passing messages. A field a Config doesn't reach is 0. (Phase 6, step 3.)

A write to a full channel is dropped (`FIFO.W` in particle_spec.md), so the I/O core writes to core 0 with `FIFO.TRYW` and waits while the channel is full (phase 5, step 4: a 1,028-byte `FILE_READ_RESP` is longer than a channel holds).

It is built for the lean I/O core of 5.3: assembled with `--no-long-branches`, and using no stack, shadow bank, multiplier, divider, `WAIT` or DRAM. `make test-particleman-psim` runs it on a psim core configured that way (8 KiB, those features off, the UDP device on channel 0), with a core 0 that sends a message of no kind and a Config, checks the Status, and echoes a datagram from the host (which sends it again until the echo comes, since the first may arrive before the Config); and with a core 0 that asks for a tick every 2 ms and counts three of them, which must take about 150,000 cycles at psim's 25 MHz.

### 11.2 In psim

psim gets a device on one of the I/O core's channels that sends and receives UDP datagrams through a real socket on the host. The cluster runs against a real `thinsrv` on `127.0.0.1`.

As built (phase 4, step 1): a cluster file's `udp_device` entry puts it on a channel of a core (the simulator's documentation gives the fields). Messages on the channel are in the `PmNet` format of section 11.1, so the I/O core's firmware passes them between the device and core 0 as it will between the MAC's driver and core 0. `make test-particleman-psim` runs core 0 and an I/O core that passes one datagram each way: a datagram from the host comes back unchanged. Raw Ethernet frames (so the I/O core's ARP and IP code can be tested before the board) come next: the same device, carrying frames to a TAP interface or a small in-psim network model.

As built (phase 10, step 2, PM-700): the in-psim network, a second device, `frame_device` (the simulator's documentation gives the fields), in the frames of the board's MAC ([boards.md, 3.3](boards.md#33-the-mac-and-the-mdio-port-step-2-second-part)). With `dhcp`, a list of addresses, it is a DHCP server too, which gives the board one after another (phase 12.5). It plays one host, 10.0.2.2 by default: it answers ARP and ping, and carries UDP to and from real sockets on 127.0.0.1, so a real `thinsrv` serves the I/O core through it. `make test-particleman-psim` runs `frame.json`: a probe on the I/O core's place asks for the host by ARP, checks the answer, and sends back a datagram from the host with its addresses and ports swapped.

The I/O core's firmware on frames is `firmware/particleman/io/io_net.asm` (phase 10, step 2), beside `io_core.asm`, which still serves psim's `udp_device`. It keeps `io_core.asm`'s service to core 0 (the PmNet messages, the Config, the Status, the ticks) and adds, on the MAC's side:
* **ARP**: it answers a request for the board's address, and caches the sender of every ARP packet and of every datagram from the board's network (4 entries, the oldest replaced). A datagram for an address whose MAC isn't known is dropped and counted, and an ARP request goes out; StubOS and the kernel send again. After a Config, a board with an address announces it (a gratuitous ARP) and asks for its gateway's MAC, so the first datagram off the network isn't dropped.
* **IPv4**: a 20-byte header (no options, no fragments), to the board's address or a broadcast. Out, the don't-fragment flag, TTL 64 and the header's checksum; off the network, to the gateway's MAC.
* **UDP**: a datagram's payload goes to core 0 as it comes, each word turned with `REV32` from the frame's order to the message's; out, the same the other way, with no UDP checksum (it is optional in IPv4). A datagram from core 0 with no local port goes from 0xC000. Only a datagram to the board's own address goes to core 0; a broadcast only while the board has no address (nothing but DHCP listens to broadcasts, and a LAN carries many). When core 0's channel has no room for a datagram's header, core 0 isn't reading: the datagram is dropped and counted. On the board, waiting there stopped the I/O core, its pings with it, once StubOS had given up on thinsrv and stopped reading, while the LAN's broadcasts kept coming.
* **ICMP**: an echo request to the board's address is answered with the same frame, its addresses swapped and its type and checksum mended.
* **The MAC**: the Config's (0, as StubOS sends, for the built-in one, 02:50:4D:00:00:01, until the board's own comes from its flash: PM-697).
* **The PHY**, over MDIO (channel 2, PM-696): found by its identifier at the start, 1000BASE-T turned off and autonegotiation started again; a Status gives its link ([boards.md, 3.4](boards.md#34-the-io-core-in-the-design-step-2-fourth-part)).

* **DHCP** (phase 12.5, PM-734): a Config whose `myip` is 0 starts it, or keeps the address it has already got (so the kernel's Config, after StubOS's, changes nothing, and neither does `reboot`). It sends a DISCOVER, takes the first OFFER, sends a REQUEST and takes the address, the mask and the gateway of the ACK; what gets no answer is sent again after 1, 2, 4, 8 and then every 16 seconds. From half of the address's time on it asks for it again, by a broadcast, each time after half of what is left. When the time ends, or the server refuses (NAK), the board has no address and DHCP starts over. Each time the address changes, core 0 is sent a Status, and the board announces itself, as after a Config. The name it gives the server is `particleman`. Seconds are counted on the I/O core's ticks (its own, every 100 ms, when core 0 asks for none), so they are a little long when it is busy; asking from half the time on leaves room for that.

It is 3,964 bytes of the I/O core's 8 KiB. `make test-particleman-psim` runs it with psim's frame device (`io_net.json`): the Status after a Config, three pings from the host answered, a datagram echoed through core 0; and its ticks (`io_net_tick.json`, as `io_tick.json`). `make test-particleman-boot` boots StubOS from a real thinsrv through it as well (`boot_frames.json`), both ways, with `ip` set and found by a broadcast (the frame device's host, 10.0.2.2, answers).
