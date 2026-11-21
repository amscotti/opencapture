#!/bin/sh
# Display real capture/QAO panels inside the signed Debug bundle.
# The progress file survives a layout exception and distinguishes a
# process crash from a missing GUI/session prerequisite.
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
RESULT_DIR="$ROOT/build/ui-smoke"
mkdir -p "$RESULT_DIR"
rm -f "$RESULT_DIR/result.json"

mise run build-app
APP_PATH="$(cat "$ROOT/build/app-path.txt")"
python3 "$ROOT/Tools/run-app-harness.py" "$APP_PATH" --workflow-smoke "$RESULT_DIR" 120
