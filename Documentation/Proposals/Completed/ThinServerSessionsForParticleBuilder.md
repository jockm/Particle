# ThinServer 0.2.0 at `52bd0e6`: Steps 48 to 53 Checked, and What Is Left

**Status:** Done in ThinServer `c0a04d1` (28 December 2026), and checked. The text below is about `52bd0e6`, before it. Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer), commit `52bd0e6`.
**Goes with:** `particlebuilder_sessions.patch`, beside this file: four tests, and a trial fix for all of them. It applies to `52bd0e6` with `git apply`.
**Before it:** `ThinServerWindowForParticleBuilder.md` (steps 48 to 53).

## 1. Summary

Steps 48 to 53 are done, but for the shortcuts in step 53. **One ParticleBuilder, alone in ThinServer's window, now works.**

What is left shows up when a second program is open. Two steps, 54 and 55:

* **With two ParticleBuilders open, a typed letter goes into the files of both.** The second one can't be seen. This is not new in `52bd0e6`. We missed it before.
* **Only the session with the lowest number gets shortcuts.** This is new in `52bd0e6`.

## 2. Steps 48 to 53

| Step | Result | How we know |
|---|---|---|
| 48, the mouse in the editor | **Done** | Test |
| 49, a list that keeps the keyboard | **Done** | Test |
| 50, scrolling to the cursor | **Done** | Test |
| 51, a view pulled out of the dock | **Done** | Test |
| 52, "Move to" an edge | **Done** | Test |
| 53, colours for an older `edit_no` | **Done** | Test, and 3,000 random runs: no line got a wrong colour |
| 53, pasted CR LF | **Done** | Test |
| 53, a long paste | **Done.** 200 KB went out as 209 parts, never more than 4 at once | Test |
| 53, shortcuts with several sessions | **Not done.** Step 55 | Test |

## 3. Step 54: two programs that fill the window

ParticleBuilder uses `THINS_SESS_FLAG_FILL`, as only a session with it gets a dock. A person can have two open: one on their own computer, and one on ParticleMan.

**Today, two problems:**

* **Typing goes into both.** With the cursor in the second one's editor, "Z" was added to the file of the first as well. Both send it to their clients, so a file is changed without anyone seeing it.
* **The second can't be seen.** The first takes the whole window. The second is drawn below it: in a window 800 high, its tabs were at 800.

**Why:** the ids of the editors and lists are made from the tab and element numbers, and `DockArea` uses the same id for every session. Two clients with the same numbers get the same ids, and so share the keyboard. In a debug build, egui also draws its "First use of widget ID" warnings over the window.

**Wanted:**

* Every id is made inside the session's own.
* One session that fills the window is drawn at a time. With more than one, a row at the top shows their titles, and a click changes to that one. A session that has just opened is shown.

**Fix (in the patch):** `push_id` with the session's number in `render_session_in_ui`, an id for each `DockArea`, and a small `SessionSwitch` for the row. How the row looks is yours to choose. The ids are the part that can't wait.

## 4. Step 55: shortcuts go where the person works

**Today:** `focus_sid` is `session_ids.first()`, the lowest session number. Every other session gets no shortcuts at all, also when the person is typing in it. If any program with a lower number is open, Save, Build and Undo in ParticleBuilder do nothing.

**Wanted:** the session that has the keyboard gets them. If none has it, the session that fills the window does.

**Fix (in the patch):** `SessionSwitch` compares egui's focus before and after each session is drawn. When it changes, that session has the keyboard from then on, until another one takes it or it ends.

## 5. What we ran

All on Linux, at `52bd0e6`:

* **Your tests:** all 79 pass. `particlebuilder_window.rs` is the same as ours, but for one `#[allow(dead_code)]`.
* **The two texts stay equal:** our run with lost, doubled and late datagrams, again. Twelve runs, all equal at the end.
* **Dropping a tab with the mouse:** a tab was dropped at 289 places over another view. At 162 of them it went to the left, right, top, bottom or middle, and the layout sent was the one on the screen. The other 127 were between the drop marks, and nothing changed or was sent.
* **The four tests in the patch:** all four fail on `52bd0e6`, and pass with the fixes. Your 79 pass with the fixes too.

**Not checked:** how it looks on a real screen, on macOS or Windows.
