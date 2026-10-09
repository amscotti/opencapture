# Annotating

The editor opens from any capture card (Annotate), history
(double-click an image), a pin's menu, or File → Open… with an
image. One window per document; as many documents as you like.
Every edit is undoable (⌘Z / ⇧⌘Z), independent of zoom.

## Tools

Each tool has a single-key shortcut, shown in its tooltip. Keys
never fire inside text editing or IME composition.

| Key | Tool |
|---|---|
| V | Select / move / resize |
| A | Arrow (4 styles, including curved) |
| L R F O | Line, rectangle, filled rectangle, ellipse (⇧ constrains) |
| P | Pencil (auto-smoothed freehand) |
| H | Highlighter (snaps to text height; hold ⌘ to disable snap) |
| T | Text (7 styles, emoji, CJK input; double-click to edit) |
| N | Counter (auto-incrementing step badges, always on top) |
| S | Spotlight (dims everything but a region) |
| X B | Pixelate, blur (visual effects — see redaction) |
| K | Opaque fill (**the** privacy redaction) |
| C | Crop (aspect lock, edge snap, dimension readout) |

Number keys 1–6 pick size presets for the active tool or the
object inspected in Select mode. ⌘D duplicates the selection; ⇧ locks a
move to one axis; alignment guides appear when objects line up.
Copy/paste objects across documents, and reorder with Bring
Forward / Send Backward.

Select a placed object with V to edit its actual style in the inspector:
stroke width, text/counter style, spotlight dimming, or obscure intensity.
Arrows also offer At start / At end / Both ends. A grouped move or slider
gesture undoes as one step; separate gestures stay separate. Inline text
uses the export font, and Save/Copy/Export commits the visible draft.

Resize (Retina→1x included), Rotate, and Flip live in the
Transform group. The color picker samples any pixel on screen;
the palette keeps your favorites across tools and documents.

## Obscure vs. redact

Pixelate and blur are visual effects with intensity controls —
they make content hard to read, not impossible to recover.
**Only opaque fill (K) is privacy redaction**: it replaces the
masked pixels with a solid color, and every export path (copy,
drag, save, share, print) flattens through the same pipeline, so
nothing pristine leaks into previews, thumbnails, or metadata.
When in doubt, use opaque fill.

Saved `.ocproj` projects deliberately keep the unredacted
originals so you can keep editing. Share flattened images, never
project files, when the content is sensitive.

## Backgrounds

The Background section frames your shot: 20+ built-in designs
(waves, gradients, solids), plain colors, or a custom image.
Adjust padding (slider or exact value), alignment, aspect ratio,
corner radius, and shadow; Auto Balance centers content with
optically balanced margins. Capture-time window framing is currently
flattened into the source image; the background added by the editor is
editable, while retaining the original window framing remains open
(CAP-03/BGT-07). Save any setup
as a preset chip and reapply it in one click.

## Combine images

Drag extra images or screenshots onto the canvas to build a
composite. Current drops insert at the canvas center and can then be moved
and resized. Pointer-specific/between-image drop zones remain an ANN-14
requirement under implementation.

## Getting work out

- **Drag me** (bottom bar) drags the flattened image into
  another app. Hold ⌥ while dragging to pin it instead.
- **Copy** and **Export image** keep the editor open. ⌘S saves
  the editable `.ocproj` project; export writes a flattened
  PNG/JPEG/HEIC.
- **Share** opens the system picker with the flattened render.
- **Done** (⌘W) closes, asking only about genuinely unsaved
  project state.
