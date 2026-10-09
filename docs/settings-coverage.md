# Settings coverage — 0.9.0 release candidate

Every `OCSettingsSnapshot` key (top-level and nested) mapped to
its owning feature ID and its consumer. Source of truth:
`Sources/OCSettings/SettingsSchema.swift`,
`AfterCaptureRules.swift`, `PinStore.swift`,
`CapturePreferences.swift`, `RecordingPreferences.swift`, and
`SettingsPane.reset(in:)` on the candidate revision. Consumers below
distinguish working controls, reserved schema, and incomplete controls;
the table is not a claim that every intended feature is complete.

## General

| Key | Owner | Consumer |
|---|---|---|
| `schemaVersion` | infra (migration) | `SettingsStore` migration; never shown |
| `launchAtLogin` | WF-08 | Login-item sync; General pane toggle |
| `menuBarIconHidden` | WF-01 | Status-item visibility + Spotlight recovery; General pane toggle |
| `soundsEnabled` | WF-07 | Capture sound; General pane toggle |
| `hasCompletedOnboarding` | WF-01 | Welcome flow gating; never shown |
| `hotkeys` | WF-02 | Global hotkey registration; Shortcuts pane (resets under Shortcuts) |
| `recentProjects` | editor infra | Recent-projects menu; resets under General |

## Screenshots

| Key | Owner | Consumer |
|---|---|---|
| `imageFormat`, `jpegQuality`, `heicQuality` | IO-01 | Export pipeline |
| `includeCursor` | CAP-09 | Capture compositor |
| `retinaMode`, `retinaSuffix2x` | CAP-01…03 | Capture pipeline (native/1x scale) |
| `colorPolicy` | CAP-01…03 | Profile preservation / sRGB |
| `cropNotchOnFullscreen` | CAP-02 | Fullscreen capture |
| `freezeScreen` | CAP-08 | Freeze-screen capture mode |
| `overlayDimOpacity` | CAP-01 | Selection-overlay dim (30–60%) |
| `saveFolderPath`, `organizeIntoSubfolders` | IO-03 | Save destinations |
| `namingTemplate`, `customNamingText`, `counterStart`, `counterNext` | WF-06 | Naming engine (`counterNext` is runtime state edited only via Reset in the pane) |
| `askForNameAfterCapture` | CAP-13 | Ask-for-name dialog |
| `afterCapture.autoSave` | WF-05 | Delivery: auto-save side effect |
| `afterCapture.autoCopyImage` | WF-05 | Delivery: auto-copy side effect |
| `afterCapture.autoPin` | WF-05 | Delivery: auto-pin side effect |
| `afterCapture.openInEditor` | WF-05 | Delivery: open-in-editor side effect |
| `afterCapture.recording` (`ReservedRecordingRules`) | reserved | Schema only (`autoSave`/`autoCopy` decode, never read); recording delivery does not consume it |
| `afterCapture.futureActions` | reserved | Forward-compat map; never read by shipped code |
| `windowFraming.*` | CAP-03 | Window capture framing (shadow/background/padding) |
| `scrollDirection`, `scrollMode`, `scrollSpeed`, `scrollWarningLengthPixels` | CAP-04 | Scroll stitcher + setup card |
| `aioDefaultMode`, `aioRememberSelection` | WF-03 | All-In-One entry |
| `lastCaptureArea` | CAP-06 | Retake Last Area |
| `selfTimerSeconds` | CAP-07 | Self-timer countdown (0 = off) |
| `excludeDesktopIcons` | CAP-10 | Capture-only desktop exclusion filter |
| `capturePresets`, `activeCapturePresetName` | CAP-12 | Capture preset auto-apply + ⇧ skip |
| `ocrKeepLineBreaks` | OCR-01 | Text recognition output shape |
| `ocrLinkDetection` | OCR-04 | Copy-link rows |

## Quick Access

| Key | Owner | Consumer |
|---|---|---|
| `qaoCorner` | QAO-08 | Card stack placement |
| `qaoAutoCloseSeconds` | QAO-08 | Auto-close leases (nil = off) |
| `qaoShowOnActiveDisplay` | QAO-08 | Card display affinity |
| `qaoCardSize` | QAO-08 | Card size |
| `pinAppearance.showsBorder`, `.showsShadow`, `.cornerRadius` | PIN-07 | Pin window styling, applied live |

## Annotate

| Key | Owner | Consumer |
|---|---|---|
| `defaultTool` | ANN-01…12 | Editor initial tool |
| `closeAfterExport` | ANN-20 | Keep-open vs close export semantics |
| `paletteColors` | ANN-13 | Persistent color palette |
| `annotationPresets` | ANN-21 | Tool style presets |
| `highlighterBrushHeight`, `highlighterSnapEnabled` | ANN-05 | Highlighter sizing + text snap |
| `counterStartNumber` | ANN-07 | Counter start |
| `defaultArrowStyle` | ANN-02 | Arrow default style |
| `defaultTextStyle` | ANN-06 | Text default style |
| `defaultCounterStyle` | ANN-07 | Counter default style |

## Background

| Key | Owner | Consumer |
|---|---|---|
| `backgroundPresets` | BGT-05 | Reusable background presets |
| `defaultBackgroundDesignID` (wired 2026-10-08: editor "Use Default Design" action) | BGT-01 | Default background design |

## Recording

| Key | Owner | Consumer |
|---|---|---|
| `recording.qualityPreset`, `.codec`, `.retinaDownscale` | REC-02 | Quality/codec/downscale selection |
| `recording.countdownSeconds` | REC-09 | Pre-recording countdown |
| `recording.rememberLastArea`, `.lastRecordingArea` | REC-01 | Prefill a valid unchanged recording region; retain the legacy toggle and keep screenshot retake memory independent |
| `recording.micEnabled`, `.micDeviceUID`, `.micMono` | REC-04 | Microphone source |
| `recording.systemAudioEnabled` | REC-05 | System-audio source |
| `recording.cameraEnabled`, `.cameraDeviceUID`, `.cameraShape`, `.cameraMirrored` | REC-06 | Camera bubble source |
| `recording.cursorMode` | REC-12 | Cursor show/hide + metadata |
| `recording.clickEnabled`, `.clickStyle` | REC-07 | Click visualization |
| `recording.keyDisplayEnabled`, `.keyDisplayMode` | REC-08 | Keystroke capture/display mode |
| `recording.keyDisplayTheme` | REC-08 | Stored/visible choice; renderer consumption remains open (not a completed control) |
| `recording.gifQuality` | REC-03 | GIF encoding quality |
| `recording.retainEditableSources` (wired 2026-10-08: gates `retainSources` together with history retention) | VED-01 | Source-bundle retention for Studio |
| `recording.hudPosition` | REC-11 | Floating-controls placement |
| `recording.preventDisplaySleep`, `.disableDimming`, `.excludeDesktopIcons` | REC-13 | Environment leases |
| `recording.focusShortcutName`, `.focusExitShortcutName` | REC-13 | Opt-in Focus bridge shortcut names |
| `recording.clampedCountdown` | REC-09 | Computed 0–10 clamp of `countdownSeconds`; not stored |

## History

| Key | Owner | Consumer |
|---|---|---|
| `historyRetention` | HIST-06 | Record/refuse + expiry pinning + prune cadence (`off` refuses, never deletes) |

## Advanced

| Key | Owner | Consumer |
|---|---|---|
| `urlsEnabled` | WF-09 | URL-command dispatch gate (false ignores incoming URLs; the OS scheme registration is unchanged) |

## Per-pane reset audit

`SettingsPane.reset(in:)` reverts exactly the keys shown in
that pane: General (login/icon/sound/recent), Screenshots (all
capture/OCR/rule keys incl. `afterCapture`, presets, and dim),
Recording (`recording` + `afterCapture.recording`), Annotate
(tool/style/palette keys), Background (preset keys), Quick
Access (QAO + pin appearance), Shortcuts (`hotkeys`), History
(`historyRetention`), Advanced (`urlsEnabled`). About resets
nothing (static). `schemaVersion`, `hasCompletedOnboarding`,
and `afterCapture.futureActions` are intentionally never reset.
Covered by the pane-reset suites (`WorkflowSettingsTests` for
history/advanced; recording reset in the recording settings
suite).
