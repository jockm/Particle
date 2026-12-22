# Roadmap: ParticleMan, Phase 10 (Pano G2 rev C) and after

Exit for phase 10: 10 cores (core 0, the I/O core, 8 workers) boot to the shell
on the Pano G2 rev C, each core but the I/O core in its own DDR2 slice behind
its caches, with Ethernet and the ThinServer LAN boot working.

## Phase 10
- [x] 10.3c Full system on DDR2: 10 cores pass the kernel test on the board (22 Dec 2026).
- [x] 10.3d Margin: the system's paths meet 32 ns (PM-693): 31.8 ns in the 10-core build.
- [ ] 10.4 Shell on the board: 10 cores boot to the shell; `reboot` (PmCallReboot) tested on the board (ACTIVE.md).

## Open with the speed line
- [ ] `ghz_core_test` "two-cycle SRAM reads (585) branch prediction" fails on the Mac (boards.md 4.4).

## Phase 12 backlog
- [ ] SD card controller and `sd.mod` (FAT32) on the ULX3S, once hardware is there (PM-689).
- [ ] Per-core timer (410), then preemption.
- [ ] Monitors (daemons: the `Monitor` module kind).
- [ ] Pipelines in the shell: sequential, then parallel.
- [ ] Shell scripting.
- [ ] The ThinServer console and switching to it (610): already in psim (PM-635; the shell's `console`); to try on the board.
- [ ] Discovery.
- [ ] DHCP.
- [ ] The network proxy.
- [ ] A proper executable format, like ELF (596).
- [ ] A linking loader (596).
- [ ] A software MMU; later a per-core MMU option (boot_and_memory.md).
- [ ] NoC folded mesh; the ParticleMan cluster on psim's NoC model (PM-631).
- [ ] Async blocking driver calls (PM-638), shell `driver load`/`unload` (PM-660), Action MBOX trap handlers, a duplicate-MBOX sequence bit (412).
