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
