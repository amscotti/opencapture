#!/bin/bash
# release-build: Release build, ad-hoc sign, package with checksums and a
# version/toolchain manifest. No Developer ID, no notarization.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if command -v mise >/dev/null 2>&1; then
  mise run generate
else
  xcodegen generate
  xcodebuild -project OpenCapture.xcodeproj -list | tee /dev/stderr | grep "OpenCapture" >/dev/null
fi

VERSION="$(grep -m1 'MARKETING_VERSION' project.yml | sed -n 's/.*: //p' | tr -d ' "')"
BUILD_DIR="$ROOT/build/release"
mkdir -p "$BUILD_DIR"

rm -rf "$ROOT/build/DerivedData/Build/Products/Release"

xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  ARCHS=arm64 \
  build | xcbeautify

APP_PATH="$(xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *BUILT_PRODUCTS_DIR = //p' | head -1)/$(xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *FULL_PRODUCT_NAME = //p' | head -1)"

ENTITLEMENTS="$ROOT/App/OpenCapture.entitlements"
SIGN_ARGS=(--force --sign -)
if [[ -f "$ENTITLEMENTS" ]] && python3 -B -c 'import plistlib, sys; sys.exit(0 if plistlib.load(open(sys.argv[1], "rb")) else 1)' "$ENTITLEMENTS"; then
  SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
fi
codesign "${SIGN_ARGS[@]}" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

STAGE="$BUILD_DIR/OpenCapture-$VERSION"
rm -rf "$STAGE" "$STAGE.zip" "$STAGE.zip.sha256"
mkdir -p "$STAGE"
cp -R "$APP_PATH" "$STAGE/"
# Provenance: HEAD alone lies when the tree is dirty; record the dirty
# state and a source digest so an artifact is always traceable to the
# exact sources that produced it.
REVISION="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  REVISION="${REVISION}-dirty"
fi
SOURCE_DIGEST="$(find App Sources Tests Package.swift project.yml -type f -not -name '.DS_Store' -print0 2>/dev/null | sort -z | xargs -0 shasum -a 256 2>/dev/null | shasum -a 256 | awk '{print $1}')"
XCODE_DESC="$(xcodebuild -version | paste -sd ' ' -)"
SWIFT_DESC="$(xcrun swift --version 2>&1 | head -1)"
HOST_DESC="$(sw_vers -productVersion) ($(sw_vers -buildVersion)) $(uname -m)"
{
  echo "{"
  echo "  \"version\": \"$VERSION\","
  echo "  \"revision\": \"$REVISION\","
  echo "  \"sourceDigest\": \"${SOURCE_DIGEST:-unavailable}\","
  echo "  \"xcode\": \"$XCODE_DESC\","
  echo "  \"swift\": \"$SWIFT_DESC\","
  echo "  \"host\": \"$HOST_DESC\","
  echo "  \"signing\": \"ad-hoc (unnotarized v1 artifact)\""
  echo "}"
} > "$STAGE/manifest.json"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$STAGE.zip"
ZIP_NAME="$(basename "$STAGE.zip")"
(
  cd "$BUILD_DIR"
  shasum -a 256 "$ZIP_NAME" | tee "$ZIP_NAME.sha256"
)
echo "app: $STAGE/OpenCapture.app"
echo "manifest: $STAGE/manifest.json"
echo "artifact: $STAGE.zip"
