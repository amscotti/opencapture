# Recording

Record Area…, Record Window…, or Record Display… from the menu
(or bind them) to open target selection, then the setup panel:
target, format (Movie or GIF), quality (1080p30 Balanced,
1080p60 Smooth, 4K30 Crisp), codec (H.264 or HEVC where the
Mac supports it), GIF quality, countdown, and Retina downscale.
Unsupported combinations disable themselves with an explanation
instead of failing at export.

Settings → Recording → Remember last recording area prefills a valid
unchanged region on the next Record entry. Return accepts it; dragging
selects a new region. This memory is independent of Retake Last Area for
screenshots. Device choices are saved when Start is confirmed, including
an explicit return to the system-default device.

## Sources

- **Microphone**: device picker, mono option, live level meter,
  and a "mic is muted" warning. USB interfaces keep both
  channels. Muting mid-recording silences the retained mic
  track too — muted speech cannot be recovered later, by
  design.
- **System audio**: the Mac's own sound, no drivers, mixed and
  synced with the picture.
- **Camera bubble**: position, size, circle/square/rectangle
  shape, mirror, and click-or-shortcut fullscreen. The camera
  is kept as a separate track, so Studio can reframe it later.
- **Cursor**: show or hide. Cursor shape and movement metadata
  is retained for Studio even when hidden.

## Overlays

- **Click rings**: color, size, outline/filled, animation
  on/off.
- **Key display**: the current renderer uses a fixed caption position,
  size, and dark appearance; theme/placement controls remain incomplete
  parts of REC-08. Default is
  shortcuts-only; all-keys mode is explicit. Keys are captured
  only during active recording — never during countdown, pause,
  or idle — and Secure Input (password fields) never leaks in.

Click/key overlays need Input Monitoring the first time; the
setup panel explains and offers to continue without them.

## While recording

A floating control pill (recording dot, elapsed time, mic
level, pause/resume, stop) sits where you put it and never
appears in the footage; the menu-bar icon shows elapsed time
even when the icon is otherwise hidden. Pause removes paused
time from every track; quick restart discards and re-records
with the same setup. Display sleep is held off while recording;
optionally so is dimming, plus hiding desktop icons in the
capture.

Stopping finalizes the sources and renders the flattened MP4 or GIF
lands on a card (duration, size, sound info, drag-out) and in
history, while the editable source bundle is retained for
Studio. Cancelling, running out of disk, or even a crash never
leaves a corrupt file where a finished one should be — previous
exports stay intact and the next launch reports what was
recovered. Recording stop-time encoding still occupies the live recording
slot; independent post-stop operation ownership remains open. Studio
exports use a separate operation and do allow continued editing.

## GIFs and imports

GIF recording uses a quality slider with progress and cancel.
Open MP4 or GIF files from Finder or the clipboard to trim and
re-encode them; imported clips keep correct frame timing. Note
that imports are flattened media: Studio can trim, zoom, and
restyle them, but cannot un-bake a cursor or recover separate
audio.
