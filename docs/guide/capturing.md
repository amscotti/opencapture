# Capturing

Start from the menu-bar menu, a global hotkey you bind in
Settings → Shortcuts, or an `opencapture://` link. Every capture
ends on a Quick Access card (see below) unless you configured
different after-capture actions.

## Area

Drag any region. While dragging you see the output size in
pixels; a magnifier loupe with a crosshair follows the cursor
for pixel-exact edges, and the selection snaps to window and
screen edges. After release:

- Drag the eight handles to refine, or nudge with arrow keys (1
  output pixel; ⇧ = 10; ⌥+arrows resize).
- Return confirms, Esc cancels.
- Hold ⌃ while confirming to capture straight to the clipboard.
- Hold ⇧ while confirming to skip the active capture preset for
  this one shot.
- Size presets (16:9, 4:3, 1:1, 9:16, 5:4, custom, exact
  width/height) constrain the selection while you size it.

Area captures work across multiple displays, including mixed
scale factors. If a display unplugs mid-selection, the selection
is invalidated safely rather than remapped to the wrong screen.

## Window

Hover any window — it highlights — and click. Partially
offscreen windows capture exactly, shadow optional. Choose a
transparent background or a framed background (padding, plain
color, your wallpaper, or a custom image). The capture-time framing is
currently flattened into the capture. Retaining that framing as
independently editable state remains open (CAP-03/BGT-07).

## Display

Captures one display in a single action. On notched Macs you can
auto-crop the notch strip on fullscreen-app captures (Settings
→ Screenshots).

## Scrolling captures

Scrolling Capture stitches a tall (or wide) region — a web page,
a chat log, a spreadsheet — into one image.

1. Open Scrolling Capture from the menu, a hotkey, or overlay
   mode key `4`. Drag the region to scroll inside.
2. The setup card shows direction, mode (automatic or manual),
   and an estimated length. Confirm to start.
3. Watch progress: frame count and stitched length grow live.
   Esc cancels; a cancelled run delivers nothing.

Best practices:

- Prefer automatic mode for plain documents; use manual mode for
  chats and feeds, where you scroll the app yourself and the
  stitcher follows.
- Still pages stitch best. Pause videos, carousels, and spinners
  first — movement between frames either slows the run (settle
  waits) or stops it with a notice rather than a smeared stitch.
- Give frames real overlap: scroll less than a full screen at a
  time in manual mode. Tiny overlaps (under ~48px) cannot match
  and stop the run.
- Fixed headers and footers appear once, at their true position.
  Mostly blank pages stop with a no-overlap notice instead of
  guessing.
- Infinite scroll is bounded: the run asks at the warning length
  (Settings → Screenshots), then stops at the hard limit with a
  partial, usable stitch.

Direction and speed live in Settings → Screenshots: vertical or
horizontal scrolling, automatic or manual mode, and a speed
multiplier for automatic runs.

## All-In-One

One hotkey opens one selection overlay that switches modes with
number keys: `1` area, `2` window, `3` display, `4` scroll,
`5` text, `6` record. It opens in your default mode and can
remember the last mode (Settings → Screenshots → All-In-One).

## Retake and self-timer

- Retake Last Area re-captures the last confirmed area with no
  overlay. If that display is gone, it says so instead of
  capturing the wrong screen.
- The self-timer (Off / 3s / 5s / 10s in Settings → Screenshots)
  counts down with Cancel; expiry fires the capture. Use it for
  open menus and hover states.

## Freeze screen

With Freeze on, the overlay shows a still frame with a "frozen"
badge, so hover states and menus survive the selection. The
export crops that stored frame — it never silently recaptures a
later moment.

## Capture presets

Capture presets auto-apply a background style, padding, and file
format to every capture. Manage them in Settings → Screenshots;
hold ⇧ while confirming to skip the preset for one shot.

## The Quick Access card

After each capture a small card appears in your chosen corner
with a thumbnail, filename, dimensions, and one-click Copy, Save,
Annotate, Pin (Trash appears when auto-save is on). Drag the
thumbnail into Finder, Mail, or a chat app. Cards stack newest
on top (3 visible by default); auto-close pauses while you hover, focus,
or drag a thumbnail, then resumes with its remaining time.
Pending file transfers retain their output even if you close the cards;
images use the initiating flattened revision and movies use a managed copy.
Mis-clicked Close? Restore Last Closed Overlay
brings the card back.

The card never steals focus on its own. Press your Focus Overlays
binding (or menu → Focus Overlays) to drive it from the keyboard:
⌘C copy, ⌘S save, ⌘W close, ⌘E annotate, ⌘P pin, ⌘⇧C OCR,
⌘Delete trash an auto-saved export, Space preview. Esc
resigns focus; the cards stay open.

Right-click a card for Save As…, Save All, Close All, Retina
1x scaling, Reveal in Finder, Trash, rotate/flip, Share, and Copy text (OCR).
Local-card OCR works without Screen Recording access.

## Text captures

Capture Text (`5` in the overlay) recognizes the text in a region
and copies it to the clipboard. Text from File… and Text from
Clipboard recognize still images without opening the overlay.

- Detection is automatic across supported languages, including
  Japanese, Simplified/Traditional Chinese, and Korean. There is
  no language picker to get wrong.
- QR codes and barcodes decode to their payload with a copy
  affordance — frame the code, not the whole screen.
- URLs are offered as copy-link rows when link detection is on
  (Settings → Screenshots). Turn it off for plain text.
- "Keep line breaks" preserves paragraph shape; off joins
  everything into one line for pasting into single-line fields.
- Recognition likes ≥16pt-equivalent type at arm's length. Tiny
  or heavily stylized type may misread; a miss is wrong or empty
  text, never a crash.
