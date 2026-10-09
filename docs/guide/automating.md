# Automating: hotkeys and links

## Global hotkeys

Capture modes, capture-and-copy, annotate last, pin, OCR, and
record expose rebindable global bindings in Settings →
Shortcuts. Unbound is a valid default — bind only what you use.
Every global binding must include ⌘ or ⌃, and the recorder
rejects own-duplicates and known system reservations with an
explanation. F-keys and non-US layouts work.

The [shortcut reference](../shortcuts.md) is generated from the
app's own command registry, so it never drifts from what the
menus offer.

## `opencapture://` links

Local links drive the app from scripts, launchers, and Shortcuts.
Run them with `open`:

```sh
open "opencapture://capture?mode=area&copy=true"
open "opencapture://capture?x=10&y=20&width=300&height=200"
open "opencapture://aio"
open "opencapture://annotate?clipboard=true"
open "opencapture://annotate?file=/tmp/shot.png"
open "opencapture://pin?file=/tmp/shot.png"
open "opencapture://ocr?source=clipboard"
open "opencapture://scroll?direction=vertical&mode=auto&speed=1.5"
open "opencapture://history"
open "opencapture://settings?pane=shortcuts"
open "opencapture://record?mode=area&gif=false"
```

The full command list:

| Link | Does |
|---|---|
| `capture?mode=area&verbar;window&verbar;display` | Capture that mode |
| `capture?x=&y=&width=&height=` | Capture an exact region |
| `capture?…&copy=true&save=false` | Output actions per link |
| `capture?mode=display&display=1` | Capture display index 1 |
| `aio` | All-In-One overlay |
| `annotate?file=&verbar;clipboard=true` | Annotate a file or the clipboard image |
| `pin?file=` | Pin an image file |
| `ocr?source=selection&verbar;clipboard&verbar;file&file=` | Recognize text |
| `scroll?mode=auto&verbar;manual&direction=&speed=` | Start a scrolling capture |
| `history` / `history?action=restore&id=` | Open history / restore one entry |
| `desktop?enabled=` | Supported desktop-icon toggle |
| `settings?pane=` | Open Settings at a pane |
| `record?mode=&gif=` | Start a recording setup |

Rules: unknown commands, parameters, and values reject safely;
only local file paths are accepted (remote URLs refuse); busy
commands report busy instead of queueing. Disable all incoming
links in Settings → Advanced — disabling ignores them without
unregistering the scheme.

## Services and sharing

Finder's right-click Services menu annotates or pins images
without opening the app first. Share from a card or the editor
through the system picker; what leaves is always the flattened
render. Print from a card or the editor (⌘P); long captures
paginate across sheets — use the print panel's Save as PDF for
PDFs.
