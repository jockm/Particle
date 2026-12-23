# Active Step: 12.6 - The network proxy

## Goal
Programs on ParticleMan open TCP and UDP connections to other machines
through thinsrv, at `/device/thinsrv/net` (network.md 10.4, step 9), and
`fetch` gets a file from a web server. Tested in psim with the real thinsrv,
and on the Pano G2.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. This step needs no board build: the kernel and the programs come from thinsrv.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-742 (PM-713 open).

## What exists
- thinsrv has the proxy (`src/net/proxy.rs`; its protocol document, 3.7): `NET_OPEN` (TCP or UDP, a host name or address, a port), `NET_READ`, `NET_WRITE`, `NET_CLOSE`. A session's sockets are closed when it ends, and their number is limited.
- `NET_READ` never waits: with nothing there it answers with 0 bytes. `NET_WRITE` may take fewer bytes than given.
- `NET_OPEN` looks up the name and connects before it answers, up to 2 s for the connection, and thinsrv answers no one else meanwhile: the kernel must not take that for a lost thinsrv.
- The proxy has no encryption, so `https` can't work through it.
- The kernel's driver is `lib/particleman/thinsrv/thinsrv.act`; its jobs are the top-level names under `/device/thinsrv` (PM-657).

## Decided (22 Dec 2026)
- PM-736 A: a connection is a file, `/device/thinsrv/net/tcp/HOST/PORT` or `udp`.
- PM-737 A: a read waits until something comes or the other side closes; Ctrl-C ends it.
- PM-738 A: `fetch URL [FILE]`.

## Built
- The driver's `net...` calls, the kernel's connections (HNet), `fetch` and its manual page; `cat`, `cp`, `>` and `>>` take a connection (network.md 10.4, "The network proxy, as built").
- A new error, `PmErrNoConnection` (43). Proposals 13 and 14 for ThinServer in network.md 10.4, not sent.

## Tasks
- [x] Agree PM-736 to PM-738; the design in network.md and devices_and_files.md
- [x] The driver's `net`, and `fetch`
- [x] Tests in psim with the real thinsrv: `test-particleman-net`
- [ ] The tests on the Mac; then on the board (no board build: only `make particleman-pano-tree`)
- [ ] Record; archive; next step from ROADMAP.md

## Next, asked for by the user (22 Dec 2026)
- The kernel gets the number of cores from `CPUINFO`, which doesn't give it yet, and not from `-D LastWorker`. PM-739 to PM-741 are open. It needs a board build.

## Verification
```
./runtest test-particleman-abi test-particleman-net test-particleman-files test-particleman-tree test-particleman-shell test-particleman-prog-run test-particleman-pipe test-particleman-script test-particleman-lost test-particleman-hdl-shell
```

## With the next board build
- StubOS's `list` shows a thinsrv once, though it answers twice (seen on the board, 22 Dec 2026).

## Current State / Blockers
- 12.5 done (22 Dec 2026): the board boots from power-on to the shell with nothing typed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
