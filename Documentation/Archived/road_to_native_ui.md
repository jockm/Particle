# Road to a Native UI for Action

**Status:** Design proposal. No implementation yet.

This road describes a ParticleMan Action package that renders an immediate-mode
GUI into a ThinServer framebuffer. It borrows the interaction model of egui
(rebuild the interface each frame, keep application state in the application,
and identify interactive controls with stable IDs); it is an original Action
library, not an egui port or binding.

The application supplies the framebuffer size when it opens the UI. ThinServer
currently accepts up to 1280 x 1024 pixels. The package must use the dimensions
returned by `FB_OPEN_RESP`, not assume that the requested dimensions were
granted.

## 1. Place in the Project

ParticleMan already has `lib/particleman/ui`, which sends ThinServer's
toolkit-neutral display-list widgets through `PmCallUi`. That package remains
the small, server-rendered UI option. This road adds a separate package,
provisionally `lib/particleman/fbui`, for applications that need to own their
layout and draw pixels.

The framebuffer is a ThinServer resource, not a local display controller. The
Action application draws a frame and sends pixel updates to ThinServer, which
displays them. The same package should be usable with a future local display
backend, but local FPGA display support is not part of the first implementation.

Relevant existing interfaces:

- [ThinServer architecture and protocol](../../../ThinServer/docs/ARCHITECTURE_AND_PROTOCOL.md),
  sections 3.1-3.2 and 3.10: session transport, framebuffer lifecycle,
  rectangle/fill updates, flips, and input events.
- [ParticleMan Action UI package](../../lib/particleman/ui/ui.act): existing
  semantic widget display-list API.
- [ParticleMan ABI](../../lib/particleman/abi/abi.act): `PmCallWindow`,
  `PmCallUi`, and `PmCallUiEvent`.
- [ParticleMan kernel](../../firmware/particleman/kernel/kernel.act): routes
  window UI requests and events to ThinServer.
- [Action language and package rules](../SPEC.md): Action ownership, arrays,
  package imports, and ParticleMan target behavior.

## 2. Goals and Non-Goals

### Goals

- Create and close one framebuffer on the current process's ThinServer session.
- Let an Action application describe its controls and layout anew each frame.
- Keep application values in the application; retain only interaction state
  that must survive a frame, keyed by stable widget IDs.
- Provide layout, drawing, input dispatch, keyboard navigation, text entry,
  focus indication, and accessibility metadata as one coherent library.
- Support small constrained displays and bounded memory use; make resolution
  and pixel format explicit.
- Keep the existing `ui` package, display-list protocol, and applications
  working unchanged.

### Non-Goals

- Port egui, its Rust APIs, or its renderer.
- Send a complete framebuffer on every frame or require a local GPU.
- Replace ThinServer's display-list widgets, terminal, or window management.
- Claim full screen-reader accessibility from pixels alone.
- Change Particle or Parcore hardware.

## 3. Package Shape

The package should expose a frame-oriented API. Names below are illustrative;
the exact signatures should be agreed during implementation and checked
against Action's package and ownership rules.

```action
fbui.open(320, 240, "Monitor");
fbui.beginFrame();
fbui.heading(1, "Workers");
if (fbui.button(2, "Refresh")) refreshWorkers();
fbui.rowBegin(3);
fbui.label(4, "Running");
fbui.value(5, runningCount);
fbui.rowEnd();
fbui.endFrame();

fbui.Event e;
while (fbui.poll(e)) {
    // The event identifies a control and carries its new value or text.
}
```

The API should be organized around:

- `open(width, height, title, options)` and `close()`.
- `beginFrame()` and `endFrame()`.
- Layout scopes such as rows, columns, groups, spacing, and scroll areas.
- Stable-ID controls: labels, buttons, toggles, choices, sliders, text input,
  progress/value displays, and separators.
- A small set of drawing primitives for application-specific plots and
  decorations, clipped to the current layout region.
- Non-blocking event polling and an optional wait-for-event operation that
  remains interruptible by ParticleMan stop and Ctrl-C.
- Style options for text scale, contrast, colors, and minimum control size.

Each interactive control must have a nonzero ID that remains stable across
frames. IDs must be unique in the current frame. A duplicate or zero ID is a
reported UI error, not silently merged state. The application owns model values
and passes them into widgets; a widget reports interaction rather than owning
the application's data.

The context should retain only the state needed between frames: focus, active
pointer capture, scroll positions, text-edit cursor/selection, and per-widget
input state. Interaction state is keyed by widget ID and is removed when that
ID is no longer present for a documented number of frames. Memory caps and
overflow behavior must be explicit.

## 4. Framebuffer and Rendering

### Opening and Closing

`open` requests a ThinServer framebuffer with the caller's width, height, and
pixel format. The first implementation should use RGB565 to limit network
traffic; RGBA8888 and INDEXED8 can be considered after measurement. The
package validates nonzero dimensions, checks the negotiated dimensions and
format, and returns a visible error when the server rejects or changes the
request.

ThinServer currently supports one framebuffer per session and caps it at
1280 x 1024. The caller must be able to choose a smaller size appropriate to
its memory and bandwidth budget. A 320 x 240 RGB565 surface is a useful first
profile, not a fixed protocol default. Logical UI coordinates should be
independent of framebuffer pixels so a later scale option does not change
application layout.

Closing the package sends `FB_CLOSE` and releases its local buffers. It must
also handle a closed ThinServer window, a server restart, and a lost session
without treating stale framebuffer state as valid.

### Rendering Pipeline

Each frame:

1. Start layout at the logical surface bounds and collect widgets and draw
   commands in call order.
2. Resolve layout, hit regions, focus order, clipping, and accessibility
   descriptions from the same widget declarations.
3. Compare the current frame with the last presented frame and identify dirty
   regions. A size, theme, font, or full-layout change invalidates the surface.
4. Rasterize only the changed regions and send bounded `FB_RECT` chunks.
   `FB_FILL` should be used for solid-color areas when its protocol semantics
   are sufficient.
5. Send `FB_FLIP` once the frame's updates are ready.

The renderer should favor simple software operations: clipped fills, borders,
lines, glyphs, and spans. It should not require floating point, recursion over
unbounded trees, or a heap allocation for every widget. Text rendering needs a
small bundled bitmap font first; font choice, glyph coverage, and text
measurement must be documented and tested. UTF-8 input and display must not
split a character at a byte boundary.

The framebuffer protocol limits each `FB_RECT` data payload to 1000 bytes.
Updates therefore need chunking, correct offsets, and a clear frame boundary.
Do not assume one rectangle fits in one datagram. Do not send unchanged pixels
just because the API is immediate-mode.

The implementation must measure memory for at least 320 x 240 and one larger
profile. A full local shadow buffer is simple but costly (150 KiB at 320 x 240
RGB565 and 600 KiB at 640 x 480). Compare it with bounded tile/scanline
buffers and retained widget metadata before choosing. The framebuffer's
maximum dimensions are not a promise that every application can afford a
same-sized local copy.

## 5. Input and Immediate-Mode Behavior

The library consumes `FB_INPUT` events and maps them into per-frame input
state. It must distinguish pointer motion, press, release, scroll, key-down,
key-up, and close; ignore or safely clamp coordinates outside the surface; and
avoid repeated activation when a button is held.

Expected interaction behavior:

- Pointer controls activate on release over the control after a press began
  there; dragging controls keep capture until release or cancellation.
- Tab and Shift-Tab move focus through enabled controls in visual order.
- Enter and Space activate a focused button; arrow keys change a focused
  discrete choice or slider where appropriate.
- Escape cancels an in-progress edit or closes a transient popup, not the
  whole application without an explicit policy.
- Focus is visible, and disabled, read-only, selected, pressed, and invalid
  states are not conveyed by color alone.
- Text editing has a cursor, selection, deletion, and a submit/cancel path.
  Keyboard text entry must handle UTF-8 text rather than assume one key equals
  one printable byte.
- Close events are delivered to the application so it can save or clean up.

Input dispatch and rendering must use the same frame's layout and stable IDs;
invisible or disabled controls must not capture pointer or keyboard events.
Event queue overflow is observable, and state-changing input must not disappear
silently.

## 6. Accessibility

Accessibility is a requirement, not a later visual polish pass.

### Features the Action Package Can Provide

- Complete keyboard operation, visible focus, predictable focus order, and
  focus restoration when a temporary panel closes.
- High-contrast themes, text scaling, adjustable spacing, large hit targets,
  and a reduced-motion mode.
- Labels and instructions separate from placeholder text; explicit disabled,
  read-only, required, invalid, and selected states.
- Redundant state cues using text, shape, or symbols as well as color.
- Consistent navigation and editing keys, and no keyboard traps.
- A developer option that displays widget IDs, bounds, focus order, and dirty
  rectangles for testing.

These features improve usability, but they do not make an opaque pixel surface
available to VoiceOver, NVDA, or other host screen readers.

### ThinServer Features Needed for Screen Readers

The current framebuffer protocol carries pixels and low-level input only. Its
`FB_INPUT` record does not define a semantic accessibility tree, standard
screen-reader actions, or a text-composition contract. ThinServer must add a
separate, negotiated accessibility path; the Action package cannot solve this
by drawing more pixels.

The proposal to ThinServer should request:

1. A capability and opt-in mode for framebuffer accessibility, negotiated
   during server/session setup. Absence of the capability must be detectable.
2. A bounded, session- and framebuffer-scoped semantic tree. Nodes need stable
   IDs, roles, accessible names, descriptions/help, current value and range,
   state flags, parent/child order, and screen bounds. Updates should be
   atomic or versioned so assistive technology never reads a half-updated
   frame.
3. Client-to-server updates for the tree and server-to-client semantic actions
   such as focus, activate, increment/decrement, set value/text, and scroll.
   Actions must identify the node and be acknowledged or otherwise have
   observable failure.
4. A host-side bridge that exposes this tree through the platform accessibility
   APIs and routes screen-reader focus/actions back to the owning session.
   Focus changes and live announcements must not steal focus from another
   session.
5. A defined text-input event carrying UTF-8 text and, where supported,
   composition start/update/commit/cancel. Define key codes and modifier bits
   for navigation, activation, editing, and shortcuts, plus repeat behavior.
   `FB_INPUT.code`, `ch`, and `modifiers` currently lack enough documented
   semantics to rely on for this contract.
6. Limits, validation, and failure behavior for node count, text lengths,
   update rate, and stale node IDs, consistent with ThinServer's session
   quotas and bounded datagrams.

The library should publish semantic descriptions from the exact same widget
calls used to lay out and draw the frame. Custom drawing must offer explicit
accessibility nodes; otherwise custom-drawn content is not screen-reader
accessible. Until ThinServer implements the bridge, document screen-reader
support as unavailable. Keyboard access and visible cues remain required.

These are requests to ThinServer, not changes to its implementation in this
repository. Follow the ThinServer proposal process before relying on new
capabilities.

## 7. ParticleMan Integration and Errors

The existing `PmCallUi` ABI accepts display-list message types only. It cannot
send `FB_OPEN`, `FB_RECT`, `FB_FILL`, `FB_FLIP`, `FB_CLOSE`, or receive
`FB_INPUT`. Implementation therefore needs an additive ParticleMan interface:

- Add OS calls for framebuffer lifecycle/update messages and input polling,
  with explicit buffer sizes, validation, and normal ParticleMan error values.
- Route calls through the caller's own ThinServer session, not the kernel
  display-list session or another process's window.
- Extend the kernel-to-`thinsrv` driver path to send framebuffer message types
  and queue/return `FB_INPUT` records. Keep the UI and framebuffer paths
  separate enough that existing `PmCallUi` validation and behavior do not
  change.
- Define how a process's framebuffer title/window relates to its existing
  ThinServer console window, including close, `run --window`, process exit, and
  server reconnect behavior.
- Return errors for unsupported capability, invalid dimensions/format,
  server refusal, timeout, closed session, and input queue overflow. Do not
  report success when a frame was not accepted.

The new package must not change `lib/particleman/ui` wire behavior. Existing
applications and tests for `PmCallWindow`, `PmCallUi`, and `PmCallUiEvent`
must continue to pass.

## 8. Implementation Roadmap

### Phase 1: Protocol and ABI Design

- Confirm the framebuffer lifecycle on a process session and the interaction
  between the framebuffer window and the process console window.
- Define Action-facing OS calls, input event representation, error handling,
  and maximum buffer sizes.
- Send ThinServer a proposal for the accessibility capability, semantic tree,
  actions, host bridge, and text input contract. Do not implement the new
  protocol in ThinServer from this repository.

### Phase 2: ThinServer Transport

- Add additive ParticleMan ABI calls and kernel routing for `FB_OPEN`,
  `FB_RECT`, `FB_FILL`, `FB_FLIP`, `FB_CLOSE`, and `FB_INPUT`.
- Add protocol tests for packet sizes, bounds, chunking, error replies,
  reconnects, event order, and process/session isolation.
- Keep the existing widget API unchanged and test it alongside the new path.

### Phase 3: Software Renderer

- Add `lib/particleman/fbui` with open/close, negotiated dimensions, a
  bounded RGB565 renderer, clipping, dirty regions, rectangle chunking, and
  frame flips.
- Test raster primitives against small golden images and verify all emitted
  updates stay within negotiated bounds and payload limits.
- Measure memory, update bytes, frame time, and interaction latency at
  320 x 240 and at least one larger size.

### Phase 4: Immediate-Mode Widgets and Input

- Implement stable-ID layout and controls, persistent interaction state,
  pointer capture, focus order, keyboard navigation, and editable text.
- Add deterministic tests for identical frames, changing layouts, removed
  widgets, duplicate IDs, queue overflow, and keyboard-only operation.
- Run representative Action applications in psim and on the supported
  ThinServer setup; confirm existing ParticleMan tests remain green.

### Phase 5: Accessibility and Refinement

- Add high-contrast, scalable text, large controls, reduced motion, and
  developer diagnostics.
- When ThinServer's accessibility protocol is agreed and implemented, publish
  semantic nodes and test it with platform accessibility tools and keyboard
  navigation.
- Profile dirty updates and tune buffers only after correctness and measured
  memory/network limits are known.

## 9. Open Design Questions

- Which RGB565 resolution should be the default example and acceptance profile?
  The API should still require or accept an explicit size.
- Should text initially use one built-in bitmap font, or should applications
  be able to supply a font bitmap and metrics?
- What bounds are practical for widget count, nesting depth, text length,
  retained state, and dirty rectangles on ParticleMan?
- Should accessibility semantic updates be part of each frame commit, or use
  a separately versioned tree tied to a framebuffer frame number?
- How should the server present and title a framebuffer when the session also
  has the process's console window?

Answer these during the relevant phase; do not block the initial software
renderer on host screen-reader support, but do not describe it as fully
accessible until the ThinServer bridge exists.
