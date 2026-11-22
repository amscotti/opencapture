# Architecture summary

This file summarizes the module graph and architectural invariants enforced by `mise run test-architecture`; the machine-readable allowlist is [architecture/imports.json](architecture/imports.json).

## Principles (standing)

- Acyclic, layered dependencies: App → UI → engines → `OCCore`. Verified on source imports *and* declared target dependencies.
- Protocol seams at platform boundaries; engines testable without a display.
- Runtime no-network policy: shipping sources (`Sources/`, `App/`) never initiate network communication or use networking APIs (enforced by `ArchitectureTests` and documented in [Security and Privacy](../SECURITY.md)).
- Swift 6 strict concurrency: the app target defaults to `MainActor` isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` in `project.yml`) for App/UI presentation, while I/O, encoding, and capture/render processing run off the main actor.
- Non-destructive everything; one source of truth per data model; narrow public APIs.
- No milestone references in code/tests/comments.

## Instantiated module graph

<!-- imports-table:begin -->
| Target | Layer | Project deps | Framework imports |
|---|---|---|---|
| `App` | 3 | OCAnnotation, OCBackground, OCCapture, OCCore, OCDesign, OCExport, OCHistory, OCHotkeys, OCPlatform, OCRecording, OCScroll, OCSettings, OCText, OCUIEditor, OCUIHistory, OCUIOverlay, OCUIRecording, OCUISettings, OCStudio, OCUIStudio | AppKit, CoreGraphics, Foundation, ImageIO, SwiftUI, UniformTypeIdentifiers |
| `OCAnnotation` | 1 | OCCore, OCBackground, OCText | CoreGraphics, CoreImage, CoreText, Foundation, ImageIO |
| `OCBackground` | 1 | OCCore | CoreGraphics, Foundation |
| `OCCapture` | 1 | OCCore | CoreGraphics, CoreImage, Foundation, ScreenCaptureKit |
| `OCCore` | 0 | — | CoreGraphics, Foundation, OSLog |
| `OCDesign` | 2 | OCCore | AppKit, Foundation, Observation, SwiftUI |
| `OCExport` | 1 | OCCore, OCSettings | AVFoundation, CoreGraphics, CoreMedia, CoreVideo, Foundation, ImageIO, UniformTypeIdentifiers |
| `OCHistory` | 1 | OCCore | CoreGraphics, Foundation, ImageIO |
| `OCHotkeys` | 1 | OCCore | AppKit, Carbon, Foundation |
| `OCPlatform` | 1 | OCCore | AVFoundation, AppKit, ApplicationServices, CoreGraphics, Foundation, ServiceManagement, UniformTypeIdentifiers |
| `OCRecording` | 1 | OCCore, OCExport | AVFoundation, CoreGraphics, CoreMedia, CoreText, CoreVideo, Foundation, ScreenCaptureKit |
| `OCScroll` | 1 | OCCore | CoreGraphics, Foundation |
| `OCSettings` | 1 | OCCore | Foundation |
| `OCStudio` | 1 | OCCore, OCBackground, OCExport, OCRecording | AVFoundation, CoreGraphics, CoreMedia, CoreVideo, Foundation, VideoToolbox |
| `OCText` | 1 | OCCore | CoreGraphics, Foundation, Vision |
| `OCUIEditor` | 2 | OCCore, OCDesign, OCPlatform, OCAnnotation, OCBackground, OCExport, OCSettings, OCText | AppKit, CoreGraphics, Foundation, Observation, SwiftUI, UniformTypeIdentifiers |
| `OCUIHistory` | 2 | OCCore, OCDesign, OCHistory | AppKit, Foundation, Observation, SwiftUI |
| `OCUIOverlay` | 2 | OCCore, OCDesign, OCCapture, OCExport, OCPlatform, OCSettings | AppKit, CoreGraphics, Foundation, Observation, SwiftUI, UniformTypeIdentifiers |
| `OCUIRecording` | 2 | OCCore, OCDesign, OCRecording, OCSettings | CoreGraphics, Foundation, Observation, SwiftUI |
| `OCUISettings` | 2 | OCCore, OCDesign, OCHotkeys, OCPlatform, OCSettings | AppKit, Foundation, Observation, SwiftUI, UniformTypeIdentifiers |
| `OCUIStudio` | 2 | OCCore, OCDesign, OCBackground, OCRecording, OCStudio | AVFoundation, AppKit, CoreGraphics, Foundation, Observation, SwiftUI |
<!-- imports-table:end -->

The table above is kept in sync with `imports.json` (enforced against source by `mise run test-architecture`) — edit the JSON, then update this table to match.

## Module homes (today)

| Module | Owns today |
|---|---|
| `OCCore` | `OCError` (stable codes), `ActionID`/`CommandRequest`, geometry/scale math, `JournaledFileStore` (staging/atomic commit/leases), `OCLog` facade |
| `OCPlatform` | `OCPaths` (managed Application Support layout), `DisplaySnapshot` + `DisplayProvider` seam + `NSScreen` adapter, `PermissionService` + backends, System Settings links, launch-at-login backend, native file-drag/file-promise adapters with validated local content |
| `OCHotkeys` | `Shortcut` model + layout-aware glyphs, validation (policy/reserved/duplicates), Carbon registry, `HotkeyController` (rebind with rollback) |
| `OCSettings` | Versioned `OCSettingsSnapshot` + `SettingsStore` (UserDefaults/in-memory backends, migration, per-pane reset) |
| `OCDesign` | Design tokens (color/font/geometry/motion), hex color parser, toast + error presentation, String Catalog |
| `OCUISettings` | Preferences (10 panes) + onboarding + shortcut recorder + `SettingsViewModel` |
| `App` | `@main` entry, `NSStatusItem` shell, command registry/dispatcher, service composition, onboarding host |

Additional engine and UI modules (`OCCapture`, `OCScroll`, `OCText`, `OCExport`, `OCAnnotation`, `OCBackground`, `OCHistory`, `OCRecording`, `OCStudio`, and their `OCUI*` counterparts) follow the same layered allowlist in `imports.json`; each module addition updates `imports.json` and this table together.

## Key flows and policies

- Screenshot, recording, annotation editor, and Studio flows compose in `App/` on top of the engine and UI modules listed above.
- Persistence root `~/Library/Application Support/OpenCapture/` with `History/`, `Projects/`, `Pins/`, `Temp/`, opt-in `Logs/` (see `OCPaths`). Settings live in `UserDefaults` behind a versioned `SettingsStore`.
- Rendering/color: captures preserve source profile metadata; v1 output is SDR with explicit HDR/EDR tone mapping.
- Permissions degrade gracefully (see [Permissions](guide/permissions.md)); file import, editing, and export never require Screen Recording permission.
