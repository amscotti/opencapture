# `opencapture-mcp`

Standalone, local-only, zero-network Model Context Protocol (MCP) server exposing OpenCapture's headless SwiftPM engines over newline-delimited JSON-RPC 2.0 on `stdin`/`stdout`.

For a concise agent-facing mapping of capabilities to exact MCP tools vs UI-only features, see [SKILL.md](SKILL.md).

## Build & Binary Locations

```bash
swift build -c release -Xswiftc -warnings-as-errors --product opencapture-mcp
```

- **Release source build:** `.build/release/opencapture-mcp`
- **Debug source build:** `.build/debug/opencapture-mcp` (from `swift build --product opencapture-mcp`)
- **GitHub Release archive:** `opencapture-mcp-<version>-arm64.zip` (contains `opencapture-mcp`, `README.md`, and `LICENSE`; if downloaded and ad-hoc signed, remove quarantine with `xattr -dr com.apple.quarantine /abs/path/to/opencapture-mcp` and optionally re-sign with `codesign --force --sign - /abs/path/to/opencapture-mcp`)

## CLI Flags

- `--allowed-dir <abs-path>`: Read/write root for tool inputs and outputs (repeatable). Required for any tool that writes files.
- `--allow-read-dir <abs-path>`: Additional read-only root (repeatable).
- `--allow-history`: Enables read-only `history_list` and `history_report` (reads `index.json` via `NSFileCoordinator`; never mutates history).
- `--allow-capture`: Enables `capture_display` and `capture_region` using the calling host process's Screen Recording TCC grant (non-prompting preflight). The launching host — your terminal app for Grok Build CLI, or Claude Desktop — must have **Screen Recording** enabled in System Settings.
- `--allow-open-app`: Enables fire-and-forget `open_in_app` handoff via validated `opencapture://` URLs (`annotate`, `pin`, `settings`, consent-gated `record` setup only).
- `-h`, `--help`: Prints usage to `stderr` and exits `0`.

## Tools

### Annotation & Images (default)
- `ocr_image` — Apple Vision OCR (`inputPath`, `level?`, `languages?`, `minimumConfidence?`). Returns `text`, `coordinateSpace` (`"normalizedTopLeft"`), `pixelWidth`, `pixelHeight`, and `blocks[]` with both normalized `boundingBox` (`0...1`) and top-left `pixelBox` (`x`, `y`, `width`, `height`) ready for `annotate_image`.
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
    - `image` (`imagePath`, `x?`, `y?`, `width?`, `height?`, `cornerRadius?`, `opacity?`, `lockAspectRatio?`) — validated via `PathPolicy` + bounded decode and PNG-normalized into `assets/`
    - `background` (`enabled?: false` to clear, or `color?` / `designID?` / `imagePath?`, `padding?`, `alignment?`, `aspect?`, `cornerRadius?`, `shadowRadius?`, `shadowOpacity?`, `shadowOffsetY?`, `contentOffsetX?`, `contentOffsetY?`)
    - `crop` (`reset?: true` or `x`, `y`, `width`, `height`, plus optional `expandFill?`)
    - `remove` (`id`: UUID of an existing annotation object)
- `export_image` — Renders and exports an image or `.ocproj` to `png|jpeg|heic` (refuses `webp` with `OC-EXP-002`).
- `stitch_scroll_frames` — Stitches ordered overlapping local scroll frames (`framePaths`, `axis?`, `outputPath`).

### Studio Video (default)
- `studio_list_presets` — Lists built-in `StudioExportPreset` IDs and `BackgroundLibrary` design IDs.
- `studio_create_project` — Creates a self-contained Studio `.ocproj` from a movie file or `.ocrec` bundle.
- `studio_inspect_project` — Read-only `.ocproj` inspection returning source metadata, `segments`, `zoom`, `callouts`, `cursor`, `clicks`, `keys`, `camera`, `background`, `blur`, `audio`, and `availablePresets`.
- `studio_update_project` — Applies validated partial edits atomically (pass `outputProjectPath` to write a copy, or `overwrite: true` to update `projectPath` in place):
  - `timelineOp`: `{op: "cut", start, end}` | `{op: "split", at}` | `{op: "trim", segmentId, edge: "start"|"end", to}` | `{op: "setRate", segmentId, rate}` (`rate` finite in `0.25...8.0`; auto-remaps zoom keys) | `{op: "resetSegments"}`
  - `zoom`: `{clear: true}` | `{keys: [{time, centerX, centerY, scale, origin?}]}` | `{generateSmartZoom: {...}}`
  - `calloutOp`: `{op: "add", kind: "text"|"arrow"|"box", startTime, endTime, fadeDuration?, color?, text?, fontSize?, strokeWidth?, backgroundOpacity?, anchorX?, anchorY?, startX?, startY?, endX?, endY?, curved?, cornerRadius?}` | `{op: "update", id, ...}` | `{op: "remove", id}` | `{op: "clear"}` (normalized `[0, 1]` source-video coords, output timeline seconds)
  - `cursor`: `{mode?: "show"|"hide", scale?, smoothing?, highlight?: null|{enabled?: false}|{color?, radius?, lineWidth?}}` (`mode: "hide"` produces clean cursor-free b-roll and suppresses any highlight ring; `highlight` defaults to `null` / off)
  - `clicks`: `{enabled?, style?: {color?, diameter?, filled?, animate?}}`
  - `keys`: `{visible?, shortcutsOnly?}`
  - `camera`: `{shape?: "circle"|"square"|"rectangle", rect?, mirrored?, fullscreen?, visible?}` (requires camera track)
  - `background`: same schema as annotation `background` (`enabled: false` clears; `imagePath` PNG-normalizes into Studio `assets/`)
  - `blur`: `{intensity?, shutterAngle?, maxSamples?}`
  - `audio`: `{micMuted?, micGain?, systemMuted?, systemGain?, mixedMuted?, mixedGain?, mono?, speedMode?: "timePitch"|"mute"}` (`timePitch` preserves pitch in `0.5x...4.0x` and mutes outside that range)
- `studio_render_frame` — Renders one timeline frame through `StudioRenderGraph` to a local image file.
- `studio_export_video` — Exports a Studio `.ocproj` to MP4 via `StudioRenderer` and returns probed `width`, `height`, `durationSeconds`, and `byteCount` (matching the actual written MP4, including background padding/aspect for `source-size`).

### Opt-in Tools
- `history_list`, `history_report` (`--allow-history`)
- `capture_display`, `capture_region` (`--allow-capture`)
- `open_in_app` (`--allow-open-app`)

### Intentionally Deferred / Not in Engine
- Stateful cross-call undo/redo stacks.

## Client Setup

Add `--allow-read-dir <abs-path>`, `--allow-history`, `--allow-capture`, or `--allow-open-app` only when needed. For `--allow-capture`, grant **Screen Recording** to the launching host app (your terminal app for Grok Build CLI, or Claude Desktop).

### Grok Build CLI (`grok`)

**CLI command (fastest):**

```bash
grok mcp add opencapture -- /abs/path/to/opencapture-mcp --allowed-dir /abs/path/to/workspace
```

Pass `--scope project` before `opencapture` to save to `.grok/config.toml` instead of user-global `~/.grok/config.toml`. Append opt-in flags such as `--allow-history`, `--allow-capture`, `--allow-open-app`, or `--allow-read-dir <abs-path>` after `--`.

**Manual TOML config** (`~/.grok/config.toml` global, or `.grok/config.toml` project-scoped — native format is TOML with `[mcp_servers.<name>]`, not JSON; a project entry replaces a global entry of the same name completely):

```toml
[mcp_servers.opencapture]
command = "/abs/path/to/opencapture-mcp"
args = ["--allowed-dir", "/abs/path/to/workspace"]
```

**Verify / manage:**

```bash
grok mcp list
grok mcp doctor opencapture
grok mcp remove opencapture
grok inspect
```

### Claude Desktop (macOS)

- Config path: `~/Library/Application Support/Claude/claude_desktop_config.json` (open via **Claude** menu bar → **Settings → Developer → Edit Config**).
- Use **strict JSON** (merge into existing keys if the file already exists; no trailing commas or comments):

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

- Always use absolute paths (GUI apps do not inherit shell `PATH`).
- **Fully quit (`⌘Q`) and reopen** Claude Desktop for changes to take effect (closing the window alone is not enough).

## Error Handling

- Protocol/validation errors return JSON-RPC errors (`-32700` parse, `-32601` unknown method/tool, `-32602` invalid params, path policy, or overwrite refusal).
- Engine `OCError` failures return `isError: true` with `{code, message, details}` including actionable messages for `OC-FILE-003`, `OC-CAP-002`, `OC-EXP-002` (WebP unavailable — use `png`, `jpeg`, or `heic`), `OC-ANN-001`, `OC-HIST-003`, `OC-STU-001`, `OC-STU-002`, and `OC-STU-005`.

## Security & Privacy Boundaries

- Zero sockets, zero localhost listeners, zero network APIs (`SECURITY.md` compliant).
- `stdout` carries JSON-RPC 2.0 frames only; logs (tool name, status, error code, duration) write exclusively to `stderr`.
- Rejects remote URLs, host-bearing `file://` URLs (including `localhost`), relative paths, parent-directory symlink escapes, unsupported extensions, and overwrites unless `overwrite: true` is passed.
- Never writes under `~/Library/Application Support/OpenCapture/`.
