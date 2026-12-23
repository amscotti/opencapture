---
name: opencapture-mcp
description: Operate OpenCapture locally via `opencapture-mcp` (OCR, image annotation, scroll stitching, Studio video editing/callouts/speed/backgrounds, MP4 export, and opt-in history/capture/app handoff). Use when automating OpenCapture tasks without inventing UI-only tools.
---

# OpenCapture Agent Skill (`opencapture-mcp`)

Local-only, zero-network MCP server over newline-delimited JSON-RPC 2.0 (`stdin`/`stdout`, protocol `2024-11-05`). Use it to drive OpenCapture's headless SwiftPM engines safely inside explicit directory allowlists.

## Binaries & Client Setup

- Release source build: `swift build -c release -Xswiftc -warnings-as-errors --product opencapture-mcp` → `.build/release/opencapture-mcp`
- Debug source build: `.build/debug/opencapture-mcp`
- Release archive: `opencapture-mcp-<version>-arm64.zip` (ad-hoc signed; run `xattr -dr com.apple.quarantine` and `codesign --force --sign -` if macOS blocks it)
- Client setup for **Grok Build CLI** (`grok mcp add` / TOML) and **Claude Desktop** (`claude_desktop_config.json`): see [Tools/MCP/README.md](README.md#client-setup).

## CLI Flags & Path Sandboxing

All privileged capabilities default to **off**. Always pass absolute local paths.

| Flag | Purpose |
|---|---|
| `--allowed-dir <abs-path>` | Repeatable read/write root. Required for any tool that writes outputs. |
| `--allow-read-dir <abs-path>` | Repeatable extra read-only root. Effective read roots = `allowedReadDirs + allowedWriteDirs`. |
| `--allow-history` | Enables read-only `history_list` and `history_report` (`index.json` via `NSFileCoordinator`). |
| `--allow-capture` | Enables `capture_display` and `capture_region`. Requires Screen Recording TCC on the launching host process. |
| `--allow-open-app` | Enables fire-and-forget `open_in_app` handoff via validated `opencapture://` URLs. |
| `-h`, `--help` | Prints usage to `stderr` and exits `0`. |

Path rules enforced by `PathPolicy`:
- Rejects remote URLs, host-bearing `file://` URLs (including `localhost`), relative paths, parent-directory symlink escapes, and unsupported extensions.
- Never writes under `~/Library/Application Support/OpenCapture/`.
- Refuses to overwrite existing files unless `overwrite: true` is passed.

## Capabilities → Exact MCP Tools

### Default Headless (11 tools, no TCC required)

| Capability | Tool | Notes / Key Parameters |
|---|---|---|
| On-device OCR | `ocr_image` | `inputPath`, `level?` (`accurate`/`fast`), `languages?`, `minimumConfidence?`. Returns normalized top-left `boundingBox` (`0...1`) and `pixelBox` ready for `annotate_image`. |
| Inspect annotation `.ocproj` | `project_inspect` | Read-only. Returns metadata, `canvas`/`crop`, `background`, `nextCounterNumber`, `objects`. |
| Annotate, redact, crop, overlay, background | `annotate_image` | `inputPath`, `operations[]`, `outputImagePath?`, `outputProjectPath?`, `format?` (`png`/`jpeg`/`heic`), `quality?`, `overwrite?`. Ops: `rectangle`, `filledRectangle`, `ellipse`, `arrow`, `line`, `pencil`, `highlighter`, `text`, `counter`, `spotlight`, `obscure` (`pixelate`/`blur`/`opaqueFill`), `image` (with `opacity?`, `lockAspectRatio?`), `background` (`enabled: false` or `color`/`designID`/`imagePath`), `crop` (`reset: true` or rect), `remove` (`id`). |
| Export image or `.ocproj` | `export_image` | Flattens image or `.ocproj` to `png`, `jpeg`, or `heic`. **WebP is refused (`OC-EXP-002`)** even though listed in the schema. |
| Stitch scroll frames | `stitch_scroll_frames` | `framePaths[]` (ordered overlapping local images), `axis?`, `outputPath`. |
| List Studio presets & backgrounds | `studio_list_presets` | No args. Returns built-in `StudioExportPreset` IDs and `BackgroundLibrary` design IDs. |
| Create Studio `.ocproj` | `studio_create_project` | `sourcePath` (local movie file or `.ocrec` bundle), `outputProjectPath`, `overwrite?`. |
| Inspect Studio `.ocproj` | `studio_inspect_project` | Read-only. Returns source metadata, `segments`, `zoom`, `callouts`, `cursor`, `clicks`, `keys`, `camera`, `background`, `blur`, `audio`, `availablePresets`. |
| Edit Studio `.ocproj` | `studio_update_project` | Atomic partial edits via `outputProjectPath` (preferred copy) or `overwrite: true` (in-place). Supports: `timelineOp` (`cut`, `split`, `trim`, `setRate` `0.25...8.0`, `resetSegments`), `zoom` (`clear`, `keys`, `generateSmartZoom`), `calloutOp` (`add`/`update`/`remove`/`clear` for `text`/`arrow`/`box`), `cursor` (`mode: "show"|"hide"`, `scale`, `smoothing`, `highlight: null|{enabled: false}|{color, radius, lineWidth}`), `clicks`, `keys`, `camera`, `background` (including `imagePath`), `blur`, `audio` (`speedMode: "timePitch"|"mute"`). |
| Render single Studio frame | `studio_render_frame` | `projectPath`, `timelineSeconds`, `outputPath`, `postScale?`, `format?`. |
| Export Studio MP4 | `studio_export_video` | Exports fast-start MP4 (`moov` before `mdat`) via `StudioRenderer`; returns probed `width`, `height`, `durationSeconds`, `byteCount`. |

### Opt-In Tools (require explicit flag)

| Flag | Tool | Behavior |
|---|---|---|
| `--allow-history` | `history_list` | Read-only listing from `index.json`. |
| `--allow-history` | `history_report` | Read-only storage total and index summary. |
| `--allow-capture` | `capture_display` | Full display screenshot using calling host's Screen Recording TCC grant. |
| `--allow-capture` | `capture_region` | Quartz rect screenshot (`x`, `y`, `width`, `height`, `outputPath`) using calling host's Screen Recording TCC grant. |
| `--allow-open-app` | `open_in_app` | Fire-and-forget `opencapture://` handoff: `annotate` (`file`: image/ocproj), `pin` (`file`: image), `settings` (`pane?`), `record` (`mode?`, `gif?` — opens consent-gated setup UI only, never starts recording silently). |

## UI-Only Capabilities (No MCP Tool — Do Not Invent One)

The following require `OpenCapture.app` interactively and have **no** MCP tool:
- Interactive region/window selection loupe, smart snapping, freeze-screen, retake-last-area, self-timer
- Live automatic or manual scrolling capture (MCP only stitches already-saved frames via `stitch_scroll_frames`)
- QR/barcode decoding and link extraction from text capture
- Screen recording & GIF recording control (start/pause/stop, countdown, camera bubble drag, mic/system live capture, cursor-free b-roll capture toggle)
- Quick Access Overlay cards, floating pinned screenshot windows, restore-last-closed, History restore/delete/retention editing
- Interactive undo/redo stack (stateful cross-call undo/redo is intentionally deferred)
- Editor resize/rotate/flip UI, screen color picker palette, preset management, printing
- Studio preview **Guides** toggle, interactive timeline scrubbing/drag-stacking, live playback
- Global hotkey rebinding, onboarding & macOS permission prompts, macOS Services menu (`Annotate`, `Pin`)
- WebP export (unavailable everywhere — returns `OC-EXP-002`)

## Safe Defaults for Agents

1. **Prefer copies over in-place edits:** pass `outputProjectPath` / `outputImagePath` instead of `overwrite: true` unless the user explicitly asks to replace the file.
2. **Least-privilege flags:** mount only the directories needed with `--allowed-dir` (or `--allow-read-dir` for inputs). Do not add `--allow-history`, `--allow-capture`, or `--allow-open-app` unless the task needs them.
3. **Check Screen Recording before capture:** `capture_display` / `capture_region` use a non-prompting preflight against the launching host's TCC grant (terminal app or Claude Desktop). On denial (`OC-CAP-002`), report clearly instead of retrying blindly.
4. **Expect `png`/`jpeg`/`heic` only:** never request `webp` output.
5. **Inspect before editing:** call `project_inspect` or `studio_inspect_project` first when modifying an existing `.ocproj`, and call `ocr_image` before placing coordinate-accurate redactions or callouts.
6. **Color format:** pass colors as RGBA objects `{ "r": 1, "g": 0.23, "b": 0.19, "a": 1 }` (components in `0...1`, `a` optional) — hex strings are rejected (`-32602`).
7. **Note `calloutOp` coordinates:** normalized `[0, 1]` source-video coordinates with output timeline seconds.
8. **Remember `cursor.mode: "hide"` suppresses highlight rings:** when producing cursor-free b-roll, set `cursor: { mode: "hide" }`; to keep the cursor visible without a ring, set `cursor: { mode: "show", highlight: { enabled: false } }`.
9. **Logs go to `stderr` only:** never parse `stderr` as JSON-RPC; `stdout` carries framed JSON-RPC 2.0 responses only.
