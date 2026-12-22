#!/bin/bash
# release-build: Release build, sign (ad-hoc by default; optional Developer ID
# and notarization via OC_SIGN_IDENTITY / OC_NOTARY_PROFILE or OC_APPLE_*),
# package (.zip, optional .dmg, optional opencapture-mcp), and emit SHA256SUMS.txt.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION=""
BUILD_DMG=0
BUILD_MCP=0
BUILD_DIR="$ROOT/build/release"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:?--version requires a value}"
      shift 2
      ;;
    --dmg)
      BUILD_DMG=1
      shift
      ;;
    --with-mcp)
      BUILD_MCP=1
      shift
      ;;
    --out-dir)
      BUILD_DIR="${2:?--out-dir requires a path}"
      shift 2
      ;;
    -h|--help)
      echo "usage: Tools/release-build.sh [--version X.Y.Z] [--dmg] [--with-mcp] [--out-dir DIR]"
      exit 0
      ;;
    *)
      echo "FAIL unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if command -v mise >/dev/null 2>&1; then
  mise run generate
else
  xcodegen generate
  xcodebuild -project OpenCapture.xcodeproj -list | tee /dev/stderr | grep "OpenCapture" >/dev/null
fi

if [[ -z "$VERSION" ]]; then
  VERSION="$(grep -m1 'MARKETING_VERSION' project.yml | sed -n 's/.*: //p' | tr -d ' "')"
fi
VERSION="${VERSION#v}"
if [[ -z "$VERSION" ]]; then
  echo "FAIL could not determine release version" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR"
rm -rf "$ROOT/build/DerivedData/Build/Products/Release"

XCODE_ARGS=(
  -project OpenCapture.xcodeproj
  -scheme OpenCapture
  -configuration Release
  -destination 'platform=macOS,arch=arm64'
  -derivedDataPath "$ROOT/build/DerivedData"
  ARCHS=arm64
  "MARKETING_VERSION=$VERSION"
)

if command -v xcbeautify >/dev/null 2>&1; then
  xcodebuild "${XCODE_ARGS[@]}" build | xcbeautify
else
  xcodebuild "${XCODE_ARGS[@]}" build
fi

BUILT_DIR="$(xcodebuild "${XCODE_ARGS[@]}" -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *BUILT_PRODUCTS_DIR = //p' | head -1)"
PRODUCT_NAME="$(xcodebuild "${XCODE_ARGS[@]}" -showBuildSettings 2>/dev/null \
  | sed -n 's/^ *FULL_PRODUCT_NAME = //p' | head -1)"
APP_PATH="${BUILT_DIR}/${PRODUCT_NAME}"

if [[ ! -d "$APP_PATH" ]]; then
  echo "FAIL built bundle not found at: $APP_PATH" >&2
  exit 1
fi

SIGN_IDENTITY="${OC_SIGN_IDENTITY:--}"
ENTITLEMENTS="$ROOT/App/OpenCapture.entitlements"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
SIGN_LABEL="ad-hoc (unnotarized)"
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  SIGN_ARGS+=(--options runtime --timestamp)
  SIGN_LABEL="Developer ID (${SIGN_IDENTITY})"
fi
if [[ -f "$ENTITLEMENTS" ]] && python3 -B -c 'import plistlib, sys; sys.exit(0 if plistlib.load(open(sys.argv[1], "rb")) else 1)' "$ENTITLEMENTS"; then
  SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
fi

codesign "${SIGN_ARGS[@]}" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

STAGE="$BUILD_DIR/OpenCapture-$VERSION"
rm -rf "$STAGE" "$STAGE.zip" "$STAGE.zip.sha256"
mkdir -p "$STAGE"
cp -R "$APP_PATH" "$STAGE/"

REVISION="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  REVISION="${REVISION}-dirty"
fi
SOURCE_DIGEST="$(find App Sources Tests Tools/MCP Package.swift project.yml -type f -not -name '.DS_Store' -print0 2>/dev/null | sort -z | xargs -0 shasum -a 256 2>/dev/null | shasum -a 256 | awk '{print $1}')"
XCODE_DESC="$(xcodebuild -version | paste -sd ' ' -)"
SWIFT_DESC="$(xcrun swift --version 2>&1 | head -1)"
HOST_DESC="$(sw_vers -productVersion) ($(sw_vers -buildVersion)) $(uname -m)"

python3 -B - "$STAGE/manifest.json" \
  "$VERSION" "$REVISION" "${SOURCE_DIGEST:-unavailable}" \
  "$XCODE_DESC" "$SWIFT_DESC" "$HOST_DESC" "$SIGN_LABEL" <<'PY'
import json
import sys

out_path, version, revision, digest, xcode, swift, host, signing = sys.argv[1:]
payload = {
    "version": version,
    "revision": revision,
    "sourceDigest": digest,
    "xcode": xcode,
    "swift": swift,
    "host": host,
    "signing": signing,
}
with open(out_path, "w", encoding="utf-8") as handle:
    json.dump(payload, handle, indent=2)
    handle.write("\n")
PY

ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$STAGE.zip"
ZIP_NAME="$(basename "$STAGE.zip")"
ARTIFACTS=("$ZIP_NAME")

notarize_artifact() {
  local target="$1"
  if [[ "$SIGN_IDENTITY" == "-" ]]; then
    return 0
  fi
  if [[ -n "${OC_NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$target" --keychain-profile "$OC_NOTARY_PROFILE" --wait
  elif [[ -n "${OC_APPLE_ID:-}" && -n "${OC_APPLE_TEAM_ID:-}" && -n "${OC_APPLE_APP_PASSWORD:-}" ]]; then
    xcrun notarytool submit "$target" \
      --apple-id "$OC_APPLE_ID" \
      --team-id "$OC_APPLE_TEAM_ID" \
      --password "$OC_APPLE_APP_PASSWORD" \
      --wait
  fi
}

if [[ "$BUILD_DMG" -eq 1 ]]; then
  DMG_NAME="OpenCapture-${VERSION}-arm64.dmg"
  DMG_PATH="$BUILD_DIR/$DMG_NAME"
  DMG_STAGE="$BUILD_DIR/.dmg-stage-${VERSION}"
  rm -rf "$DMG_STAGE" "$DMG_PATH"
  mkdir -p "$DMG_STAGE"
  cp -R "$APP_PATH" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  hdiutil create -volname "OpenCapture ${VERSION}" \
    -srcfolder "$DMG_STAGE" \
    -ov -format UDZO \
    "$DMG_PATH" >/dev/null
  rm -rf "$DMG_STAGE"
  notarize_artifact "$DMG_PATH"
  if [[ "$SIGN_IDENTITY" != "-" && ( -n "${OC_NOTARY_PROFILE:-}" || -n "${OC_APPLE_APP_PASSWORD:-}" ) ]]; then
    xcrun stapler staple "$DMG_PATH"
  fi
  ARTIFACTS+=("$DMG_NAME")
  echo "dmg: $DMG_PATH"
fi

if [[ "$BUILD_MCP" -eq 1 ]]; then
  swift build -c release -Xswiftc -warnings-as-errors --product opencapture-mcp
  MCP_BIN="$ROOT/.build/release/opencapture-mcp"
  if [[ ! -x "$MCP_BIN" ]]; then
    echo "FAIL opencapture-mcp binary not found at: $MCP_BIN" >&2
    exit 1
  fi
  MCP_STAGE="$BUILD_DIR/opencapture-mcp-${VERSION}-arm64"
  MCP_ZIP_NAME="opencapture-mcp-${VERSION}-arm64.zip"
  rm -rf "$MCP_STAGE" "$BUILD_DIR/$MCP_ZIP_NAME"
  mkdir -p "$MCP_STAGE"
  cp "$MCP_BIN" "$MCP_STAGE/opencapture-mcp"
  cp "$ROOT/Tools/MCP/README.md" "$MCP_STAGE/README.md"
  cp "$ROOT/LICENSE" "$MCP_STAGE/LICENSE"
  if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$MCP_STAGE/opencapture-mcp"
  else
    codesign --force --sign - "$MCP_STAGE/opencapture-mcp"
  fi
  codesign --verify --strict "$MCP_STAGE/opencapture-mcp"
  ditto -c -k --sequesterRsrc --keepParent "$MCP_STAGE" "$BUILD_DIR/$MCP_ZIP_NAME"
  ARTIFACTS+=("$MCP_ZIP_NAME")
  echo "mcp: $BUILD_DIR/$MCP_ZIP_NAME"
fi

(
  cd "$BUILD_DIR"
  shasum -a 256 "$ZIP_NAME" > "$ZIP_NAME.sha256"
  shasum -a 256 "${ARTIFACTS[@]}" | tee SHA256SUMS.txt
)
echo "app: $STAGE/OpenCapture.app"
echo "manifest: $STAGE/manifest.json"
echo "artifact: $STAGE.zip"
