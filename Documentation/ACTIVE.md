# Active Step: 10.3c - Pano G2 full system on DDR2

## Goal
On the Pano G2 rev C, a 10-core build (core 0, the I/O core, 8 workers; every
core but the I/O core on its own DDR2 slice) passes the kernel test on the board.

## Constraints
- `hdl/particle`: additive, off by default (Parcore SV byte-identical). ParticleMan hardware goes in `hdl/particleman`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- The default kernel stays as it is (`LastWorker = 4`, psim's tests); the board's is built with `-D LastWorker=<1 + workers>`.
- Unit and Verilator tests pass before every board build (builds take 15 minutes to hours).
- Never run anything on the user's machines: give commands. Questions continue at PM-715 (PM-713 open).

## Scope
- `hdl/particleman/lib/particleman_config.dart` (`dramCores`: core 0 and the workers)
- `hdl/particleman/lib/particleman_boot_copy.dart` (a block-RAM ROM for core 0's image)
- `hdl/particleman/lib/particleman_top.dart` (core 0 on DDR2; a boot copy per image per port)
- `hdl/particleman/bin/generate_particleman_panog2.dart` (`--dram`: core 0's slice 8 MB)
- `hdl/particleman/lib/particleman_board.dart` (the system clock's margin)
- `hdl/particleman/test/boot_copy_test.dart`
- `firmware/particleman/kernel/kernel.act` (`procImage` sized by `LastWorker`)
- `make/particleman.mk` (`PM_PANO_WORKERS`, the board kernel, `test-particleman-hdl-ddr`)
- `Documentation/ParticleMan/boards.md` section 3.6

## Tasks
- [x] Core 0 on DDR2, its boot copy from a block-RAM ROM; `LastWorker` overridable
- [x] Make: `PM_PANO_WORKERS`, the board kernel with `-D LastWorker`, `test-particleman-hdl-ddr` on the full system (passes in Verilator: 2,665,161 cycles)
- [x] Margin: `TIMESPEC "TS_sys_margin" = FROM "sys" TO "sys" 32 ns`: met (31.8 ns)
- [x] Tests pass on the Mac
- [x] Board build with 8 workers: 76% LUTs, 93% slices, timing met
- [x] Boot copy clears from address 0 (stale DRAM halted cores 2 and 3)
- [ ] Board build again with that fix
- [ ] Board: the kernel test passes; record LUTs, slices and timing in `boards.md` 3.6

## Verification
```
./runtest test-particleman-hdl-unit test-particleman-hdl test-particleman-hdl-ddr test-particleman-kernel
./runtest particleman-pano PM_PANO_DDR=1 PM_PANO_WORKERS=8 PM_PANO_TRACE=1
make pano-prog
make pano-term
```

## Current State / Blockers
- On the board (22 Dec 2026): the 10-core build boots; cores 2 and 3 halted on stale DRAM (fixed in the boot copy, to be built).
- Blockers: none.
