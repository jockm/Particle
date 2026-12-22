# Active Step: 10.4 - The shell on the Pano G2 (10 cores)

## Goal
On the Pano G2 rev C full system (`PM_PANO_DDR=1 PM_PANO_WORKERS=8`), StubOS
boots the real kernel from thinsrv over the LAN, the shell runs on the
console, programs run on the workers, and `reboot` works.

## Constraints
- `hdl/particle`: additive, off by default (Parcore SV byte-identical). ParticleMan hardware goes in `hdl/particleman`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The tested kernel stays `LastWorker = 4` (psim); anything for the board is built with `-D LastWorker=9`.
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-721 (PM-713 open).

## Scope
- `make/particleman.mk` (`particleman-boot-tree`: a `PARTICLE.OS` for the board's workers)
- `apps/particleman/thinsrv/thinsrv_lan.toml` (thinsrv on the LAN, serving the boot tree)
- `firmware/particleman/kernel/kernel.act` (only if the shell needs a board fix)
- `Documentation/ParticleMan/boards.md` section 1 step 4 and section 3.6

## Tasks
- [x] The board's boot tree: `make particleman-pano-tree PM_PANO_WORKERS=8` writes `build/panog2/boot_tree` (`-D LastWorker=9`), the tested tree unchanged
- [x] Board bitstream without traces, with the stub that ignores an old program in DDR2
- [x] The shell on the simulated hardware (PM-716): `make test-particleman-hdl-shell`
- [ ] Board bitstream: once more, with the StubOS that refuses a kernel it didn't read whole
- [x] thinsrv on the Mac with `thinsrv_lan.toml` serving the board's boot tree; StubOS: `Booting PARTICLE.OS from thinsrv`
- [ ] Shell on the board: built-ins, file commands and programs on a worker work; still a multi-core program (`mandel`, `heat`) on the 8 workers: they got 1 each (below)
- [x] `reboot` (PmCallReboot) on the board: PM-715 C, the kernel stops the caller first; `NI_RESET` in hardware is a later step
- [ ] Record in `boards.md`; archive; next step from ROADMAP.md

## Verification
```
./runtest test-particleman-shell test-particleman-prog-run test-particleman-boot test-particleman-hdl-ddr test-particleman-hdl-shell
make pano-prog PANO_BIT=build/panog2/particleman_panog2c_ddr_w8.bit
make pano-term
```
(plus `make particleman-pano-tree PM_PANO_WORKERS=8` and thinsrv with `thinsrv_lan.toml`)

## Current State / Blockers
- 10.3c done (22 Dec 2026): 10 cores pass the kernel test on the board. The 10.4 build without traces: 74% LUTs, 90% slices, timing met.
- The bitstream's StubOS has `bootdev=mem`: stop the countdown, then set `myip`, `netmask` and `bootdev=thinsrv`. The board's button sets them back.
- `mandel` and `heat` take at most 3 workers each (four channels a worker): run several at once to use all 8.
- `mandel` and `heat` got no other workers on the board: StubOS had booted a kernel with a block missing (`boot: thinsrv error 0`; boards.md 3.6). Fixed in StubOS and the kernel's ThinServer driver; StubOS is in the bitstream, so it needs a new build.
- Without `NI_RESET`, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board is reset.
- With the next board build that is needed anyway (PM-718): StubOS ignores the messages thinsrv sends by itself (window events, typed keys: no `IS_REPLY` flag), in `_Recv`.
- Blockers: none.
