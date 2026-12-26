# Active Step: 12.14 - The ParticleMan cluster on psim's NoC model

## Goal
psim runs the ParticleMan cluster on its ring (`"topology": "ring"`), as the
boards do, with credits, packets and `ACK`s. Before this step it ran only with
direct wiring, so faults of the network showed first in Verilator or on a board
(PM-631).

## Constraints
- Software before hardware (PM-719, PM-720). No changes in `hdl/`.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.
- Pure ASCII; CamelCase.
- psim changes additive only, off unless asked for; `make test-sim`, `test-sim-cluster` and `test-particle-isa` pass before the commit.
- Never run anything on the user's machines: give commands. Questions continue at PM-761 (PM-713 and PM-760 open).

## Decided
- PM-759 A: a target of its own, `test-particleman-ring`; the other tests keep the direct wires.

## Open
- PM-760: credits that come after a route has changed (ParticleMan/boards.md 4.5).

## What exists
- psim: `two_way_channels`, `"rx"` lists, devices and `ni_reset` on the ring; particle_simulator_documentation.md, section 3.
- `apps/particleman/kernel/kernel_ring.json`, `apps/particleman/stubos/boot_ring.json`; `make test-particleman-ring`.

## Tasks
- [x] PM-759 answered
- [x] The devices, `ni_reset` and shared channels on the ring, as the hardware has them
- [x] StubOS, the kernel and the shell on the ring
- [x] Tests; the simulator's documentation
- [ ] The tests on the Mac: `test-sim`, `test-sim-cluster`, `test-particle-isa`, `test-particleman`
- [ ] Record; archive; next step from ROADMAP.md (the Road to Action Tools, PM-755)

## Current State / Blockers
- psim gives the same output as before for all 14 files in `apps/asm/cluster` (compared in the container). No firmware changed: no board test.
- `ghz_core_test.dart` fails when its whole file runs, and passes alone (known since 17 Dec 2026, boards.md 4.4): the speed line's. So `test-particle` fails on the Mac; `test-particle-isa` is the check for ParticleMan.
- To watch: once (23 Dec 2026) about two rows of `mandel`'s picture were missing in `make pano-term`; every run since was complete.
- To do some time: in `cat <connection> | wc`, the first Ctrl-C stops `wc`, but the shell's `cat` needs a second one.
- Without `NI_RESET` on the boards, `kill --force`, `reboot -f` on a program that ignores the stop, and Ctrl-C in `mandel` or `heat` lose workers until the board's button is pressed.
- Blockers: none.
