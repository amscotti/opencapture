# Troubleshooting

Every error follows one pattern: what happened, what to do
next, and Copy details. The details carry identifiers and
counts only — never your captured pixels.

## "Screen Recording permission needed"

Grant it in System Settings → Privacy & Security → Screen
Recording, then quit and reopen OpenCapture if macOS asks.
If you already granted it and just rebuilt from source or
updated an ad-hoc-signed ZIP, remove the older OpenCapture
entry (`-`) in that pane, approve the new build, and relaunch.
File editing and export keep working meanwhile.

## A hotkey will not bind

- Own duplicates name the owning action — clear or rebind it.
- Known system reservations (⌘⇧3/4/5, ⌘Space, ⌃Space,
  ⌃⌘Space, ⌃arrows) name the reservation. For ⌘⇧3/4/5, remap
  macOS screenshots in System Settings → Keyboard first; the
  app never remaps system shortcuts for you.
- If another app holds the combination, registration fails with
  the raw OS status and your previous binding is kept.

## Capture shows the wrong screen / display is gone

Retake Last Area and stored AIO selections validate their
display before firing; if it unplugged, they say so. Re-select
on the current layout.

## Scrolling stops with no-overlap / no-progress

Scroll less between frames (overlap needs ~48px+), pause page
animation, and try manual mode for chats and feeds. Infinite
scroll stops at the warning length, then at the hard limit —
both configurable in Settings → Screenshots.

## Recording has no mic / camera / overlays

Open the setup panel: unavailable devices show as unavailable,
not as silent gaps. Grant Microphone / Camera / Input
Monitoring in System Settings when asked; the recording goes on
without whatever is missing. Keys typed under Secure Input
(password fields) never appear, by OS policy.

## A history entry will not restore

Expired or cleared entries are gone; corrupt ones fail with
their reason while the rest keep working. If the app's index
ever disagrees with disk, it rebuilds from the entries. Pins
and saved projects are independent of history cleanup.

## A project will not open

Corrupt packages fail with their reason and the bytes stay
untouched. Packages from a newer OpenCapture report their
version instead of half-opening. Studio projects with missing
sources name them; flattened MP4s open with the edits their
tracks permit.

## Disk full during save / record / export

The operation fails cleanly: the previous file at the
destination stays intact, staged temp files release, and no
corrupt output is left behind. Free space and retry.

## The app was force-quit mid-flow

Next launch reconciles: abandoned stages clear, recoverable
work (drafts, staged recordings) is reported, and journaled
environment changes put themselves back. In-progress captures
are best-effort; committed files, history, pins, and projects
are never at risk from a crash.

## Still stuck?

Copy details from the error, note your macOS version and the
steps, and file an issue with the redacted details attached.
Public evidence uses synthetic content — never attach real
captures containing other people's data.
