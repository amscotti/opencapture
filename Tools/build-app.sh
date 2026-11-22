#!/bin/bash
# build-app: generate the project, build Debug, discover the bundle from build
# settings, and verify its local signature. Prints the .app path and records
# it in build/app-path.txt for `mise run run`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if command -v mise >/dev/null 2>&1; then
  mise run generate
else
  xcodegen generate
  xcodebuild -project OpenCapture.xcodeproj -list | tee /dev/stderr | grep "OpenCapture" >/dev/null
fi

if command -v xcbeautify >/dev/null 2>&1; then
  xcodebuild \
    -project OpenCapture.xcodeproj \
    -scheme OpenCapture \
    -configuration Debug \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$ROOT/build/DerivedData" \
    build | xcbeautify
else
  xcodebuild \
    -project OpenCapture.xcodeproj \
    -scheme OpenCapture \
    -configuration Debug \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$ROOT/build/DerivedData" \
    build
fi

APP_PATH="$(xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *BUILT_PRODUCTS_DIR = //p' | head -1)/$(xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *FULL_PRODUCT_NAME = //p' | head -1)"

if [[ ! -d "$APP_PATH" ]]; then
  echo "FAIL built bundle not found at: $APP_PATH" >&2
  exit 1
fi

echo "bundle: $APP_PATH"
codesign -dv --verbose=4 "$APP_PATH" 2>&1 | sed -n '1,12p'
codesign --verify --deep --strict "$APP_PATH" && echo "signature: verified"
mkdir -p "$ROOT/build"
printf '%s\n' "$APP_PATH" > "$ROOT/build/app-path.txt"
echo "recorded in build/app-path.txt"
