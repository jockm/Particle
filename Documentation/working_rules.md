# Working rules for Particle (read at the start of every session)

## The priority
Raw performance of the silicon comes first: Particle at **700 MHz or more at 130 nm** (IHP SG13G2). Compiler, firmware and OS work waits until then. Performance means work done per second: clock divided by cycles, not clock alone.

## Biggest wins first, then refine
- Do the biggest wins first. Refinement and polish come only after the big wins are taken.
- **After every measurement, and after every improvement**, say plainly:
  1. what the measurement showed;
  2. the ranked list of the next wins, with an estimated gain and cost for each;
  3. **the single biggest win to do next**, and why it beats the others.
- Never pick the next task because it is the next path in a timing report. Pick it because it is the biggest remaining win.
- Big swings are welcome: nothing built so far is precious if a bigger change wins more.
- Cheap levers that test the whole design (flow settings, floorplan, synthesis options) run alongside the design work, not after it.
- Keep a ranked "Biggest wins" list in `Documentation/road_to_ghz.md` and update it with every measurement.

## Measured limits on IHP (as of 2026-12-04)
- Each stage carries about 0.45 ns fixed (clock-to-Q, setup, uncertainty). A cell with its buffers is about 0.15 ns. 700 MHz leaves about 1.0 ns, 6 to 7 cells a stage; 500 MHz about 10.
- The SRAM macro reads in 3.2 ns: two-cycle reads cap the clock near 570 MHz with no logic after them. 700 MHz needs three-cycle reads or a fast buffer in front (MR4: loop buffer, 481 MHz).
- A forwarding pick, a 32-bit add and a result select need about 13 cells: a 5-stage core tops out near 350 to 400 MHz. 700 MHz needs about 10 to 12 stages, and a long pipeline only pays with branch prediction built first.

## Conversation rules
- Numbered questions; stop and ask only for a real decision, otherwise keep going.
- Every hand-back ends with: Install, Add and commit, Run locally, Send back from local runs, Run on the remote system, Send back from remote runs. Commands in fenced blocks. "None." for an empty section. The user has dyslexia: be consistent.