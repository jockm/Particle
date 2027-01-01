# Native UI (`fbui`): Tutorial and Reference

`lib/particleman/fbui` is ParticleMan's immediate-mode GUI library rendered into a ThinServer framebuffer (`THINS_CAP_FB`, up to `1280x1024` RGB565). It lives alongside `lib/particleman/ui` (server-rendered display-list widgets) and does not replace it.

Design details and wire layout: `Documentation/ParticleMan/native_ui_abi.md` (on `particleman`).
Accessibility and UTF-8 contract: `Documentation/Proposals/InProgress/ThinServerFbAccessibility.md`.
Working example: `apps/particleman/prog/fbui_demo/fbui_demo.act`.

---

## Part 1: Tutorial

### 1. Minimal program

Import `abi` and `fbui`, open an RGB565 framebuffer with explicit dimensions, draw inside a `beginFrame()` / `endFrame()` loop, and close cleanly on exit:

```action
package main;

import "github.com/jockm/Particle/lib/particleman/abi";
import "github.com/jockm/Particle/lib/particleman/fbui";

u32 main() {
    u32 err = fbui.openRgb565(320, 240);
    if (err != 0) return err;

    fbui.useDefaultTheme();
    fbui.InputEvent ev;
    u32 count = 0;
    bool running = true;
    bool firstFrame = true;

    while (running) {
        if (!firstFrame) {
            u32 werr = fbui.waitEvent(ev);
            if (werr == abi.PmErrInterrupted || werr != 0) break;
            if (ev.kind == fbui.EvtClose) break;
            if (ev.kind == fbui.EvtKeyDown && ev.code == fbui.KeyEscape) break;
        }
        fbui.beginFrame();
        if (!firstFrame) fbui.handleEvent(ev);
        firstFrame = false;

        fbui.heading(1, "Counter");
        fbui.separator(2);
        fbui.value(3, "Count:", count);
        fbui.rowBegin(4);
        if (fbui.button(5, "Add")) count = count + 1;
        if (fbui.button(6, "Quit")) running = false;
        fbui.rowEnd();

        fbui.endFrame();
        if (!running || fbui.closeRequested()) break;
    }

    fbui.close();
    osCall(abi.PmCallWindowClose, 0, 0, 0);
    return 0;
}
```

Key pattern for event handling:
- Call `fbui.waitEvent(ev)` *before* `beginFrame()`.
- Call `fbui.handleEvent(ev)` *after* `beginFrame()`, because `beginFrame()` resets per-frame one-shot flags (`ptrPressed`, `ptrReleased`, `keyDown`) and drains queued events.
- `waitEvent` is interruptible by Ctrl-C and `kill`, returning `abi.PmErrInterrupted`.
- Always call `fbui.close()` before exiting; call `osCall(abi.PmCallWindowClose, 0, 0, 0)` if you want the ThinServer window closed immediately on Quit.

### 2. Stable widget IDs

Every control and layout container takes a nonzero `u32 id` that must stay stable across frames and be unique within the frame:
- `0` sets `fbui.lastError()` to `fbui.ErrZeroId`.
- A duplicate ID in the same frame sets `fbui.ErrDuplicateId`.
- More than 256 widgets sets `fbui.ErrWidgetOverflow`.
- Retained widget state (cursor position, focus, etc.) is evicted automatically after 8 frames when an ID disappears.

### 3. Layout scopes

Layouts stack without recursion (max depth 16):
- `rowBegin(id)` / `rowEnd()`: places children left-to-right.
- `colBegin(id)` / `colEnd()`: places children top-to-bottom.
- `groupBegin(id, title)` / `groupEnd()`: draws a titled header box and indents children inside.
- `scrollBegin(id, heightPx, contentH)` / `scrollEnd()`: clipped vertical viewport with scrollbar.
- `gridBegin(id, cols, colW, rowH)` / `gridCell(...)` / `gridRowNext()` / `gridEnd()`: fixed-size spreadsheet/data grid.
- `spacing(px)` and `separator(id)`.

### 4. Interactive controls and flags

Controls return interaction results directly (application owns all values):
- `button(id, text)` / `buttonEx(id, text, flags)` -> `bool` (clicked on release over control, or Enter/Space when focused).
- `toggle(id, text, on, flags)` -> `bool` (draws `[X]` / `[ ]` redundant cue).
- `choice(id, text, index, selected, flags)` -> `u32` (draws `(*)` / `( )` redundant cue).
- `slider(id, minVal, maxVal, val, widthPx, flags)` -> `u32` (pointer drag capture + Left/Right keys).
- `progress(id, minVal, maxVal, val, widthPx)`.
- `textInput(id, buf, maxLen, widthPx, flags)` -> `bool` (`true` on Enter submit; supports cursor, Left/Right/Home/End, Backspace/Delete, and UTF-8 `FB_TEXT` commits).

Flags (combine with `|`): `FlagNone`, `FlagDisabled`, `FlagReadOnly`, `FlagInvalid`, `FlagRequired`.

### 5. Themes, scaling, and diagnostics

- `fbui.useDefaultTheme()` / `fbui.useHighContrastTheme()`.
- `fbui.setTextScale(scale)` (integer `1..=4`).
- `fbui.setDebugOverlay(true)` draws widget bounds outlines.
- `fbui.resetFrameStats()`, `fbui.frameUpdateBytes()`, and `fbui.frameMsgCount()` report wire traffic for profiling.

### 6. Accessibility and UTF-8 text (`THINS_CAP_FB_A11Y` / `FB_TEXT`)

To opt in to ThinServer's semantic accessibility tree and UTF-8 text input:

```action
fbui.openRgb565A11y(640, 480);
fbui.setAutoA11y(true);
```

When the server advertises `THINS_CAP_FB_A11Y`:
- `fbui.a11yAvailable()` returns `true`.
- `beginFrame()` starts a new tree version, standard widgets emit `a11yNode(...)` with role, bounds, and state flags, and `endFrame()` commits the tree atomically.
- `processPendingEvents()` consumes `FB_TEXT` commit events and feeds them into the focused `textInput`.
- Apps can also call `a11yBegin`, `a11yNode`, `a11yCommit`, `a11yClear`, `a11yAnnounce`, and `pollExtEvent` directly for custom widgets or screen-reader actions.

### 7. Building and running

Put programs under `apps/particleman/prog/<name>/<name>.act`. Build and run with:

```
build/tools/action --type program -o /tmp/my_app.asm apps/particleman/prog/my_app/my_app.act
./runtest test-particleman-programs
make particleman-sim
```

In the ParticleMan shell, run `my_app`.

### 8. Performance notes

- `fbui` has **no mandatory full-screen shadow buffer** so `1280x1024` fits on an 8 MiB worker core.
- Text with `opaqueBg = true` (used by all built-in widgets) renders locally into a 16 KiB RGB565 strip buffer and streams RLE-compressed `FB_RECT` packets when smaller than `RAW` (falling back to `RAW` automatically).
- `FB_FILL`, `FB_RECT`, and `FB_PALETTE` stream without per-packet `ACK_REQ`; `FB_FLIP` and `FB_CLOSE` wait for `ACK_REQ`.
- For smaller surfaces where you keep a local RGB565 framebuffer, `flushDirtyShadow(shadow)` flushes only tracked dirty rectangles and flips.

---

## Part 2: Reference

### Lifecycle & state (`fbui.act`)

| Function | Description |
|---|---|
| `open(w, h, format, flags, scale) -> u32` | Opens/reconfigures framebuffer; verifies exact negotiated dimensions and format. |
| `openRgb565(w, h) -> u32` | Convenience RGB565 open with clear + show window at 1x scale. |
| `openRgb565A11y(w, h) -> u32` | Same as `openRgb565`, plus `THINS_FB_FLAG_A11Y`. |
| `close() -> u32` | Sends `FB_CLOSE` and resets local state. |
| `isOpen() -> bool` | True while a framebuffer is open. |
| `width() / height() / format() -> u32` | Negotiated surface dimensions and format. |
| `maxChunkBytes() / fbIdValue() / frameNo() -> u32` | Protocol chunk cap, server ID, and flip counter. |
| `rgb565(r, g, b) -> u32` | Converts 8-bit RGB to packed little-endian RGB565. |
| `frameUpdateBytes() / frameMsgCount() -> u32` | Wire bytes and packets sent since last reset. |
| `resetFrameStats()` | Zeroes wire stats counters. |

### Drawing, clipping & dirty rects (`fbui.act`)

| Function | Description |
|---|---|
| `clipPush(x, y, w, h) -> bool` | Pushes intersected clip rect (max depth 16). |
| `clipPop()` / `clipReset()` | Pops clip rect / resets to full surface. |
| `markDirty(x, y, w, h)` / `invalidateAll()` / `clearDirty()` | Tracks dirty rects (max 32, coalesces on overflow). |
| `dirtyRectCount() -> u32` / `isDirtyAll() -> bool` | Queries dirty tracker. |
| `fillRect(x, y, w, h, color) -> u32` | Clipped `FB_FILL` (16 bytes on the wire). |
| `blitRgb565(x, y, w, h, pixels[]) -> u32` | Clipped chunked `RAW` `FB_RECT` upload. |
| `blitRgb565Auto(x, y, w, h, pixels[]) -> u32` | Uses `RLE` (encoding 1, pixel offset) when smaller than `RAW`, else falls back to `RAW`. |
| `flushDirtyShadow(shadow[]) -> u32` | Flushes tracked dirty rects from a caller-owned RGB565 shadow buffer, then flips. |
| `strokeRect(x, y, w, h, thickness, color) -> u32` | 4-edge clipped border. |
| `drawHLine / drawVLine / drawLine` | Solid horizontal, vertical, and integer Bresenham lines. |
| `drawText(x, y, text, fg, bg, opaqueBg, scale) -> u32` | Built-in 5x7 ASCII bitmap font with UTF-8-safe stepping and strip/RLE fast path when `opaqueBg` is true. |
| `measureTextWidth(text, scale) / measureTextHeight(scale)` | Pixel metrics for the 5x7 font (6x8 cell at scale 1). |
| `flip() -> u32` | Sends `FB_FLIP` (with `ACK_REQ`), increments `frameNo`, clears dirty list. |

### Input events (`fbui.act` / `a11y.act`)

- `pollEvent(InputEvent e) -> u32` (non-blocking; `e.kind == 0` when empty).
- `waitEvent(InputEvent e) -> u32` (blocking; returns `abi.PmErrInterrupted` on Ctrl-C / stop).
- `pollExtEvent(ExtEvent ev) -> u32` (non-blocking; decodes `0x68 FB_TEXT` and `0x6E FB_A11Y_ACTION`).
- Event kinds: `EvtKeyDown` (1), `EvtKeyUp` (2), `EvtPtrMove` (3), `EvtPtrDown` (4), `EvtPtrUp` (5), `EvtScroll` (6), `EvtClose` (7).
- Modifiers: `ModPrimary` (1), `ModShift` (2), `ModAlt` (4), `ModCtrl` (8), `ModRepeat` (16).
- Key codes: `KeyF1`–`KeyF12` (257–268), `KeyEscape` (269), `KeyEnter` (270), `KeyTab` (271), `KeyBackspace` (272), `KeyDelete` (273), `KeyLeft` (274), `KeyRight` (275), `KeyUp` (276), `KeyDown` (277), `KeyHome` (278), `KeyEnd` (279), `KeyPageUp` (280), `KeyPageDown` (281).

### Frame, layout, theme & widgets (`widgets.act` / `extra_widgets.act`)

- Theme: `useDefaultTheme()`, `useHighContrastTheme()`, `setTextScale(1..4)`, `setDebugOverlay(bool)`, `setAutoA11y(bool)`.
- Frame: `beginFrame()`, `endFrame() -> u32`, `handleEvent(InputEvent)`, `processPendingEvents()`, `lastError() -> u32`, `focusedWidgetId() -> u32`, `closeRequested() -> bool`, `clearCloseRequest()`.
- Errors: `ErrNone` (0), `ErrZeroId` (1), `ErrDuplicateId` (2), `ErrWidgetOverflow` (3), `ErrLayoutOverflow` (4), `ErrStateOverflow` (5).
- Flags: `FlagNone` (0), `FlagDisabled` (1), `FlagReadOnly` (2), `FlagInvalid` (4), `FlagRequired` (8).
- Layout: `rowBegin/End`, `colBegin/End`, `groupBegin/End`, `spacing`, `separator`, `scrollBegin/End`, `gridBegin/gridCell/gridRowNext/gridEnd`.
- Controls: `heading`, `label`, `value`, `button`, `buttonEx`, `toggle`, `choice`, `slider`, `progress`, `textInput`, `textLine`.
- Scroll helpers: `getScrollY(id)`, `setScrollY(id, y)`.

### Accessibility (`a11y.act`)

- Query: `a11yAvailable()`, `a11yMaxNodes()`, `a11yMaxNameBytes()`, `a11yMaxUpdateHz()`, `a11yTreeVersion()`.
- Publish: `a11yBegin()`, `a11yNode(id, parentId, order, role, flags, x, y, w, h, name, desc, valueText)`, `a11yCommit()`, `a11yClear()`, `a11yAnnounce(politeness, text)`.
- Roles: `RoleWindow` (1) through `RoleCustom` (20).
- Flags: `A11yFocused`, `A11yFocusable`, `A11yDisabled`, `A11yReadOnly`, `A11ySelected`, `A11yChecked`, `A11yExpanded`, `A11yRequired`, `A11yInvalid`, `A11yMultiline`, `A11yPassword`.
- Actions: `ActFocus` (1) through `ActCollapse` (9).
- Text phases: `TextCommit` (1), `TextPreeditStart` (2), `TextPreeditUpdate` (3), `TextPreeditCancel` (4).

### Limits

| Item | Limit |
|---|---|
| Max framebuffer size | `1280x1024` |
| Max `FB_RECT` data per packet | `1000` bytes (`1016` B total payload) |
| Local strip buffer | `16384` bytes (`8192` RGB565 pixels) |
| Max widgets / retained state entries | `256` |
| Max layout / clip nesting depth | `16` |
| Max dirty rectangles | `32` (coalesces to bounding box) |
| Max scroll areas | `32` |
| Retained state TTL | `8` absent frames |
