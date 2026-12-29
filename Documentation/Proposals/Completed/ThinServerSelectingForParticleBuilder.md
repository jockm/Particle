# ThinServer 0.2.0 at `c0a04d1`: Two Things Found by the Window Test

**Status:** Done in ThinServer `4877aac` (29 December 2026), and checked on macOS with the window test. The text below is about `c0a04d1`, before it. Nothing here changes ThinServer from the Particle side.
**For:** [ThinServer](https://github.com/jockm/ThinServer), commit `c0a04d1`.
**Goes with:** `particlebuilder_selecting.patch`, beside this file: a trial fix and four tests. It applies to `c0a04d1` with `git apply`.
**Before it:** `ThinServerSessionsForParticleBuilder.md` (steps 54 and 55). Both are done.

## 1. Summary

ParticleBuilder's side now has a test program that uses ThinServer's real window: `apps/tools/particlebuilder/window_test.py` in Particle. It has 19 steps. At `c0a04d1`, 18 work and one fails: step 56 here.

There is also a test that types for an hour over a bad network. It found step 57.

## 2. Step 56: selecting several lines with the mouse

**Today:** a drag in the editor stays in the line where it began. Dragging from line 253 to line 256 selects to the end of line 253.

**Why:** each line has its own response, and only the line where the drag began gets `dragged()`. It looks up the place in its own text, whatever line the pointer is on.

**Wanted:** the selection follows the pointer over any line, up and down. It begins where the button went down. When the pointer is above or below the editor, the editor scrolls.

**Fix (in the patch):** `CodeBuffer::text_drag` is set while the button is down, and each line looks if the pointer is on it.

**Our mistake:** we said in step 48 that dragging works. Our test only dragged inside one line.

## 3. Step 57: an arrow key right after Enter or Space

**Today:** when an arrow key comes in the frame after Enter or Space, the editor can lose the keyboard. What is typed after that goes nowhere. By hand it is rare. In our typing test, it happened within six seconds.

**Why:** egui counts Enter and Space as a click on the widget that has the focus. `bg_resp.clicked()` is then true, and `request_focus` is called again. That drops the filter for the arrows for one frame, so egui uses the arrow to move the focus.

**Fix (in the patch):** ask for the focus only when the editor doesn't have it. The same for lists.

## 4. The tests in the patch

* **`tests/particlebuilder_typing.rs` (new):** a person and a client edit a file of 270 KB at the same time. One datagram in five is lost in each direction, some come twice, and they come in any order. At the end, both copies must be the same, no key may be lost, and `CODE_CHECK` must agree. `cargo test` does five minutes of typing. The whole hour takes about 20 seconds:

  ```
  PB_MINUTES=60 cargo test --release --test particlebuilder_typing -- --nocapture
  ```

* **`tests/particlebuilder_window.rs`:** three tests more, two for step 56 and one for step 57.

All four fail at `c0a04d1`, and pass with the fix. Your 83 tests pass with it too.

## 5. What we ran

On Linux, with the fix:

* **The whole hour:** 24,442 keys typed, 24,512 edits from the window, 2,027 edits from the client, and 4,774 refused. No key was lost, and both copies were the same.
* **The window test, in a real window:** 19 of 19 steps, with real clicks and keys, and one datagram in ten lost.

**Not checked:** macOS and Windows. The window test is for that.
