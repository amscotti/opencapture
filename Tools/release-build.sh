#!/bin/bash
# release-build: Release build, ad-hoc sign, package with checksums and a
# version/toolchain manifest. No Developer ID, no notarization.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

mise run generate

VERSION="$(grep -m1 'MARKETING_VERSION' project.yml | sed -n 's/.*: //p' | tr -d ' "')"
BUILD_DIR="$ROOT/build/release"
mkdir -p "$BUILD_DIR"

xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  build | xcbeautify

APP_PATH="$(xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *BUILT_PRODUCTS_DIR = //p' | head -1)/$(xcodebuild \
  -project OpenCapture.xcodeproj \
  -scheme OpenCapture \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *FULL_PRODUCT_NAME = //p' | head -1)"

codesign --force --sign - "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

STAGE="$BUILD_DIR/OpenCapture-$VERSION"
rm -rf "$STAGE" "$STAGE.zip"
mkdir -p "$STAGE"
cp -R "$APP_PATH" "$STAGE/"
# Provenance: HEAD alone lies when the tree is dirty; record the dirty
# state and a source digest so an artifact is always traceable to the
# exact sources that produced it.
REVISION="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
if ! git diff --quiet 2>/dev/null || ! git diff --cached --quiet 2>/dev/null; then
  REVISION="${REVISION}-dirty"
fi
SOURCE_DIGEST="$(find App Sources Tests Package.swift project.yml -type f -print0 2>/dev/null | sort -z | xargs -0 shasum -a 256 2>/dev/null | shasum -a 256 | awk '{print $1}')"
{
  echo "{"
  echo "  \"version\": \"$VERSION\","
  echo "  \"revision\": \"$REVISION\","
  echo "  \"sourceDigest\": \"${SOURCE_DIGEST:-unavailable}\","
  echo "  \"xcode\": \"$(xcodebuild -version | tr '\n' ' ')\","
  echo "  \"swift\": \"$(xcrun swift --version 2>&1 | head -1)\","
  echo "  \"host\": \"$(sw_vers -productVersion) ($(sw_vers -buildVersion)) $(uname -m)\","
  echo "  \"signing\": \"ad-hoc (unnotarized v1 artifact)\""
  echo "}"
} > "$STAGE/manifest.json"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$STAGE.zip"
shasum -a 256 "$STAGE.zip" | tee "$STAGE.zip.sha256"
echo "artifact: $STAGE.zip"
