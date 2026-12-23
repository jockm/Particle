# Active Step: 12.6 - The network proxy

## Goal
Programs on ParticleMan open TCP and UDP connections to other machines
through thinsrv, at `/device/thinsrv/net` (network.md 10.4, step 9), and
`fetch` gets a file from a web server. Tested in psim with the real thinsrv,
and on the Pano G2.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. This step needs no board build: the kernel and the programs come from thinsrv.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-739 (PM-713 open).

## What exists
- thinsrv has the proxy (`src/net/proxy.rs`; its protocol document, 3.7): `NET_OPEN` (TCP or UDP, a host name or address, a port), `NET_READ`, `NET_WRITE`, `NET_CLOSE`. A session's sockets are closed when it ends, and their number is limited.
- `NET_READ` never waits: with nothing there it answers with 0 bytes. `NET_WRITE` may take fewer bytes than given.
- `NET_OPEN` looks up the name and connects before it answers, up to 2 s for the connection, and thinsrv answers no one else meanwhile: the kernel must not take that for a lost thinsrv.
- The proxy has no encryption, so `https` can't work through it.
- The kernel's driver is `lib/particleman/thinsrv/thinsrv.act`; its jobs are the top-level names under `/device/thinsrv` (PM-657).

## Questions
- PM-736: how a program opens a connection.
- PM-737: what a read does when nothing has come yet.
- PM-738: which programs this step adds.

## Tasks
- [ ] Agree PM-736 to PM-738; write the design in network.md and devices_and_files.md
- [ ] The driver's `net`, and the programs
- [ ] Tests in psim with the real thinsrv and a small web server; then on the board
- [ ] Record; archive; next step from ROADMAP.md

## With the next board build
- StubOS's `list` shows a thinsrv once, though it answers twice (seen on the board, 22 Dec 2026).

## Current State / Blockers
- 12.5 done (22 Dec 2026): the board boots from power-on to the shell with nothing typed.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-736 to PM-738.
