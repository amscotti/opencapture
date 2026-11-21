# Permissions

OpenCapture asks only for the grants its features need, and only
when you first use them. The welcome window shows live status
cards with Grant buttons and re-checks automatically when you
return from System Settings.

## Screen Recording (needed for capture)

Without it, screenshots, recordings, text captures, and
screen-color sampling cannot run. File import, annotation,
export, history browsing, and settings always work.

- Grant it in System Settings → Privacy & Security → Screen
  Recording when macOS prompts, or open that pane from the
  welcome window / Settings → General.
- If macOS asks you to quit and reopen the app after granting,
  do that — the grant only takes effect on relaunch.
- Local builds and the 0.9.0 ZIP are ad-hoc signed, so rebuilding
  or replacing the app changes its code identity (CDHash) and can
  invalidate an existing Screen Recording grant. If capture stops
  working after a rebuild or update, remove the previous OpenCapture
  entry (`-`) in System Settings → Privacy & Security → Screen
  Recording, approve the new build when prompted, and quit and
  relaunch OpenCapture.
- If you revoke it mid-session, every capture entry point
  notices, explains once, and offers to open System Settings.
  Nothing crashes and nothing fails silently.

## Microphone (optional)

Needed only when you enable microphone audio in a recording.
Recordings proceed without it; the setup panel shows the mic as
unavailable. USB audio interfaces keep both channels.

## Camera (optional)

Needed only for the camera bubble in recordings. Without it the
bubble controls stay disabled.

## Input Monitoring (optional, per feature)

Only click and keystroke overlays in recordings use it, and only
while a recording with those overlays enabled is running. macOS
Secure Input (password fields, Touch ID prompts) is never
bypassed: keys typed there simply do not appear. Without the
grant, recordings continue with empty overlays.

## Accessibility / event posting (optional, per feature)

Only automatic scrolling capture uses it, to drive the scroll.
Manual scrolling capture needs nothing beyond Screen Recording.
If the grant is missing, the setup panel says so and offers
manual mode.

## Files and folders

OpenCapture reads and writes where you tell it to: your save
folder, files you open, and its own working data in
`~/Library/Application Support/OpenCapture/`. It never asks for
Full Disk Access. If a save fails with a permission error, pick
the destination again with Choose Folder.

## What OpenCapture never does

No accounts, no network calls, no telemetry, no crash uploads.
"Share" hands a rendered file to a macOS sharing service you
chose; anything after that handoff is that service's doing, not
the app's. Saving into an iCloud- or Dropbox-synced folder syncs
because the OS syncs it, not because the app uploads.
