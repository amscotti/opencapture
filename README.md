# OpenCapture

**A fast, local-only screen capture, annotation, recording, and video studio utility for macOS.** Capture screenshots, stitch scrolling pages, extract text via OCR, mark up and redact images with styled backgrounds and overlays, record your screen with camera and multi-track audio, and polish clips in a non-destructive video editor — all on your Mac, with zero accounts, zero uploads, and zero network calls.

[![License: GPL-3.0-only](https://img.shields.io/badge/License-GPL--3.0--only-blue.svg)](LICENSE)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)](Package.swift)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey.svg)](project.yml)

![OpenCapture Annotation Editor with Background Tool, callouts, and redaction](docs/assets/editor-hero.png)

## Why OpenCapture?

Most screen capture tools make you choose between bloated Electron wrappers, cloud-tethered accounts, or single-purpose utilities scattered across your workflow. OpenCapture puts the entire capture-to-publish pipeline in one native macOS menu-bar app:

- **Native macOS performance**: Built in Swift 6 on `AppKit`, `SwiftUI`, `ScreenCaptureKit`, Apple `Vision`, and GPU-backed `CoreImage` / Metal pipelines — quiet in the menu bar until needed, fast on Retina displays.
- **Capture-to-Studio continuity**: Act immediately from a floating Quick Access Overlay card, keep non-destructive `.ocproj` projects editable in the Annotation Editor or Studio, and recover closed or deleted exports from the built-in History browser.
- **Private by architecture**: No cloud sync, no telemetry, no auto-updater, and zero outbound sockets — verified by automated shipping-source checks and offline audits, not just promises.

## What OpenCapture does

OpenCapture lives in your menu bar and stays out of the way until you need it. Trigger a capture with a global hotkey or `opencapture://` URL, act on the floating card that appears, and get back to work.

### Capture

- Area, window, and fullscreen screenshots — with a magnifier loupe, smart snapping, aspect presets, freeze-screen mode, cursor compositing, Retina native/1x output, and source color-profile preservation (including Display P3 and HDR tonemapping).
- Scrolling capture (automatic or manual, vertical or horizontal) with overlap-verified stitching and sticky-UI handling (deduplicating repeated headers/footers/bars).
- All-In-One entry point with a remembered mode, retake-last-area, and a self-timer.
- Text capture: on-device OCR with automatic language detection, QR/barcode decoding, and link extraction — straight to the clipboard or a review panel.

### Annotate & Frame

- A native editor with fifteen single-key tools: arrows (straight, double-headed, curved, elbow), shapes, pencil, highlighter with text snapping, text, numbered counters, spotlight, pixelate/blur, and irreversible opaque-fill redaction.
- Crop, resize, rotate, and flip; a screen color picker with a persistent palette; drag-in image overlays with opacity and aspect-ratio lock.
- The Background Tool: 24 original procedural designs, gradients, waves, meshes, or custom image backgrounds — with optical auto-balance padding, alignment grid, aspect ratios, rounded corners, and soft drop shadows.
- Editable `.ocproj` project packages — annotations, original assets, overlays, and background state reopen exactly as you left them; flattened PNG/JPEG/HEIC exports strip metadata and bake redactions permanently.
- Deep undo/redo integrated with the standard macOS Edit menu, plus reusable style and background presets.

![OpenCapture Annotation Editor in dark mode with numbered counters, curved arrow, marker note, secret redaction, and gradient background](docs/assets/editor-action-dark.png)
*Annotation Editor (dark mode): numbered counters, curved arrow, marker callout, pixelated secret redaction, and styled gradient background.*

![OpenCapture Annotation Editor in light mode with the same non-destructive project](docs/assets/editor-action-light.png)
*Annotation Editor (light mode): full native toolbar and inspector over the same editable `.ocproj` project.*

### Act & Organize

- A Quick Access Overlay card after every capture: copy, save, annotate, pin, trim, open in Studio, drag-and-drop directly into other apps, or trash in one click — with keyboard shortcuts, overflow stacking, and restore-last-closed.
- Pinned screenshots that float above your work — resizable, opacity-adjustable, lockable, and restored across restarts.
- A searchable History browser with thumbnails, filters, configurable retention, storage breakdown, and one-click restore of deleted exports or editable projects.

### Record & Edit in Studio

- Screen recording to fast-start MP4 (`moov` before `mdat`, 1080p/4K, H.264/HEVC) or directly to GIF, capturing microphone and system audio as separate editable tracks alongside a draggable camera bubble, click/keystroke overlays, countdown, pause/resume, and crash-safe recovery.
- **Cursor-free b-roll recording**: toggle cursor visibility directly in Settings or recording controls (defaulting to Show ON), with your choice preserved straight into Studio when the recording opens.
- **Studio**, a non-destructive video editor with GPU-accelerated frame composition:
  - Trim, cut, and split timeline segments with **per-segment playback speed (`0.25×–8×`)** and automatic zoom-key remapping.
  - **Timed callouts, notes, arrows, and boxes** managed from the Notes inspector and rendered on stacked, non-overlapping timeline lanes.
  - **Smart Zoom** that follows cursor activity, cursor smoothing, **toggleable cursor & highlight ring**, and temporal motion blur.
  - Styled procedural or **custom image backgrounds**, per-track audio mixing, **toggleable preview Guides**, landscape/square/vertical export presets, and fast-start MP4 export.

![OpenCapture Studio non-destructive video editor](docs/assets/studio-hero.png)

![OpenCapture Studio showing 2x segment speed, gradient background controls, and preview guides](docs/assets/studio-action.png)
*Studio video editor: per-segment `2×` playback speed on the timeline, gradient background padding/corner-radius/shadow controls, and toggleable preview Guides.*

### Automate & Customize

- Rebindable global hotkeys with live conflict diagnostics and a ten-pane Settings window with per-pane reset.
- `opencapture://` URL commands for launchers and scripts (with interactive or coordinate-based capture), macOS Services-menu integration (`Annotate`, `Pin`), and paginated printing.

### Agent Integration (`opencapture-mcp`)

OpenCapture also ships a standalone, local-only, zero-network Model Context Protocol (MCP) server — `opencapture-mcp` — that exposes OpenCapture's headless SwiftPM engines over `stdin`/`stdout` JSON-RPC 2.0:

- **Annotation & images**: on-device Vision OCR (`ocr_image`), `.ocproj` inspection, vector annotations, image overlays with opacity/aspect-lock, custom image backgrounds, crop, scroll-frame stitching, and PNG/JPEG/HEIC export.
- **Studio video**: create/inspect/update Studio `.ocproj` projects including timeline cuts/splits/trims, per-segment speed (`0.25×–8×`), Smart Zoom, timed callouts/arrows/boxes (`calloutOp`), cursor visibility & highlight ring toggle, custom image backgrounds, camera bubble, audio mixing, single-frame rendering, and MP4 export.
- **Opt-in capabilities**: gated behind explicit flags (`--allow-history`, `--allow-capture`, `--allow-open-app`) with strict `--allowed-dir` / `--allow-read-dir` path policies.

#### Getting the binary

- **From a GitHub Release:** download `opencapture-mcp-<version>-arm64.zip`, unzip it, and if macOS blocks the ad-hoc binary run:

```bash
xattr -dr com.apple.quarantine /abs/path/to/opencapture-mcp
codesign --force --sign - /abs/path/to/opencapture-mcp
```

- **Build from source:**

```sh
swift build -c release -Xswiftc -warnings-as-errors --product opencapture-mcp
```

The release binary is emitted at `.build/release/opencapture-mcp`.

#### Connect with Grok Build CLI (`grok`)

```bash
grok mcp add opencapture -- /abs/path/to/opencapture-mcp --allowed-dir /abs/path/to/workspace
```

Pass `--scope project` before `opencapture` to save to `.grok/config.toml` instead of `~/.grok/config.toml`. Verify with `grok mcp doctor opencapture`.

#### Connect with Claude Desktop (macOS)

Open **Claude → Settings → Developer → Edit Config** (`~/Library/Application Support/Claude/claude_desktop_config.json`), merge this entry into existing JSON (use absolute paths), then fully quit (`⌘Q`) and reopen Claude Desktop:

```json
{
  "mcpServers": {
    "opencapture": {
      "command": "/abs/path/to/opencapture-mcp",
      "args": [
        "--allowed-dir",
        "/abs/path/to/workspace"
      ]
    }
  }
}
```

Append `--allow-read-dir <abs-path>`, `--allow-history`, `--allow-capture`, or `--allow-open-app` only when needed. See [Tools/MCP/README.md](Tools/MCP/README.md) for manual TOML config, the complete tool reference, CLI flags, and security boundaries, and [Tools/MCP/SKILL.md](Tools/MCP/SKILL.md) for a concise agent skill mapping capabilities to exact MCP tools vs UI-only features.

Everything above runs locally on your Mac. See the [user guide](docs/guide/README.md) for the full tour, including permissions and troubleshooting.

## What it never does

Cloud uploads, share links, accounts, telemetry, auto-update, and any third-party network integration are deliberately excluded. The app and any bundled helper never initiate network communication — enforced by shipping-source checks, offline acceptance runs, and a process-attributed network audit, not just policy. Captured content never appears in logs. See [SECURITY.md](SECURITY.md) for the exact privacy boundaries and how they are verified.

## Install & running

### From a GitHub Release

Release artifacts (`OpenCapture-<version>-arm64.dmg`, `OpenCapture-<version>.zip`, `opencapture-mcp-<version>-arm64.zip`, and `SHA256SUMS.txt`) are built on Apple silicon (`arm64`) for macOS 14+ when a GitHub Release is published.

1. Download `OpenCapture-<version>-arm64.dmg` (or `OpenCapture-<version>.zip`) and `SHA256SUMS.txt`.
2. Drag `OpenCapture.app` into `/Applications` (or unzip and move `OpenCapture-<version>/OpenCapture.app` into `/Applications`).
3. Verify the checksum if desired:

```sh
shasum -a 256 -c SHA256SUMS.txt --ignore-missing
```

#### Running an unsigned / self-signed release

Releases are **ad-hoc signed and not yet Apple-notarized**, so macOS Gatekeeper may block the first launch. Run these commands in Terminal after copying `OpenCapture.app` into `/Applications`:

```bash
# Remove macOS quarantine flag
xattr -dr com.apple.quarantine /Applications/OpenCapture.app

# Ad-hoc self-sign locally
codesign --force --deep --sign - /Applications/OpenCapture.app

# Verify and launch
codesign --verify --deep --strict /Applications/OpenCapture.app
open /Applications/OpenCapture.app
```

If macOS still prompts after removing quarantine, open **System Settings → Privacy & Security → Open Anyway**.

Because ad-hoc signatures change across builds, macOS permissions (**Screen Recording**, **Accessibility**, **Input Monitoring**) may need to be removed and re-toggled after re-signing or updating an ad-hoc signed build.

### Permissions & onboarding

On first launch, OpenCapture opens from its menu-bar icon (a camera viewfinder). Open **Settings** to walk through the permissions needed for the features you use:

- **Screen Recording** — required for screenshots, scrolling capture, video recording, and on-screen text capture.
- **Accessibility** — optional, used by automatic scrolling capture to drive scrolling (manual scrolling works without it).
- **Input Monitoring** — optional, used only for cursor, click, and keystroke overlays during recordings.
- **Microphone** — optional, requested only when recording microphone audio.

File import, editing, and export work without any capture permissions. Details: [permissions guide](docs/guide/permissions.md).

## Build from source

### Requirements

- An Apple-silicon Mac running macOS 14 or later.
- Xcode (minimum version in [Tools/expected-versions.env](Tools/expected-versions.env); CI pins the exact release listed there).
- [mise](https://mise.jdx.dev) for the pinned build tools (`Tools/expected-versions.env` and [mise.toml](mise.toml) are authoritative — this README never duplicates version lists). Homebrew fallback instructions live in the [install guide](docs/guide/install.md#without-mise-homebrew--direct-tools).

```sh
git clone https://github.com/amscotti/opencapture.git opencapture
cd opencapture
mise install
mise run run
```

`mise run run` builds the Debug bundle with local ad-hoc signing and launches it through LaunchServices (never a loose executable — the Screen Recording permission is bound to the signed bundle). The first build also generates `OpenCapture.xcodeproj` via XcodeGen; do not commit the generated `.xcodeproj`.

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
| `mise run lint` | Run SwiftLint (`--strict`) and `swift-format lint --strict` (including `Tools/MCP`) |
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
| `mise run release-build` | Release bundle + `.zip` + checksums + toolchain manifest (pass `--dmg --with-mcp` for full release artifacts) |

Ad-hoc-signed Debug bundles get a new code identity on every rebuild: after re-granting Screen Recording in System Settings, quit and relaunch the app — grants only apply to processes launched after approval.

## Project status

OpenCapture is a `0.9.0` pre-release build — not yet an accepted `1.0` release. Core capture, scrolling stitching (with sticky-UI handling), annotation/redaction, overlays & custom image backgrounds, history recovery, cursor-free b-roll recording, fast-start MP4 export, Studio timed callouts & playback speed, and `opencapture-mcp` are all in place. Remaining open work before `1.0`: editable capture-time window framing, WebP export support, and hardware/OS acceptance testing across the macOS 14–26 matrix.

## Repository layout

```text
App/            menu-bar app target (entry, shell; owns lifecycle)
Sources/        library modules (OCCore, OCPlatform, OCDesign, …)
Tests/          unit, golden-image, and architecture tests + TestSupport
Tools/          scripts behind the mise tasks and Tools/MCP/ server
docs/           user guide, shortcuts, architecture, community notes
```

Read [CONTRIBUTING.md](CONTRIBUTING.md) to contribute.

## License

GPL-3.0-only — see [LICENSE](LICENSE).
