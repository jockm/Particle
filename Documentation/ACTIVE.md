# Active Step: 12.7 - The number of cores from CPUINFO

## Goal
The kernel asks the hardware how many cores there are, so one kernel fits
every board, and `PM_PANO_WORKERS` is only given to build the bitstream.
Asked for by the user (22 Dec 2026).

## Constraints
- Software before hardware (PM-719, PM-720).
- Changes in `hdl/particle` only for this one value (PM-740); none in `hdl/parcore`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only; compiler changes pass `make bench-action`.
- Never run anything on the user's machines: give commands. Questions continue at PM-743 (PM-713 open).

## Decided (23 Dec 2026)
- PM-739 A: `CPUINFO COUNTS` bits 23:16, the cores up to the highest core number; 0 is "not said".
- PM-740 A: `hdl/particle` may change for it.
- PM-741 A: when it isn't said, the kernel says so and uses 3 workers.

## Built
- `CpuConfig.systemCores`, given by `ParticleManConfig`; psim's clusters report theirs with `"report_cores": true` (ParticleMan's kernel clusters). Other designs stay as they were.
- The kernel's `findWorkers`: `lastWorker` and the pipes' size are set at boot, and it prints `10 cores, 8 of them workers`. `-D LastWorker` is gone from the make files.
- A stop (Ctrl-C) is told to the worker before the call it waits in is answered: a quick program could end by itself first (`exit 1`, not `stopped`).
- StubOS's `list` shows a thinsrv once, though it answers twice.

## Tasks
- [x] Agree PM-739 to PM-741
- [x] The hardware's value, psim, the kernel, the documents
- [x] Tests in psim, and in Verilator with the value put into the generated design
- [x] The tests on the Mac (`ghz_core_test.dart` failed once in the long run, most likely on its 30 s limit; alone it passes)
- [x] The new kernel on the old bitstream: it says the number isn't said and uses 3 workers (PM-741); Ctrl-C ends a waiting `cat`
- [ ] A board build with `PM_PANO_PLACEMENT=2`: with 1 the router got stuck (PM-742 A; boards.md); then on the board: the line with the cores, `list`, `ps`
- [ ] Record; archive; next step from ROADMAP.md (the executable format)

## Verification
```
./runtest test-particle test-sim test-sim-cluster test-particleman-hdl-unit test-particleman-abi test-particleman-kernel test-particleman-dhcp test-particleman-kill test-particleman-pipe test-particleman-net test-particleman-hdl-ddr test-particleman-hdl-shell
```

## Current State / Blockers
- 12.6 done (23 Dec 2026).
- Until the board has the new bitstream, a new kernel uses 3 workers on it.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
