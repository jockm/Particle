# Proposal: ThinServer Additions for ParticleBuilder

**Status:** Done in ThinServer 0.2.0 (`4877aac`, 29 December 2026): steps 20 to 29, with the later fixes of steps 30 to 57. Proposed 28 December 2026; the text below is from before it was built. Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer), protocol version 1, as of commit `dc41184`.
**Needed by:** ParticleBuilder, an IDE whose window ThinServer draws. It runs on macOS, Linux and Windows, and on ParticleMan, the OS for groups of Particle cores.
**Goes with:** `ThinServerWindowLayout.md` (steps 11 to 19), which is done too. This document continues its numbers, and doesn't repeat it.

## 1. What to add and change

An IDE needs four things ThinServer doesn't have: a code editor, several views side by side that the person can move, context menus, and lists with levels (files, problems, variables). When it runs on ParticleMan, it also needs ThinServer's computer to run git.

| Step | Add or change | Section | Needed for |
|---|---|---|---|
| 11, 15, 16, 17, 19 | From `ThinServerWindowLayout.md`: errors in place of acknowledgements, order, layout, groups, the read-only flag | That document | The first version |
| **20** | **Add** a code editor element | 3 | The first version |
| **21** | **Add** its colours, margin marks and view | 4 | The first version |
| **22** | **Add** docking, level 1: views at the edges, stacks, a split editor | 5 | The first version |
| **23** | **Add** docking, level 2: any tab dropped on any edge | 5 | The goal, not the minimum |
| **24** | **Add** context menus | 6 | The first version |
| **25** | **Add** a list element with levels | 7 | The first version |
| **26** | **Add** keyboard shortcuts | 8 | The first version |
| **27** | **Change** the window and the limits: a session that fills the window, more tabs | 9 | The first version |
| **28** | **Change** file serving: clients can't touch `.git` | 10 | Now: it matters without the rest |
| **29** | **Add** git operations | 11 | ParticleBuilder on ParticleMan, later |

The best order: 28 (small, and useful alone), then 20, 22, 25, 24, 26, 27, 21, and 23 and 29 last. Step 20 is the largest, and the one everything waits for.

**What is fixed and what isn't.** The rules under "Must" are what ParticleBuilder relies on. The message layouts are a suggestion, complete enough to build from, and yours to change.

## 2. Conventions, and what a server supports

Everything follows the protocol as it is: unsigned little-endian fields, 16-bit aligned, `u32` as low word then high word, payloads of at most 1,024 bytes, text in UTF-8 padded to an even length. A client that uses none of this sees no change, except for step 28.

New capability bits (bit 7 is `THINS_CAP_UI_LAYOUT`, from the other document):

| Bit | Constant | Means the server supports |
|---|---|---|
| 8 | `THINS_CAP_CODE` | Steps 20 and 21 |
| 9 | `THINS_CAP_DOCK` | Step 22. Step 23 needs no bit, as its messages are the same |
| 10 | `THINS_CAP_ITEMS` | Steps 24, 25 and 26 |
| 11 | `THINS_CAP_GIT` | Step 29, and it is turned on for this client |

New message types, all free today:

| Type | Constant | Direction | Step |
|---|---|---|---|
| `0x1B` | `THINS_MSG_KEYS_SET` | To the server | 26 |
| `0x25` to `0x28` | `THINS_MSG_CODE_LOAD`, `CODE_EDIT`, `CODE_ACK`, `CODE_CHECK` | To the server | 20 |
| `0x29` to `0x2B` | `THINS_MSG_CODE_STYLE`, `CODE_MARK`, `CODE_VIEW` | To the server | 21 |
| `0x2C` | `THINS_MSG_LAYOUT_SET` | To the server | 22 |
| `0x2D` | `THINS_MSG_MENU_SET` | To the server | 24 |
| `0x2E`, `0x2F` | `THINS_MSG_LIST_ROWS`, `LIST_REMOVE` | To the server | 25 |
| `0x31`, `0x32` | `THINS_MSG_CODE_EVT`, `CODE_STATE` | To the client | 20, 21 |
| `0x33` | `THINS_MSG_LAYOUT_EVT` | To the client | 22 |
| `0x34` | `THINS_MSG_ITEM_EVT` | To the client | 24, 25 |
| `0x35` | `THINS_MSG_CODE_CHECK_RESP` | To the client | 20 |
| `0x90` to `0x96` | `THINS_MSG_GIT_...` | Both | 29 |

New element types: `THINS_TYPE_CODE` (11) and `THINS_TYPE_LIST` (12). New error: `THINS_ERR_CONFLICT` (17).

## 3. The code editor element (step 20)

**Today:** an input is one line, and a text in a message is at most 128 bytes.

ThinServer draws the text and the cursor and takes the keys, so typing shows at once. ThinServer and the client each have a copy of the text. ThinServer's is the one the person sees, and the client's is the one that is saved.

### 3.1 Must

* **Hold a whole source file.** The test file has 6,567 lines and 232 KB. Typing and scrolling in it stay smooth.
* **Never lose or reorder an edit.** One lost edit makes the copies differ, and the next save damages the file.
* **The person's typing is never refused or delayed.** When both sides change the text at once, the client's change is the one that is refused, and the client tries again.
* **A difference can be found and put right** (3.4).
* The usual editing: a cursor, selection with Shift and the mouse, cut, copy and paste, words and lines by keyboard, scrolling both ways, line numbers, a fixed-width font. Enter and Tab type into the text.
* **No undo of its own.** The client keeps the undo list, as it also covers the client's changes. Undo and redo reach it as shortcuts (step 26).
* With `THINS_ELEM_FLAG_READONLY` (step 19): the text can be selected and copied, and not changed.

**`UI_EVT` can't carry the edits as it works today.** The server sends an event again every 150 ms, and drops it without a word after 5 tries. An event that is sent again can also arrive after a later one. So edits get numbers of their own.

### 3.2 Loading a text

`DISPLAY_SET` or `ELEM_UPSERT` makes the element. Then:

**`CODE_LOAD` (`0x25`)**: `tab_id`, `elem_id`, `generation (u16)`, `len (u16)`, `total (u32)`, `offset (u32)`, `data[align2(len)]`.

* A new `generation` starts a new text. The parts may come in any order, and each is acknowledged.
* Until all `total` bytes are there, the text is shown as it comes and can't be changed.
* Lines end in a single newline (10). The client changes CR LF before it sends, and back when it saves.

### 3.3 Changing a text

An edit says: at byte `at`, take out `removed` bytes and put in `data`. Every place is in bytes from the start of the text, and never inside a UTF-8 character.

**`CODE_EVT` (`0x31`)**, what the person changed: `tab_id`, `elem_id`, `generation (u16)`, `reserved (u16)`, `edit_no (u32)`, `base (u32)`, `at (u32)`, `removed (u32)`, `len (u16)`, `reserved (u16)`, `data[align2(len)]`.

* `edit_no` counts the person's edits in this generation: 1, 2, 3 and on. `base` is the number of the last client edit that was in the text before it.
* An edit too long for a message (a paste) is several, each with a number of its own. All but the last have `THINS_FLAG_MORE` in the header.
* Letters typed in a row may be sent together as one edit.

**`CODE_ACK` (`0x27`)**: `tab_id`, `elem_id`, `generation (u16)`, `reserved (u16)`, `edit_no (u32)`: the client has every edit up to this one.

* The server keeps each edit until it is acknowledged, and sends again from the first one missing. **It doesn't give up while the session is open.**
* At most 4 edits are on their way at once. ParticleMan keeps no more for a program today.

**`CODE_EDIT` (`0x26`)**, what the client changes: the fields of `CODE_EVT`, the other way round: `edit_no` counts the client's edits, and `base` is the last of the person's edits the client has.

* If `base` isn't the person's newest edit, the text has changed meanwhile: the server answers `THINS_ERR_CONFLICT` and changes nothing. The client takes the edits on their way, works its own out again and sends it again.
* The client changes its own copy only when its edit is accepted. With this rule, the two copies can't cross.
* A group of edits (replace all) has `THINS_FLAG_MORE` on all but the last. From the first to the last the person can't type, for 2 seconds at most; then the server ends the group.
* The server applies the client's edits in the order of their numbers. One that comes early waits for those before it. A number that was refused is used again.

### 3.4 Checking

**`CODE_CHECK` (`0x28`)**: `tab_id`, `elem_id`. The answer, **`CODE_CHECK_RESP` (`0x35`)**: `tab_id`, `elem_id`, `generation (u16)`, `reserved (u16)`, `edit_no (u32)`, `client_edit_no (u32)`, `length (u32)`, `crc (u32)` (CRC-32 of the text, as in zlib).

The client asks before each save. If its own copy differs at the same two edit numbers, it loads the text again under a new generation, and tells the person.

### 3.5 Hints for building it

* `UiHost::render_session` clones every element of the tab on every frame, and puts them back. A 232 KB text should be kept outside `UiElement`.
* `TextEdit::multiline` lays out all of its text. A view that lays out only the visible lines is probably needed for the test file.
* New limits for the configuration, suggested: `max_code_bytes`, 1 MiB for an element, and 8 MiB for a session. More is `THINS_ERR_QUOTA_EXCEEDED`.

## 4. Colours, marks and the view (step 21)

ThinServer knows no languages. The client says which part of a line is a keyword or a comment, and ThinServer's theme chooses the colour.

**`CODE_STYLE` (`0x29`)**: `tab_id`, `elem_id`, `generation (u16)`, `line_count (u16)`, `edit_no (u32)`, `first_line (u32)`, then for each line `run_count (u16)` and its runs: `start (u16)`, `len (u16)`, `style (u16)`, in bytes from the start of the line.

| Style | Meaning | Style | Meaning |
|---|---|---|---|
| 0 | Plain | 6 | Function |
| 1 | Keyword | 7 | Constant |
| 2 | Type | 8 | Operator |
| 3 | Number | 9 | Label or register |
| 4 | String | 10 | Directive |
| 5 | Comment | 11 | Heading |

* The colours were worked out for the text at `edit_no`. A line the person has changed since then keeps the colours it has, as new ones are on their way. Other lines take them, at the place they have moved to.
* Colours move with their text, and typed letters take the colour of the letter before them.

**`CODE_MARK` (`0x2A`)**: `tab_id`, `elem_id`, `generation (u16)`, `kind (u16)`, `edit_no (u32)`, `count (u16)`, `reserved (u16)`, `lines[count] (u32[])`. It replaces all marks of that kind. The kinds: 1 breakpoint, 2 breakpoint that is off, 3 error, 4 warning, 5 where the program is stopped (the whole line stands out), 6 changed since the last commit. Marks move with their lines. A click in the margin is an `ITEM_EVT` (section 6) with the line.

**`CODE_VIEW` (`0x2B`)**: `tab_id`, `elem_id`, `generation (u16)`, `flags (u16)`, `edit_no (u32)`, `cursor (u32)`, `anchor (u32)`: puts the cursor there, selects up to `anchor` (the same place for no selection), and scrolls to it. Flag bit 0 also gives the editor the keyboard.

**`CODE_STATE` (`0x32`)**, to the client: `tab_id`, `elem_id`, `generation (u16)`, `line_count (u16)`, `edit_no (u32)`, `top_line (u32)`, `cursor (u32)`, `anchor (u32)`. Sent when the person moves the cursor or scrolls, at most 10 times a second. Only the newest matters, so it isn't acknowledged. The client uses it to colour the lines in view first.

## 5. Docking (steps 22 and 23)

**Today:** a session shows one tab at a time, as one column.

Every view and every open file is a tab, as tabs are now. Docking shows several at once. A **stack** is a place with one or more tabs, one of them shown. A **split** puts stacks or other splits side by side, or one above another.

### 5.1 Must

| | The person can |
|---|---|
| **Level 1 (step 22)**, as in VS Code or Zed | Move a view to the left, right or bottom; stack views; split the middle to the right or down; drag tabs between stacks; drag the edges |
| **Level 2 (step 23)**, as in JetBrains or Eclipse | Drop any tab on any edge of any stack, which splits it there, or on its middle, which adds it to the stack |

* Dragging, and showing where a tab will land, happen in ThinServer, with no message until it is done.
* What dragging does, the tab's context menu does too (section 6).
* A session that never sends `LAYOUT_SET` looks as it does today.
* Pulling a tab out into a window of its own is not asked for now.

### 5.2 Messages

**`LAYOUT_SET` (`0x2C`)**: `layout_no (u16)`, `node_count (u16)`, then the nodes, each parent before its children:

* a split: `kind (u16)` (1 side by side, 2 one above another), `share (u16)`, `child_count (u16)`;
* a stack: `kind (u16)` (3), `share (u16)`, `tab_count (u16)`, `shown_tab (u16)`, `flags (u16)`, `tab_ids[tab_count]`.

`share` is a node's part of its parent, in thousandths. Stack flags: bit 0, it is the main place, where a new tab goes that no layout names; bit 1, it stays when it is empty.

**`LAYOUT_EVT` (`0x33`)**, to the client, when the person has changed the layout: the same payload. It is sent with `ACK_REQ`; a newer one replaces one that is still waiting. The client saves it, and sends it back as `LAYOUT_SET` the next time.

* If a layout names a tab that isn't there, the tab is left out. A tab that no layout names goes to the main place.
* `tab_id` 0 ("the current tab") means the tab that has the keyboard.

**Tabs:** two flags for `TAB_SET`: `THINS_TAB_FLAG_CLOSABLE` (`1 << 2`), a close button; `THINS_TAB_FLAG_MODIFIED` (`1 << 3`), a mark that says it isn't saved. The close button closes nothing by itself: it sends `UI_EVT` with a new kind, `THINS_EVT_TAB_CLOSE` (6), and the client answers with `TAB_CLOSE`, perhaps after asking the person about unsaved text.

### 5.3 Hints for building it

* [`egui_dock`](https://docs.rs/egui_dock/) and [`egui_tiles`](https://github.com/rerun-io/egui_tiles) both do docking for egui. ThinServer uses egui 0.29.1, and each release of theirs goes with one egui version. We haven't tried either. If one fits, it may give both levels at once.
* `UiHost::render_session` draws only `active_tab_id`. It would draw the shown tab of every stack.

## 6. Context menus (step 24)

**Today:** none.

**ThinServer's own**, on a tab of a session with a layout: move to the left, right, bottom or another stack; split left, right, up or down; close (when closable), close others; reset the layout. "Reset the layout" goes back to the first `LAYOUT_SET` of the session, or to a later one with `layout_no` 0. They send only what dragging would: a `LAYOUT_EVT`, or `TAB_CLOSE` events.

**A client's:**

**`MENU_SET` (`0x2D`)**: `tab_id`, `elem_id`, `menu_no (u16)`, `entry_count (u16)`, then for each entry `entry_id (u16)`, `flags (u16)`, `text_len (u16)`, `text[align2(text_len)]`.

* `elem_id` 0 is the tab itself: its entries come before ThinServer's.
* An element can have several menus, by `menu_no`. A list's rows name theirs (section 7). A code editor's text has menu 1, and its margin menu 2.
* Entry flags: bit 0 grey, bit 1 ticked, bit 2 a line above it.
* ThinServer opens the menu without asking the client. With an `entry_count` of 0, the menu goes.

**`ITEM_EVT` (`0x34`)**, to the client, with `ACK_REQ`: `tab_id`, `elem_id`, `kind (u16)`, `entry_id (u16)`, `item (u32)`.

| Kind | When | `item` |
|---|---|---|
| 1 | A menu entry was chosen (`entry_id`) | The row; the place in the text; the line, for the margin |
| 2 | A row was selected | The row |
| 3 | A row was opened: a double click, or Enter | The row |
| 4, 5 | A row's children were shown, or hidden | The row |
| 6 | A click in the editor's margin | The line |

## 7. A list with levels (step 25)

**Today:** a row would be a button. A message holds 32 elements, and a tab 128.

`THINS_TYPE_LIST` is one element with rows, which can hold rows of their own: files in folders, problems, changes, the call stack, variables.

**`LIST_ROWS` (`0x2E`)**, which adds rows or changes them: `tab_id`, `elem_id`, `flags (u16)`, `row_count (u16)`, then for each row `row_id (u32)`, `parent (u32)`, `after (u32)`, `flags (u16)`, `icon (u16)`, `menu_no (u16)`, `text_len (u16)`, `text[align2(text_len)]`.

* `parent` 0 is the top level. `after` is the row it follows, 0 to be first.
* A `parent` or `after` that isn't known is `THINS_ERR_BAD_ID`. The client waits for the acknowledgement of the rows it builds on.
* Message flag bit 0: take out every row first.
* Row flags: bit 0 it has children, bit 1 they are shown, bit 2 bold, bit 3 grey, bit 4 selected.
* Icons are names, as styles are: 0 none, 1 file, 2 folder, 3 error, 4 warning, 5 information, 6 added, 7 changed, 8 deleted.
* A row with children that the client hasn't sent yet: opening it sends the event, and the client then sends them. So a large folder costs nothing until it is opened.

**`LIST_REMOVE` (`0x2F`)**: `tab_id`, `elem_id`, `count (u16)`, `reserved (u16)`, `row_ids[count] (u32[])`: takes out the rows, and all the rows under them.

**Must:** 4,096 rows in a list, a row's text up to 255 bytes, moving and opening with the arrow keys, and keeping its place and selection when rows change.

## 8. Shortcuts (step 26)

**Today:** a key reaches a client only from an input or the terminal.

**`KEYS_SET` (`0x1B`)**: `count (u16)`, `reserved (u16)`, then for each `key_id (u16)`, `modifiers (u16)`, `key (u16)`. It replaces the session's list.

* Modifiers: bit 0 primary (Cmd on macOS, Ctrl elsewhere), bit 1 Shift, bit 2 Alt, bit 3 Ctrl on every system. `key` is the capital letter, digit or sign in ASCII, or 256 and up: 257 to 268 for F1 to F12, 269 Escape, 270 Enter, 271 Tab.
* Pressing one sends `UI_EVT` with a new kind, `THINS_EVT_KEY` (7), and `key_id` as its value, whatever part of the session's window has the keyboard. Nothing else gets that key.
* Cut, copy, paste and select all stay ThinServer's, and can't be taken.

## 9. The window and the limits (step 27)

| Today | Asked for |
|---|---|
| Every session is a small window inside ThinServer's | A `SESSION_OPEN` flag, `THINS_SESS_FLAG_FILL` (`1 << 1`): the session fills ThinServer's window. If two ask, tabs at the top choose between them |
| `win_w_hint` and `win_h_hint` are kept and not used | Used as the first size of a window that doesn't fill |
| 16 tabs a session (`max_tabs_per_session`) | 64, as every open file is a tab |
| `THINS_MAX_TITLE_BYTES` is 64, but the router checks titles against 128 | One of the two. 64 is enough for us |

Each session has an "80x25 Console" button at the top. A session that fills the window should show it only when a terminal is attached.

## 10. Keeping clients out of `.git` (step 28)

**Today:** a client that may write can write anywhere in its root, also in a `.git` folder.

**Why it matters:** git runs programs that `.git/config` and `.git/hooks` name. The [git documentation](https://man7.org/linux/man-pages/man7/gitsecurityboundary.7.html) says not to run git in a `.git` folder one doesn't trust. So a board that can write there can run any program on ThinServer's computer, the next time the person uses git in that folder. **This is true today, without steps 1 to 27 or 29.**

**Must:**

* Refuse to open for writing, delete, rename (from or to), create, or set attributes on any path with a part called `.git`: `THINS_ERR_ACCESS_DENIED`. A `.git` that is a file counts too.
* Compare without regard to capitals, and as the computer's own file system does: on Windows, `GIT~1` and `.git.` are the same folder.
* The same for the 9P2000 server.

**Better:** refuse to read or list it as well. A `.git/config` can hold a password in an address. A configuration key can turn the rule off for one client.

## 11. Git operations (step 29)

On ParticleMan there is no git, but the project's files are on ThinServer's computer. ThinServer runs git there, with the person's own settings and keys, which never go to the client. ParticleBuilder on macOS, Linux and Windows doesn't use this.

### 11.1 Must

1. **Off by default.** The configuration turns it on for one client and names each project folder, inside that client's root:

   ```toml
   [[clients]]
   ip = "192.168.1.50"
   root_dir = "./thinsrv_root/pano_g2"

   [[clients.git]]
   project = "work/hello"
   allow = ["read", "commit", "remote"]
   ```

2. **A fixed list of operations**, not commands. A client can never give git an option.
3. **Step 28 comes first,** and can't be turned off for a client that has git.
4. Git is started directly, with no shell. File names, branch names and messages go in as data: after `--`, or through git's standard input. A branch name that begins with `-` is refused.
5. Git is told which repository to use, and doesn't search for one. Hooks and `core.fsmonitor` are off, external and text-converting difference programs too, and submodules aren't entered.
6. Git never waits for the person: no password question, no editor. If it needs one, it fails.
7. Jobs run outside the network thread, one at a time for a project. A job has a time limit (120 s suggested) and an output limit (4 MiB).

### 11.2 Operations

| `op` | Constant | `allow` | Input | Output |
|---|---|---|---|---|
| 1 | `THINS_GIT_STATUS` | read | | `status --porcelain=v2 --branch -z` |
| 2 | `THINS_GIT_DIFF` | read | One path, or none for all; flag bit 0: what is staged | A unified difference |
| 3 | `THINS_GIT_LOG` | read | How many, and from where | For each commit: hash, author, time, first line; NUL between the fields |
| 4 | `THINS_GIT_SHOW` | read | A commit, and a path | The file as it was |
| 5 | `THINS_GIT_BRANCHES` | read | | The branches, with the current one marked |
| 6 | `THINS_GIT_STAGE` | commit | Paths | |
| 7 | `THINS_GIT_UNSTAGE` | commit | Paths | |
| 8 | `THINS_GIT_COMMIT` | commit | The message | The new hash |
| 9 | `THINS_GIT_SWITCH` | commit | A branch; flag bit 0: make it | |
| 10 | `THINS_GIT_DISCARD` | commit | Paths | |
| 11 | `THINS_GIT_PULL` | remote | | Git's messages. Only when no merge is needed |
| 12 | `THINS_GIT_PUSH` | remote | | Git's messages. Never by force |

Inputs are strings with a NUL after each. The client asks the person before `DISCARD`, which can't be undone.

### 11.3 Messages

A job is used like a file: opened, written, run, read and closed.

| Type | Constant | Payload |
|---|---|---|
| `0x90` | `GIT_OPEN` | `op (u16)`, `flags (u16)`, `project_len (u16)`, `reserved (u16)`, `project[]` |
| `0x91` | `GIT_OPEN_RESP` | `job (u16)`, `reserved (u16)` |
| `0x92` | `GIT_WRITE` | `job (u16)`, `len (u16)`, `offset (u32)`, `data[]`: the input |
| `0x93` | `GIT_RUN` | `job (u16)`, `reserved (u16)`. On a job that is running, it only acknowledges |
| `0x94` | `GIT_READ` | `job (u16)`, `max_bytes (u16)`, `offset (u32)` |
| `0x95` | `GIT_READ_RESP` | `job (u16)`, `state (u16)` (1 running, 2 ended, 3 stopped at a limit), `exit (u16)`, `len (u16)`, `data[]` |
| `0x96` | `GIT_CLOSE` | `job (u16)`, `reserved (u16)`: also stops it |

* `GIT_READ` never waits: `len` 0 while the job runs means nothing new yet. `THINS_FLAG_EOF` says there is no more. The offset makes a retry safe.
* When `exit` isn't 0, the output is git's error text.
* A job belongs to its session, and ends with it. Four at once for a session are enough.

The command endpoints of the 9P2000 server aren't used for this: their commands and arguments are fixed in the configuration, and ParticleMan has no 9P client.

## 12. Tests

| Step | Test |
|---|---|
| 20 | A test client loads the 232 KB file and answers the edits, through a relay that loses, repeats and reorders datagrams. After an hour of scripted typing and pasting, with client edits between, the two CRCs are equal, and no letter typed was refused |
| 20 | A client edit with an old `base` answers `CONFLICT` and changes nothing |
| 20 | The client is silent for 10 seconds while the person types. Then it gets every edit, in order |
| 21 | Colours for an older `edit_no` don't change a line edited since, and do reach the others, where they are now |
| 22, 23 | A layout sent and never changed comes back the same. A drop on each edge gives the expected splits. A layout with an unknown tab is shown without it |
| 24 | Every menu entry that moves or splits gives the same `LAYOUT_EVT` as dragging |
| 25 | 4,096 rows; rows changed above the selected one leave the selection and the place on the screen |
| 26 | A shortcut reaches the client from the editor, a list and an input, and types nothing |
| 28 | Each file operation on `.git`, `.GIT`, `a/.git/config`, and a rename to `.git`, is refused |
| 29 | A client without git in the configuration gets `ACCESS_DENIED`; a project outside its root too. A hook in the repository doesn't run. A file called `--force` can be staged. While a push hangs, other clients are answered |

## 13. Questions for the ThinServer team

1. Do you want an editor element in ThinServer at all? It is the largest part, and ParticleBuilder's design rests on it. If not, we need to know before anything else.
2. Who builds which steps: you, or the Particle side as patches for you to review?
3. Does a docking library fit, and at which egui version? Would you rather update egui first?
4. Are any of the numbers in section 2 already promised to something else?
5. Can step 28 be the default, or does a client of yours write to `.git`?
