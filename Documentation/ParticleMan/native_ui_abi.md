# Native UI (`fbui`): Phase 1 ABI, Transport, and Renderer Design

**Status:** Phase 1 draft (PM-767 to PM-770). No code yet.
**Road:** [Road to a Native UI for Action](../Archived/road_to_native_ui.md)
**ThinServer protocol:** `ThinServer/docs/ARCHITECTURE_AND_PROTOCOL.md` v0.3.0, section 3.10 (`THINS_CAP_FB = 1 << 12`, messages `0x60..=0x67`).
**Companion proposal:** [ThinServer Framebuffer Accessibility and Text Input](../Proposals/InProgress/ThinServerFbAccessibility.md).

## 1. Design Summary

ParticleMan adds a small, additive set of OS calls (`PmCallFbOpen`, `PmCallFb`, `PmCallFbEvent`) that run alongside `PmCallUi` and `PmCallUiEvent`. Every framebuffer lives on the caller's existing ThinServer session (`p + 1`, **PM-768**), so one process owns at most one framebuffer and reuses the kernel's existing window lifecycle and cleanup.

To support **up to `1280x1024`** (**PM-769**) without requiring a 2.5 MiB local shadow buffer, `lib/particleman/fbui` will render into a bounded tile/strip buffer and push only dirty regions using `FB_FILL` and chunked `FB_RECT` (RAW and, later, RLE), followed by `FB_FLIP`.

## 2. ParticleMan ABI Calls

Next free OS call numbers after `PmCallDebug` (`0x338`):

| Call | Number | Direction | `R2` | `R3` / `R4` | Return (`R1`, `R2`) |
|---|---|---|---|---|---|
| `PmCallFbOpen` | `0x339` | In-out | Bytes to send (`12`) | Buffer holding `FB_OPEN` payload (12 B), overwritten with `FB_OPEN_RESP` (12 B) | `R1 = 12` (bytes written to buffer), `R2 = 0` or error |
| `PmCallFb` | `0x13A` | Out | Message type (`0x62..=0x66`) in bits 7:0; optional flags (`PmFbFlagMore = 1 << 16`) | Payload buffer / byte length (`0..=1016`) | `R1 = 0`, `R2 = 0` or error |
| `PmCallFbEvent` | `0x23B` | In | `0` (poll) or `PmFbWait` (`4`, wait; interruptible) | Output buffer (at least `16` bytes) / room | `R1 = 16` (or `0` when none waits), `R2 = 0` or error |

### Why `PmCallFbOpen` is separate from `PmCallFb`

`FB_OPEN` is the only framebuffer message that returns a negotiated reply (`FB_OPEN_RESP`: actual `width`, `height`, `format`, `max_chunk_bytes`, `fb_id`, `flags`). Making it an in-out call (`0x339`) lets `fbui.open` verify negotiated dimensions and format immediately and return an error if ThinServer refuses or changes them.

### Message payloads (ThinServer v0.3.0 wire layout, unchanged)

All integers are unsigned, little-endian, and 16-bit aligned (`u32` as `lo`, `hi` `u16` pairs):

- `FB_OPEN` (`0x60`, 12 B): `width`, `height`, `format` (`1` RGB565, `2` RGBA8888, `3` INDEXED8), `flags` (bit 0 clear, bit 1 show window), `scale` (`0`=1x, `1..=8`), `reserved`.
- `FB_OPEN_RESP` (`0x61`, 12 B): `width`, `height`, `format`, `max_chunk_bytes` (`1000`), `fb_id` (`1`), `flags`.
- `FB_CLOSE` (`0x62`, 0 B): empty payload.
- `FB_RECT` (`0x63`, 16 + `align2(data_len)` B, max `1016` B): `x`, `y`, `w`, `h`, `offset_lo`, `offset_hi`, `data_len` (`<= 1000`), `encoding` (`0` RAW, `1` RLE), `data[...]`.
  - Setting `PmFbFlagMore` in `PmCallFb`'s `R2` sets `THINS_FLAG_MORE` in the ThinServer packet header so ThinServer defers texture upload until the final chunk or `FB_FLIP`.
  - `1016` bytes fits inside a single worker-to-core-0 message (`PmChunkWords * 4 = 1024`) and a single ThinServer UDP payload (`1024`).
- `FB_FILL` (`0x64`, 16 B): `x`, `y`, `w`, `h`, `color_lo`, `color_hi`, `reserved0`, `reserved1`.
- `FB_PALETTE` (`0x65`, 4 + `4 * count` B, `count <= 255`): `start`, `count`, entries (`r_g`, `b_a`).
- `FB_FLIP` (`0x66`, 0 or 4 B): optional `frame_no_lo`, `frame_no_hi`.
- `FB_INPUT` (`0x67`, 16 B): `kind` (`1` key down, `2` key up, `3` ptr move, `4` ptr down, `5` ptr up, `6` scroll, `7` close), `modifiers` (bit 0 primary Cmd/Ctrl, bit 1 Shift, bit 2 Alt, bit 3 Ctrl, bit 4 repeat once added), `x`, `y`, `code` (`257..=268` F1..F12, `269` Escape, `270` Enter, `271` Tab, `272` Backspace, `273` Delete, `274` Left, `275` Right, `276` Up, `277` Down, `278` Home, `279` End, `280` PageUp, `281` PageDown), `ch` (`u16`/BMP-only legacy text), `buttons`, `extra`.

### Validation and errors

The kernel validates every call before sending to ThinServer:

- `PmCallFbOpen`: requires `length >= 12` and room `>= 12`; nonzero `width` and `height`; `width <= 1280`, `height <= 1024`; valid `format` (`1..=3`). Checks that ThinServer advertises `THINS_CAP_FB`; otherwise returns `DeviceErrUnsupported`.
- `PmCallFb`: requires an open framebuffer on the caller's session (except `FB_CLOSE`, which is a safe no-op if already closed); message type in `{0x62, 0x63, 0x64, 0x65, 0x66}`; payload length within bounds (`0` for close, `<= 1016` for rect, `16` for fill, `0` or `4` for flip, `4..=1024` for palette). Any other type or size returns `PmErrBadArgument`.
- `PmCallFbEvent`: requires buffer room `>= 16`. With `PmFbWait`, returns `PmErrInterrupted` when Ctrl-C or `kill` stops the process. If the `FB_INPUT` queue overflowed since the last poll, we track a dropped count (for `fbui` diagnostics) and never drop `close` events silently.
- Lost session / server restart / closed window: returns `DeviceErrHWError` or `DeviceErrFailed` and clears the process's framebuffer-open flag so stale handles cannot be reused.

### `PmCallUi` isolation

`PmCallUi` (`0x12D`) and `PmCallUiEvent` (`0x22E`) keep their exact existing checks (`0x18..=0x24`), queues, and behavior. No wire or API change to `lib/particleman/ui`.

## 3. Session Lifecycle and Window Integration

Under **PM-768**, session `p + 1` owns the process's window and its optional framebuffer:

1. **Opening:** If the process has no window yet, `PmCallFbOpen` opens session `p + 1` (titled from the process name, or set beforehand by `PmCallWindow`). Then it sends `FB_OPEN` on session `p + 1` and waits for `FB_OPEN_RESP`.
2. **Closing:** `PmCallFb` with `FB_CLOSE` releases only the framebuffer on session `p + 1`; it does not tear down the process's console window unless `PmCallWindowClose` is called.
3. **Process exit / kill / window close:** When `windowEnded(p, ...)` or a user-closed window tears down session `p + 1`, the kernel sends `FB_CLOSE` if the framebuffer is open and marks `winFb[p] = false` (and closes the window if the process was stopped by Ctrl-C/`kill`, matching **PM-765** for widget windows).
4. **Input queue:** Each process gets a bounded `FB_INPUT` ring in the kernel (separate from the `UI_EVT` ring) so `FB_INPUT` records are never mixed with display-list `UI_EVT` records. If the ring fills:
   - Coalesce consecutive `ptr move` (`kind == 3`) events by updating the latest entry in place.
   - Never drop `close` (`kind == 7`).
   - Count any other dropped events so callers can observe overflow.

## 4. Renderer Strategy for `320x240` up to `1280x1024` (PM-769)

A full RGB565 local shadow buffer does not scale to large document/spreadsheet windows:

| Resolution | RGB565 full frame | 64x64 tile (RGB565) | 1280x16 strip (RGB565) |
|---|---|---|---|
| `320x240` | 150 KiB | 8 KiB | 40 KiB |
| `640x480` | 600 KiB | 8 KiB | 40 KiB |
| `1280x1024` | 2,560 KiB | 8 KiB | 40 KiB |

To stay bounded on every resolution up to `1280x1024`:

1. **No required full-screen shadow buffer.** Applications pass explicit `(width, height)` to `fbui.open`, and `fbui` validates against `FB_OPEN_RESP`.
2. **Command-list + bounded dirty rectangles.** Each frame records clipped draw commands (fills, borders, text runs, lines, bitmaps) in fixed-capacity arrays (no per-widget heap allocation, no recursion). A small dirty-rect list tracks changed widget/region bounds compared against the previous frame's widget hashes/bounds.
3. **Strip/tile rasterization.** For each dirty rectangle, `fbui` rasterizes it in chunks into a single reusable static scratch buffer (e.g. `16 KiB` or `32 KiB`, or smaller compile-time profile) and streams `FB_RECT` chunks (up to `1000` bytes pixel data = `500` RGB565 pixels per packet) with `THINS_FLAG_MORE`, ending the frame with `FB_FLIP`.
4. **Solid areas use `FB_FILL`.** Backgrounds, dividers, selection highlights, spreadsheet cell fills, and cleared margins emit `FB_FILL` (16 bytes total on the wire) instead of pixel packets.
5. **Acceptance profiles for Phase 3/4:**
   - Primary: `320x240` RGB565, one built-in fixed-width bitmap font (ASCII printable first, UTF-8-safe stepping).
   - Large-surface test: `1024x768` or `1280x1024` RGB565 (verifying bounded memory, correct chunk offsets across multi-row rects, and zero overflow).
6. **Practical first bounds (tunable constants, checked with explicit error flags):**
   - Max widgets per frame: `256` (enough for a dense toolbar + visible spreadsheet grid slice or dialog).
   - Max layout nesting depth: `16`.
   - Max dirty rectangles per frame: `32` (coalescing to bounding box on overflow).
   - Max retained interaction-state entries: `256` (evicted after a documented frame TTL when an ID is absent).
   - Max text buffer per editable widget: bounded caller-owned slice or fixed per-widget scratch cap.

## 5. Next Steps (Phase 2)

Once this design is agreed:

1. Add `PmCallFbOpen`, `PmCallFb`, `PmCallFbEvent`, `PmFbWait`, `PmFbFlagMore`, and `PmFb*` constants to `firmware/particleman/abi/particleman_abi.json` and run `make particleman-abi`.
2. Add framebuffer send/receive support in `lib/particleman/thinsrv` (including `THINS_CAP_FB` check and `FB_INPUT` routing).
3. Route `PmCallFbOpen`, `PmCallFb`, and `PmCallFbEvent` in `firmware/particleman/kernel/kernel.act` on session `p + 1`, with unit/protocol tests for bounds, chunking, errors, session isolation, and unchanged `PmCallUi` tests.
