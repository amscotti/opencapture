# OpenCapture

A local-only, open-source screen capture utility for macOS. Screenshots, scrolling capture, OCR, a full annotation editor, screen recording, and a non-destructive video editor — all running on your Mac, with no accounts, no uploads, no telemetry, and no network calls from the app.

[![License: GPL-3.0-only](https://img.shields.io/badge/License-GPL--3.0--only-blue.svg)](LICENSE)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)](Package.swift)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey.svg)](project.yml)

<!-- CI status badge is added once the repository is published and the first workflow run exists. -->

## What OpenCapture does

OpenCapture lives in your menu bar and stays out of the way until you need it. Capture something, act on the card that appears, and get back to work.

**Capture**

- Area, window, and fullscreen screenshots — with a magnifier loupe, snapping, aspect presets, freeze-screen mode, cursor compositing, Retina native/1x output, and source color-profile preservation.
- Scrolling capture (automatic or manual, vertical or horizontal) with overlap-verified stitching.
- All-In-One entry point with a remembered mode, retake-last-area, and a self-timer.
- Text capture: OCR with automatic language detection, QR/barcode decoding, and link extraction — straight to the clipboard or a review panel.

**Annotate**

- A native editor with fifteen single-key tools: arrows (four styles), shapes, pencil, highlighter with text snapping, text, counters, spotlight, pixelate/blur, and opaque-fill redaction.
- Crop, resize, rotate, and flip; a screen color picker with a persistent palette; drag-in image compositing.
- The Background Tool: 24 original designs, gradients or plain colors, padding with optical auto-balance, alignment, aspect ratios, rounded corners, and shadows.
- Editable `.ocproj` project files — annotations, original assets, and background state reopen exactly as you left them; exports are always flattened.
- Deep undo/redo through the standard Edit menu, plus style presets that carry across documents.

**Act and organize**

- A Quick Access Overlay card after every capture: copy, save, annotate, pin, or trash in one click, with keyboard control, overflow stacking, and restore-last-closed.
- Pinned screenshots that float above your work — resizable, opacity-adjustable, lockable, and restored across restarts.
- A history browser with thumbnails, filters, retention policy, and restore — deleted exports stay recoverable until their entry expires.

**Record and edit**

- Screen recording to MP4 (1080p/4K, H.264/HEVC where supported) or directly to GIF, with microphone and system audio as separate editable tracks, a camera bubble, click/keystroke overlays, countdown, and pause/resume.
- Studio, a non-destructive video editor: trim/cut/split, smart zooms that follow the cursor, cursor smoothing, motion blur, backgrounds, per-track audio mix, and landscape/square/vertical export presets.

**Make it yours**

- Rebindable global hotkeys with conflict diagnostics, a ten-pane Settings app with per-pane reset, `opencapture://` URL commands for launchers and scripts, Services-menu integration, and paginated printing.

Everything above runs locally on your Mac. See the [user guide](docs/guide/README.md) for the full tour, including permissions and troubleshooting.

## What it never does

Cloud uploads, share links, accounts, telemetry, auto-update, and any third-party network integration are deliberately excluded. The app and any bundled helper never initiate network communication — enforced by shipping-source checks, offline acceptance runs, and a process-attributed network audit, not just policy. Captured content never appears in logs. See [SECURITY.md](SECURITY.md) for the exact privacy boundaries and how they are verified.

## Requirements

- An Apple-silicon Mac running macOS 14 or later.
- Xcode (minimum version in [Tools/expected-versions.env](Tools/expected-versions.env); CI pins the exact release listed there).
- [mise](https://mise.jdx.dev) for the pinned build tools (`Tools/expected-versions.env` and [mise.toml](mise.toml) are authoritative — this README never duplicates version lists). Homebrew fallback instructions live in the [install guide](docs/guide/install.md#without-mise-homebrew--direct-tools).

## Build and run

```sh
git clone <repo-url> opencapture
cd opencapture
mise install
mise run run
```

`mise run run` builds the Debug bundle with local ad-hoc signing and launches it through LaunchServices (never a loose executable — the Screen Recording permission is bound to the signed bundle). The camera-viewfinder icon appears in your menu bar; open Settings from its menu to begin.

The first build also generates the Xcode project via XcodeGen. If you plan to open the repo in Xcode, run `mise run generate` first; do not commit the generated `OpenCapture.xcodeproj`.

### Granting Screen Recording

Capture features need the Screen Recording permission. Because development builds are ad-hoc signed, each rebuild can invalidate the grant: remove the previous OpenCapture entry in System Settings → Privacy & Security → Screen Recording, then approve the freshly built app when prompted. File import, editing, and export work without the grant. Details: [permissions guide](docs/guide/permissions.md).

### Verifying your build

```sh
mise run doctor    # validate host, Xcode/Swift floor, tools, deployment target (--strict for CI parity)
mise run verify    # full gate: doctor + lint + T1/T2/T3 tests + unsigned build
```

### Everyday commands

All tasks are defined in [mise.toml](mise.toml):

| Command | What it does |
|---|---|
| `mise run doctor` | Validate host, Xcode/Swift floor, tools, deployment target (`Tools/doctor.sh --strict` for exact CI pin) |
| `mise run bootstrap` | Run `doctor`, install/check tools, and generate `OpenCapture.xcodeproj` |
| `mise run generate` | Generate `OpenCapture.xcodeproj` from `project.yml` and check scheme discovery |
| `mise run lint` | Run SwiftLint (`--strict`) and `swift-format lint --strict` |
| `mise run format` | Format all Swift sources with Apple `swift-format` |
| `mise run build` | Compile SwiftPM libraries and unsigned Debug app (`-warnings-as-errors`) |
| `mise run build-app` | Build Debug, verify ad-hoc signature, record `.app` path |
| `mise run run` | Build Debug `.app` and launch via `open` |
| `mise run verify` | Full gate: `doctor` + `lint` + T1/T2/T3 tests + unsigned `build` |
| `mise run test` / `test-golden` / `test-architecture` | Test tiers T1 (unit) / T2 (golden) / T3 (architecture) |
| `mise run test-ui-smoke` | Native capture/editor/settings/history/Studio regression and layout fixtures |
| `mise run test-crash-recovery` | T4 crash test: SIGKILL mid-recording and verify next-launch reconciliation |
| `mise run test-integration` | Bundle-launched real capture/recording checks; requires Screen Recording |
| `mise run test-coverage` | Library logic/golden coverage summaries, LCOV and local HTML |
| `mise run test-coverage-report` | Validate coverage accounting rules and report parsing |
| `mise run test-coverage-ui` | Local App/native workflow coverage from an instrumented bundle |
| `mise run benchmark` | Run repeatable Release benchmarks (`capture-benchmark`) |
| `mise run release-build` | Release bundle + package + checksums + toolchain manifest |

Ad-hoc-signed Debug bundles get a new code identity on every rebuild: after
re-granting Screen Recording in System Settings, quit and relaunch the app —
grants only apply to processes launched after approval.

## Project status

OpenCapture is a 0.9.0 development build — not yet an accepted 1.0 release.
Known open work: editable capture-time window framing, recording
finalization ownership, Studio export performance, WebP output, and
hardware/OS acceptance testing across the supported matrix. Release
screenshots land at publication from the accepted candidate.

## Repository layout

```text
App/            menu-bar app target (entry, shell; owns lifecycle)
Sources/        library modules (OCCore, OCPlatform, OCDesign, …)
Tests/          unit, golden-image, and architecture tests + TestSupport
Tools/          scripts behind the mise tasks
docs/           user guide, shortcuts, architecture, community notes
```

Read [CONTRIBUTING.md](CONTRIBUTING.md) to contribute.

## License

GPL-3.0-only — see [LICENSE](LICENSE).
