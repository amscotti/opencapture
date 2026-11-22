#!/bin/sh
# Crash only a dedicated Debug recording fixture, launched as a bundle.
# Permission/session absence is blocked; a missing result or crash
# before capture starts is a failure.
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
CRASH_DIR="$ROOT/build/crash"
rm -rf "$CRASH_DIR"
mkdir -p "$CRASH_DIR/record"

if [ -n "${OC_TEST_APP_PATH:-}" ]; then
  APP_PATH="$OC_TEST_APP_PATH"
  echo "test-crash-recovery: using already-built bundle $APP_PATH"
else
  mise run build-app >/dev/null
  APP_PATH="$(cat "$ROOT/build/app-path.txt")"
fi
codesign --verify --deep --strict "$APP_PATH"
python3 "$ROOT/Tools/test-crash-recovery.py" "$APP_PATH" "$CRASH_DIR/record"
