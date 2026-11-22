#!/bin/sh
# test-integration: build the app, run the Debug-only smoke harnesses
# (no sockets, no URL scheme, real permission/capture/record paths),
# and interpret their result files. Runs the capture smoke (one
# fullscreen capture per display, expected at true physical pixels),
# the record smoke (5s main display recording: file exists, playable,
# correct duration), and the scroll smoke (live automatic-scroll
# stitching; automatic mode needs Accessibility). Exit 0 passes; exit
# 2 with a `blocked` line means the session cannot capture (usually
# headless/permission); anything else fails.
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
RESULT_DIR="$ROOT/build/integration"
RECORD_DIR="$RESULT_DIR/record"
UI_DIR="$RESULT_DIR/ui"
SCROLL_DIR="$RESULT_DIR/scroll"
APP_PATH_FILE="$ROOT/build/app-path.txt"

mkdir -p "$RESULT_DIR" "$RECORD_DIR" "$UI_DIR" "$SCROLL_DIR"
rm -f "$RESULT_DIR/result.json" "$RESULT_DIR"/display-*.png
rm -f "$RECORD_DIR/result.json" "$RECORD_DIR"/record-smoke.mp4
rm -f "$SCROLL_DIR/result.json" "$SCROLL_DIR"/frame-*.png

if [ -n "${OC_TEST_APP_PATH:-}" ]; then
  APP_PATH="$OC_TEST_APP_PATH"
  echo "test-integration: using already-built bundle $APP_PATH"
else
  echo "test-integration: building app"
  mise run build-app >/dev/null
  APP_PATH="$(cat "$APP_PATH_FILE")"
fi
codesign --verify --deep --strict "$APP_PATH"

run_harness() {
  _name="$1"
  _flag="$2"
  _dir="$3"
  echo "test-integration: running $_name harness"
  python3 "$ROOT/Tools/run-app-harness.py" "$APP_PATH" "$_flag" "$_dir" 120
}

run_harness "workflow-smoke" "--workflow-smoke" "$UI_DIR"
run_harness "capture-smoke" "--capture-smoke" "$RESULT_DIR"
run_harness "record-smoke" "--record-smoke" "$RECORD_DIR"
run_harness "scroll-smoke" "--scroll-smoke" "$SCROLL_DIR"

echo "test-integration: all harnesses passed"
