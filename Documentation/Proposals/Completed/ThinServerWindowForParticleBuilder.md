# ThinServer 0.2.0 at `959a38a`: Steps 35 to 47 Checked, and What Is Left

**Status:** Done in ThinServer `52bd0e6` (28 December 2026), and the shortcuts of step 53 in `c0a04d1`. See `ThinServerSessionsForParticleBuilder.md`. Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer), commit `959a38a`.
**Goes with:** `particlebuilder_window.patch`, beside this file: ten tests, and a trial fix for nine of them. It applies to `959a38a` with `git apply`.
**Before it:** `ThinServerFixesForParticleBuilder.md` (steps 35 to 47).

## 1. Summary

The hard part is done: no edit is lost, the crashes are gone, and git is safe. What is left is in the window, and shows up with a mouse. **The editor ignores every click,** and the file list loses the keyboard as soon as it is clicked. The tests in `ts7_fixes.rs` and `soak_phase1.rs` send keys only, so they pass.

Six steps are left, 48 to 53. The patch fixes all of them but the first part of 53.

## 2. Steps 35 to 47

| Step | Result | How we know |
|---|---|---|
| 35, edits sent until acknowledged | **Done** | Our own test (section 9) |
| 36, layouts that stopped ThinServer | **Done** | Test, also with the last file closed and opened again |
| 37, a part of a file sent again | **Done** | Test |
| 38, groups of client edits | **Done.** Letters typed meanwhile come after the group | Test |
| 39, the project's own repository | **Done.** Both of our attacks are refused | Test |
| 40, an editor one can edit in | **Keys done, mouse not** | Test. Step 48, and scrolling: step 50 |
| 41, one part has the keyboard | **Done for editors, not for lists** | Test. Step 49 |
| 42, a layout that is kept | **Done,** but for views pulled out | Test. Step 51 |
| 43, context menus | **Done on tabs and lists.** The editor's can't be opened, and "Move to" an edge often does nothing | Test. Steps 48 and 52 |
| 44, colours, marks, state | **Done,** but for older colours | Test. Step 53 |
| 45, git's operations | **Done** | Your tests, and reading |
| 46, the protocol document | **Done.** A client can be written from it | Reading |
| 47, rows, columns, groups | **Done** | Your test, by the places drawn |

All of your own tests pass on Linux.

## 3. Step 48: the mouse in the editor

**Today:** a click doesn't put the cursor, a double click and a drag don't select, a click in the margin sends nothing, and neither of the editor's menus opens. Only the keyboard focus is taken.

**Why:** `draw_code` calls `ui.interact(out.inner_rect, editor_id, click_and_drag)` after the rows are drawn. In egui the later one lies on top, so it takes every click from the text and the margin below it.

**Fix (in the patch):** the same call before the rows. Clicks beside the text still give the editor the keyboard.

**Also:** the menu of the text sends the cursor's place. It should send the place that was clicked, or "Go to definition" looks at the wrong word. The patch keeps it in `menu_at`.

## 4. Step 49: a list that keeps the keyboard

**Today:** after a click on a row, the arrows and Enter do nothing.

**Why:** the row asks for the focus for `list_id`, but no widget has that id. egui takes the focus away from an id that isn't used in a frame. Without a focus filter, the arrows would also move the focus elsewhere.

**Fix (in the patch):** `ui.interact` with `list_id` behind the rows, and `set_focus_lock_filter` for the arrows while the list has the focus.

## 5. Step 50: scrolling to the cursor

**Today, two problems:**

* **It misses.** For line 800, the top was line 661, and line 800 wasn't on the screen. For line 6,500, the top was 5,459. The arrow keys leave the screen in the same way in a long file. `show_rows` adds the space between rows to the height it is given, and the target doesn't.
* **It jumps.** Every key moves the cursor's line to a third of the way down, even when it could be seen already. The text moves under the person's hands.

**Fix (in the patch):** count with `row_height + item_spacing.y`, and scroll only when the line isn't in view.

## 6. Step 51: a view pulled out of the dock

**Today:** a tab dropped in open space becomes a window of its own (`egui_dock` allows this). The layout is read from the main surface only, so the tab counts as missing and is added to the main place as well. It is then there twice, and the client is told a layout the person didn't make.

**Fix (in the patch):** `allowed_in_windows` answers false. Views in windows of their own can come later, with a place for them in the layout message.

## 7. Step 52: "Move to" an edge

**Today:** Left Edge, Right Edge and Bottom Edge split the place the tab is in. When the tab is alone there, nothing changes. In our test, "Debugger > Move to > Left Edge" left it at the right. For an IDE this is the entry people will use most.

**Wanted:** the edge of the whole window. The tab gets a new place along all of that side, with a quarter of the space.

**Fix (in the patch):** `DockLayout::move_tab_to_window_edge`. The entries under Split stay as they are.

## 8. Step 53: smaller things

* **Colours for an older `edit_no`** still go to the wrong lines, when a line was added or taken away above. With one new line at the top, line `bb` got the colour made for `cc`. **Not in the patch.** Either keep the line changes since the oldest unacknowledged edit and move the colours by them, or leave out a message whose `edit_no` is older than the last change in the number of lines. For the second, the client sends them again, and the test needs changing to "no wrong colours".
* **Pasted CR LF** stays in the text. The protocol says that lines end in a single newline. In the patch.
* **Shortcuts with several sessions:** `emit_shortcuts` is true for every session when there is more than one, so the first that wants a key takes it. From reading, not in the patch. It matters when two ParticleBuilders are open.
* **A long paste** sends all of its parts at once, and only the retries keep to 4. From reading, not in the patch. A small client loses most of them and waits for the retries. Sending through `take_due_edits` alone would do.

## 9. What we ran

**The two texts stay equal.** `soak_phase1.rs` edits from the client only when the server has nothing on its way, and gives the acknowledgements directly to the buffer. So we wrote one of our own, through `handle_inbound` and a socket: both sides edit at the same time, 20% of the datagrams are lost in each direction, some are doubled, and they arrive in any order. It types, pastes, selects and sends groups, with letters of two and three bytes. Twelve runs, of 6,000 steps each: about 3,600 letters typed and 1,900 client edits accepted, 174 refused and tried again. **The texts were equal at the end of every run.**

**The window:** the ten tests in the patch. All ten fail on `959a38a`, and nine pass with the fixes. The tenth is the colours of step 53. Your own tests pass with the patch too.

**Not checked:** how it looks on a real screen, on macOS or Windows, and dropping a tab on each edge with the mouse. Please try those by hand once.
