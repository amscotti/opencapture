# `opencapture-mcp`

Standalone, local-only, zero-network Model Context Protocol (MCP) server exposing OpenCapture's headless SwiftPM engines over newline-delimited JSON-RPC 2.0 on `stdin`/`stdout`.

## Build

```bash
swift build -c release -Xswiftc -warnings-as-errors --product opencapture-mcp
```

The binary is emitted at `.build/release/opencapture-mcp`.

## CLI Flags

- `--allowed-dir <abs-path>`: Read/write root for tool inputs and outputs (repeatable). Required for any tool that writes files.
- `--allow-read-dir <abs-path>`: Additional read-only root (repeatable).
- `--allow-history`: Enables read-only `history_list` and `history_report` (reads `index.json` via `NSFileCoordinator`; never mutates history).
- `--allow-capture`: Enables `capture_display` and `capture_region` using the calling host process's Screen Recording TCC grant (non-prompting preflight).
- `--allow-open-app`: Enables fire-and-forget `open_in_app` handoff via validated `opencapture://` URLs (`annotate`, `pin`, `settings`, consent-gated `record` setup only).

## Tools

### Annotation & Images (default)
- `ocr_image` — Apple Vision OCR (`inputPath`, `level?`, `languages?`, `minimumConfidence?`).
- `project_inspect` — Read-only `.ocproj` inspection (`projectPath`): metadata, `canvas`/`crop`, `background`, `nextCounterNumber`, and `objects` summaries.
- `annotate_image` — Opens an image or `.ocproj`, applies validated `operations[]`, and writes `outputImagePath` and/or `outputProjectPath` (`format`: `png|jpeg|heic`, refuses `webp` with `OC-EXP-002`). Returns `createdObjectIds` and `objectCount`.
  - Supported `operations[].type`:
    - `rectangle`, `filledRectangle`, `ellipse` (`x`, `y`, `width`, `height`, `color?`, `lineWidth?`)
    - `arrow` (`startX`, `startY`, `endX`, `endY`, `controlX?`, `controlY?`, `style?`: `straight|doubleHeaded|curved|elbow`, `head?`: `end|start|both`, `color?`, `lineWidth?`)
    - `line` (`startX`, `startY`, `endX`, `endY`, `color?`, `lineWidth?`)
    - `pencil` (`points`: ≥ 2 `{x, y}` entries, `color?`, `lineWidth?`)
    - `highlighter` (`x`, `y`, `width`, `height`, `color?`, `snapped?`)
    - `text` (`text`, `x`, `y`, `width`, `height`, `style?`: `title|heading|body|caption|quote|code|marker`, `fontSize?`, `color?`)
    - `counter` (`x`, `y`, `number?`, `style?`: `filledCircle|ring|roundedSquare`, `color?`, `diameter?`)
    - `spotlight` (`x`, `y`, `width`, `height`, `cornerRadius?`, `dimAlpha?`)
    - `obscure` (`x`, `y`, `width`, `height`, `effect?`: `pixelate|blur|opaqueFill`, `intensity?`, `color?`)
    - `background` (`enabled?: false` to clear, or `color?` / `designID?`, `padding?`, `alignment?`, `aspect?`, `cornerRadius?`, `shadowRadius?`, `shadowOpacity?`, `shadowOffsetY?`, `contentOffsetX?`, `contentOffsetY?`)
    - `crop` (`reset?: true` or `x`, `y`, `width`, `height`, plus optional `expandFill?`)
    - `remove` (`id`: UUID of an existing annotation object)
- `export_image` — Renders and exports an image or `.ocproj` to `png|jpeg|heic` (refuses `webp` with `OC-EXP-002`).
- `stitch_scroll_frames` — Stitches ordered overlapping local scroll frames (`framePaths`, `axis?`, `outputPath`).

### Studio Video (default)
- `studio_list_presets` — Lists built-in `StudioExportPreset` IDs and `BackgroundLibrary` design IDs.
- `studio_create_project` — Creates a self-contained Studio `.ocproj` from a movie file or `.ocrec` bundle.
- `studio_inspect_project` — Read-only `.ocproj` inspection returning source metadata, `segments`, `zoom`, `cursor`, `clicks`, `keys`, `camera`, `background`, `blur`, `audio`, and `availablePresets`.
- `studio_update_project` — Applies validated partial edits atomically (pass `outputProjectPath` to write a copy, or `overwrite: true` to update `projectPath` in place):
  - `timelineOp`: `{op: "cut", start, end}` | `{op: "split", at}` | `{op: "trim", segmentId, edge: "start"|"end", to}` | `{op: "resetSegments"}`
  - `zoom`: `{clear: true}` | `{keys: [{time, centerX, centerY, scale, origin?}]}` | `{generateSmartZoom: {...}}`
  - `cursor`: `{mode?: "show"|"hide", scale?, smoothing?, highlight?: null|{color?, radius?, lineWidth?}}`
  - `clicks`: `{enabled?, style?: {color?, diameter?, filled?, animate?}}`
  - `keys`: `{visible?, shortcutsOnly?}`
  - `camera`: `{shape?: "circle"|"square"|"rectangle", rect?, mirrored?, fullscreen?, visible?}` (requires camera track)
  - `background`: same schema as annotation `background` (`enabled: false` clears)
  - `blur`: `{intensity?, shutterAngle?, maxSamples?}`
  - `audio`: `{micMuted?, micGain?, systemMuted?, systemGain?, mixedMuted?, mixedGain?, mono?}`
- `studio_render_frame` — Renders one timeline frame through `StudioRenderGraph` to a local image file.
- `studio_export_video` — Exports a Studio `.ocproj` to MP4 via `StudioRenderer`.

### Opt-in Tools
- `history_list`, `history_report` (`--allow-history`)
- `capture_display`, `capture_region` (`--allow-capture`)
- `open_in_app` (`--allow-open-app`)

### Intentionally Deferred / Not in Engine
- Speed segments / variable playback rate (`StudioSegment` stores only `id`, `sourceStart`, `sourceEnd`).
- Embedded image overlay op (`AnnotationObject.image`) and custom background image assets (`BackgroundFillSpec.customImage`).
- Stateful cross-call undo/redo stacks.

## Client Configuration (Least-Privilege Example)

```json
{
  "mcpServers": {
    "opencapture": {
      "command": "/path/to/opencapture/.build/release/opencapture-mcp",
      "args": [
        "--allowed-dir", "/Users/you/Pictures/OpenCapture"
      ]
    }
  }
}
```

Add `--allow-history`, `--allow-capture`, or `--allow-open-app` only when needed.

## Security & Privacy Boundaries

- Zero sockets, zero localhost listeners, zero network APIs (`SECURITY.md` compliant).
- `stdout` carries JSON-RPC 2.0 frames only; logs (tool name, status, error code, duration) write exclusively to `stderr`.
- Rejects remote URLs, host-bearing `file://` URLs (including `localhost`), relative paths, parent-directory symlink escapes, unsupported extensions, and overwrites unless `overwrite: true` is passed.
- Never writes under `~/Library/Application Support/OpenCapture/`.
