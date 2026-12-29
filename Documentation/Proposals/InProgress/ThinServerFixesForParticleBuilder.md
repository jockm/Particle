# ThinServer 0.2.0: What ParticleBuilder Still Needs

**Status:** Done in ThinServer, and checked. `c0a04d1` has all of it (28 December 2026). Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer) 0.2.0, commit `7455e3d`.
**Goes with:** `ThinServerForParticleBuilder.md`, called "the proposal" here. Its rules are what these steps measure against. The numbers go on from ThinServer's own steps, which end at 34.

## 1. Summary

The messages of steps 11 to 29 are in place, and all 55 tests pass. What is left is mostly in the window code (`src/main.rs`), which those tests don't reach. ParticleBuilder can't be built on the editor or the docking until steps 35 to 43 are done. Its toolbars need step 47.

| Step | Problem | Kind | Found by |
|---|---|---|---|
| **35** | An edit is sent once, and never again | Loses work | Test |
| **36** | A split inside a split, or an empty place, stops ThinServer | Crash | Test |
| **37** | A part of a file sent again after loading stops the network thread | Crash | Test |
| **38** | Typing isn't held during a group of client edits; held edits aren't dropped | Loses work | Test |
| **39** | Git uses a repository other than the project's | Security | Test |
| **40** | The editor has no cursor, selection, clipboard or movement | Not usable | Test |
| **41** | Every editor and list takes every key | Not usable | Test |
| **42** | The layout isn't kept: new files, shares, flags, reset | Not usable | Test, and reading |
| **43** | No menu entries to move or split; no menus on elements | Missing | Reading |
| **44** | Colours, marks and `CODE_STATE` | Smaller | Test, and reading |
| **45** | Git's operations differ from the proposal | Smaller | Reading |
| **46** | The protocol document has no payloads for the new messages | Document | Reading |
| **47** | Rows, columns and group boxes (steps 16 and 17) aren't drawn | Missing | Test |

**Order:** 39 (if git is turned on for anyone), 36 and 37 (small, and they stop the program), 35, 38, 41, 40, 42, 43, 47, then the rest.

"Test" means that we ran it on a copy of `7455e3d`, on Linux, with the window code driven by an `egui::Context` and no screen. "Reading" means that we read the code and didn't run it.

**The first thing to do:** move the drawing code from `src/main.rs` to the library, so `tests/` can reach it. `Context::run` with a `RawInput` is enough to type, click and look at the result. Most of what follows would have been found that way.

## 2. Step 35: send an edit until it is acknowledged

**Today:** `ThinServerApp::update` takes each edit out of `pending_code_events` and sends it once, with no `ACK_REQ`. `edits_in_flight()` is what should send it again, and only a test calls it. After one lost datagram, the client never gets that edit, and `unacked_edits` grows for as long as the session is open.

**Fix:** send from `unacked_edits`, not from `pending_code_events`:

* In `ServerCore::tick`, for each code buffer, send the edits of `edits_in_flight()` (4 at most) that haven't been sent, or were last sent 150 ms ago or more.
* Stop only when `CODE_ACK` covers them, or the session or the element goes. There is no limit to the tries.
* An edit typed in the window should go out at once, not at the next tick.
* `pending_code_events` can then go.

**Test:** the one in the proposal (12, step 20), which isn't in `tests/`: the 232 KB file through a relay that loses, repeats and reorders datagrams, with typing, pasting and client edits. At the end the two CRCs are equal. A shorter one for every run: type 10 letters with the client silent for 10 seconds, then answer; all 10 arrive, in order.

## 3. Step 36: layouts that stop ThinServer

**Today:** `populate_dock_node` splits with an empty list of tabs when a child is itself a split. `egui_dock` 0.14 refuses that with an `assert_ne!`, in release builds too. These stop the program:

* files at the left, and at the right the editor over the output;
* the layout of ParticleBuilder: files, the editor over the output, the debugger;
* any stack with no tabs, unless it comes first. An IDE has an empty main place whenever no file is open.

A split that comes first (the editor over the output, then the debugger) works.

**Fix:** split with the first tab found inside the child, then build the child in that new node. A stack with no tabs is left out when it has no `KEEP_EMPTY` flag. With the flag, it needs something to stand for it, for example a tab id of ThinServer's own that shows an empty page and is never sent to the client.

**Test:** build and draw each of these layouts, and read it back: one stack; two stacks; three side by side; a split as the first, the middle and the last child; splits three deep; an empty main place, first and last. None stops, and each comes back as it was sent (step 42).

## 4. Step 37: a part of a file, sent again

**Today:** `apply_load_chunk` gives `load_buf` away when the text is complete. A part of the same generation that comes after that is copied into the empty buffer, and the thread stops (`code_editor.rs`, line 547). The network thread then serves no board any more. The list of the last 32 requests hides this only for a part sent again soon and with the same `seq`. A text that isn't valid UTF-8 leaves the buffer in the same state.

**Fix:** when the generation is loaded, answer a part of it with success and do nothing. When the text isn't UTF-8, set `load_total` back to `None`, so that it can be sent again.

Other sizes come from the client too. `CODE_STYLE` with a `first_line` far past the end makes `style_lines` that long: 5,000,000 gave 5,000,001 entries for a text of one line. With the largest `first_line`, that is over 100 GB. Lines past the end of the text should be left out.

**Test:** load a text, then send each part again with a new `seq`: each is acknowledged, and the text is the same. Send bytes that aren't UTF-8, get an error, then load a good text in the same generation. Send colours for line 4,000,000,000 of a short text: no memory is taken.

**Also worth doing:** catch a panic in the network thread's loop, report it, and go on. One bad message shouldn't stop every board.

## 5. Step 38: groups of client edits

**Two clocks.** `apply_client_edit` sets the end of the hold from the server's clock (milliseconds since it started). The window asks `is_typing_locked` with the time since 1970. So the hold is always over, and the person can type in the middle of a "replace all". The rest of the group is then refused, and the text is left half replaced.

**Fix:** use the server's clock in the window as well, for the hold and for `CODE_STATE`. While typing is held, keep the keys and apply them when the group ends; today `apply_user_edit` answers with an error and the letter is gone.

**Held edits.** An edit that comes early is acknowledged and kept in `pending_client_edits`. When the edit before it is then refused, the early one stays. In our test, edit 2 came early, edit 1 was refused and then sent again with the right `base`. The server applied the new edit 1, found the old edit 2, and answered edit 1 with `CONFLICT`. The client takes that to mean nothing changed, and the copies differ.

**Fix:**

* When an edit is refused with `CONFLICT`, drop every held edit.
* When the person types, drop every held edit: their `base` is out of date.
* A held edit that fails must not change the answer to the edit that was applied.
* An early edit is acknowledged before it is applied, so the client can't tell what happened to it. `CODE_CHECK_RESP` says the last client edit applied, and our client will ask at the end of each group.

**Test:** type in the window between the first and the last edit of a group: the group is applied whole, and the letters come after it. The three edits above: edit 1 is accepted the second time, and the old edit 2 is gone. After 2 seconds without the last edit of a group, typing works again.

## 6. Step 39: the project's own repository, and no other

**Today:** git is started with `-C <project>` and `GIT_CEILING_DIRECTORIES=<project>`. A ceiling doesn't count for the folder git starts in, so git goes on searching upwards. If the project has no `.git`:

* **It uses the repository around it.** Our test staged and committed a file, and the commit went into the outer repository. `thinsrv_root` is often inside a checkout, so this can easily happen.
* **It uses one the board has made.** A folder that holds `HEAD`, `config`, `objects` and `refs` is a repository to git, and none of those names is blocked. Our test named a program in `config`, as a filter, and `STAGE` ran it. **A board with the `commit` permission can then run any program on the computer.** The ceiling set to the parent folder doesn't prevent this: we tried it.

A project with a `.git` of its own isn't affected.

**Fix,** which we tried for both cases:

* Set `GIT_DIR=<project>/.git` and `GIT_WORK_TREE=<project>`. Git then doesn't search.
* In `from_config`, and again in `open`, refuse a project whose `.git` isn't there, and say so in the log.

**Also:**

* Set `GIT_LITERAL_PATHSPECS=1`. Without it, the path `:/` stages every file in the project.
* Set `GIT_SSH_COMMAND="ssh -o BatchMode=yes"`, so that ssh fails and doesn't wait for a password.
* When a job is stopped, stop the programs git started as well. Today the readers wait until those end, and the project stays locked meanwhile.

**Test:** a project without `.git` inside a repository: `GIT_OPEN` is refused, and the outer repository is unchanged. A project with a made-up `HEAD`, `config`, `objects` and `refs`: refused, and the program named there doesn't run. The path `:/` stages nothing.

## 7. Step 40: an editor one can edit in

**Today** the editor takes letters, Enter, Tab and Backspace, at the place the client last put the cursor. In our test, Right, End, Delete, paste, cut and a click changed nothing. No cursor and no selection is drawn. `CODE_VIEW` sets the cursor but doesn't scroll to it: for line 800, line 0 stayed at the top. `focus_requested` is set and never used.

**What it needs,** from the proposal's 3.1:

* A cursor that is drawn and blinks, and a selection that is drawn.
* Movement: the arrows, Home and End, Page Up and Down, by word, to the start and end of the text. With Shift, each selects.
* The mouse: a click puts the cursor, a drag selects, a double click selects a word.
* Delete and Backspace, also of a selection. Typing replaces a selection.
* Cut, copy, paste and select all. A paste is one group of edits.
* `CODE_VIEW` scrolls to the cursor, and gives the editor the keyboard when asked. Moving the cursor out of view scrolls too.
* When a client edit is applied, or the text above the cursor changes, the cursor stays at the same letter.

**Fix:** drawing our own rows and keeping our own cursor is right for a large file, as `TextEdit` lays out all of its text. egui's `Galley` gives the place of a letter in a row, and the letter at a place, for the cursor and the mouse. An `Event::Text` that comes with Ctrl or Cmd shouldn't type.

**Test,** without a screen: each key and mouse action above, on a text with short, long and empty lines and with letters of more than one byte, compared with the text and the cursor expected.

## 8. Step 41: one part of the window has the keyboard

**Today:** `draw_code` and `draw_list` look at all of the window's keys, and don't ask whether they have the keyboard. With a list and two editors on the screen and nothing clicked:

* a letter went into both editors;
* Enter in the editor also sent `OPEN` for the row selected in the list. In an IDE, each new line opens a file;
* from reading: the up and down arrows move the selection of every list.

**Fix:** give each editor and list an egui id and `Sense::click_and_drag`, ask for the focus on a click, and read keys only when `has_focus` is true. For the editor, `EventFilter` keeps Tab, the arrows and Escape from moving the focus. The same for shortcuts: only the session that has the keyboard should get them. Today, every session is asked, and the first one that wants the key takes it.

**Test:** the list and the two editors: a letter goes only to the one that was clicked; Enter in an editor sends no `ITEM_EVT`; the arrows move only the list that has the focus. Typing in an input reaches neither.

## 9. Step 42: a layout that is kept

| Problem | Found by | Fix |
|---|---|---|
| **A tab made after `LAYOUT_SET` isn't shown,** and a closed one stays as "Tab N". The dock is built again only when `layout_no` changes. An IDE opens and closes files all the time | Reading | After each frame, compare the tabs of the session and the dock. Add new ones to the main place, take out those that are gone |
| **Reset Layout does nothing.** It puts the first layout back in the session, but the dock keeps its own, as `layout_no` is the same. The next frame writes the old one back | Reading | Build the dock again after a reset |
| **A second `LAYOUT_SET` with the same `layout_no` is ignored** | Reading | Build the dock again after every `LAYOUT_SET` |
| **Three places side by side come out wrong.** Sent 200, 600 and 200; the first got 400 | Test | A binary split's part is the child's share of what is left: 200 of 1,000, then 600 of 800 |
| **The shown tab isn't kept.** The last tab of a stack is shown, not `shown_tab` | Test | Set the active tab after building |
| **Stack flags are lost.** Every flag comes back as 0, so the main place is forgotten | Test | Keep the flags beside the dock, by stack, and put them back |
| **`LAYOUT_EVT` is sent when nobody changed anything,** as the layout read back differs for the reasons above | Reading | Send it only when the person has changed something, and at the end of a drag, not in every frame of it |

A split of three may come back as two splits of two. That is fine for us, as long as the places have the same sizes.

**Test:** a layout sent and drawn for 10 frames gives no `LAYOUT_EVT`. A tab opened later is in the main place. A closed one is gone. After a drag and a reset, the layout is the first one, and one `LAYOUT_EVT` says so. The shares, flags and shown tab come back as sent.

## 10. Step 43: context menus

**Today** a tab's menu has the client's entries, Close and Reset Layout. `MENU_SET` for an element is kept, but nothing shows it.

**On a tab,** ThinServer's own entries, which the person asked for by name:

* Move to: left edge, right edge, bottom edge, and each other stack, named by its shown tab.
* Split: left, right, up, down.
* Close, Close Others, Reset Layout.

`DockLayout::drop_tab` and `move_tab` do most of this already, with tests. They act on the layout, so the dock has to be built again after them (step 42).

**On an element:** a right click on a list's row shows the menu that its `menu_no` names, and first selects the row. In an editor, it shows menu 1 in the text and menu 2 in the margin, and keeps the selection. The entry chosen is an `ITEM_EVT` of kind 1, with the row, the place in the text, or the line.

**Test:** each entry that moves or splits gives the same layout as `drop_tab`, and one `LAYOUT_EVT`. A right click on a row, then an entry, gives one `ITEM_EVT` with that row and that entry.

## 11. Step 44: colours, marks and the state

* **Lines count from 0** in `CODE_STYLE` and in `top_line`, but the margin's marks and clicks count from 1, while the code that moves marks counts from 0. The proposal didn't say, which is our mistake. We ask for **0 everywhere in messages**; only the number shown in the margin starts at 1.
* **Colours for an older `edit_no`** should follow their lines. Today a line that has moved gets the colours of the line that was there before.
* **Typing in a line** takes all of its colours away until new ones come, so it flashes. Keep them, moved by the edit, with new letters in the colour of the letter before.
* **A breakpoint that is off** (kind 2) isn't drawn.
* **`CODE_STATE` is sent again when nothing has changed,** several times a second for each editor, and its `line_count` is always 0. Send it when the cursor, the selection or the view changes, with the lines in view. On a board, each one costs time.

**Test:** colours sent for the edit before a new line at the top: every line below has its own colours. An editor nobody touches sends no `CODE_STATE` in 100 frames. A mark on line 5 is drawn at the margin's number 6, and a click there answers 5.

## 12. Step 45: git's operations

| Operation | Today | Needed |
|---|---|---|
| `LOG` | Always the last 100, one line each, without author or time. The input isn't used | How many and from where; for each commit the hash, author, time and first line, with NUL between |
| `SHOW` | A commit's differences. `commit:path` as the input gives the file, by luck | The input is a commit and a path, and the output is the file. ParticleBuilder uses it to show old and new side by side |
| `STATUS` and the others | Git's error text is mixed into the output, so a warning breaks the format | The output alone. The error text only when `exit` isn't 0 |
| `GIT_WRITE` | Has no offset, so two parts that cross end up in the wrong order | The offset, as in the proposal |
| `GIT_RUN` | A second one answers `CONFLICT` | It only acknowledges, so that a retry is safe |
| A job stopped by the time limit | State 2 (ended) | State 3 (stopped at a limit) |

The layout of `GIT_READ_RESP` differs from the proposal (`exit` is a `u32`, and there is an `offset`). That is fine, and better. It only needs to be in the document.

## 13. Step 46: the protocol document

Sections 3.4, 3.5 and 3.9 name the new messages, but don't give their payloads: `KEYS_SET`, all the `CODE_` messages, `LAYOUT_SET`, `MENU_SET`, `LIST_ROWS`, `LIST_REMOVE`, `ITEM_EVT` and the `GIT_` messages. A client can't be written from it. For each, please add the fields in order, as for the older messages, and:

* the rules for `edit_no`, `base`, `CONFLICT`, groups and `CODE_ACK`;
* that lines count from 0 (step 44);
* that a layout is shown only in a session with `THINS_SESS_FLAG_FILL`. Today it is ignored without a word in any other.

`thinsrv.example.toml` still sets `max_tabs_per_session = 16`, so whoever copies it doesn't get the new 64. It could also show `[[clients.git]]`.

## 14. Step 47: rows, columns and groups in the window

**Today:** `plan_layout_rows` puts the elements into rows correctly, and `tests/ui_layout.rs` tests that. But the window's `begin_layout_row` and `end_layout_row` only call `end_row()`, as before steps 16 and 17, and that does nothing outside a grid. `draw_group_begin` draws its box round the title only. In our test:

| Sent | Drawn |
|---|---|
| Three labels: `NEW_ROW`, `AUTO`, `AUTO` | One under another, all at x = 8 |
| `COLS` with 2, four labels | One under another, all at x = 8 |
| A group with two labels | A box round the title. The labels are below it, outside |

**Fix:** the backend keeps a stack of child `Ui`s. `begin_layout_row` opens one that lays out from left to right (wrapping, for `AUTO`; with columns of the same width, for `COLS`), and `end_layout_row` closes it and gives its size to its parent. `draw_group_begin` opens a framed one, and `draw_group_end` closes it. Or change `UiBackend` so that a row and a group take a closure, which is how egui works itself.

**Test,** in the window, by the places of the drawn text: `NEW_ROW`, `AUTO`, `AUTO` have the same y and a growing x. `COLS` with 2 gives two values of x and two of y for four labels. The labels in a group are inside its box, also in a group within a group.

## 15. What we checked and found right

* All 55 tests pass on Linux.
* `.git` is closed to clients in every form we asked for, in the file operations and in the 9P2000 server. This is step 28, and it is complete.
* An error is sent in place of an acknowledgement, not after it.
* The limits, the capability bits and the message numbers are as proposed.
* Loading in any order, the CRC, and the refusal of an edit with an old `base` are right.
* A split as the first child, and all layouts of two places, are built correctly but for the flags and the shown tab.

## 16. When it is ready for ParticleBuilder

A small test client, with a layout of files, an editor over an output list, and a second editor:

1. opens `kernel.act` (232 KB) through the relay that loses datagrams;
2. types, pastes, selects and cuts for an hour, by script, while the client replaces text;
3. opens and closes 20 files, moves views from the menu and by dragging, and starts again with the saved layout.

At the end the CRCs are equal, the layout is the one left, and nothing has stopped. This is phase 1 of the Road to ParticleBuilder.
