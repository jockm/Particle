# Active Step: 12.5 - Discovery and DHCP

## Goal
The board gets its own address and finds its thinsrv, so that less has to be
typed at StubOS's prompt before it boots (network.md 10.1, 11.1;
boot_and_memory.md 4). Tested in psim and on the Pano G2.

## Constraints
- No code until the questions below are agreed.
- Software before hardware (PM-719, PM-720). No changes in `hdl/`. StubOS and the I/O core's firmware are in the bitstream, so this step ends with a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-736 (PM-713 open).

## What exists
- `bootdev` is `thinsrv` by default, and StubOS boots from it by itself after 2 s. On the Pano G2 that fails only because `myip` and `netmask` aren't set: they are typed at each power-on. With DHCP it would boot with nothing typed.
- With `ip` not set, StubOS finds thinsrv by a broadcast (`SERVER_HELLO`), and takes the first that answers.
- thinsrv answers only the addresses in its allowlist, 192.168.0.200 in `thinsrv_lan.toml`: an address from DHCP must be one that thinsrv allows.
- The I/O core takes a broadcast datagram while the board has no address (io_net.asm), and its firmware uses 2.5 KiB of 8.
- StubOS must fit in 8 KiB, and has about 860 bytes of code left.

## Questions
- PM-733: what discovery adds to the broadcast StubOS sends already.
- PM-734: which part of ParticleMan speaks DHCP.
- PM-735: what happens when no DHCP server answers.

## Tasks
- [ ] Agree PM-733 to PM-735; write the design in network.md and boot_and_memory.md
- [ ] DHCP, and what else PM-733 decides
- [ ] StubOS ignores the messages thinsrv sends by itself (PM-718: window events, typed keys: no `IS_REPLY` flag), in `_Recv`
- [ ] Tests in psim (`frame_device` plays the DHCP server), then in Verilator
- [ ] A board build; then on the board
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-stubos test-particleman-boot test-particleman-psim test-particleman-files test-particleman-lost test-particleman-hdl-shell
```

## Current State / Blockers
- 12.4 done (22 Dec 2026): the ThinServer console, tested on the board.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: PM-733 to PM-735.
