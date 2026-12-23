# Active Step: 12.5 - Discovery and DHCP

## Goal
The board gets its own address and finds its thinsrv, so that less has to be
typed at StubOS's prompt before it boots (network.md 10.1, 11.1;
boot_and_memory.md 4). Tested in psim and on the Pano G2.

## Constraints
- Software before hardware (PM-719, PM-720). No changes in the design (`hdl/`); only its testbench changed. StubOS and the I/O core's firmware are in the bitstream, so this step ends with a board build.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); the board's is built with `-D LastWorker=9` (`make particleman-pano-tree`).
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-736 (PM-713 open).

## Decided (22 Dec 2026)
- PM-733 A: `list` at StubOS's prompt also shows every thinsrv that answers. Booting takes the first; `set ip=...` chooses.
- PM-734 A: the I/O core does DHCP, and renews the address by itself.
- PM-735 A: after 10 s without an address StubOS says so and gives its prompt. With `myip` set, DHCP isn't used.
- `thinsrv_lan.toml` serves every address (`enforce_allowlist = false`), so the router needn't reserve one.

## Built
- `io_net.asm`: DHCP (network.md 11.1), 3,964 of 8,192 bytes. The kernel is unchanged: its Config without `myip` keeps the address.
- StubOS (boot_and_memory.md 4.3): the wait for the address, `list`, and only real answers taken (PM-718; also a second thinsrv's late answer). About 180 bytes are left, for its stack.
- The full system's bitstream now has StubOS with `bootdev=thinsrv` (`PM_PANO_BOOT`): until now it had `bootdev=mem`, the kernel test. `boot mem` still runs that.
- psim's `frame_device` has a DHCP server (`dhcp`, `dhcp_lease`, `dhcp_lose`); so has the Verilator testbench.

## Tasks
- [x] Agree PM-733 to PM-735; the design in network.md and boot_and_memory.md
- [x] DHCP, `list`, and PM-718's fix
- [x] Tests in psim and in Verilator
- [ ] The tests on the Mac
- [ ] A board build; then on the board: power on and type nothing; `list`; `reboot`
- [ ] Record; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-abi test-particleman-psim test-particleman-stubos test-particleman-factory-mac test-particleman-dhcp test-particleman-boot test-particleman-files test-particleman-lost test-particleman-hdl-shell
```

## Current State / Blockers
- 12.4 done (22 Dec 2026): the ThinServer console, tested on the board.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
