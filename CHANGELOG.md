# Changelog

All notable user-visible changes are recorded here. Versions are `0.x` during development; `1.0.0` is reserved for the accepted release.

## [Unreleased]

### Added

- Selection-aware annotation style controls, arrow-head direction, and renderer-matched inline text fonts; output/save commits the visible text draft (ANN-02/06/07/08/09/15/20).
- Independent Studio export controls that can hide/reopen while editing continues; long timelines scroll to the playing position (VED-02/08).
- Quick Access filenames, local-image OCR, and focused-card Pin/OCR/saved-Trash shortcuts (QAO-02/04/06, OCR-02).
- Local history name/source-app search and independent recording-area memory with a working preference (HIST-01/03, REC-01, CAP-06).

### Fixed

- Pause Quick Access auto-close during native drags and retain pending output through receiver completion, close-all, retention eviction and later edits; movie snapshots survive rename without deleting user exports (QAO-03/07/08, REC-15, IO-02).
- Validate independent selection/gesture undo, preserve late history thumbnails with access-based eviction, and keep recovery edits in one owned snapshot (ANN-15/16/18, HIST-01).
- Keep healthy recording tracks after a source failure, preserve staging when quarantine publication fails, and prevent suspended startup/old callbacks from taking over a newer run (REC-01/04/05/06/10).
- Align recorded click/cursor/camera-decision events to the first screen-frame anchor and ignore stale recording capability probes (REC-02/07/08/12).
- Apply the shared optical Auto Balance rule, honor bitmap byte order and top-left coordinates, and transform optical offsets with resize/rotate/flip (BGT-02, ANN-11/12, CAP-15).
- Decode older Quick Access rasters on demand instead of losing unsaved cards under memory pressure; preserve the exact flattened encoding for all output actions (QAO-02/07, IO-02).
- Keep overlap at every automatic scroll speed, retain useful partial results, and switch to manual capture when optional event-post access or auto alignment is unavailable (CAP-04).
- Run blocking Vision OCR/highlighter/barcode requests through a bounded off-actor execution queue so parallel work cannot stall the cooperative executor (OCR-01/02/03, ANN-05).

- Fixed the post-capture crash when the Saved/Copied confirmation pill recursively resized its native window (WF-07).
- Keep screenshots and completed recordings recoverable when temporary staging or auto-save fails; retry Save after choosing a working destination (WF-05, IO-03, REC-15).
- Fix Quick Access compact sizing, empty panels intercepting input, hover/focus auto-close pause, and keyboard overflow visibility (QAO-01/04/08).
- Drag, copy-file and save now use the transformed card's current pixels and original encoding format; previous exports remain intact (QAO-05, IO-02, CAP-14).
- Fix setup/countdown window-close cancellation and capture-mode routing, including text/image/scroll switches and keyboard fullscreen confirmation (CAP-01/05/07, REC-01/09).
- Restore native Undo/Redo and gesture coalescing in annotation and Studio; retain editor exit/cleanup callbacks after project Save/Save As (ANN-16/18/19, VED-02).
- Serialize settings commits and naming-counter allocation so asynchronous writes cannot overwrite other changes (WF-04/06).
- Honor the initial settings deep link and anchor capture geometry to the primary display instead of keyboard focus (WF-09, CAP-16).
- Keyboard Copy on a recording copies the movie file rather than its poster image (QAO-04, REC-15).
- Keep the annotation canvas dominant with a compact grouped toolbar, a bounded shared style/background sidebar, readable controls and a working ellipse glyph (ANN-01/03/17, BGT-01/02/04, WF-11).

### Validation

- Add shipping-only library/App coverage reports, local HTML/LCOV, CI artifacts, and coverage-guided regression cases. The public capture-service tests found and fixed incomplete frozen capture output, late cancellation, mismatched window targeting, output-profile metadata and notch/cursor geometry defects (CAP-01/02/03/08/09/15/16).
- Add a bundle-launched native UI smoke harness with synthetic fixtures and durable progress/results. Capture and crash-recovery checks also launch through the bundle; missing/incomplete results are failures, not fabricated permission blocks.
- Window-capture framing currently remains flattened (CAP-03/BGT-07 is incomplete); WebP output remains unavailable pending an encoder decision.

## [0.9.0] — 2026-10-07 (release candidate)

First frozen release candidate. Everything below is implemented and under release review; `1.0.0` ships after owner sign-off. The app is Apple-silicon-only, English-only, ad-hoc-signed and unnotarized (see the install guide for the Open Anyway flow).

### Added

- Menu-bar app shell: live menus with shortcuts, singleton guard, hide-icon option with Spotlight-reopen recovery, standard Edit/Window menus, and launch at login with state sync.
- Global hotkeys: rebindable bindings with ⌘/⌃ policy, known-system and own-duplicate diagnostics, second-process conflict reporting, F-key and non-US layout support, and persistence with rollback.
- Permissions onboarding: welcome flow with live screen/mic/camera status cards, grant buttons, System Settings deep links, activation re-checks, and a partial-functionality path.
- Settings: versioned store with migration, ten panes (General, Screenshots, Recording, Annotate, Background, Quick Access, Shortcuts, History, Advanced, About), instant-apply, and per-pane reset.
- Screenshot capture: area selection (drag, handles, loupe, snapping, keyboard nudge/resize, aspect presets, exact size), per-display fullscreen with notch option, hover window capture with shadow/framing options, scrolling capture (auto/manual, vertical/horizontal), All-In-One mode, retake-last, self-timer, freeze-screen mode, cursor compositing, Retina native/1x, and profile preservation with sRGB option.
- Quick Access overlay: thumbnail cards with copy/save/annotate/pin, context menu, Space preview, swipe dismissal, keyboard navigation, auto-close leases with hover pause, overflow stack, and restore-last-closed.
- Capture workflow: naming templates with counter and sanitization, ask-for-name dialog with Discard, simultaneous save+copy+pin+editor after-capture rules, PNG/JPEG/HEIC export, capture presets with ⇧-skip, capture sound with mute, and copy/save toasts. (WebP awaits the D-01 owner decision and is not offered.)
- Annotation editor: 15 single-key tools (select, arrow, shapes, pencil, highlighter, text, counter, spotlight, pixelate, blur, opaque-fill redaction, crop), resize/rotate/flip, color picker + palette, combine-images compositing, alignment guides, deep undo, auto-expanding canvas, and editable `.ocproj` projects.
- Background tool: 20+ original designs plus custom images, padding with Auto Balance, alignment, aspect ratios, corner/shadow styling, and reusable presets. Capture-time window framing is still flattened; retaining it as independently editable state remains open (CAP-03/BGT-07).
- Text capture: region/file/clipboard OCR with automatic language detection, QR/barcode decoding, link detection with copy-link rows, and keep/strip line-breaks.
- History: durable capture/import/project/movie store with thumbnails, filterable browser (type filter, date grouping, hover actions, multi-select, double-click to open), single/multi restore with export rehydration, rename, OCR, retention policy (1 day / 1 week / 1 month / off), and storage reporting.
- Pins: floating pinned screenshots (resize, opacity, arrow-key nudge, click-through lock with menu recovery, show/hide/close/unlock-all, middle-click close, restart persistence with display clamping, context menu, appearance prefs) with QAO, editor (⌥-drag + Pin action), history, URL, and menu-bar-drop entry points.
- Screen recording: area/window/display recording to MP4 (1080p30/60, 4K30, H.264/HEVC where supported) and direct-to-GIF, microphone + system audio, camera bubble, click/keystroke overlays, countdown, pause/resume/restart, floating controls with menu-bar timer, and MP4/GIF import trimming. Sources stay editable for Studio.
- Studio video editor: self-contained `.ocproj` recording projects with trim/cut/split, smart zooms, cursor/click/key/camera re-decisions, motion blur, backgrounds, per-source audio mix, and landscape/square/vertical MP4 export presets.
- Local automation: `opencapture://` URL commands (capture, AIO, annotate, pin, OCR, scroll, history/restore, desktop toggle, settings links, recording) with a disable setting; Finder Annotate/Pin Services; share-out via the system picker; paginated printing.
- Accessibility: VoiceOver labels and capture announcements throughout, full keyboard paths, Reduce Motion/Transparency support, and 28pt hit targets.
- User guide (`docs/guide/`), registry-generated shortcut reference, translator guide, and per-code error copy for every failure.
