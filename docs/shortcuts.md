# Shortcut reference

<!-- shortcuts:begin -->
> Generated from the live command registry — do not
> hand-edit this region. Run `python3 Tools/generate-shortcuts.py` after
> registry changes; notes carry forward keyed by action ID.

## Global shortcuts

Global shortcuts work from any app; every one must include ⌘ or ⌃
(product policy, enforced by the recorder). Unbound is a valid default.

| Action | Default | Notes |
|---|---|---|
| Show Settings (`settings.show`) | unbound | Opens Settings from anywhere once bound. Bind it in Settings → Shortcuts. |
| Capture Area (`capture.area`) | unbound | Opens the selection overlay in area mode. |
| Capture Window (`capture.window`) | unbound | Opens the selection overlay in window mode. |
| Capture Display (`capture.display`) | unbound | Captures the display under the pointer (fullscreen). |
| Scrolling Capture (`capture.scroll`) | unbound | Opens the selection overlay in scroll mode. |
| All-In-One Capture (`capture.allInOne`) | unbound | Opens the overlay in the remembered default mode. |
| Retake Last Area (`capture.retake`) | unbound | Re-captures the last confirmed area without reselecting. Errors when no stored area exists or its display is gone. |
| Capture Area and Copy (`capture.area.copy`) | unbound | Opens the area selection overlay; confirming copies the capture to the clipboard. |
| Record Area… (`record.area`) | unbound | Opens target selection for an area recording, then the recording setup panel. |
| Record Window… (`record.window`) | unbound | Opens target selection for a window recording, then the recording setup panel. |
| Record Display… (`record.display`) | unbound | Opens target selection for a display recording, then the recording setup panel. |
| Stop Recording (`record.stop`) | unbound | Stops the live recording and delivers it. Toasts when nothing is recording. |
| Pause/Resume Recording (`record.pauseResume`) | unbound | Toggles pause on the live recording. Toasts when nothing is recording. |
| Restart Recording (`record.restart`) | unbound | Confirms, discards the live recording, and starts a new run with the same setup. |
| Mute Recording Microphone (`record.muteMic`) | unbound | Toggles the live recording's microphone mute. Toasts when nothing is recording. |
| Discard Recording (`record.discard`) | unbound | Confirms, then discards the live recording. Toasts when nothing is recording. |
| Toggle Camera Bubble (`record.toggleCamera`) | unbound | Shows or hides the live recording's camera bubble. Toasts when nothing is recording. |
| Toggle Camera Fullscreen (`record.cameraFullscreen`) | unbound | Toggles fullscreen framing for the live recording's camera. Toasts when nothing is recording. |
| Capture Text (`text.capture`) | unbound | Opens the selection overlay in text mode; recognized text lands on the clipboard. |
| Text from File… (`text.fromFile`) | unbound | Recognizes text from a chosen image file. |
| Text from Clipboard (`text.fromClipboard`) | unbound | Recognizes text from the image on the clipboard. |
| Focus Overlays (`overlay.focusOverlays`) | unbound | Brings the selection overlay or QAO cards to the front. |
| Restore Last Closed Overlay (`overlay.restoreLastClosed`) | unbound | Reopens the most recently closed QAO card. |
| Annotate Last Capture (`annotate.last`) | unbound | Opens the newest capture in the editor. Errors when no capture exists yet. |
| Show History (`history.show`) | unbound | Opens the history browser. |
| Hide Overlays (`overlay.hideAll`) | unbound | Temporarily hides every overlay (cards keep their auto-close deadlines); run again to un-hide. |
| Show All Pins (`pins.showAll`) | unbound | Shows every pinned screenshot. |
| Hide All Pins (`pins.hideAll`) | unbound | Hides every pin; hidden pins never intercept clicks. |
| Close All Pins (`pins.closeAll`) | unbound | Closes every pin and removes their records. |
| Unlock All Pins (`pins.unlockAll`) | unbound | Unlocks every click-through pin. |
| Pin Last Capture (`pins.pinLast`) | unbound | Pins the most recent capture to the screen. Errors when no capture exists yet. |

## Non-global commands

Registry commands without a global binding. They live in menus,
panels, or contextual shortcuts; availability matches the registry.

| Action | Availability |
|---|---|
| Settings… (`app.openSettings`) | Available |
| Show Onboarding (`app.showOnboarding`) | Available |
| About OpenCapture (`app.about`) | Available |
| Quit OpenCapture (`app.quit`) | Available |
| Open… (`app.openFile`) | Available |
<!-- shortcuts:end -->

## Local shortcuts

| Keys | Action | Where |
|---|---|---|
| ⌘, | Open Settings | Menus |
| ⌘Q | Quit OpenCapture | Menus |
| ⌘W | Close active window | App windows |
| Esc | Cancel recorder capture / innermost layer | Recorder, dialogs |
| Delete (in recorder) | Clear the binding | Shortcut recorder |
| Standard edit keys (⌘Z/X/C/V/A) | Undo, cut, copy, paste, select all | Text fields via the Edit menu |
| Esc | Cancel selection | Selection overlay (consumed; never reaches the app below) |
| Return | Confirm selection | Selection overlay |
| Arrows (⇧ = 10px) | Nudge selection 1px | Selection overlay |
| ⌥Arrows (⇧ = 10px) | Resize selection 1px | Selection overlay |
| ⌘ held | Crosshair toggle while held | Selection overlay |
| Tab / ⇧Tab | Cycle card focus | QAO panel |
| Space | Quick Look preview focused card | QAO panel |
| ⌘C / ⌘S / ⌘W | Copy image / save / close focused card | QAO panel |
| ⌘E | Annotate focused card | QAO panel |
| ⌘P | Pin focused image | QAO panel |
| ⌘⇧C | Recognize/copy text from focused image | QAO panel |
| ⌘Delete | Trash focused auto-saved export | QAO panel (does not trash unsaved cards) |
| ⌘O | Open image or project | Menus (File → Open…) |
| Esc | Resign key (cards stay open) | QAO panel |
| Two-finger swipe | Dismiss the card under the pointer | QAO card |
| ⌃ drag-release / ⌃Return | Confirm and copy to clipboard | Selection overlay |
| 1–6 (no modifiers) | Switch overlay mode: area, window, display, scroll, text, record | Selection overlay |
| ⇧ drag-release / ⇧Return | Confirm and skip the active capture preset for one shot | Selection overlay |
| V A L R F O P H T N S X B K C | Select, arrow, line, rectangle, filled rectangle, ellipse, pencil, highlighter, text, counter, spotlight, pixelate, blur, opaque fill, crop | Editor canvas (never inside text editing or IME composition) |
| 1–6 | Size preset for active tool or selected stroke/text/obscure object | Editor canvas |
| Arrows (⇧ = 10px) | Nudge selection | Editor canvas |
| Delete | Delete selection | Editor canvas |
| ⌘D | Duplicate selection | Editor canvas |
| Return | Commit crop | Editor canvas (during crop) |
| ⌘ held | Bypass highlighter text snap while held | Editor canvas (during stroke) |
| Esc | Cancel composition → gesture → text editing → tool → close prompt | Editor window (innermost layer only) |
| Arrows (⇧ = 10pt) | Nudge pin 1pt | Pinned screenshot (key window) |
| Middle-click | Close the pin | Pinned screenshot |
| ⌘P | Print the document image | Editor (File → Print) |
| ⌥-drag Drag me | Pin the flattened render | Editor bottom bar |
| Space | Play / pause | Studio menu + timeline keys (never inside text editing) |
| ← / → | Step one frame back / forward | Studio menu + timeline keys (never inside text editing) |
| ⇧← / ⇧→ | Seek 1s back / forward | Studio timeline (never inside text editing) |
| ← / → on a focused trim handle | Nudge that boundary one frame | Studio timeline |
| ⌘B | Split segment at playhead | Studio menu + timeline |
| ⌘S | Save project | File menu + Editor / Studio |
| ⇧⌘S | Export flattened image | Editor (File → Export Image…) |
| ⌘E | Open export | File → Export Movie… + Studio toolbar |
| Esc | Cancel the export or dismiss idle export controls | Studio export controls |
| ⌘Z / ⇧⌘Z | Undo / redo edit | Studio window (Edit menu) |

## Conflict policy

- Own duplicates are rejected with the owning action named.
- Known macOS reservations (⌘⇧3/4/5 screenshots, ⌘Space Spotlight,
  ⌃Space input source, ⌃⌘Space emoji, ⌃↑/↓/←/→ spaces) are rejected with
  the reservation named. The list is curated, not exhaustive: no API
  enumerates every system or third-party reservation.
- If another app already holds a combination, registration fails with
  the raw OS status (measured: `-9878` / `eventHotKeyExistsErr`) and the
  previous binding is kept.
- Native ⌘⇧3/4/5 bindings are never auto-remapped: the Shortcuts pane
  explains the conflict and links to manual OS remapping in System
  Settings (Keyboard).
