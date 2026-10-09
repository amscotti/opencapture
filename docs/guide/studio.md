# Studio video editor

Studio turns a recording into a polished clip. Open one from a
recording card, a history movie, or File → Open…: recordings with
retained sources arrive fully editable; a plain MP4 opens too,
with only the edits its tracks permit (trim, manual zoom,
background, mixed audio — the rest explain what is missing).

- The window holds a section rail on the left, a contextual
  inspector, the preview canvas, and a full-width timeline with
  ruler, playhead, transport, and a `00:06 / 00:12` readout.
  Export is the blue button, top right.
- Trim on the timeline: drag segment edges, split at the
  playhead (⌘B), select a range and cut it. Keyboard-only
  trimming works too: Tab to a segment edge, then ←/→ nudge
  that boundary one frame per press. Cutting ripples —
  removed time collapses and later segments shift up — and
  every edit snaps to frame boundaries, so what you preview is
  what exports. Space plays/pauses, ←/→ step a frame (⇧ = 1s).
- Long recordings have a horizontal timeline viewport; during playback
  the view follows the playhead instead of clipping later segments.
- The inspector covers cursor (show, size, smooth, highlight),
  clicks, keystrokes, camera framing, smart zooms, background,
  motion blur, and audio. Smart zooms generate from your
  clicks and stay editable: add keys, clear them, or regenerate.
  Motion blur smears movement while static text stays crisp.
- Everything is undoable (⌘Z): slider drags coalesce to one
  step per gesture. ⌘S saves the `.ocproj` project — a
  self-contained package you can move, rename, and reopen
  anywhere; history cleanup never touches saved projects.
- Export opens independent controls for landscape, square, or vertical MP4s locally
  (nothing uploads). The export captures your project as-is
  when it starts: keep editing and your changes form a newer
  revision without disturbing the running render; other
  documents and new captures stay usable throughout. Continue editing or
  close the export controls to hide them without cancellation; Export
  reopens the same running job. Cancel removes the partial file.
- Projects keep unredacted sources: share the exported MP4,
  never the `.ocproj`, when the recording shows anything
  sensitive.
