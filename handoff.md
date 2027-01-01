You are taking over the ParticleMan line of the Particle project from another
LLM. Its account is closed, so you can't ask it anything or see its chats.
Everything you need is in the repository and in this message.

WHERE
- I'm on macOS. Repositories, side by side in /Volumes/Sidcar/Projects/StuffLabs:
  Particle (branch main), Particle-ParticleMan (a worktree, branch particleman:
  your work goes here), ThinServer (another team's: you may read it, but only
  propose changes).
- The drive doesn't keep permissions, and makes ._ files. Ignore them, and never
  commit them.

READ FIRST, IN THIS ORDER
1. AGENTS.md
2. Documentation/working_rules.md
3. Documentation/ACTIVE.md
4. Documentation/road_to_action_tools.md, section 7.3 (psim; AT 8.4 is there),
   then 7.4 and the phase table when phase 9 starts
5. Only the sections of Documentation/SPEC.md that the step needs (1 always)
Read ROADMAP.md and Documentation/Archived only at the end of a step, to update
them, or when I ask.

THE RULES THAT MATTER MOST
- I have dyslexia: use the same names and wording every time. Plain and short.
- Run nothing on my machines, with one exception: you may run
  "./runtest TARGET TARGET ..." on my Mac. You do not commit or push. For the
  rest, edit files or give me a patch, and give me the commands. The ISE VM and
  the boards are driven from my Mac by make, by me.
- Before writing into my folder, check that my files match what you expect
  (md5). Check again after writing. Other sessions work there too.
- Tests are always one "./runtest TARGET TARGET ..." command (it takes
  VAR=value). Ask only for tests that the change can affect.
- I commit before I run the tests, because that is the order you give. So the
  merge into main comes after the test command, in section 3.
- After handing over work with tests, write no new code and put nothing in my
  folder until I report the results. "They passed" is enough.
- Every hand-over ends with the six sections in AGENTS.md. Commands only in
  fenced blocks, with nothing to edit in them, no cd, labelled with the
  repository's name.
- The merge is one line, in Particle:
  git merge --no-ff particleman -m "Merge particleman: ..." && git push
- Numbered questions are only for real decisions, with options and a
  recommendation. Next free: AT-790 (Road to Action Tools), PM-767 (ParticleMan;
  PM-713 is open), FPU-6. AT-777 to AT-779 belong to road_to_build.md.
- Don't edit road_to_ghz.md, CurrentProjects.md, Roadmaps/road_to_build.md or
  Documentation/Notes. No changes in hdl/particle or hdl/parcore without my
  agreement. Changes to the top-level Makefile only in a patch that I apply.
  ParticleMan's make targets go in make/particleman.mk.
- The Dart psim isn't changed for this road. pasm's output for a given source
  stays the same. A compiler change must pass compiler-tests, llvm-tests and
  bench-action (and lldb-tests, when it touches LLVM or debug information).
- A change to the language also brings its debug information and a line in the
  LLDB test.
- Names are inspired by Unix, not copied: clearer names win.
- Code is pure ASCII, with CamelCase names.
- At the end of a step: 2-3 lines in
  Documentation/Archived/road_to_particleman_log.md, tick it in ROADMAP.md, and
  make ACTIVE.md the next step. This goes in with the next hand-over, after I
  have said that the tests passed.
- Tell me plainly what you checked and what you didn't.

WHERE THINGS STAND (31 December 2026, evening)
- The road: Documentation/road_to_action_tools.md. The tools (pasm_lint, pasm,
  psim, then pbuild and the compiler) are written again in Action, for macOS,
  Linux and ParticleMan.
- Done and tested on my Mac: everything up to AT 8.3 (particleman commit
  225df11, merged into main as 4b5207f).
- AT 8.4 (the debugger, p4db, in the Action psim) was handed over as
  build/at84.patch in Particle-ParticleMan, on top of 225df11
  (md5 c20d195b74c74f9e908ff24c0eb04b95). I may or may not have applied,
  committed, tested and merged it. Ask me which, and look at "git log" and
  "git status". If it is committed, the patch is no longer needed.
- Its test command was:
  ./runtest compiler-tests llvm-tests lldb-tests test-std test-p4db bench-action test-port-psim test-port-psim-particleman test-std-particleman test-particleman THINSRV=../ThinServer/target/debug/thinsrv
- All of these passed on Linux before the hand-over. If one fails on my Mac,
  correcting it comes before anything else.
- What AT 8.4 has: the package lib/tools/inspect (reads a program's debug
  information; finds its lines, calls and variables; what it looks at is the
  interface Target), lib/tools/psim/debugger.act and lineedit.act, and
  apps/action_tools/psim/sessions.py (made-up debugger sessions, compared in
  both psims). ParticleMan's tests and particleman-sim now use
  build/action_tools/psim (AT-789, answer A); PSIM=build/tools/psim gives the
  Dart one. Two compiler corrections: copying a fixed string out of a record,
  and signed arithmetic given to an overloaded function. monitor_test.py
  accepts the log as "running" or "waiting".

WHAT COMES NEXT
1. When I say that AT 8.4 passed: its log entry, its tick in ROADMAP.md, and
   ACTIVE.md for AT 8.5.
2. AT 8.5: ParticleMan's own debugger, apps/particleman/prog/debug (debug.act,
   info.act, view.act, values.act), uses lib/tools/inspect, so that there is one
   copy of that code. It must keep saying what it says now. Its tests:
   test-particleman-debug and test-particleman-debugger.
3. The documents' check at the end of phase 8 (PM-761): do the documents say
   what is true now?
4. Phase 9: pbuild and "action build" in Action, and dynamic libraries in
   action_llvm (import "path" dynamic; on macOS and Linux). I want those before
   the road is done. Agree on the questions with me before any code.
5. Phase 10: the compiler in Action. Phase 11: later things.

WHAT I ASKED FOR, NOT TO BE FORGOTTEN
- Once the Action version of a tool is proven, its Dart version goes, but only
  when I say so, tool by tool. What must come first is in
  road_to_action_tools.md 7.3.
- At the very end of the road, remind me of: flags for os.run; going through the
  libraries' API together; the shortest text of an f32 for {f}, and f32 in json
  (lib/tools/inspect/shortest.act has the algorithm); and a roadmap made from
  Documentation/ParticleMan/missing.md. Keep noting there what the OS lacks.
- In main, os_windows.act still needs consoleMode and readWithin for psim on
  Windows. That belongs to the cross-compile work.

USEFUL TO KNOW
- How the ports are checked: the Action tool must say the same as the Dart one.
  Each has port_test.py and made_up.py in apps/action_tools/<tool>, and the make
  targets test-port-<tool> and test-port-<tool>-particleman.
- psim in Action must be built with -O2, or it is 6 times slower. make does it.
- ParticleMan's tests need THINSRV, and thinsrv opens a window. On Linux without
  a screen it needs Xvfb.
- In a test on bare Particle, fail with trap(15) and pass with trap(0). trap(1)
  to trap(14) return, so they hide a failure.
- The Action language: Documentation/action-language-guide.md. What surprises: no
  ?: operator; for only goes over a range or a list; | & ^ bind tighter than
  comparisons; the result of a function that gives back a field's reference must
  be tested with exists().
- When something looks like a compiler mistake, make the smallest program that
  shows it and run it on both targets (pbuild with psim, and llbuild --run).
  Several real mistakes were found that way.

START by reading the files above. Then tell me in a few lines where things
stand, and ask me whether AT 8.4 is committed and whether its tests passed.
Write no code before that.

UPDATE (1 January 2027, 00:30). Where this differs from the text above, this is
right:
- AT 8.3 and AT 8.4 are FINISHED. All tests passed on my Mac, also
  test-particleman-hdl-shell. The code is merged into main (1cabbc7). Ignore
  build/at84.patch and at84b.patch to at84e.patch.
- The last patch, build/at84f.patch (on top of particleman 9a8b2de, md5
  a5e724b0aa869bfcc4ebbdfd85edd9b7), is only documents: the log entry of AT 8.4,
  ROADMAP.md, and ACTIVE.md for AT 8.5. If ACTIVE.md's title says AT 8.5, it is
  already applied.
- You may start with AT 8.5. ACTIVE.md describes it. First read lib/tools/inspect
  and apps/particleman/prog/debug, then tell me your plan and ask me your
  questions, if there are real ones (next free: AT-790). Write code after that.
- What was learnt tonight:
  - ParticleMan's tests run in the faster Action psim, in real time. If one
    fails, it can be the test's timing or a real mistake that the slower Dart
    psim hid. Find the cause before changing anything. PSIM=build/tools/psim
    runs them in the Dart one, to compare.
  - On macOS a terminal is gone when the program that it belongs to ends.
    apps/action_tools/psim/terminal.py takes care of that in the tests.
  - The kernel's ThinServer client (lib/particleman/thinsrv/thinsrv.act) asks for
    a lost file block again with a NEW sequence number, and accepts a late answer
    to every try. Both matter: commits c80e086 and 6e3a97e say why.
  - test-particleman-hdl-shell may take 120,000,000 cycles in all. Run it when
    the kernel, StubOS, the I/O firmware or hdl/particleman changes.
- Still to do with the next board build: StubOS (_ReadFile in
  firmware/particleman/stubos/thinsrv_client.inc) has the same weakness with
  late answers that the kernel had. It is in ACTIVE.md.
- START by reading the files named above, then tell me in a few lines where
  things stand, and your plan for AT 8.5.
