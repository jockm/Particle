# Proposal: ThinServer Framebuffer Accessibility and Text Input Contract

**Status:** Agreed design with ThinServer (31 December 2026); ready for ThinServer to document in `ARCHITECTURE_AND_PROTOCOL.md` and implement when scheduled. Nothing here changes ThinServer from the Particle side.
**For:** ThinServer (`ThinServer/docs/ARCHITECTURE_AND_PROTOCOL.md` v0.3.0, section 3.10).
**Needed by:** ParticleMan's immediate-mode framebuffer UI package (`lib/particleman/fbui`), especially for productivity apps such as spreadsheets and word processors on larger surfaces (up to `1280x1024`).

## 1. Summary

ThinServer v0.3.0 already supports framebuffer rendering and low-level input (`THINS_CAP_FB`, `0x60..=0x67`). However, an opaque pixel surface cannot be exposed to host screen readers (VoiceOver, NVDA, Orca), and `FB_INPUT` does not yet define a complete, documented key-code, modifier, repeat, or UTF-8 text-composition contract.

This proposal asks for two additive extensions alongside `THINS_CAP_FB`:

1. A **negotiated semantic accessibility tree** and **screen-reader action channel** scoped to the session's framebuffer.
2. A **documented key and UTF-8 text-input contract** (including optional IME composition events) so text editing works reliably across platforms.

Existing framebuffer clients that do not opt in continue to work unchanged.

## 2. Capability and Opt-In

Add a capability bit advertised in `SERVER_HELLO_RESP` and `SESSION_OPEN_RESP`:

| Bit | Constant | Meaning |
|---|---|---|
| 14 (or next free) | `THINS_CAP_FB_A11Y` | Server supports framebuffer semantic accessibility nodes, actions, and documented UTF-8 text events |

Clients opt in per framebuffer via a new flag in `FB_OPEN.flags` (e.g. `THINS_FB_FLAG_A11Y = 1 << 2`). If the capability is absent, the client can detect it immediately and fall back to keyboard navigation + visual cues while reporting screen-reader support as unavailable.

## 3. Bounded Semantic Tree

Each framebuffer session owns at most one bounded tree of semantic nodes. Nodes carry:

- `node_id: u32` (nonzero, stable across frames, matching the client widget ID).
- `parent_id: u32` (`0` for root).
- `order: u16` (sibling order for predictable traversal).
- `role: u16` (e.g., `WINDOW`, `GROUP`, `HEADING`, `LABEL`, `BUTTON`, `TOGGLE`, `CHECKBOX`, `CHOICE`, `SLIDER`, `TEXT_INPUT`, `TEXT_AREA`, `TABLE`, `ROW`, `CELL`, `LIST`, `LIST_ITEM`, `SCROLL_AREA`, `PROGRESS`, `SEPARATOR`, `CUSTOM`).
- `flags: u32` (`FOCUSED`, `FOCUSABLE`, `DISABLED`, `READ_ONLY`, `SELECTED`, `CHECKED`, `EXPANDED`, `REQUIRED`, `INVALID`, `MULTILINE`, `PASSWORD`).
- `bounds`: `x, y, w, h` in framebuffer pixel coordinates (or logical coordinates before `scale`).
- `name`: UTF-8 accessible name (separate from placeholder/help).
- `description`: optional UTF-8 help/instructions.
- `value_text`: optional UTF-8 current value text.
- `value_num`, `min_num`, `max_num`, `step_num`: optional numeric range (e.g., sliders, gauges, scroll positions).

### Framing and Atomicity

- Client updates carry a `tree_version: u32` (or `frame_no: u32` matching `FB_FLIP`) and respect ThinServer's `1024`-byte payload limit using `THINS_FLAG_MORE`.
- Updates are staged and committed atomically when the final packet arrives (or on `FB_FLIP` if tied to a frame commit), so assistive technology never observes a half-built tree.
- Suggested operations:
  - `FB_A11Y_BEGIN` / `FB_A11Y_NODES` (batch of nodes with `THINS_FLAG_MORE`).
  - `FB_A11Y_COMMIT` (activates the staged version or incremental delta).
  - `FB_A11Y_CLEAR` (removes all nodes).
  - `FB_A11Y_ANNOUNCE` (bounded live-region announcement, optional politeness level).

### Limits and Validation

Consistent with ThinServer's session quotas:

- Explicit caps returned in `FB_OPEN_RESP` or a dedicated caps message (e.g., max nodes per framebuffer: `512` or `1024`; max UTF-8 name length: `128` bytes; max description/value length: `256` bytes; max update rate).
- Reject invalid `parent_id` cycles, duplicate `node_id`s, out-of-range roles, and oversized payloads with `THINS_MSG_ERROR` and a clear status code.

## 4. Screen-Reader Actions (Server to Client)

When assistive technology acts on a node, ThinServer sends an `FB_A11Y_ACTION` message to the owning session:

- `tree_version: u32`
- `node_id: u32`
- `action: u16` (`FOCUS`, `ACTIVATE`, `INCREMENT`, `DECREMENT`, `SET_VALUE`, `SET_TEXT`, `SCROLL_INTO_VIEW`, `EXPAND`, `COLLAPSE`)
- Optional payload (`value_num` or bounded UTF-8 `text`).

Requirements:

- Actions are acknowledged or report observable failure (including stale `node_id` or stale `tree_version`).
- Routing a screen-reader action or live announcement must never steal OS focus from another ThinServer session or window.

## 5. Host-Side Bridge

On each supported host platform (macOS VoiceOver first, then Windows/Linux):

- Expose the committed semantic tree through the platform accessibility API (e.g., AccessKit / NSAccessibility / UI Automation / AT-SPI).
- Map node bounds into window screen coordinates, accounting for framebuffer `scale`.
- Forward platform accessibility focus and actions back to the owning session as `FB_A11Y_ACTION`.

## 6. Key Codes and UTF-8 Text Input Contract

`FB_INPUT` (`0x67`) currently carries `kind`, `modifiers`, `x`, `y`, `code`, `ch`, `buttons`, `extra`, but their exact encodings are not yet specified in `ARCHITECTURE_AND_PROTOCOL.md`. Please define and document:

1. **`modifiers` bits:** reuse the same bit layout as `THINS_MSG_KEYS_SET` (bit 0 primary Cmd/Ctrl, bit 1 Shift, bit 2 Alt, bit 3 Ctrl everywhere), plus any repeat flag (e.g., `THINS_FB_MOD_REPEAT`).
2. **`code` values:** documented constants for navigation and editing keys (Tab, Escape, Enter, Backspace, Delete, Home, End, PageUp, PageDown, Left/Right/Up/Down, F1..F12).
3. **`ch` encoding:** Unicode scalar value (or explicit note if BMP-only) for printable keys; clearly distinguish key-down physical/navigation codes from text insertion.
4. **UTF-8 text / IME composition message (`FB_TEXT` or `FB_INPUT` extension):** carries variable-length UTF-8 text (bounded within `1024` bytes) and a `phase` (`COMMIT`, `PREEDIT_START`, `PREEDIT_UPDATE`, `PREEDIT_CANCEL`) with cursor/selection range so non-ASCII input, dead keys, and IMEs do not break into single-byte assumptions.

## 7. Questions for the ThinServer Team (Answered 31 December 2026)

1. **Tree version vs. `FB_FLIP` `frame_no`:** Use an independent `tree_version: u32` (with an optional flag/field if a client wants commit-on-`FB_FLIP`). This gives `FB_A11Y_ACTION` an unambiguous token for stale-action rejection and decouples focus/selection/announcement updates from pixel flips.
2. **Host accessibility layer:** AccessKit (`accesskit 0.25.2` is already in ThinServer's `Cargo.lock` via `eframe 0.38`), covering VoiceOver, NVDA, and Orca without separate per-OS bindings.
3. **Node-count, text-length, and rate caps:** `max_nodes = 1024`, `name <= 128` bytes, `description` and `value_text <= 256` bytes, and rate-limited commits (`<= 20 Hz`) with a bounded announcement queue. Negotiated caps return as trailing bytes in `FB_OPEN_RESP` when `THINS_FB_FLAG_A11Y` is set.
4. **Reusing `THINS_MSG_KEYS_SET` encodings:** Confirmed; `src/ui/framebuffer.rs` already matches `KEYS_SET` for `modifiers` (bits 0..=3, adding `THINS_FB_MOD_REPEAT = 1 << 4`) and `code` (`257..=268` F1..F12, `269` Escape, `270` Enter, `271` Tab, `272` Backspace, `273` Delete, `274` Left, `275` Right, `276` Up, `277` Down, `278` Home, `279` End, `280` PageUp, `281` PageDown). ThinServer will promote these to shared constants in `src/proto/constants.rs` and document them in section 3.10.

### Agreed wire allocation

- **Capability bit:** `THINS_CAP_FB_A11Y = 1 << 14` (bit 15 stays free).
- **Opcodes (`0x68..=0x6E`, leaving `0x6F` free):** `FB_A11Y_BEGIN`, `FB_A11Y_NODES`, `FB_A11Y_COMMIT`, `FB_A11Y_CLEAR`, `FB_A11Y_ANNOUNCE`, `FB_A11Y_ACTION`, and `FB_TEXT`.
- **Error codes:** New validation errors (stale version, cycle, unknown node) start at `22` (after `THINS_ERR_INVALID_FLAGS = 21`).
- **Legacy `FB_INPUT.ch`:** Documented as `u16`/BMP-only for legacy clients; `FB_TEXT` handles full UTF-8 and IME preedit/commit.
