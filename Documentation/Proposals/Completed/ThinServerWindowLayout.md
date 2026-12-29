# Proposal: ThinServer Window Layout, and Four Smaller Additions

**Status:** Done in ThinServer 0.2.0 (`4877aac`, 29 December 2026): steps 11 to 19, with tests. Proposed 26 December 2026; "today" below means before 0.2.0. Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer), as described in its `docs/ARCHITECTURE_AND_PROTOCOL.md` (protocol version 1).
**Needed by:** ParticleMan's programs with windows ([Writing UI Programs](../../ParticleMan/ui_programs.md)).
**Before it:** [ThinServer Additions for ParticleMan](../Completed/ThinServerForParticleMan.md), steps 1 to 10. The steps here continue its numbers.

## 1. Summary

A client describes a tab with a display list: elements, each with a layout hint, in a tab with a layout mode. ThinServer reads all of it and keeps it, but draws the elements in the order of their ids, one under another. The hints, the layout mode and a group's columns change nothing on the screen.

This proposal asks for what the protocol already says. **No message changes, and no field is added**, except one capability bit. Clients that send no hints get what they get today, but for the order (section 3).

## 2. The steps

| Step | Addition | Section |
|---|---|---|
| 15 | Elements drawn in the order of the display list | 3 |
| 16 | Layout hints, and a tab's layout mode | 4 |
| 17 | A group encloses its elements, in columns | 5 |
| 18 | One option of a choice is marked at a time | 6 |
| 19 | `READONLY` and `HIGHLIGHT` drawn; a log's height apart from its size | 7 |
| 11 to 14 | Four smaller ones, proposed before | 8 |

Step 15 is the one that matters most, and the smallest. Step 16 comes next: it is what makes a row of buttons a row.

## 3. The order of the elements (step 15)

**Today** a tab keeps its elements in a map by id (`UiTab.elements`, a `BTreeMap`), and `UiHost::render_session` draws them in the map's order. A program whose Quit button has a smaller id than the box beside it finds Quit drawn first, wherever it was in the list.

**Asked for:** draw them in the order they were sent.

* `DISPLAY_SET` gives the order: its records, from first to last.
* `ELEM_UPSERT` of an id that is there keeps its place; a new id goes at the end.
* `ELEM_UPDATE` never moves an element. `ELEM_DELETE` takes it out of the order.
* Two records with the same id in one `DISPLAY_SET`: the last one counts, in the first one's place.

A client that numbers its elements from top to bottom sees no difference. Tabs can stay in the order of their ids.

## 4. Hints and the layout mode (step 16)

**Today** `begin_layout_row` gets the mode, its argument and the hint. The mode and the argument aren't used. For `NEW_ROW` it calls egui's `end_row()`, which has no visible effect in the window's layout (each element is on a line of its own already).

**Asked for,** with `THINS_LAYOUT_AUTO`:

| Hint | Where the element goes |
|---|---|
| `THINS_HINT_AUTO` | After the one before it, on the same line if it fits, else on the next |
| `THINS_HINT_NEW_ROW` | At the start of a new line |
| `THINS_HINT_FULL_WIDTH` | On a line of its own, as wide as the window |
| `THINS_HINT_COMPACT` | As `AUTO`, with less space round it |

A gauge, a divider and a log are as with `FULL_WIDTH` when their hint is `AUTO`.

The other modes, from `TAB_SET` or `DISPLAY_SET`:

* `THINS_LAYOUT_COLS`: `layout_arg0` columns of the same width, filled from left to right. `NEW_ROW` starts a new row, and `FULL_WIDTH` takes a whole one.
* `THINS_LAYOUT_ROWS`: one element a line, which is what every mode does today. A client that wants today's look asks for it.

## 5. Groups (step 17)

**Today** a `GROUP` with a value other than 0 draws a box round its own title only, and the closing one (value 0) draws nothing.

**Asked for:** a box round the title and every element up to the closing record, with `aux0` columns inside (0 or 1: as the tab). A group may hold another. A group that isn't closed ends with the list.

## 6. Choices (step 18)

A choice is one element for each option: `aux1` is the option's index, and `val` the index that is chosen. **Today** a click changes the `val` of the option that was clicked, and not that of the others, so two options are marked until the client has updated them all.

**Asked for:** a click gives the new `val` to every option of the same choice. The options of a choice are the `CHOICE` elements that follow one another in the order of the list; any other element between them starts another choice. The event stays as it is: one `CHANGE`, with the option's id and its index. Clients that update the options themselves, as ours do, go on working.

## 7. Flags, and a log's height (step 19)

* `THINS_ELEM_FLAG_READONLY`: an input shows its text and can't be typed in; a toggle, a choice and a slider can't be changed. Unlike `DISABLED`, it isn't grey.
* `THINS_ELEM_FLAG_HIGHLIGHT`: the element stands out, for example in the accent colour or in bold.
* **A log:** `aux1` is the most bytes it keeps (`effective_log_cap`), and `draw_log` also takes it as the greatest height in pixels. A client that asks for 2,048 bytes gets a log that may grow 2,048 pixels high. Asked for: `aux1` is only the bytes, and the height is ThinServer's own (220 today).

## 8. Four smaller ones, proposed before (steps 11 to 14)

These were found while ParticleMan was built. Each stands alone.

| Step | Addition | For |
|---|---|---|
| 11 | With `ACK_REQ`, send `ERROR` in place of `ACK` when a message fails (today the `ACK` goes first, then the `ERROR`), or apply it before acknowledging | A program learning that its message was refused: an unknown element id, a full tab |
| 12 | Send the host's real time zone in `TIME_GET`'s reply (today `tz_west` and `tz_minutes` are always 0) | Local times on a board |
| 13 | In `NET_OPEN`, try each of the host's addresses, not only the first (`localhost` is often `::1` first, where few servers listen), and tell a name that isn't known from a connection refused (both are `IO_ERROR` today) | Connecting to a host by its name; saying what is wrong |
| 14 | Look names up and connect outside the network thread: until `NET_OPEN` is answered (up to 2 s, longer for a slow name lookup), no other request is, from any board | A board that isn't held up by another's connection |

## 9. Finding out what a server supports

One new capability bit, after those of `SESSION_OPEN_RESP` and `SERVER_HELLO_RESP`:

| Bit | Constant | Means the server supports |
|---|---|---|
| 7 | `THINS_CAP_UI_LAYOUT` | Steps 15 to 18 |

A client doesn't need it to draw a window. It tells one that cares, such as a program that would number its elements by place for an older server.

## 10. Tests

With a `UiBackend` that records its calls, so without a screen:

* A list sent with ids 30, 10, 20 is drawn 30, 10, 20. An `ELEM_UPSERT` of 10 leaves the order; one of 40 is last; `ELEM_DELETE` of 10 leaves 30, 20.
* Three buttons with `NEW_ROW`, `AUTO`, `AUTO` are in one row, and one with `FULL_WIDTH` is alone in the next.
* `COLS` with 2 puts five elements in three rows.
* The elements between a group's two records are inside it, also in a group within a group.
* A click on the third of three options leaves the same `val` in all three, and gives one event; a second choice after a label isn't touched.
* A log with `aux1` 2,048 has the same height as one with 0.

## 11. Questions for the ThinServer team

1. Is any other client using the order of the ids on purpose? Then the new order could wait for a tab flag, though a flag that every client sets is worth little.
2. Is the rule for a choice's options (the ones that follow one another) right for your other clients?
